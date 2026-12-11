import { z } from "zod";
import { parseAdapterMode, type Env } from "../env";
import type { PhotoQuality } from "./prompts";
import type {
  ActionCard,
  BotanicalCareProfile,
  Citation,
  ConcreteAIProvider,
  ContextLanguage,
  MeasurementUnit,
  ModelTier,
  PlantRow,
  ProactiveJobRow,
  RoomRow,
  SaviaAgentContextPack,
  SaviaAgentTurnOutput,
  VisualObservations,
} from "../types";

// ---------------------------------------------------------------------------
// Canonical 2026 Three-Tier Model IDs & Pricing (docs/04 Section 5.2 & 5.4)
// ---------------------------------------------------------------------------

export const GEMINI_MODELS = {
  tier1_fast: "gemini-3.1-flash-lite",
  ingestion: "gemini-3.1-flash-lite",
  cron_triage: "gemini-3.1-flash-lite",
  tier2_vision: "gemini-3.8-flash",
  tier3_expert: "gemini-4-hydrogen",
} as const satisfies Record<ModelTier, string>;

export const OPENAI_MODELS = {
  tier1_fast: "gpt-5-nano",
  ingestion: "gpt-5-nano",
  cron_triage: "gpt-5-nano",
  tier2_vision: "gpt-5-mini",
  tier3_expert: "gpt-5",
} as const satisfies Record<ModelTier, string>;

interface ModelPricingPerMillion {
  inputUsd: number;
  cachedInputUsd: number;
  outputUsd: number;
}

export const MODEL_PRICING_2026: Record<string, ModelPricingPerMillion> = {
  "gemini-3.1-flash-lite": { inputUsd: 0.25, cachedInputUsd: 0.025, outputUsd: 1.5 },
  "gemini-3.8-flash": { inputUsd: 0.75, cachedInputUsd: 0.075, outputUsd: 3.75 },
  "gemini-4-hydrogen": { inputUsd: 1.5, cachedInputUsd: 0.15, outputUsd: 7.5 },
  "gpt-5-nano": { inputUsd: 0.05, cachedInputUsd: 0.005, outputUsd: 0.4 },
  "gpt-5-mini": { inputUsd: 0.25, cachedInputUsd: 0.025, outputUsd: 2.0 },
  "gpt-5": { inputUsd: 1.25, cachedInputUsd: 0.125, outputUsd: 10.0 },
};

export function selectModelId(provider: ConcreteAIProvider, tier: ModelTier): string {
  return provider === "openai" ? OPENAI_MODELS[tier] : GEMINI_MODELS[tier];
}

const DEFAULT_MODEL_PRICING: ModelPricingPerMillion = {
  inputUsd: 0.25,
  cachedInputUsd: 0.025,
  outputUsd: 1.5,
};

export function calculateEstimatedCostUsd(params: {
  modelId: string;
  inputTokens: number;
  cachedInputTokens?: number;
  outputTokens: number;
  imageTokens?: number;
  /** True when `inputTokens` from upstream usage metadata already includes image tokens */
  inputTokensIncludesImages?: boolean;
}): number {
  const pricing = MODEL_PRICING_2026[params.modelId] ?? DEFAULT_MODEL_PRICING;
  const cached = Math.min(params.inputTokens, Math.max(0, params.cachedInputTokens ?? 0));
  const extraImageTokens = params.inputTokensIncludesImages
    ? 0
    : Math.max(0, params.imageTokens ?? 0);
  const uncachedInput = Math.max(0, params.inputTokens - cached) + extraImageTokens;
  const output = Math.max(0, params.outputTokens);

  const usd =
    (uncachedInput / 1_000_000) * pricing.inputUsd +
    (cached / 1_000_000) * pricing.cachedInputUsd +
    (output / 1_000_000) * pricing.outputUsd;

  return Math.round(usd * 1_000_000) / 1_000_000;
}

export function estimateTextTokens(text: string): number {
  return Math.max(1, Math.ceil(text.length / 4));
}

// ---------------------------------------------------------------------------
// Upstream Gateway Error (Retryable HTTP / Timeout Classification)
// ---------------------------------------------------------------------------

export class LLMGatewayError extends Error {
  public readonly statusCode: number;
  public readonly retryable: boolean;
  public readonly provider: ConcreteAIProvider;
  public readonly code: string;
  public readonly retryAfterMs?: number;

  constructor(options: {
    message: string;
    statusCode: number;
    provider: ConcreteAIProvider;
    code: string;
    retryable?: boolean;
    retryAfterMs?: number;
  }) {
    super(options.message);
    this.name = "LLMGatewayError";
    this.statusCode = options.statusCode;
    this.provider = options.provider;
    this.code = options.code;
    this.retryAfterMs = options.retryAfterMs;
    this.retryable =
      options.retryable ??
      (options.statusCode === 429 ||
        options.statusCode === 408 ||
        options.statusCode >= 500);
  }
}

export function isInvalidImageError(err: unknown): boolean {
  if (!(err instanceof LLMGatewayError)) {
    return false;
  }
  if (err.statusCode === 413) {
    return true;
  }
  return /(?:invalid[\s_-]?image|corrupt(?:ed)?[\s_-]?image|unsupported[\s_-]?image|unable to process input image|image_parse_error)/i.test(
    `${err.code} ${err.message}`,
  );
}

export function isContextLengthError(err: unknown): boolean {
  if (!(err instanceof LLMGatewayError)) {
    return false;
  }
  return /(?:context_length_exceeded|maximum context length|exceeds the maximum number of tokens|input token count.*exceeds)/i.test(
    `${err.code} ${err.message}`,
  );
}

// ---------------------------------------------------------------------------
// Provider-Agnostic Request / Response Contracts (docs/04 Section 5.1)
// ---------------------------------------------------------------------------

export interface OnDemandImagePayload {
  photoId: string;
  mimeType: "image/jpeg";
  bytesBase64: string;
  detail: "low" | "medium" | "high";
}

export interface ToolCallRequest {
  callId: string;
  name: string;
  arguments: Record<string, unknown>;
}

export interface ToolCallResultMessage {
  callId: string;
  name: string;
  arguments: Record<string, unknown>;
  resultJson: string;
  isError?: boolean;
}

/**
 * Iteration-grouped tool execution turn so gateways emit ONE assistant/model message
 * containing all parallel tool calls followed by all matching tool responses.
 */
export interface ToolHistoryTurn {
  iteration: number;
  calls: ToolCallRequest[];
  results: ToolCallResultMessage[];
}

export interface LlmGatewayRequest {
  runId: string;
  /** Thread ID for provider prefix-cache affinity (`prompt_cache_key: "thread:" + threadId`) */
  threadId?: string;
  provider: ConcreteAIProvider;
  modelTier: "tier1_fast" | "tier2_vision" | "tier3_expert";
  modelId: string;
  thinkingLevel?: "low" | "medium" | "high" | "xhigh";
  enableWebSearch?: boolean;
  systemPrompt: string;
  contextPackJson: string;
  contextPack: SaviaAgentContextPack;
  userMessage: string;
  roomScope: boolean;
  attachedPhotoIds: string[];
  attachedPhotoNotes?: Array<{
    photoId: string;
    photoQuality: PhotoQuality;
    altTextShort: string;
  }>;
  hasExplicitCareProfile?: boolean;
  photoOcrText?: string;
  photoQualityHint?: PhotoQuality;
  onboardingRoomKnown?: boolean;
  onboardingConfidenceHint?: number;
  featureFlags: {
    ai_web_search_enabled: boolean;
    ai_expert_subagent_enabled: boolean;
  };
  degradedToTier1: boolean;
  onDemandImages: OnDemandImagePayload[];
  toolDeclarations: Record<string, unknown>[];
  toolHistory: ToolCallResultMessage[];
  /** Preferred iteration-grouped tool history for faithful multi-call wire turns */
  toolHistoryTurns?: ToolHistoryTurn[];
  iteration: number;
  /** Wall-clock ms for volatile TURN_CONTEXT_JSON */
  nowMs?: number;
  /** Upfront tool-calling round budget for TURN_CONTEXT_JSON */
  maxToolRounds?: number;
  /** Remaining tool-calling rounds for TURN_CONTEXT_JSON */
  remainingToolRounds?: number;
  /** True on final synthesis iteration when tool declarations are omitted */
  isFinalSynthesisRound?: boolean;
  /** Non-empty only during the single bounded schema-repair retry (docs/04 Section 8.3) */
  schemaRepairHint?: string;
  responseJsonSchema: Record<string, unknown>;
  maxOutputTokens: number;
  timeoutMs: number;
}

export interface LlmUsageStats {
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  imageTokens: number;
  estimatedCostUsd: number;
}

export interface LlmGatewayResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  toolCalls: ToolCallRequest[];
  finalOutput: SaviaAgentTurnOutput | null;
  groundedCitations: Citation[];
  usage: LlmUsageStats;
}

export interface LlmPhotoCaptionRequest {
  photoId: string;
  language: ContextLanguage;
  imageBase64: string;
  mimeType: "image/jpeg";
  width: number;
  height: number;
  triggerOnboarding: boolean;
  degradedToTier1: boolean;
  timeoutMs: number;
}

export interface LlmPhotoCaptionResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  altTextShort: string;
  photoQuality: PhotoQuality;
  retakeGuidance: string | null;
  visualObservations: VisualObservations;
  suggestedCareProfile: BotanicalCareProfile | null;
  usage: LlmUsageStats;
}

export interface LlmProactiveTriageRequest {
  language: ContextLanguage;
  userUnits: MeasurementUnit;
  room: RoomRow | null;
  plants: PlantRow[];
  dueJobs: ProactiveJobRow[];
  nowMs: number;
  timeoutMs: number;
}

export interface LlmProactiveTriageResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  smartSilence: boolean;
  title: string;
  body: string;
  actionCards: ActionCard[];
  compactSummary: string;
  usage: LlmUsageStats;
}

export interface LlmExpertConsultRequest {
  runId: string;
  language: ContextLanguage;
  userUnits: MeasurementUnit;
  thinkingLevel: "low" | "medium" | "high" | "xhigh";
  question: string;
  contextPack: SaviaAgentContextPack;
  images: OnDemandImagePayload[];
  timeoutMs: number;
}

export const ExpertConsultPayloadSchema = z
  .object({
    evidence_basis: z.array(z.string().min(1).max(200)).min(1).max(6),
    diagnosis: z.string().min(1).max(320),
    pauseWatering: z.boolean(),
    recommendedSteps: z.array(z.string().min(1).max(200)).min(1).max(5),
    checkNeighbors: z.boolean(),
    followUpPhotoInDays: z.number().int().min(1).max(30).nullable(),
    followUpPhotoReason: z.string().max(180).nullable(),
  })
  .strict();

export type ExpertConsultPayload = z.infer<typeof ExpertConsultPayloadSchema>;

/**
 * Normalize and strictly Zod-validate evidence-first expert specialist JSON output.
 * Accepts canonical camelCase or snake_case aliases (`steps`, `follow_up_days`, etc.)
 * while rejecting missing diagnosis/evidence/steps instead of silently fabricating defaults.
 */
export function parseExpertConsultPayload(raw: unknown): ExpertConsultPayload | null {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return null;
  }
  const rec = raw as Record<string, unknown>;
  const rawEvidence = rec["evidence_basis"] ?? rec["evidenceBasis"] ?? rec["visual_evidence"];
  const rawSteps = rec["recommendedSteps"] ?? rec["steps"] ?? rec["recommended_steps"];
  const rawPause = rec["pauseWatering"] ?? rec["pause_watering"];
  const rawNeighbors = rec["checkNeighbors"] ?? rec["check_neighbors"];
  const rawFollowUpDays =
    rec["followUpPhotoInDays"] ?? rec["follow_up_days"] ?? rec["follow_up_photo_in_days"];
  const rawFollowUpReason =
    rec["followUpPhotoReason"] ?? rec["follow_up_photo_reason"] ?? rec["follow_up_reason"];

  const normalized = {
    evidence_basis: rawEvidence,
    diagnosis: rec["diagnosis"],
    pauseWatering: typeof rawPause === "boolean" ? rawPause : false,
    recommendedSteps: rawSteps,
    checkNeighbors: typeof rawNeighbors === "boolean" ? rawNeighbors : false,
    followUpPhotoInDays: rawFollowUpDays === undefined ? null : rawFollowUpDays,
    followUpPhotoReason: rawFollowUpReason === undefined ? null : rawFollowUpReason,
  };

  const validated = ExpertConsultPayloadSchema.safeParse(normalized);
  return validated.success ? validated.data : null;
}

export interface LlmExpertConsultResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  evidenceBasis: string[];
  diagnosis: string;
  pauseWatering: boolean;
  recommendedSteps: string[];
  checkNeighbors: boolean;
  followUpPhotoInDays: number | null;
  followUpPhotoReason: string | null;
  usage: LlmUsageStats;
}

export interface LlmWebSearchRequest {
  query: string;
  language: ContextLanguage;
  userUnits?: MeasurementUnit;
  timeoutMs: number;
}

export interface LlmWebSearchResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  summary: string;
  citations: Citation[];
  usage: LlmUsageStats;
}

export interface LlmMemoryMergeRequest {
  priorMemoryCard: Record<string, unknown> | null;
  evictedSummaries: string[];
  language: ContextLanguage;
  timeoutMs: number;
}

export interface LlmMemoryMergeResponse {
  provider: ConcreteAIProvider;
  modelId: string;
  mergedCard: Record<string, unknown>;
  usage: LlmUsageStats;
}

export interface LLMGateway {
  readonly provider: ConcreteAIProvider;
  readonly isMock: boolean;
  generateTurnStep(request: LlmGatewayRequest): Promise<LlmGatewayResponse>;
  captionPhoto(request: LlmPhotoCaptionRequest): Promise<LlmPhotoCaptionResponse>;
  triageProactiveRoom(request: LlmProactiveTriageRequest): Promise<LlmProactiveTriageResponse>;
  consultBotanyExpert(request: LlmExpertConsultRequest): Promise<LlmExpertConsultResponse>;
  webSearchBotany(request: LlmWebSearchRequest): Promise<LlmWebSearchResponse>;
  mergeClinicalMemory(request: LlmMemoryMergeRequest): Promise<LlmMemoryMergeResponse>;
}

export interface GatewayBundle {
  primary: LLMGateway;
  fallback: LLMGateway;
}

export interface GatewayFactoryDeps {
  createMock: (provider: ConcreteAIProvider) => LLMGateway;
  createGemini: (apiKey: string) => LLMGateway;
  createOpenAI: (apiKey: string) => LLMGateway;
}

class UnconfiguredLiveGateway implements LLMGateway {
  public readonly provider: ConcreteAIProvider;
  public readonly isMock = false;
  private readonly missingSecretName: string;

  constructor(provider: ConcreteAIProvider) {
    this.provider = provider;
    this.missingSecretName = provider === "gemini" ? "GEMINI_API_KEY" : "OPENAI_API_KEY";
  }

  private fail(): never {
    throw new LLMGatewayError({
      message: `Live LLM mode requires ${this.missingSecretName} to be configured.`,
      statusCode: 503,
      provider: this.provider,
      code: `${this.provider.toUpperCase()}_API_KEY_MISSING`,
      retryable: false,
    });
  }

  public async generateTurnStep(): Promise<LlmGatewayResponse> {
    this.fail();
  }
  public async captionPhoto(): Promise<LlmPhotoCaptionResponse> {
    this.fail();
  }
  public async triageProactiveRoom(): Promise<LlmProactiveTriageResponse> {
    this.fail();
  }
  public async consultBotanyExpert(): Promise<LlmExpertConsultResponse> {
    this.fail();
  }
  public async webSearchBotany(): Promise<LlmWebSearchResponse> {
    this.fail();
  }
  public async mergeClinicalMemory(): Promise<LlmMemoryMergeResponse> {
    this.fail();
  }
}

/**
 * Resolve primary + fallback gateways based on LLM_GATEWAY_MODE and KV `ai_provider` flag.
 * In `live` mode, missing API keys NEVER fall back silently to MockBotanicalLLMGateway.
 */
export function resolveGatewayBundle(
  env: Env,
  preferredProvider: "gemini" | "openai" | "auto_failover",
  factories: GatewayFactoryDeps,
): GatewayBundle {
  const mode = parseAdapterMode(env.LLM_GATEWAY_MODE);
  const primaryProvider: ConcreteAIProvider =
    preferredProvider === "openai" ? "openai" : "gemini";
  const secondaryProvider: ConcreteAIProvider =
    primaryProvider === "gemini" ? "openai" : "gemini";

  if (mode === "mock") {
    return {
      primary: factories.createMock(primaryProvider),
      fallback: factories.createMock(secondaryProvider),
    };
  }

  const geminiKey = env.GEMINI_API_KEY?.trim() ?? "";
  const openAiKey = env.OPENAI_API_KEY?.trim() ?? "";

  const geminiGateway = geminiKey
    ? factories.createGemini(geminiKey)
    : new UnconfiguredLiveGateway("gemini");
  const openAiGateway = openAiKey
    ? factories.createOpenAI(openAiKey)
    : new UnconfiguredLiveGateway("openai");

  return primaryProvider === "gemini"
    ? { primary: geminiGateway, fallback: openAiGateway }
    : { primary: openAiGateway, fallback: geminiGateway };
}
