import type { Env } from "../env";
import {
  SaviaAgentTurnOutputSchema,
  toContextLanguage,
  type AIRunStepRow,
  type ConcreteAIProvider,
  type ContextLanguage,
  type ModelTier,
  type SaviaAgentTurnOutput,
} from "../types";
import { maybeCompactThread, shouldTriggerCompaction, type CompactionResult } from "./compaction";
import {
  MAX_IMAGE_INSPECTIONS_PER_RUN,
  MAX_INPUT_TOKENS_PER_RUN,
  MAX_OUTPUT_TOKENS_PER_RUN,
  MAX_TOOL_ITERATIONS_PER_RUN,
  MAX_WEB_SEARCHES_PER_RUN,
  MIN_PROACTIVE_SPACING_MS,
  type AgentTurnInput,
  type AgentTurnOutput,
  type PhotoCaptionInput,
  type PhotoCaptionOutput,
  type PhotoOnboardingResult,
  type PhotoQuality,
  type ProactiveTriageInput,
  type ProactiveTriageOutput,
} from "./contracts";
import { assembleContextPack } from "./context-assembler";
import {
  estimateTextTokens,
  isContextLengthError,
  isInvalidImageError,
  LLMGatewayError,
  resolveGatewayBundle,
  selectModelId,
  type GatewayBundle,
  type LLMGateway,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
  type OnDemandImagePayload,
  type ToolCallResultMessage,
  type ToolHistoryTurn,
} from "./gateway";
import { LiveGeminiGateway } from "./gemini-gateway";
import { MockBotanicalLLMGateway } from "./mock-gateway";
import { LiveOpenAIGateway } from "./openai-gateway";
import {
  buildAgentSystemPrompt,
  buildPhotoRetakeGuidance,
  buildSafeFallbackOutput,
  formatVolumeForUser,
} from "./prompts";
import {
  buildToolDeclarations,
  createInitialToolRunCounters,
  executeCanonicalTool,
  hashToolCallSignature,
  isReadOnlyTool,
  uint8ToBase64,
  zodSchemaToJsonSchema,
  type ToolExecutionResult,
} from "./tools";
import {
  DEFAULT_TOOL_HISTORY_MAX_CHARS,
  keepCited,
  MAX_RETRY_AFTER_CAP_MS,
  normalizeCitationUrlKey,
  redactBeforeTruncate,
  truncateWithPreview,
} from "./utils";

export interface OrchestratorExtras {
  gateways?: GatewayBundle;
  photoOcrText?: string;
  photoQualityHint?: PhotoQuality;
  onboardingRoomKnown?: boolean;
  onboardingConfidenceHint?: number;
  /** Optional chaos hook invoked right after persisting llm_call checkpoint */
  onAfterLlmCheckpoint?: (stepIndex: number) => void;
  /** Max retries per provider before failover (default 2) */
  maxRetriesPerProvider?: number;
  /** Injectable bounded sleep function for retry backoff verification in tests */
  sleepFn?: (ms: number) => Promise<void>;
}

const DEFAULT_FACTORIES = {
  createMock: (provider: ConcreteAIProvider): LLMGateway => new MockBotanicalLLMGateway(provider),
  createGemini: (apiKey: string): LLMGateway => new LiveGeminiGateway(apiKey),
  createOpenAI: (apiKey: string): LLMGateway => new LiveOpenAIGateway(apiKey),
};

export const RESPONSE_JSON_SCHEMA: Record<string, unknown> = zodSchemaToJsonSchema(
  SaviaAgentTurnOutputSchema,
  { io: "output" },
);

/**
 * Ironclad Durable Botanical Agent Turn Orchestrator (`POST /v1/chat/turn`).
 *
 * Guarantees:
 * - Zero-Image-Replay Context Pack assembly (batched D1 queries, 0 historical image bytes)
 * - Durable `ai_run_steps` checkpointing (post-LLM crash resumes without re-billing tokens!)
 * - Hard loop cap `MAX_TOOL_ITERATIONS_PER_RUN = 5`
 * - Duplicate `(toolName, canonicalArgsHash)` immediate loop break
 * - Hard caps on `inspect_image` (2), `consult_botany_expert` (1, non-recursive), `web_search_botany` (2)
 * - Token ceiling enforcement (`8000` in / `2000` out) + `degradedToTier1` enforcement
 * - Retry + automatic secondary provider failover when `ai_provider === "auto_failover"`
 * - 3-tier context compaction & anonymized `ai_traces` logging
 */
export async function runAgentTurn(
  input: AgentTurnInput,
  extras?: OrchestratorExtras,
): Promise<AgentTurnOutput> {
  const startedAtMs = Date.now();
  const db = input.env.DB;
  const language = toContextLanguage(input.user.preferred_language);
  const userUnits = input.user.measurement_unit;
  const gateways =
    extras?.gateways ??
    resolveGatewayBundle(input.env, input.flags.ai_provider, DEFAULT_FACTORIES);

  // Ensure ai_runs row exists when invoked standalone outside HTTP route (e.g., evals/chaos)
  await db
    .prepare(
      `INSERT OR IGNORE INTO ai_runs (
        id, user_id, thread_id, idempotency_key, state, created_at
      ) VALUES (?, ?, ?, ?, 'queued', ?)`,
    )
    .bind(input.runId, input.user.id, input.threadId, input.idempotencyKey, input.nowMs)
    .run();

  // Step 1: Assemble Zero-Image-Replay Context Pack (plus metadata for current-turn attached photos only)
  const assembled = await assembleContextPack({
    db,
    user: input.user,
    threadId: input.threadId,
    plantId: input.plantId,
    roomId: input.roomId,
    attachedPhotoIds: input.attachedPhotoIds,
    nowMs: input.nowMs,
  });

  // Merge current-turn attached photo metadata from HTTP route or D1 assembly
  const attachedPhotoNotes: Array<{
    photoId: string;
    photoQuality: PhotoQuality;
    altTextShort: string;
  }> = [];
  const seenNoteIds = new Set<string>();
  for (const meta of input.attachedPhotoMetadata ?? []) {
    if (seenNoteIds.has(meta.photoId)) continue;
    seenNoteIds.add(meta.photoId);
    attachedPhotoNotes.push({
      photoId: meta.photoId,
      photoQuality: meta.photoQuality,
      altTextShort: meta.altTextShort,
    });
  }
  for (const det of assembled.attachedPhotoDetails) {
    if (seenNoteIds.has(det.photoId)) continue;
    seenNoteIds.add(det.photoId);
    attachedPhotoNotes.push({
      photoId: det.photoId,
      photoQuality: det.photoQuality,
      altTextShort: det.altTextShort,
    });
  }

  // Load ONLY newly attached current-turn JPEG bytes (max 2) from R2 so Live Gemini/OpenAI see
  // the user's new photo while keeping 100% Zero-Image-Replay on all historical photos!
  const currentTurnImages: OnDemandImagePayload[] = [];
  for (const det of assembled.attachedPhotoDetails.slice(0, 2)) {
    const obj = await input.env.PHOTOS_BUCKET.get(det.r2FullKey);
    if (!obj) continue;
    const buf = await obj.arrayBuffer();
    if (buf.byteLength === 0) continue;
    currentTurnImages.push({
      photoId: det.photoId,
      mimeType: "image/jpeg",
      bytesBase64: uint8ToBase64(new Uint8Array(buf)),
      detail: "high",
    });
  }

  const detectedPoorQuality = attachedPhotoNotes.find((n) => n.photoQuality !== "clear")?.photoQuality;
  const effectivePhotoQualityHint: PhotoQuality | undefined =
    extras?.photoQualityHint ?? detectedPoorQuality;

  await db
    .prepare(`UPDATE ai_runs SET state = 'context_loaded' WHERE id = ? AND user_id = ?`)
    .bind(input.runId, input.user.id)
    .run();

  // Check durable checkpoint (`ai_run_steps`) in case this run is resuming after a post-LLM crash!
  const existingLlmCheckpoint = await db
    .prepare(
      `SELECT * FROM ai_run_steps
       WHERE run_id = ? AND step_type = 'llm_call' AND status = 'succeeded'
       ORDER BY step_index DESC LIMIT 1`,
    )
    .bind(input.runId)
    .first<AIRunStepRow>();

  let finalOutput: SaviaAgentTurnOutput | null = null;
  let activeProvider: ConcreteAIProvider = gateways.primary.provider;
  let activeModelTier: ModelTier =
    input.attachedPhotoIds.length > 0 && !input.degradedToTier1 ? "tier2_vision" : "tier1_fast";
  let activeModelId = selectModelId(activeProvider, activeModelTier);
  let totalInputTokens = 0;
  let totalCachedInputTokens = 0;
  let totalOutputTokens = 0;
  let totalImageTokens = 0;
  let totalEstimatedCostUsd = 0;
  let totalRetryCount = 0;
  let failoverUsed = false;
  let errorCode: string | null = null;
  const toolsCalled: string[] = [];
  const counters = createInitialToolRunCounters();

  let stepIndex = 1;

  try {
    if (existingLlmCheckpoint?.payload_json) {
      // Replay directly from checkpoint without re-calling or re-billing upstream LLM!
      const resumed = parseCheckpointPayload(existingLlmCheckpoint.payload_json);
      if (resumed) {
        finalOutput = resumed.finalOutput;
        activeProvider = resumed.provider;
        activeModelId = resumed.modelId;
        activeModelTier = resumed.modelTier;
        totalInputTokens = resumed.inputTokens;
        totalCachedInputTokens = resumed.cachedInputTokens;
        totalOutputTokens = resumed.outputTokens;
        totalImageTokens = resumed.imageTokens;
        totalEstimatedCostUsd = resumed.estimatedCostUsd;
        toolsCalled.push(...resumed.toolsCalled);
        counters.expertEscalations = resumed.expertEscalated ? 1 : 0;
        counters.webSearches = resumed.webSearchUsed ? 1 : 0;
      }
    }

    if (!finalOutput) {
      const systemPrompt = buildAgentSystemPrompt(
        language,
        userUnits,
        input.scope === "room",
      );
      const baseToolDeclarations = buildToolDeclarations(input.flags, input.degradedToTier1);
      const toolHistory: ToolCallResultMessage[] = [];
      const toolHistoryTurns: ToolHistoryTurn[] = [];
      const seenToolSignatures = new Set<string>();
      const maxToolRounds = Math.max(1, MAX_TOOL_ITERATIONS_PER_RUN - 1);
      let loopBroken = false;
      let repairAttempted = false;

      for (let iteration = 0; iteration < MAX_TOOL_ITERATIONS_PER_RUN; iteration++) {
        // Enforce cumulative token ceiling (including specialist/search tool token spend) BEFORE issuing another LLM call
        const cumulativeInputTokens = totalInputTokens + counters.extraInputTokens;
        const cumulativeOutputTokens = totalOutputTokens + counters.extraOutputTokens;
        if (
          cumulativeInputTokens >= MAX_INPUT_TOKENS_PER_RUN ||
          cumulativeOutputTokens >= MAX_OUTPUT_TOKENS_PER_RUN
        ) {
          errorCode = "TOKEN_CEILING_REACHED";
          loopBroken = true;
          break;
        }

        // Pre-send token budget check + deterministic intra-turn observation masking for stale tool outputs
        if (iteration >= 2 && toolHistoryTurns.length >= 2) {
          const historyChars = toolHistoryTurns.reduce(
            (sum, turn) =>
              sum + turn.results.reduce((acc, r) => acc + r.resultJson.length, 0),
            0,
          );
          const estimatedUpcomingInput =
            assembled.estimatedTextTokens + estimateTextTokens("x".repeat(historyChars));
          if (cumulativeInputTokens + estimatedUpcomingInput > MAX_INPUT_TOKENS_PER_RUN) {
            for (const turn of toolHistoryTurns) {
              if (turn.iteration <= iteration - 2) {
                for (const resItem of turn.results) {
                  resItem.resultJson = truncateWithPreview(resItem.resultJson, 400);
                }
              }
            }
          }
        }

        const isFinalSynthesisRound = iteration === MAX_TOOL_ITERATIONS_PER_RUN - 1;
        const remainingToolRounds = Math.max(0, maxToolRounds - iteration);

        const requestTier: "tier1_fast" | "tier2_vision" | "tier3_expert" = input.degradedToTier1
          ? "tier1_fast"
          : counters.expertEscalations > 0
            ? "tier3_expert"
            : counters.imageInspections > 0 || input.attachedPhotoIds.length > 0
              ? "tier2_vision"
              : "tier1_fast";

        const remainingOutputBudget = Math.max(
          1,
          MAX_OUTPUT_TOKENS_PER_RUN - cumulativeOutputTokens,
        );

        const mergedTurnImages: OnDemandImagePayload[] = [];
        const seenImgIds = new Set<string>();
        for (const img of [...currentTurnImages, ...counters.loadedImages]) {
          if (seenImgIds.has(img.photoId) || mergedTurnImages.length >= 2) continue;
          seenImgIds.add(img.photoId);
          mergedTurnImages.push(img);
        }

        const gatewayReq: LlmGatewayRequest = {
          runId: input.runId,
          threadId: input.threadId,
          provider: gateways.primary.provider,
          modelTier: requestTier,
          modelId: selectModelId(gateways.primary.provider, requestTier),
          thinkingLevel: requestTier === "tier3_expert" ? "high" : undefined,
          enableWebSearch: input.flags.ai_web_search_enabled,
          systemPrompt,
          contextPackJson: assembled.contextPackJson,
          contextPack: assembled.contextPack,
          userMessage: input.userMessage,
          roomScope: input.scope === "room",
          attachedPhotoIds: input.attachedPhotoIds,
          attachedPhotoNotes,
          hasExplicitCareProfile: assembled.hasExplicitCareProfile,
          photoOcrText: extras?.photoOcrText,
          photoQualityHint: effectivePhotoQualityHint,
          onboardingRoomKnown: extras?.onboardingRoomKnown,
          onboardingConfidenceHint: extras?.onboardingConfidenceHint,
          featureFlags: {
            ai_web_search_enabled: input.flags.ai_web_search_enabled,
            ai_expert_subagent_enabled: input.flags.ai_expert_subagent_enabled,
          },
          degradedToTier1: input.degradedToTier1,
          onDemandImages: mergedTurnImages,
          // Omit tool declarations on the final round so the model synthesizes a calm final JSON reply
          toolDeclarations: isFinalSynthesisRound ? [] : baseToolDeclarations,
          toolHistory,
          toolHistoryTurns,
          iteration,
          nowMs: input.nowMs,
          maxToolRounds,
          remainingToolRounds,
          isFinalSynthesisRound,
          responseJsonSchema: RESPONSE_JSON_SCHEMA,
          maxOutputTokens: Math.min(1200, remainingOutputBudget),
          timeoutMs: requestTier === "tier3_expert" ? 12_000 : 6_000,
        };

        let callResult: { response: LlmGatewayResponse; retries: number; failoverUsed: boolean };
        try {
          callResult = await invokeWithRetryAndFailover({
            gateways,
            allowFailover: input.flags.ai_provider === "auto_failover",
            maxRetriesPerProvider: extras?.maxRetriesPerProvider ?? 2,
            sleepFn: extras?.sleepFn,
            invoke: (gw) =>
              gw.generateTurnStep({
                ...gatewayReq,
                provider: gw.provider,
                modelId: selectModelId(gw.provider, requestTier),
              }),
          });
        } catch (err: unknown) {
          // Graceful InvalidImage/413 recovery: strip raw image bytes once and retry using alt_text_short
          if (isInvalidImageError(err) && gatewayReq.onDemandImages.length > 0) {
            totalRetryCount += 1;
            const strippedReq: LlmGatewayRequest = {
              ...gatewayReq,
              onDemandImages: [],
              photoQualityHint: "blurry",
            };
            callResult = await invokeWithRetryAndFailover({
              gateways,
              allowFailover: input.flags.ai_provider === "auto_failover",
              maxRetriesPerProvider: 1,
              sleepFn: extras?.sleepFn,
              invoke: (gw) =>
                gw.generateTurnStep({
                  ...strippedReq,
                  provider: gw.provider,
                  modelId: selectModelId(gw.provider, requestTier),
                }),
            });
          } else {
            throw err;
          }
        }

        totalRetryCount += callResult.retries;
        if (callResult.failoverUsed) {
          failoverUsed = true;
        }

        let llmRes: LlmGatewayResponse = callResult.response;
        activeProvider = llmRes.provider;
        activeModelId = llmRes.modelId;
        activeModelTier = deriveModelTierFromModelId(llmRes.modelId, requestTier);
        totalInputTokens += llmRes.usage.inputTokens;
        totalCachedInputTokens += llmRes.usage.cachedInputTokens;
        totalOutputTokens += llmRes.usage.outputTokens;
        totalImageTokens += llmRes.usage.imageTokens;
        totalEstimatedCostUsd += llmRes.usage.estimatedCostUsd;

        for (const c of llmRes.groundedCitations) {
          const key = normalizeCitationUrlKey(c.url);
          if (
            key &&
            !counters.groundedCitations.some(
              (existing) => normalizeCitationUrlKey(existing.url) === key,
            )
          ) {
            counters.groundedCitations.push(c);
          }
        }

        // Case A: LLM returned final response (no further tool calls)
        if (llmRes.toolCalls.length === 0) {
          // Run at most 1 bounded schema-repair retry on Zod validation failure (docs/04 Section 8.3)
          if (!llmRes.finalOutput && !repairAttempted) {
            const postCallInput = totalInputTokens + counters.extraInputTokens;
            const postCallOutput = totalOutputTokens + counters.extraOutputTokens;
            if (
              postCallInput < MAX_INPUT_TOKENS_PER_RUN &&
              postCallOutput < MAX_OUTPUT_TOKENS_PER_RUN
            ) {
              repairAttempted = true;
              totalRetryCount += 1;
              const repairRes = await invokeWithRetryAndFailover({
                gateways,
                allowFailover: input.flags.ai_provider === "auto_failover",
                maxRetriesPerProvider: 1,
                sleepFn: extras?.sleepFn,
                invoke: (gw) =>
                  gw.generateTurnStep({
                    ...gatewayReq,
                    toolDeclarations: [],
                    provider: gw.provider,
                    modelId: selectModelId(gw.provider, requestTier),
                    maxOutputTokens: Math.min(
                      1200,
                      Math.max(1, MAX_OUTPUT_TOKENS_PER_RUN - postCallOutput),
                    ),
                    schemaRepairHint:
                      "Your previous reply did not match the strict SaviaAgentTurnOutput JSON schema. Return ONLY valid JSON with required keys: mode, language, assistant_message, compact_summary, clarification_chips, action_cards, tool_receipts, citations.",
                  }),
              });
              llmRes = repairRes.response;
              activeProvider = llmRes.provider;
              activeModelId = llmRes.modelId;
              totalInputTokens += llmRes.usage.inputTokens;
              totalCachedInputTokens += llmRes.usage.cachedInputTokens;
              totalOutputTokens += llmRes.usage.outputTokens;
              totalImageTokens += llmRes.usage.imageTokens;
              totalEstimatedCostUsd += llmRes.usage.estimatedCostUsd;
            }
          }

          if (llmRes.finalOutput) {
            finalOutput = mergeHarnessArtifactsIntoOutput(llmRes.finalOutput, counters);
          } else {
            // Schema validation failure fallback after bounded repair attempt
            errorCode = "SCHEMA_VALIDATION_FALLBACK";
            const fb = buildSafeFallbackOutput(language, "error");
            finalOutput = {
              mode: "act_and_reply",
              language,
              assistant_message: fb.assistantMessage,
              compact_summary: fb.compactSummary,
              clarification_chips: [],
              action_cards: counters.proposedActionCards.slice(0, 3),
              tool_receipts: counters.toolReceipts.slice(0, 6),
              citations: keepCited(counters.groundedCitations, counters.groundedCitations),
            };
          }

          // Persist durable checkpoint BEFORE committing ai_messages!
          const checkpointStepIdx = stepIndex++;
          const checkpointPayload: LlmCheckpointPayload = {
            finalOutput,
            provider: activeProvider,
            modelId: activeModelId,
            modelTier: activeModelTier,
            inputTokens: totalInputTokens + counters.extraInputTokens,
            cachedInputTokens: totalCachedInputTokens,
            outputTokens: totalOutputTokens + counters.extraOutputTokens,
            imageTokens: totalImageTokens + counters.extraImageTokens,
            estimatedCostUsd: roundUsd(totalEstimatedCostUsd + counters.extraCostUsd),
            toolsCalled: [...toolsCalled],
            expertEscalated: counters.expertEscalations > 0,
            webSearchUsed: counters.webSearches > 0,
          };

          await db
            .prepare(
              `INSERT OR REPLACE INTO ai_run_steps (
                id, run_id, step_index, step_type, status, provider, model_id,
                attempt_count, payload_json, error_code, created_at, finished_at
              ) VALUES (?, ?, ?, 'llm_call', 'succeeded', ?, ?, ?, ?, NULL, ?, ?)`,
            )
            .bind(
              `stp_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`,
              input.runId,
              checkpointStepIdx,
              activeProvider,
              activeModelId,
              totalRetryCount + 1,
              JSON.stringify(checkpointPayload),
              input.nowMs,
              Date.now(),
            )
            .run();

          if (extras?.onAfterLlmCheckpoint) {
            extras.onAfterLlmCheckpoint(checkpointStepIdx);
          }
          break;
        }

        // Safety net: if a rogue/mock gateway still returned tool calls on the final synthesis round
        if (isFinalSynthesisRound) {
          errorCode = "TOOL_LOOP_CAP_EXCEEDED";
          loopBroken = true;
          break;
        }

        // Case B: LLM requested tool call(s)
        await db
          .prepare(`UPDATE ai_runs SET state = 'executing_tools' WHERE id = ? AND user_id = ?`)
          .bind(input.runId, input.user.id)
          .run();

        // Pre-check duplicate canonical call hashes across previous iterations & within this batch
        const batchSignatures = await Promise.all(
          llmRes.toolCalls.map((tc) => hashToolCallSignature(tc.name, tc.arguments)),
        );
        let duplicateDetected = false;
        const batchSeen = new Set<string>();
        for (const sig of batchSignatures) {
          if (seenToolSignatures.has(sig) || batchSeen.has(sig)) {
            duplicateDetected = true;
            errorCode = "DUPLICATE_TOOL_CALL_ABORT";
            break;
          }
          batchSeen.add(sig);
        }
        if (duplicateDetected) {
          loopBroken = true;
          break;
        }
        for (const sig of batchSignatures) {
          seenToolSignatures.add(sig);
        }

        const toolExecGateway = failoverUsed ? gateways.fallback : gateways.primary;
        const toolGatewayBundle: GatewayBundle = failoverUsed
          ? { primary: gateways.fallback, fallback: gateways.primary }
          : gateways;

        const invokeToolGateway = async <T>(fn: (gw: LLMGateway) => Promise<T>): Promise<T> => {
          const res = await invokeWithRetryAndFailover({
            gateways: toolGatewayBundle,
            allowFailover: input.flags.ai_provider === "auto_failover",
            maxRetriesPerProvider: 1, // Bounded: max 2 attempts per provider
            sleepFn: extras?.sleepFn,
            invoke: fn,
          });
          totalRetryCount += res.retries;
          if (res.failoverUsed) {
            failoverUsed = true;
          }
          return res.response;
        };

        const baseToolCtx = {
          env: input.env,
          userId: input.user.id,
          runId: input.runId,
          threadId: input.threadId,
          language,
          userUnits,
          flags: input.flags,
          degradedToTier1: input.degradedToTier1,
          nowMs: input.nowMs,
          contextPack: assembled.contextPack,
          gateway: toolExecGateway,
          invokeGateway: invokeToolGateway,
          counters,
        };

        // Partition batch into concurrent read-only calls vs sequential mutating/specialist calls
        // Pre-check parallel inspect_image / web_search_botany caps synchronously before Promise.all
        const indexedCalls = llmRes.toolCalls.map((tc, idx) => ({ tc, idx }));
        const readOnlyRunnable: Array<{ tc: (typeof llmRes.toolCalls)[number]; idx: number }> = [];
        const sequentialCalls: Array<{ tc: (typeof llmRes.toolCalls)[number]; idx: number }> = [];
        const resultsByIndex = new Map<number, ToolExecutionResult>();

        let plannedImageInspections = counters.imageInspections;
        let plannedWebSearches = counters.webSearches;

        for (const entry of indexedCalls) {
          const { tc, idx } = entry;
          if (isReadOnlyTool(tc.name)) {
            if (tc.name === "inspect_image") {
              if (plannedImageInspections >= MAX_IMAGE_INSPECTIONS_PER_RUN) {
                resultsByIndex.set(idx, {
                  ok: false,
                  toolName: tc.name,
                  errorCode: "IMAGE_INSPECTION_CAP_REACHED",
                  errorMessage: `Maximum of ${MAX_IMAGE_INSPECTIONS_PER_RUN} image inspections per run reached.`,
                  retryable: false,
                });
                continue;
              }
              plannedImageInspections += 1;
            } else if (tc.name === "web_search_botany") {
              if (!input.flags.ai_web_search_enabled) {
                resultsByIndex.set(idx, {
                  ok: false,
                  toolName: tc.name,
                  errorCode: "WEB_SEARCH_DISABLED",
                  errorMessage: "Web botanical verification is disabled.",
                  retryable: false,
                });
                continue;
              }
              if (plannedWebSearches >= MAX_WEB_SEARCHES_PER_RUN) {
                resultsByIndex.set(idx, {
                  ok: false,
                  toolName: tc.name,
                  errorCode: "WEB_SEARCH_CAP_REACHED",
                  errorMessage: `Maximum of ${MAX_WEB_SEARCHES_PER_RUN} web searches per run reached.`,
                  retryable: false,
                });
                continue;
              }
              plannedWebSearches += 1;
            }
            readOnlyRunnable.push(entry);
          } else {
            sequentialCalls.push(entry);
          }
        }

        // 1. Run read-only tools concurrently via Promise.all inside non-throwing boundary
        if (readOnlyRunnable.length > 0) {
          const readResults = await Promise.all(
            readOnlyRunnable.map(async ({ tc, idx }) => ({
              idx,
              execResult: await executeToolSafely(tc.name, tc.arguments, baseToolCtx),
            })),
          );
          for (const { idx, execResult } of readResults) {
            resultsByIndex.set(idx, execResult);
          }
        }

        // 2. Run mutating & specialist tools strictly sequentially in original order
        for (const { tc, idx } of sequentialCalls) {
          if (tc.name === "consult_botany_expert") {
            await db
              .prepare(`UPDATE ai_runs SET state = 'escalated_expert' WHERE id = ? AND user_id = ?`)
              .bind(input.runId, input.user.id)
              .run();
          }
          const execResult = await executeToolSafely(tc.name, tc.arguments, baseToolCtx);
          resultsByIndex.set(idx, execResult);
        }

        // Reassemble iteration results in original call order, micro-truncate for toolHistory, and batch D1 ai_run_steps
        const turnResults: ToolCallResultMessage[] = [];
        const stepStatements: D1PreparedStatement[] = [];
        const finishedStepMs = Date.now();

        for (let idx = 0; idx < llmRes.toolCalls.length; idx++) {
          const tc = llmRes.toolCalls[idx];
          if (!tc) continue;
          const execResult: ToolExecutionResult = resultsByIndex.get(idx) ?? {
            ok: false,
            toolName: tc.name,
            errorCode: "TOOL_EXECUTION_ERROR",
            errorMessage: "Tool produced no result.",
            retryable: false,
          };

          if (execResult.ok) {
            toolsCalled.push(tc.name);
          }

          const rawToolResultJson = JSON.stringify(
            execResult.ok
              ? execResult.data ?? { ok: true }
              : {
                  ok: false,
                  error_code: execResult.errorCode ?? "TOOL_EXECUTION_ERROR",
                  error: execResult.errorMessage ?? "Tool call failed.",
                  retryable: execResult.retryable ?? false,
                },
          );

          const boundedForHistory = truncateWithPreview(
            rawToolResultJson,
            DEFAULT_TOOL_HISTORY_MAX_CHARS,
          );
          const boundedForStep = truncateWithPreview(rawToolResultJson, 2_000);

          const resultMsg: ToolCallResultMessage = {
            callId: tc.callId,
            name: tc.name,
            arguments: tc.arguments,
            resultJson: boundedForHistory,
            isError: !execResult.ok,
          };
          toolHistory.push(resultMsg);
          turnResults.push(resultMsg);

          stepStatements.push(
            db
              .prepare(
                `INSERT OR REPLACE INTO ai_run_steps (
                  id, run_id, step_index, step_type, status, provider, model_id,
                  attempt_count, payload_json, error_code, created_at, finished_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?)`,
              )
              .bind(
                `stp_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`,
                input.runId,
                stepIndex++,
                tc.name === "consult_botany_expert" ? "expert_subagent" : "tool_exec",
                execResult.ok ? "succeeded" : "failed",
                activeProvider,
                activeModelId,
                boundedForStep,
                execResult.errorCode ?? null,
                input.nowMs,
                finishedStepMs,
              ),
          );
        }

        toolHistoryTurns.push({
          iteration,
          calls: llmRes.toolCalls,
          results: turnResults,
        });

        if (stepStatements.length > 0) {
          await db.batch(stepStatements);
        }
      }

      // Add specialist/search/inspection token & cost totals
      totalInputTokens += counters.extraInputTokens;
      totalOutputTokens += counters.extraOutputTokens;
      totalImageTokens += counters.extraImageTokens;
      totalEstimatedCostUsd = roundUsd(totalEstimatedCostUsd + counters.extraCostUsd);

      if (!finalOutput || loopBroken) {
        const fb = buildSafeFallbackOutput(language, "loop_aborted");
        finalOutput = {
          mode: "act_and_reply",
          language,
          assistant_message: fb.assistantMessage,
          compact_summary: fb.compactSummary,
          clarification_chips: [],
          action_cards: counters.proposedActionCards.slice(0, 3),
          tool_receipts: counters.toolReceipts.slice(0, 6),
          citations: keepCited(counters.groundedCitations, counters.groundedCitations),
        };
      }
    }

    // Validate final output strictly with Zod v4
    const validatedOutput = SaviaAgentTurnOutputSchema.parse(finalOutput);

    // Commit user + assistant messages to D1 `ai_messages`
    const seqRow = await db
      .prepare(`SELECT COALESCE(MAX(seq), 0) AS max_seq FROM ai_messages WHERE thread_id = ?`)
      .bind(input.threadId)
      .first<{ max_seq: number }>();
    const baseSeq = Number(seqRow?.max_seq ?? 0);
    const userMessageId = `msg_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
    const assistantMessageId = `msg_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;

    await db.batch([
      db
        .prepare(
          `INSERT INTO ai_messages (
            id, user_id, thread_id, seq, role, content_text, compact_summary,
            attached_photo_ids_json, created_at
          ) VALUES (?, ?, ?, ?, 'user', ?, NULL, ?, ?)`,
        )
        .bind(
          userMessageId,
          input.user.id,
          input.threadId,
          baseSeq + 1,
          input.userMessage,
          input.attachedPhotoIds.length > 0 ? JSON.stringify(input.attachedPhotoIds) : null,
          input.nowMs,
        ),
      db
        .prepare(
          `INSERT INTO ai_messages (
            id, user_id, thread_id, seq, role, content_text, compact_summary,
            action_cards_json, tool_receipts_json, attached_photo_ids_json, model_used, created_at
          ) VALUES (?, ?, ?, ?, 'assistant', ?, ?, ?, ?, NULL, ?, ?)`,
        )
        .bind(
          assistantMessageId,
          input.user.id,
          input.threadId,
          baseSeq + 2,
          validatedOutput.assistant_message,
          validatedOutput.compact_summary,
          JSON.stringify(validatedOutput.action_cards),
          JSON.stringify(validatedOutput.tool_receipts),
          activeModelId,
          Date.now(),
        ),
    ]);

    // 3-Tier Context Compaction Check (delta-only trigger, non-fatal, async via Worker ctx.waitUntil)
    const uncompactedMessageCount = assembled.uncompactedMessageCount + 2;
    const uncompactedDeltaTokens =
      assembled.uncompactedDeltaTokens +
      estimateTextTokens(`${input.userMessage}\n${validatedOutput.compact_summary}`);
    const willCompact = shouldTriggerCompaction({
      uncompactedMessageCount,
      uncompactedDeltaTokens,
      expertEscalated: counters.expertEscalations > 0,
      majorMilestoneLogged: counters.majorMilestoneLogged,
    });

    const compactionGateway = failoverUsed ? gateways.fallback : gateways.primary;
    const compactionStepIdx = stepIndex++;
    const runCompactionNonFatal = async (): Promise<CompactionResult> => {
      try {
        const result = await maybeCompactThread({
          db,
          gateway: compactionGateway,
          userId: input.user.id,
          threadId: input.threadId,
          language,
          uncompactedMessageCount,
          uncompactedDeltaTokens,
          expertEscalated: counters.expertEscalations > 0,
          majorMilestoneLogged: counters.majorMilestoneLogged,
          nowMs: Date.now(),
        });
        try {
          await db
            .prepare(
              `INSERT OR REPLACE INTO ai_run_steps (
                id, run_id, step_index, step_type, status, provider, model_id,
                attempt_count, payload_json, error_code, created_at, finished_at
              ) VALUES (?, ?, ?, 'compact_memory', ?, ?, ?, 1, ?, ?, ?, ?)`,
            )
            .bind(
              `stp_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`,
              input.runId,
              compactionStepIdx,
              result.skippedReason ? "failed" : "succeeded",
              activeProvider,
              activeModelId,
              JSON.stringify({
                triggered: result.triggered,
                card_version: result.newCardVersion,
                compacted_through_seq: result.compactedThroughSeq,
                skipped_reason: result.skippedReason ?? null,
              }),
              result.skippedReason ?? null,
              input.nowMs,
              Date.now(),
            )
            .run();
        } catch {
          // Non-fatal trace write error inside compaction step
        }
        return result;
      } catch (compactionErr: unknown) {
        const compErrCode =
          compactionErr instanceof LLMGatewayError
            ? compactionErr.code
            : "COMPACTION_NON_FATAL_ERROR";
        const safeErr = redactBeforeTruncate(
          compactionErr instanceof Error ? compactionErr.message : String(compactionErr),
          240,
        );
        try {
          await db
            .prepare(
              `INSERT OR REPLACE INTO ai_run_steps (
                id, run_id, step_index, step_type, status, provider, model_id,
                attempt_count, payload_json, error_code, created_at, finished_at
              ) VALUES (?, ?, ?, 'compact_memory', 'failed', ?, ?, 1, ?, ?, ?, ?)`,
            )
            .bind(
              `stp_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`,
              input.runId,
              compactionStepIdx,
              activeProvider,
              activeModelId,
              JSON.stringify({ error: safeErr }),
              compErrCode,
              input.nowMs,
              Date.now(),
            )
            .run();
        } catch {
          // Never crash completed user turn if logging compaction failure also fails
        }
        return {
          triggered: false,
          newCardVersion: 0,
          compactedThroughSeq: 0,
          mergedCard: null,
          estimatedCostUsd: 0,
          skippedReason: "error",
        };
      }
    };

    let compactionTriggered = false;
    if (willCompact) {
      if (input.waitUntil) {
        // Offload non-blocking post-turn compaction onto Cloudflare Worker waitUntil
        compactionTriggered = true;
        input.waitUntil(runCompactionNonFatal());
      } else {
        const compactionResult = await runCompactionNonFatal();
        compactionTriggered = compactionResult.triggered;
        totalEstimatedCostUsd = roundUsd(
          totalEstimatedCostUsd + compactionResult.estimatedCostUsd,
        );
      }
    }

    // Update ai_runs totals so standalone callers & daily budget queries always see accurate spend
    const costMicroUsd = Math.round(totalEstimatedCostUsd * 1_000_000);
    await db
      .prepare(
        `UPDATE ai_runs SET
          state = 'completed',
          model_tier = ?,
          input_tokens = ?,
          output_tokens = ?,
          image_tokens = ?,
          cost_microusd = ?,
          estimated_cost_usd = ?,
          error_code = ?,
          completed_at = ?
         WHERE id = ? AND user_id = ?`,
      )
      .bind(
        activeModelTier,
        totalInputTokens,
        totalOutputTokens,
        totalImageTokens,
        costMicroUsd,
        totalEstimatedCostUsd,
        errorCode,
        Date.now(),
        input.runId,
        input.user.id,
      )
      .run();

    // Persist Anonymized AI Trace (`ai_traces` — ZERO PII, keyed SHA-256 hashes only!)
    const latencyMs = Math.max(1, Date.now() - startedAtMs);
    await writeAnonymizedTrace({
      env: input.env,
      runId: input.runId,
      userId: input.user.id,
      plantId: input.plantId ?? assembled.contextPack.target_plant.plant_id,
      locale: language,
      provider: activeProvider,
      modelId: activeModelId,
      modelTier: activeModelTier,
      inputTokens: totalInputTokens,
      cachedInputTokens: totalCachedInputTokens,
      outputTokens: totalOutputTokens,
      imageTokens: totalImageTokens,
      imageTokensSaved: assembled.imageTokensSaved,
      expertEscalated: counters.expertEscalations > 0,
      webSearchUsed: counters.webSearches > 0,
      toolsCalled,
      estimatedCostUsd: totalEstimatedCostUsd,
      latencyMs,
      compactionTriggered,
      retryCount: totalRetryCount,
      failoverUsed,
      schemaValid: errorCode !== "SCHEMA_VALIDATION_FALLBACK",
      errorCode,
      nowMs: Date.now(),
    });

    return {
      runId: input.runId,
      threadId: input.threadId,
      state: "completed",
      response: validatedOutput,
      assistantMessageId,
      modelTier: activeModelTier,
      modelId: activeModelId,
      provider: activeProvider,
      inputTokens: totalInputTokens,
      cachedInputTokens: totalCachedInputTokens,
      outputTokens: totalOutputTokens,
      imageTokens: totalImageTokens,
      imageTokensSaved: assembled.imageTokensSaved,
      estimatedCostUsd: totalEstimatedCostUsd,
      expertEscalated: counters.expertEscalations > 0,
      webSearchUsed: counters.webSearches > 0,
      compactionTriggered,
      toolsCalled,
      failoverUsed,
      retryCount: totalRetryCount,
      errorCode,
    };
  } catch (err: unknown) {
    const failedCode =
      err instanceof LLMGatewayError
        ? err.code
        : err instanceof Error
          ? err.name.slice(0, 64)
          : "RUN_FAILED";
    const latencyMs = Math.max(1, Date.now() - startedAtMs);
    const failedCostUsd = roundUsd(totalEstimatedCostUsd + counters.extraCostUsd);
    const failedCostMicroUsd = Math.round(failedCostUsd * 1_000_000);

    try {
      await db
        .prepare(
          `UPDATE ai_runs SET
            state = 'failed',
            model_tier = ?,
            input_tokens = ?,
            output_tokens = ?,
            image_tokens = ?,
            cost_microusd = ?,
            estimated_cost_usd = ?,
            error_code = ?,
            completed_at = ?
           WHERE id = ? AND user_id = ?`,
        )
        .bind(
          activeModelTier,
          totalInputTokens + counters.extraInputTokens,
          totalOutputTokens + counters.extraOutputTokens,
          totalImageTokens + counters.extraImageTokens,
          failedCostMicroUsd,
          failedCostUsd,
          failedCode,
          Date.now(),
          input.runId,
          input.user.id,
        )
        .run();

      await writeAnonymizedTrace({
        env: input.env,
        runId: input.runId,
        userId: input.user.id,
        plantId: input.plantId ?? assembled.contextPack.target_plant.plant_id,
        locale: language,
        provider: activeProvider,
        modelId: activeModelId,
        modelTier: activeModelTier,
        inputTokens: totalInputTokens + counters.extraInputTokens,
        cachedInputTokens: totalCachedInputTokens,
        outputTokens: totalOutputTokens + counters.extraOutputTokens,
        imageTokens: totalImageTokens + counters.extraImageTokens,
        imageTokensSaved: assembled.imageTokensSaved,
        expertEscalated: counters.expertEscalations > 0,
        webSearchUsed: counters.webSearches > 0,
        toolsCalled,
        estimatedCostUsd: failedCostUsd,
        latencyMs,
        compactionTriggered: false,
        retryCount: totalRetryCount,
        failoverUsed,
        schemaValid: false,
        errorCode: failedCode,
        nowMs: Date.now(),
      });
    } catch {
      // Preserve the original failure error if trace write also fails
    }

    throw err;
  }
}

// ---------------------------------------------------------------------------
// 2. Silent Photo Ingestion Captioning & Optional Auto-Onboarding
// ---------------------------------------------------------------------------

export async function captionUploadedPhoto(
  input: PhotoCaptionInput,
  extras?: { gateways?: GatewayBundle },
): Promise<PhotoCaptionOutput> {
  const language = toContextLanguage(input.user.preferred_language);
  const gateways =
    extras?.gateways ??
    resolveGatewayBundle(input.env, input.flags.ai_provider, DEFAULT_FACTORIES);

  const imageBase64 = uint8ToBase64(input.imageBytes);
  const callRes = await invokeWithRetryAndFailover({
    gateways,
    allowFailover: input.flags.ai_provider === "auto_failover",
    maxRetriesPerProvider: 2,
    invoke: (gw) =>
      gw.captionPhoto({
        photoId: input.photoId,
        language,
        imageBase64,
        mimeType: input.mimeType,
        width: input.width,
        height: input.height,
        triggerOnboarding: input.triggerOnboarding,
        degradedToTier1: input.degradedToTier1,
        timeoutMs: 8_000,
      }),
  });

  const cap = callRes.response;
  const photoQuality: PhotoQuality = cap.photoQuality;
  const retakeGuidance =
    cap.retakeGuidance ?? buildPhotoRetakeGuidance(language, photoQuality);
  let onboarding: PhotoOnboardingResult | null = null;

  if (input.triggerOnboarding && input.flags.ai_photo_onboarding_enabled) {
    if (cap.visualObservations.is_blurry_or_dark || photoQuality !== "clear") {
      onboarding = {
        status: "needs_retake",
        confidence: cap.visualObservations.confidence,
        plantId: null,
        threadId: null,
        auditId: null,
        proactiveJobId: null,
        suggestedNickname: null,
        speciesCommon: null,
        speciesScientific: null,
        careProfile: null,
        consumerMessage:
          retakeGuidance ??
          (language === "PL"
            ? "Zdjęcie jest lekko rozmazane — zrób bliższe ujęcie w jaśniejszym świetle."
            : "That photo is a little blurry — try a closer shot in brighter light."),
        clarificationChips: [
          {
            chip_id: "retake_photo",
            label: language === "PL" ? "Zrób zdjęcie ponownie" : "Retake photo",
            payload_text: "retake",
          },
        ],
      };
    } else if (!input.roomId) {
      const common = cap.visualObservations.species_common ?? (language === "PL" ? "Roślina" : "Plant");
      onboarding = {
        status: "needs_room",
        confidence: cap.visualObservations.confidence,
        plantId: null,
        threadId: null,
        auditId: null,
        proactiveJobId: null,
        suggestedNickname: common,
        speciesCommon: cap.visualObservations.species_common,
        speciesScientific: cap.visualObservations.species_scientific,
        careProfile: cap.suggestedCareProfile,
        consumerMessage:
          language === "PL"
            ? `Wygląda na ${common}. Do którego pokoju mam ją dodać?`
            : `This looks like a ${common}. Which room should I save it to?`,
        clarificationChips: [
          { chip_id: "room_living", label: language === "PL" ? "Salon" : "Living Room", payload_text: "Living Room" },
          { chip_id: "room_bedroom", label: language === "PL" ? "Sypialnia" : "Bedroom", payload_text: "Bedroom" },
        ],
      };
    } else if (cap.visualObservations.confidence >= 0.7 && cap.suggestedCareProfile) {
      const plantId = `plt_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const threadId = `thr_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const jobId = `job_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const nickname = cap.visualObservations.species_common ?? "Monstera";
      const profile = cap.suggestedCareProfile;
      const dueAt =
        input.nowMs +
        Math.max(MIN_PROACTIVE_SPACING_MS, profile.base_check_interval_days * 86_400_000);

      await input.env.DB.batch([
        input.env.DB
          .prepare(
            `INSERT INTO plants (
              id, user_id, room_id, nickname, species_common, species_scientific,
              pot_type, pot_size_cm, soil_type, care_profile_json, health_status,
              primary_photo_id, next_check_at, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'healthy', ?, ?, ?, ?)`,
          )
          .bind(
            plantId,
            input.user.id,
            input.roomId,
            nickname,
            cap.visualObservations.species_common,
            cap.visualObservations.species_scientific,
            profile.pot_material,
            profile.pot_diameter_cm,
            profile.soil_mix,
            JSON.stringify(profile),
            input.photoId,
            dueAt,
            input.nowMs,
            input.nowMs,
          ),
        input.env.DB
          .prepare(
            `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
             VALUES (?, ?, ?, ?, '{}', 0, 0, ?)`,
          )
          .bind(threadId, input.user.id, plantId, input.roomId, input.nowMs),
        input.env.DB
          .prepare(
            `INSERT INTO proactive_jobs (
              id, user_id, room_id, plant_id, job_type, due_at,
              suggested_action_json, prompt_goal, status, retry_count, created_at, updated_at
            ) VALUES (?, ?, ?, ?, 'water_check', ?, ?, ?, 'pending', 0, ?, ?)`,
          )
          .bind(
            jobId,
            input.user.id,
            input.roomId,
            plantId,
            dueAt,
            JSON.stringify({ amount_ml: profile.water_volume_ml }),
            `Check topsoil moisture for ${nickname}`,
            input.nowMs,
            input.nowMs,
          ),
        input.env.DB
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, NULL, 'create_plant', 'plant', ?, NULL, ?, ?)`,
          )
          .bind(
            auditId,
            input.user.id,
            plantId,
            JSON.stringify({ id: plantId, nickname, care_profile: profile }),
            input.nowMs,
          ),
      ]);

      const volText = profile.water_volume_ml
        ? formatVolumeForUser(profile.water_volume_ml, input.user.measurement_unit)
        : null;
      onboarding = {
        status: "auto_created",
        confidence: cap.visualObservations.confidence,
        plantId,
        threadId,
        auditId,
        proactiveJobId: jobId,
        suggestedNickname: nickname,
        speciesCommon: cap.visualObservations.species_common,
        speciesScientific: cap.visualObservations.species_scientific,
        careProfile: profile,
        consumerMessage:
          language === "PL"
            ? `Dodano ${nickname}! Plan podlewania: ${volText ?? "kontrola wilgotności"} co ${profile.base_check_interval_days} dni.`
            : `Added ${nickname}! Tailored care set to ${volText ?? "soil moisture check"} every ${profile.base_check_interval_days} days.`,
        clarificationChips: [],
      };
    } else {
      onboarding = {
        status: "skipped",
        confidence: cap.visualObservations.confidence,
        plantId: null,
        threadId: null,
        auditId: null,
        proactiveJobId: null,
        suggestedNickname: cap.visualObservations.species_common,
        speciesCommon: cap.visualObservations.species_common,
        speciesScientific: cap.visualObservations.species_scientific,
        careProfile: cap.suggestedCareProfile,
        consumerMessage:
          language === "PL"
            ? "Zdjęcie zostało zapisane."
            : "Your photo has been saved.",
        clarificationChips: [],
      };
    }
  }

  return {
    altTextShort: cap.altTextShort.slice(0, 160),
    visualObservations: cap.visualObservations,
    captionModel: cap.modelId,
    provider: cap.provider,
    inputTokens: cap.usage.inputTokens,
    outputTokens: cap.usage.outputTokens,
    imageTokens: cap.usage.imageTokens,
    estimatedCostUsd: cap.usage.estimatedCostUsd,
    photoQuality,
    retakeGuidance,
    onboarding,
  };
}

// ---------------------------------------------------------------------------
// 3. Proactive Room Morning Check-In Triage (Workers Cron)
// ---------------------------------------------------------------------------

export async function triageProactiveRoom(
  input: ProactiveTriageInput,
  extras?: { gateways?: GatewayBundle },
): Promise<ProactiveTriageOutput> {
  const language = toContextLanguage(input.user.preferred_language);
  const gateways =
    extras?.gateways ??
    resolveGatewayBundle(input.env, input.flags.ai_provider, DEFAULT_FACTORIES);

  const callRes = await invokeWithRetryAndFailover({
    gateways,
    allowFailover: input.flags.ai_provider === "auto_failover",
    maxRetriesPerProvider: 2,
    invoke: (gw) =>
      gw.triageProactiveRoom({
        language,
        userUnits: input.user.measurement_unit,
        room: input.room,
        plants: input.plants,
        dueJobs: input.dueJobs,
        nowMs: input.nowMs,
        timeoutMs: 6_000,
      }),
  });

  const tri = callRes.response;
  return {
    smartSilence: tri.smartSilence,
    title: tri.title,
    body: tri.body,
    actionCards: tri.actionCards,
    compactSummary: tri.compactSummary.slice(0, 160),
    modelId: tri.modelId,
    provider: tri.provider,
    inputTokens: tri.usage.inputTokens,
    outputTokens: tri.usage.outputTokens,
    estimatedCostUsd: tri.usage.estimatedCostUsd,
    notifiedJobIds: tri.smartSilence ? [] : input.dueJobs.map((j) => j.id),
    rescheduleSuggestions: [],
  };
}

// ---------------------------------------------------------------------------
// Retry, Failover, Checkpoint & Anonymized Trace Helpers
// ---------------------------------------------------------------------------

async function executeToolSafely(
  toolName: string,
  args: Record<string, unknown>,
  ctx: Parameters<typeof executeCanonicalTool>[2],
): Promise<ToolExecutionResult> {
  try {
    return await executeCanonicalTool(toolName, args, ctx);
  } catch (err: unknown) {
    const rawMsg = err instanceof Error ? err.message : String(err);
    const errorCode =
      err instanceof LLMGatewayError ? err.code : "TOOL_EXECUTION_ERROR";
    const retryable = err instanceof LLMGatewayError ? err.retryable : false;
    return {
      ok: false,
      toolName,
      errorCode,
      errorMessage: redactBeforeTruncate(rawMsg, 240),
      retryable,
    };
  }
}

function computeBoundedJitterDelayMs(attempt: number, err: unknown): number {
  if (err instanceof LLMGatewayError && err.retryAfterMs !== undefined) {
    return Math.min(MAX_RETRY_AFTER_CAP_MS, Math.max(0, err.retryAfterMs));
  }
  const baseMs = attempt === 0 ? 250 : 750;
  const jitterFactor = 0.8 + Math.random() * 0.4; // +/- 20% jitter
  return Math.min(MAX_RETRY_AFTER_CAP_MS, Math.round(baseMs * jitterFactor));
}

function defaultRetryWait(ms: number): Promise<void> {
  if (ms <= 0) {
    return Promise.resolve();
  }
  return new Promise((resolve) => {
    setTimeout(resolve, ms);
  });
}

async function invokeWithRetryAndFailover<T>(params: {
  gateways: GatewayBundle;
  allowFailover: boolean;
  maxRetriesPerProvider: number;
  sleepFn?: (ms: number) => Promise<void>;
  invoke: (gateway: LLMGateway) => Promise<T>;
}): Promise<{ response: T; retries: number; failoverUsed: boolean }> {
  let retries = 0;
  let lastError: unknown = null;

  for (let attempt = 0; attempt <= params.maxRetriesPerProvider; attempt++) {
    try {
      const response = await params.invoke(params.gateways.primary);
      return { response, retries, failoverUsed: false };
    } catch (err) {
      lastError = err;
      if (isContextLengthError(err)) {
        break;
      }
      const retryable = err instanceof LLMGatewayError ? err.retryable : false;
      if (!retryable || attempt === params.maxRetriesPerProvider) {
        break;
      }
      retries += 1;
      const delayMs = computeBoundedJitterDelayMs(attempt, err);
      if (params.sleepFn) {
        await params.sleepFn(delayMs);
      } else if (!params.gateways.primary.isMock) {
        await defaultRetryWait(delayMs);
      }
    }
  }

  if (params.allowFailover) {
    for (let attempt = 0; attempt <= 1; attempt++) {
      try {
        const response = await params.invoke(params.gateways.fallback);
        return { response, retries, failoverUsed: true };
      } catch (err) {
        lastError = err;
        if (isContextLengthError(err)) {
          break;
        }
        const retryable = err instanceof LLMGatewayError ? err.retryable : false;
        if (!retryable || attempt === 1) {
          break;
        }
        retries += 1;
        const delayMs = computeBoundedJitterDelayMs(attempt, err);
        if (params.sleepFn) {
          await params.sleepFn(delayMs);
        } else if (!params.gateways.fallback.isMock) {
          await defaultRetryWait(delayMs);
        }
      }
    }
  }

  throw lastError instanceof Error ? lastError : new Error("LLM gateway call failed.");
}

interface LlmCheckpointPayload {
  finalOutput: SaviaAgentTurnOutput;
  provider: ConcreteAIProvider;
  modelId: string;
  modelTier: ModelTier;
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  imageTokens: number;
  estimatedCostUsd: number;
  toolsCalled: string[];
  expertEscalated: boolean;
  webSearchUsed: boolean;
}

function parseCheckpointPayload(raw: string): LlmCheckpointPayload | null {
  try {
    const parsed = JSON.parse(raw) as Partial<LlmCheckpointPayload>;
    const validated = SaviaAgentTurnOutputSchema.safeParse(parsed.finalOutput);
    if (!validated.success) return null;
    return {
      finalOutput: validated.data,
      provider: parsed.provider === "openai" ? "openai" : "gemini",
      modelId: typeof parsed.modelId === "string" ? parsed.modelId : "gemini-3.1-flash-lite",
      modelTier:
        parsed.modelTier === "tier2_vision" ||
        parsed.modelTier === "tier3_expert" ||
        parsed.modelTier === "ingestion" ||
        parsed.modelTier === "cron_triage"
          ? parsed.modelTier
          : "tier1_fast",
      inputTokens: Number(parsed.inputTokens ?? 0),
      cachedInputTokens: Number(parsed.cachedInputTokens ?? 0),
      outputTokens: Number(parsed.outputTokens ?? 0),
      imageTokens: Number(parsed.imageTokens ?? 0),
      estimatedCostUsd: Number(parsed.estimatedCostUsd ?? 0),
      toolsCalled: Array.isArray(parsed.toolsCalled)
        ? parsed.toolsCalled.filter((x): x is string => typeof x === "string")
        : [],
      expertEscalated: parsed.expertEscalated === true,
      webSearchUsed: parsed.webSearchUsed === true,
    };
  } catch {
    return null;
  }
}

function mergeHarnessArtifactsIntoOutput(
  output: SaviaAgentTurnOutput,
  counters: ReturnType<typeof createInitialToolRunCounters>,
): SaviaAgentTurnOutput {
  const actionCards =
    output.action_cards.length > 0
      ? output.action_cards
      : counters.proposedActionCards.slice(0, 3);
  // Only surface grounded receipts from actual executed mutating tools (never hallucinated receipts)
  const toolReceipts = counters.toolReceipts.slice(0, 6);
  // Deterministic runtime `keepCited()` intersection: strictly `[]` when no search grounded URLs exist
  const citations =
    counters.groundedCitations.length === 0
      ? []
      : output.citations.length > 0
        ? keepCited(output.citations, counters.groundedCitations)
        : keepCited(counters.groundedCitations, counters.groundedCitations);

  return {
    ...output,
    action_cards: actionCards,
    tool_receipts: toolReceipts,
    citations,
  };
}

function deriveModelTierFromModelId(modelId: string, fallback: ModelTier): ModelTier {
  if (modelId === "gemini-4-hydrogen" || modelId === "gpt-5") {
    return "tier3_expert";
  }
  if (modelId === "gemini-3.8-flash" || modelId === "gpt-5-mini") {
    return "tier2_vision";
  }
  if (modelId === "gemini-3.1-flash-lite" || modelId === "gpt-5-nano") {
    return "tier1_fast";
  }
  return fallback;
}

function roundUsd(value: number): number {
  return Math.round(value * 1_000_000) / 1_000_000;
}

async function keyedSha256Hex(salt: string, raw: string): Promise<string> {
  const bytes = new TextEncoder().encode(`${salt}::${raw}`);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

async function writeAnonymizedTrace(params: {
  env: Env;
  runId: string;
  userId: string;
  plantId: string;
  locale: ContextLanguage;
  provider: ConcreteAIProvider;
  modelId: string;
  modelTier: ModelTier;
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  imageTokens: number;
  imageTokensSaved: number;
  expertEscalated: boolean;
  webSearchUsed: boolean;
  toolsCalled: string[];
  estimatedCostUsd: number;
  latencyMs: number;
  compactionTriggered: boolean;
  retryCount: number;
  failoverUsed: boolean;
  schemaValid: boolean;
  errorCode: string | null;
  nowMs: number;
}): Promise<void> {
  const salt = params.env.TRACE_HASH_SALT?.trim() || "savia-local-trace-salt";
  const [userHash, plantHash] = await Promise.all([
    keyedSha256Hex(salt, params.userId),
    keyedSha256Hex(salt, params.plantId),
  ]);

  const traceId = `trc_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
  await params.env.DB.prepare(
    `INSERT INTO ai_traces (
      trace_id, run_id, user_hash, plant_hash, locale, provider, model_id, model_tier,
      input_tokens, cached_input_tokens, output_tokens, image_tokens, image_tokens_saved,
      expert_escalated, web_search_used, tools_called_json, estimated_cost_usd, latency_ms,
      compaction_triggered, retry_count, failover_used, schema_valid, error_code, created_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  )
    .bind(
      traceId,
      params.runId,
      userHash,
      plantHash,
      params.locale,
      params.provider,
      params.modelId,
      params.modelTier,
      params.inputTokens,
      params.cachedInputTokens,
      params.outputTokens,
      params.imageTokens,
      params.imageTokensSaved,
      params.expertEscalated ? 1 : 0,
      params.webSearchUsed ? 1 : 0,
      JSON.stringify(params.toolsCalled),
      params.estimatedCostUsd,
      params.latencyMs,
      params.compactionTriggered ? 1 : 0,
      params.retryCount,
      params.failoverUsed ? 1 : 0,
      params.schemaValid ? 1 : 0,
      params.errorCode,
      params.nowMs,
    )
    .run();
}
