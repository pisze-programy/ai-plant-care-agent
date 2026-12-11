import type { SaviaAIService } from "./contracts";
import {
  captionUploadedPhoto,
  runAgentTurn,
  triageProactiveRoom,
} from "./orchestrator";

export {
  captionUploadedPhoto,
  runAgentTurn,
  triageProactiveRoom,
  type OrchestratorExtras,
} from "./orchestrator";

export {
  calculateEstimatedCostUsd,
  estimateTextTokens,
  GEMINI_MODELS,
  LLMGatewayError,
  MODEL_PRICING_2026,
  OPENAI_MODELS,
  resolveGatewayBundle,
  selectModelId,
  type GatewayBundle,
  type LLMGateway,
  type LlmExpertConsultRequest,
  type LlmExpertConsultResponse,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
  type LlmMemoryMergeRequest,
  type LlmMemoryMergeResponse,
  type LlmPhotoCaptionRequest,
  type LlmPhotoCaptionResponse,
  type LlmProactiveTriageRequest,
  type LlmProactiveTriageResponse,
  type LlmUsageStats,
  type LlmWebSearchRequest,
  type LlmWebSearchResponse,
  type OnDemandImagePayload,
  type ToolCallRequest,
  type ToolCallResultMessage,
} from "./gateway";

export { MockBotanicalLLMGateway } from "./mock-gateway";
export { LiveGeminiGateway } from "./gemini-gateway";
export { LiveOpenAIGateway } from "./openai-gateway";
export {
  assembleContextPack,
  inferPhotoQualityFromMetadata,
  type AssembledContextResult,
  type AttachedPhotoContext,
} from "./context-assembler";
export {
  COMPACTION_MESSAGE_THRESHOLD,
  COMPACTION_TOKEN_THRESHOLD,
  maybeCompactThread,
  rollbackCompaction,
  shouldTriggerCompaction,
  type CompactionResult,
} from "./compaction";
export {
  buildAgentSystemPrompt,
  buildCompactionMergeSystemPrompt,
  buildExpertConsultSystemPrompt,
  buildPhotoCaptionSystemPrompt,
  buildPhotoRetakeGuidance,
  buildProactiveTriageSystemPrompt,
  buildSafeFallbackOutput,
  calculateBotanicalCareGuidance,
  cmToInches,
  flOzToMl,
  formatContextPackForPrompt,
  formatLengthForUser,
  formatPolishRoomDestination,
  formatPolishRoomLocation,
  formatVolumeForUser,
  inchesToCm,
  mlToFluidOz,
  UNTRUSTED_DATA_END,
  UNTRUSTED_DATA_START,
  wrapUntrustedUserData,
  type PhotoQuality,
} from "./prompts";
export {
  buildToolDeclarations,
  CANONICAL_TOOL_NAMES,
  canonicalizeArgs,
  createInitialToolRunCounters,
  executeCanonicalTool,
  hashToolCallSignature,
  isCanonicalToolName,
  ToolSchemas,
  type CanonicalToolName,
  type ToolExecutionContext,
  type ToolExecutionResult,
  type ToolRunCounters,
} from "./tools";

export const saviaAIService: SaviaAIService = {
  runAgentTurn: (input) => runAgentTurn(input),
  captionUploadedPhoto: (input) => captionUploadedPhoto(input),
  triageProactiveRoom: (input) => triageProactiveRoom(input),
};
