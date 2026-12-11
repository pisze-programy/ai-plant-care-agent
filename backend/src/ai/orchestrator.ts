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
import { maybeCompactThread } from "./compaction";
import {
  MAX_INPUT_TOKENS_PER_RUN,
  MAX_OUTPUT_TOKENS_PER_RUN,
  MAX_TOOL_ITERATIONS_PER_RUN,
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
  LLMGatewayError,
  resolveGatewayBundle,
  selectModelId,
  type GatewayBundle,
  type LLMGateway,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
  type OnDemandImagePayload,
  type ToolCallResultMessage,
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
  uint8ToBase64,
} from "./tools";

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
}

const DEFAULT_FACTORIES = {
  createMock: (provider: ConcreteAIProvider): LLMGateway => new MockBotanicalLLMGateway(provider),
  createGemini: (apiKey: string): LLMGateway => new LiveGeminiGateway(apiKey),
  createOpenAI: (apiKey: string): LLMGateway => new LiveOpenAIGateway(apiKey),
};

const RESPONSE_JSON_SCHEMA: Record<string, unknown> = {
  type: "object",
  additionalProperties: false,
  required: [
    "mode",
    "language",
    "assistant_message",
    "compact_summary",
    "clarification_chips",
    "action_cards",
    "tool_receipts",
    "citations",
  ],
};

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
      const toolDeclarations = buildToolDeclarations(input.flags, input.degradedToTier1);
      const toolHistory: ToolCallResultMessage[] = [];
      const seenToolSignatures = new Set<string>();
      let stepIndex = 1;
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
          toolDeclarations,
          toolHistory,
          iteration,
          responseJsonSchema: RESPONSE_JSON_SCHEMA,
          maxOutputTokens: Math.min(1200, remainingOutputBudget),
          timeoutMs: requestTier === "tier3_expert" ? 12_000 : 6_000,
        };

        const callResult = await invokeWithRetryAndFailover({
          gateways,
          allowFailover: input.flags.ai_provider === "auto_failover",
          maxRetriesPerProvider: extras?.maxRetriesPerProvider ?? 2,
          invoke: (gw) =>
            gw.generateTurnStep({
              ...gatewayReq,
              provider: gw.provider,
              modelId: selectModelId(gw.provider, requestTier),
            }),
        });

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
          if (!counters.groundedCitations.some((existing) => existing.url === c.url)) {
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
                invoke: (gw) =>
                  gw.generateTurnStep({
                    ...gatewayReq,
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
              citations: counters.groundedCitations.slice(0, 5),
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

        // Case B: LLM requested tool call(s)
        await db
          .prepare(`UPDATE ai_runs SET state = 'executing_tools' WHERE id = ? AND user_id = ?`)
          .bind(input.runId, input.user.id)
          .run();

        let duplicateDetected = false;
        for (const tc of llmRes.toolCalls) {
          const sig = await hashToolCallSignature(tc.name, tc.arguments);
          if (seenToolSignatures.has(sig)) {
            duplicateDetected = true;
            errorCode = "DUPLICATE_TOOL_CALL_ABORT";
            break;
          }
          seenToolSignatures.add(sig);

          if (tc.name === "consult_botany_expert") {
            await db
              .prepare(`UPDATE ai_runs SET state = 'escalated_expert' WHERE id = ? AND user_id = ?`)
              .bind(input.runId, input.user.id)
              .run();
          }

          const toolExecGateway = failoverUsed ? gateways.fallback : gateways.primary;
          const execResult = await executeCanonicalTool(tc.name, tc.arguments, {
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
            counters,
          });

          if (execResult.ok) {
            toolsCalled.push(tc.name);
          }

          const toolResultJson = JSON.stringify(
            execResult.ok
              ? execResult.data ?? { ok: true }
              : { error_code: execResult.errorCode, error: execResult.errorMessage },
          );

          toolHistory.push({
            callId: tc.callId,
            name: tc.name,
            arguments: tc.arguments,
            resultJson: toolResultJson,
            isError: !execResult.ok,
          });

          await db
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
              toolResultJson.slice(0, 2000),
              execResult.errorCode ?? null,
              input.nowMs,
              Date.now(),
            )
            .run();
        }

        if (duplicateDetected) {
          loopBroken = true;
          break;
        }

        // Check if we exhausted MAX_TOOL_ITERATIONS_PER_RUN without reaching a final reply
        if (iteration === MAX_TOOL_ITERATIONS_PER_RUN - 1) {
          errorCode = "TOOL_LOOP_CAP_EXCEEDED";
          loopBroken = true;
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
          citations: counters.groundedCitations.slice(0, 5),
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

    // 3-Tier Context Compaction Check
    const compactionResult = await maybeCompactThread({
      db,
      gateway: failoverUsed ? gateways.fallback : gateways.primary,
      userId: input.user.id,
      threadId: input.threadId,
      language,
      uncompactedMessageCount: assembled.uncompactedMessageCount + 2,
      assembledTextTokens: assembled.estimatedTextTokens,
      expertEscalated: counters.expertEscalations > 0,
      majorMilestoneLogged: counters.majorMilestoneLogged,
      nowMs: Date.now(),
    });

    totalEstimatedCostUsd = roundUsd(totalEstimatedCostUsd + compactionResult.estimatedCostUsd);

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
      compactionTriggered: compactionResult.triggered,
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
      compactionTriggered: compactionResult.triggered,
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

async function invokeWithRetryAndFailover<T>(params: {
  gateways: GatewayBundle;
  allowFailover: boolean;
  maxRetriesPerProvider: number;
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
      const retryable = err instanceof LLMGatewayError ? err.retryable : false;
      if (!retryable || attempt === params.maxRetriesPerProvider) {
        break;
      }
      retries += 1;
    }
  }

  if (params.allowFailover) {
    for (let attempt = 0; attempt <= 1; attempt++) {
      try {
        const response = await params.invoke(params.gateways.fallback);
        return { response, retries: retries + attempt, failoverUsed: true };
      } catch (err) {
        lastError = err;
        const retryable = err instanceof LLMGatewayError ? err.retryable : false;
        if (!retryable || attempt === 1) {
          break;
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
  const toolReceipts =
    counters.toolReceipts.length > 0
      ? counters.toolReceipts.slice(0, 6)
      : output.tool_receipts.slice(0, 6);
  const citations =
    output.citations.length > 0
      ? output.citations.slice(0, 5)
      : counters.groundedCitations.slice(0, 5);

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
