import { z } from "zod";

// ---------------------------------------------------------------------------
// Core Domain Enums & Value Schemas
// ---------------------------------------------------------------------------

export const PreferredLanguageSchema = z.enum(["en", "pl"]);
export type PreferredLanguage = z.infer<typeof PreferredLanguageSchema>;

export const ContextLanguageSchema = z.enum(["EN", "PL"]);
export type ContextLanguage = z.infer<typeof ContextLanguageSchema>;

export const MeasurementUnitSchema = z.enum(["metric", "imperial"]);
export type MeasurementUnit = z.infer<typeof MeasurementUnitSchema>;

export const HealthStatusSchema = z.enum([
  "healthy",
  "watch",
  "action_needed",
  "urgent",
]);
export type HealthStatus = z.infer<typeof HealthStatusSchema>;

export const PhotoKindSchema = z.enum([
  "plant_timeline",
  "room_placement",
  "onboarding",
  "chat_attachment",
]);
export type PhotoKind = z.infer<typeof PhotoKindSchema>;

export const CareActionTypeSchema = z.enum([
  "water",
  "soil_check",
  "mist",
  "fertilize",
  "repot",
  "prune",
  "move",
  "observe",
  "custom",
]);
export type CareActionType = z.infer<typeof CareActionTypeSchema>;

export const CareActionSourceSchema = z.enum([
  "chat_chip",
  "agent_tool",
  "notification_action",
]);
export type CareActionSource = z.infer<typeof CareActionSourceSchema>;

export const MessageRoleSchema = z.enum([
  "user",
  "assistant",
  "tool",
  "proactive",
]);
export type MessageRole = z.infer<typeof MessageRoleSchema>;

export const RunStateSchema = z.enum([
  "queued",
  "context_loaded",
  "executing_tools",
  "escalated_expert",
  "completed",
  "failed",
]);
export type RunState = z.infer<typeof RunStateSchema>;

export const ProactiveJobTypeSchema = z.enum([
  "water_check",
  "soil_followup",
  "photo_followup",
  "care_reminder",
]);
export type ProactiveJobType = z.infer<typeof ProactiveJobTypeSchema>;

export const ProactiveJobStatusSchema = z.enum([
  "pending",
  "processing",
  "sent",
  "completed",
  "snoozed",
  "cancelled",
  "dead_letter",
]);
export type ProactiveJobStatus = z.infer<typeof ProactiveJobStatusSchema>;

export const AIProviderSettingSchema = z.enum([
  "gemini",
  "openai",
  "auto_failover",
]);
export type AIProviderSetting = z.infer<typeof AIProviderSettingSchema>;

export const ConcreteAIProviderSchema = z.enum(["gemini", "openai"]);
export type ConcreteAIProvider = z.infer<typeof ConcreteAIProviderSchema>;

export const ModelTierSchema = z.enum([
  "tier1_fast",
  "tier2_vision",
  "tier3_expert",
  "ingestion",
  "cron_triage",
]);
export type ModelTier = z.infer<typeof ModelTierSchema>;

export function toContextLanguage(lang: PreferredLanguage): ContextLanguage {
  return lang === "pl" ? "PL" : "EN";
}

// ---------------------------------------------------------------------------
// Canonical BotanicalCareProfile (docs/04-ai-harness.md Section 2.4 & 2.5)
// ---------------------------------------------------------------------------

export const ActiveRecoveryPlanSchema = z
  .object({
    issue: z.string().min(1).max(120),
    steps: z.array(z.string().min(1).max(120)).max(5),
    next_review_at_utc: z.string().datetime(),
    photo_check_reason: z.string().max(120).nullable(),
  })
  .strict();

export type ActiveRecoveryPlan = z.infer<typeof ActiveRecoveryPlanSchema>;

export const CanopySizeSchema = z.enum([
  "compact",
  "medium",
  "large",
  "trailing",
]);
export type CanopySize = z.infer<typeof CanopySizeSchema>;

export const PotMaterialSchema = z.enum([
  "terracotta",
  "ceramic_glazed",
  "plastic",
  "self_watering",
  "cachepot",
  "other",
]);
export type PotMaterial = z.infer<typeof PotMaterialSchema>;

export const GrowthStageSchema = z.enum([
  "seedling",
  "juvenile",
  "mature",
  "flowering",
  "dormant",
  "recovering",
]);
export type GrowthStage = z.infer<typeof GrowthStageSchema>;

export const LightExposureSchema = z.enum([
  "bright_direct",
  "bright_indirect",
  "medium",
  "low",
  "grow_light",
]);
export type LightExposure = z.infer<typeof LightExposureSchema>;

export const BotanicalCareProfileSchema = z
  .object({
    canopy_size: CanopySizeSchema,
    plant_height_cm: z.number().int().min(1).max(400).nullable(),
    pot_diameter_cm: z.number().int().min(4).max(120).nullable(),
    pot_material: PotMaterialSchema,
    has_drainage_hole: z.boolean().nullable(),
    soil_mix: z.string().max(120),
    growth_stage: GrowthStageSchema,
    light_exposure: LightExposureSchema,
    microclimate_notes: z.string().max(200),
    water_volume_ml: z.number().int().min(0).max(3000).nullable(),
    base_check_interval_days: z.number().int().min(1).max(90),
    active_recovery_plan: ActiveRecoveryPlanSchema.nullable(),
  })
  .strict();

export type BotanicalCareProfile = z.infer<typeof BotanicalCareProfileSchema>;

// ---------------------------------------------------------------------------
// Canonical SaviaAgentContextPack (docs/04-ai-harness.md Section 2.4)
// ---------------------------------------------------------------------------

export const SaviaAgentContextPackSchema = z
  .object({
    schema_version: z.literal("2.0.0"),
    language: ContextLanguageSchema,
    user_units: MeasurementUnitSchema,
    assembled_at_utc: z.string().datetime(),
    target_plant: z
      .object({
        plant_id: z.string(),
        nickname: z.string(),
        species_scientific: z.string(),
        species_common: z.string(),
        pot_type: z.string(),
        pot_size_cm: z.number().int().nullable(),
        soil_type: z.string(),
        watering_guidance_ml: z.number().int().nullable(),
        check_interval_days: z.number().int().min(1).max(90),
        care_profile: BotanicalCareProfileSchema.optional(),
      })
      .strict(),
    room_context: z
      .object({
        room_id: z.string(),
        room_name: z.string(),
        light_notes: z.string().nullable(),
        placement_photo_stub: z
          .object({
            photo_id: z.string(),
            alt_text_short: z.string().max(160),
          })
          .strict()
          .nullable(),
      })
      .strict(),
    sibling_plants: z
      .array(
        z
          .object({
            plant_id: z.string(),
            species_common: z.string(),
            status_1line: z.string().max(140),
          })
          .strict(),
      )
      .max(20),
    compact_care_actions: z
      .array(
        z
          .object({
            action_id: z.string(),
            action_type: CareActionTypeSchema,
            performed_at_utc: z.string().datetime(),
            summary_1line: z.string().max(120),
          })
          .strict(),
      )
      .max(15),
    pending_proactive_jobs: z
      .array(
        z
          .object({
            job_id: z.string(),
            job_type: ProactiveJobTypeSchema,
            due_at_utc: z.string().datetime(),
            prompt_goal: z.string().max(120),
          })
          .strict(),
      )
      .max(5),
    photo_alt_index: z
      .array(
        z
          .object({
            photo_id: z.string(),
            captured_at_utc: z.string().datetime(),
            alt_text_short: z.string().max(160),
          })
          .strict(),
      )
      .max(10),
    clinical_memory_card: z.record(z.string(), z.unknown()).nullable(),
    hot_window_messages: z
      .array(
        z
          .object({
            message_id: z.string(),
            seq: z.number().int().min(1),
            role: MessageRoleSchema,
            created_at_utc: z.string().datetime(),
            content_text: z.string(),
          })
          .strict(),
      )
      .max(6),
  })
  .strict();

export type SaviaAgentContextPack = z.infer<typeof SaviaAgentContextPackSchema>;

// ---------------------------------------------------------------------------
// Canonical SaviaAgentTurnOutput (docs/04-ai-harness.md Section 3.5)
// ---------------------------------------------------------------------------

export const ClarificationChipSchema = z
  .object({
    chip_id: z.string().min(1),
    label: z.string().min(1).max(48),
    payload_text: z.string().min(1).max(140),
  })
  .strict();
export type ClarificationChip = z.infer<typeof ClarificationChipSchema>;

export const ActionCardChipSchema = z
  .object({
    label: z.string().min(1).max(36),
    action_type: CareActionTypeSchema,
    amount_ml: z.number().int().nullable(),
    requires_photo: z.boolean(),
  })
  .strict();
export type ActionCardChip = z.infer<typeof ActionCardChipSchema>;

export const ActionCardSchema = z
  .object({
    card_id: z.string().min(1),
    plant_id: z.string().min(1),
    title: z.string().min(1).max(80),
    subtitle: z.string().min(1).max(120),
    chips: z.array(ActionCardChipSchema).min(1).max(4),
  })
  .strict();
export type ActionCard = z.infer<typeof ActionCardSchema>;

export const ToolReceiptSchema = z
  .object({
    audit_id: z.string().min(1),
    tool_name: z.string().min(1),
    summary_1line: z.string().min(1).max(120),
    undoable: z.boolean(),
  })
  .strict();
export type ToolReceipt = z.infer<typeof ToolReceiptSchema>;

export const CitationSchema = z
  .object({
    title: z.string().min(1).max(100),
    url: z.string().url(),
  })
  .strict();
export type Citation = z.infer<typeof CitationSchema>;

export const SaviaAgentTurnOutputSchema = z
  .object({
    mode: z.enum(["ask_clarification", "act_and_reply", "escalate_expert"]),
    language: ContextLanguageSchema,
    assistant_message: z.string().min(1).max(900),
    compact_summary: z.string().min(1).max(160),
    clarification_chips: z.array(ClarificationChipSchema).max(4),
    action_cards: z.array(ActionCardSchema).max(3),
    tool_receipts: z.array(ToolReceiptSchema).max(6),
    citations: z.array(CitationSchema).max(5),
  })
  .strict();

export type SaviaAgentTurnOutput = z.infer<typeof SaviaAgentTurnOutputSchema>;

// ---------------------------------------------------------------------------
// Photo Visual Observations (Silent Alt-Text Ingestion)
// ---------------------------------------------------------------------------

export const VisualObservationsSchema = z
  .object({
    species_common: z.string().max(100).nullable(),
    species_scientific: z.string().max(120).nullable(),
    confidence: z.number().min(0).max(1),
    is_blurry_or_dark: z.boolean(),
    leaf_condition: z.string().max(160),
    soil_surface: z.string().max(120).nullable(),
    pests_or_spots_detected: z.boolean(),
    estimated_pot_material: PotMaterialSchema.nullable(),
    estimated_pot_diameter_cm: z.number().int().min(4).max(120).nullable(),
    estimated_canopy_size: CanopySizeSchema.nullable(),
    has_visible_drainage: z.boolean().nullable(),
  })
  .strict();

export type VisualObservations = z.infer<typeof VisualObservationsSchema>;

// ---------------------------------------------------------------------------
// Server-Side KV Feature Flags (docs/03-cloud-backend.md Section 9)
// ---------------------------------------------------------------------------

export const FeatureFlagsSchema = z.object({
  ai_agent_enabled: z.boolean(),
  ai_photo_onboarding_enabled: z.boolean(),
  ai_proactive_crons_enabled: z.boolean(),
  ai_expert_subagent_enabled: z.boolean(),
  ai_web_search_enabled: z.boolean(),
  ai_paywall_enabled: z.boolean(),
  ai_provider: AIProviderSettingSchema,
});

export type FeatureFlags = z.infer<typeof FeatureFlagsSchema>;

export const DEFAULT_FEATURE_FLAGS: FeatureFlags = {
  ai_agent_enabled: true,
  ai_photo_onboarding_enabled: true,
  ai_proactive_crons_enabled: true,
  ai_expert_subagent_enabled: true,
  ai_web_search_enabled: true,
  ai_paywall_enabled: false,
  ai_provider: "gemini",
};

// ---------------------------------------------------------------------------
// Canonical D1 Row Types (12 Core Tables + 3 Durable/Observability Tables)
// ---------------------------------------------------------------------------

export interface UserRow {
  id: string;
  apple_sub: string;
  email_hash: string | null;
  preferred_language: PreferredLanguage;
  measurement_unit: MeasurementUnit;
  apple_refresh_token_enc: string | null;
  storekit_original_tx_id: string | null;
  ai_daily_quota: number;
  feature_overrides_json: string;
  reminder_time: string;
  quiet_hours_start: string;
  quiet_hours_end: string;
  timezone: string;
  created_at: number;
  updated_at: number;
}

export interface RoomRow {
  id: string;
  user_id: string;
  name: string;
  light_notes: string | null;
  placement_photo_id: string | null;
  agent_notes_json: string;
  created_at: number;
  updated_at: number;
  deleted_at: number | null;
}

export interface PlantRow {
  id: string;
  user_id: string;
  room_id: string | null;
  nickname: string;
  species_common: string | null;
  species_scientific: string | null;
  pot_type: string | null;
  pot_size_cm: number | null;
  soil_type: string | null;
  care_profile_json: string;
  health_status: HealthStatus;
  primary_photo_id: string | null;
  last_watered_at: number | null;
  next_check_at: number | null;
  paused_until: number | null;
  created_at: number;
  updated_at: number;
  deleted_at: number | null;
}

export interface PhotoRow {
  id: string;
  user_id: string;
  plant_id: string | null;
  room_id: string | null;
  kind: PhotoKind;
  r2_full_key: string;
  r2_thumb_key: string;
  sha256: string;
  mime_type: "image/jpeg";
  bytes_full: number;
  bytes_thumb: number;
  width: number;
  height: number;
  alt_text_short: string;
  visual_observations_json: string;
  caption_model: string;
  captured_at: number;
  updated_at: number;
  deleted_at: number | null;
}

export interface CareActionRow {
  id: string;
  user_id: string;
  plant_id: string;
  room_id: string | null;
  action_type: CareActionType;
  amount_ml: number | null;
  summary_1line: string;
  details_json: string;
  photo_id: string | null;
  source: CareActionSource;
  performed_at: number;
  reverted_at: number | null;
  updated_at: number;
}

export interface AIThreadRow {
  id: string;
  user_id: string;
  plant_id: string | null;
  room_id: string | null;
  clinical_memory_json: string;
  active_card_version: number;
  last_compacted_seq: number;
  updated_at: number;
}

export interface AIMessageRow {
  id: string;
  user_id: string;
  thread_id: string;
  seq: number;
  role: MessageRole;
  content_text: string;
  compact_summary: string | null;
  action_cards_json: string | null;
  tool_receipts_json: string | null;
  attached_photo_ids_json: string | null;
  model_used: string | null;
  created_at: number;
}

export interface AIRunRow {
  id: string;
  user_id: string;
  thread_id: string;
  idempotency_key: string;
  state: RunState;
  checkpoint_json: string | null;
  model_tier: string | null;
  input_tokens: number;
  output_tokens: number;
  image_tokens: number;
  cost_microusd: number;
  estimated_cost_usd: number;
  error_code: string | null;
  created_at: number;
  completed_at: number | null;
}

export interface ProactiveJobRow {
  id: string;
  user_id: string;
  room_id: string | null;
  plant_id: string;
  job_type: ProactiveJobType;
  due_at: number;
  suggested_action_json: string;
  prompt_goal: string;
  status: ProactiveJobStatus;
  retry_count: number;
  locked_at: number | null;
  last_error: string | null;
  created_at: number;
  updated_at: number;
}

export interface ToolAuditLogRow {
  id: string;
  user_id: string;
  run_id: string | null;
  tool_name: string;
  entity_type: string;
  entity_id: string;
  before_json: string | null;
  after_json: string | null;
  undone_at: number | null;
  created_at: number;
}

export interface DevicePushTokenRow {
  id: string;
  user_id: string;
  device_name: string | null;
  apns_token: string | null;
  apns_env: "production" | "sandbox";
  refresh_token_hash: string;
  refresh_expires_at: number;
  revoked_at: number | null;
  created_at: number;
  updated_at: number;
}

export interface DeletionJobRow {
  id: string;
  r2_prefix: string;
  status: "pending" | "completed";
  created_at: number;
  completed_at: number | null;
}

export interface AIRunStepRow {
  id: string;
  run_id: string;
  step_index: number;
  step_type:
    | "load_context"
    | "llm_call"
    | "tool_exec"
    | "expert_subagent"
    | "commit_message"
    | "compact_memory";
  status: "running" | "succeeded" | "failed";
  provider: string | null;
  model_id: string | null;
  attempt_count: number;
  payload_json: string | null;
  error_code: string | null;
  created_at: number;
  finished_at: number | null;
}

export interface AIMemoryCardVersionRow {
  id: string;
  thread_id: string;
  card_version: number;
  compacted_through_seq: number;
  card_json: string;
  created_at: number;
}

export interface AITraceRow {
  trace_id: string;
  run_id: string;
  user_hash: string;
  plant_hash: string;
  locale: ContextLanguage;
  provider: ConcreteAIProvider;
  model_id: string;
  model_tier: ModelTier;
  input_tokens: number;
  cached_input_tokens: number;
  output_tokens: number;
  image_tokens: number;
  image_tokens_saved: number;
  expert_escalated: number;
  web_search_used: number;
  tools_called_json: string;
  estimated_cost_usd: number;
  latency_ms: number;
  compaction_triggered: number;
  retry_count: number;
  failover_used: number;
  schema_valid: number;
  error_code: string | null;
  created_at: number;
}

// ---------------------------------------------------------------------------
// Authenticated Context & Calm Consumer Error Model
// ---------------------------------------------------------------------------

export interface AuthSession {
  userId: string;
  deviceId: string;
  appleSub: string;
}

export type ConsumerErrorCode =
  | "UNAUTHORIZED"
  | "FORBIDDEN"
  | "NOT_FOUND"
  | "VALIDATION_ERROR"
  | "PAYLOAD_TOO_LARGE"
  | "RATE_LIMITED"
  | "DAILY_LIMIT_REACHED"
  | "SERVICE_BUSY"
  | "FEATURE_DISABLED"
  | "CONFLICT"
  | "INTERNAL_ERROR";

export class AppError extends Error {
  public readonly status: number;
  public readonly code: ConsumerErrorCode;
  public readonly userMessage: string;
  public readonly retryAfterSeconds?: number;

  constructor(options: {
    status: number;
    code: ConsumerErrorCode;
    userMessage: string;
    internalMessage?: string;
    retryAfterSeconds?: number;
  }) {
    super(options.internalMessage ?? options.userMessage);
    this.name = "AppError";
    this.status = options.status;
    this.code = options.code;
    this.userMessage = options.userMessage;
    this.retryAfterSeconds = options.retryAfterSeconds;
  }
}

export function consumerMessage(
  lang: PreferredLanguage,
  messages: { en: string; pl: string },
): string {
  return lang === "pl" ? messages.pl : messages.en;
}
