import type { Env } from "../env";
import type {
  ActionCard,
  BotanicalCareProfile,
  ClarificationChip,
  ConcreteAIProvider,
  FeatureFlags,
  ModelTier,
  PhotoKind,
  PlantRow,
  ProactiveJobRow,
  ProactiveJobType,
  RoomRow,
  SaviaAgentTurnOutput,
  UserRow,
  VisualObservations,
} from "../types";

/**
 * Shared boundary contract between Cloudflare Worker HTTP/Cron routes
 * (`backend-eng`) and the Botanical AI Harness (`ai-eng`).
 *
 * `backend/src/ai/index.ts` (owned by `ai-eng`) MUST export:
 *   - `runAgentTurn(input: AgentTurnInput): Promise<AgentTurnOutput>`
 *   - `captionUploadedPhoto(input: PhotoCaptionInput): Promise<PhotoCaptionOutput>`
 *   - `triageProactiveRoom(input: ProactiveTriageInput): Promise<ProactiveTriageOutput>`
 */

// ---------------------------------------------------------------------------
// Shared Anti-Loop & Proactive Spacing Guardrail Constants
// ---------------------------------------------------------------------------

export const MAX_TOOL_ITERATIONS_PER_RUN = 5;
export const MAX_EXPERT_ESCALATIONS_PER_RUN = 1;
export const MAX_IMAGE_INSPECTIONS_PER_RUN = 2;
export const MAX_WEB_SEARCHES_PER_RUN = 2;
export const MAX_INPUT_TOKENS_PER_RUN = 8_000;
export const MAX_OUTPUT_TOKENS_PER_RUN = 2_000;
export const MIN_PROACTIVE_SPACING_MS = 12 * 60 * 60 * 1000; // 12 hours

export type PhotoQuality = "clear" | "blurry" | "dark" | "too_far";

export interface AttachedPhotoMetadata {
  photoId: string;
  photoQuality: PhotoQuality;
  altTextShort: string;
  visualObservationsJson: string;
}

// ---------------------------------------------------------------------------
// 1. Agent Turn Execution Contract (`POST /v1/chat/turn`)
// ---------------------------------------------------------------------------

export interface AgentTurnInput {
  env: Env;
  user: UserRow;
  runId: string;
  threadId: string;
  idempotencyKey: string;
  scope: "plant" | "room";
  plantId: string | null;
  roomId: string | null;
  userMessage: string;
  attachedPhotoIds: string[];
  attachedPhotoMetadata?: AttachedPhotoMetadata[];
  flags: FeatureFlags;
  /** True when global daily USD spend is >= 80% of AI_DAILY_BUDGET_USD */
  degradedToTier1: boolean;
  nowMs: number;
  /** Optional Cloudflare Worker ExecutionContext.waitUntil for non-blocking post-turn compaction */
  waitUntil?: (promise: Promise<unknown>) => void;
}

export interface AgentTurnOutput {
  runId: string;
  threadId: string;
  state: "completed" | "failed";
  response: SaviaAgentTurnOutput;
  assistantMessageId: string;
  modelTier: ModelTier;
  modelId: string;
  provider: ConcreteAIProvider;
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  imageTokens: number;
  imageTokensSaved: number;
  estimatedCostUsd: number;
  expertEscalated: boolean;
  webSearchUsed: boolean;
  compactionTriggered: boolean;
  toolsCalled: string[];
  failoverUsed: boolean;
  retryCount: number;
  errorCode: string | null;
}

export type RunAgentTurnFn = (input: AgentTurnInput) => Promise<AgentTurnOutput>;

// ---------------------------------------------------------------------------
// 2. Silent Photo Ingestion Captioning & Optional Onboarding (`POST /v1/photos/ingest`)
// ---------------------------------------------------------------------------

export interface PhotoCaptionInput {
  env: Env;
  user: UserRow;
  photoId: string;
  kind: PhotoKind;
  plantId: string | null;
  roomId: string | null;
  imageBytes: Uint8Array;
  mimeType: "image/jpeg";
  width: number;
  height: number;
  triggerOnboarding: boolean;
  flags: FeatureFlags;
  degradedToTier1: boolean;
  nowMs: number;
}

export interface PhotoOnboardingResult {
  status: "auto_created" | "needs_room" | "needs_retake" | "skipped";
  confidence: number;
  plantId: string | null;
  threadId: string | null;
  auditId: string | null;
  proactiveJobId: string | null;
  suggestedNickname: string | null;
  speciesCommon: string | null;
  speciesScientific: string | null;
  careProfile: BotanicalCareProfile | null;
  consumerMessage: string;
  clarificationChips: ClarificationChip[];
}

export interface PhotoCaptionOutput {
  altTextShort: string;
  visualObservations: VisualObservations;
  captionModel: string;
  provider: ConcreteAIProvider;
  inputTokens: number;
  outputTokens: number;
  imageTokens: number;
  estimatedCostUsd: number;
  photoQuality?: PhotoQuality;
  retakeGuidance?: string | null;
  onboarding: PhotoOnboardingResult | null;
}

export type CaptionUploadedPhotoFn = (
  input: PhotoCaptionInput,
) => Promise<PhotoCaptionOutput>;

// ---------------------------------------------------------------------------
// 3. Proactive Room Morning Check-In Triage (Workers Cron `*/15 * * * *`)
// ---------------------------------------------------------------------------

export interface ProactiveTriageInput {
  env: Env;
  user: UserRow;
  room: RoomRow | null;
  plants: PlantRow[];
  dueJobs: ProactiveJobRow[];
  flags: FeatureFlags;
  nowMs: number;
}

export interface ProactiveRescheduleSuggestion {
  plantId: string;
  jobType: ProactiveJobType;
  dueAtMs: number;
  promptGoal: string;
}

export interface ProactiveTriageOutput {
  /** True when Smart Silence confirms all plants in the room are healthy with no care due */
  smartSilence: boolean;
  title: string;
  body: string;
  actionCards: ActionCard[];
  compactSummary: string;
  modelId: string;
  provider: ConcreteAIProvider;
  inputTokens: number;
  outputTokens: number;
  estimatedCostUsd: number;
  notifiedJobIds: string[];
  rescheduleSuggestions: ProactiveRescheduleSuggestion[];
}

export type TriageProactiveRoomFn = (
  input: ProactiveTriageInput,
) => Promise<ProactiveTriageOutput>;

// ---------------------------------------------------------------------------
// Injectable AI Service Container (for Worker entry point & route tests)
// ---------------------------------------------------------------------------

export interface SaviaAIService {
  runAgentTurn: RunAgentTurnFn;
  captionUploadedPhoto: CaptionUploadedPhotoFn;
  triageProactiveRoom: TriageProactiveRoomFn;
}
