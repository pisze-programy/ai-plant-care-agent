import { z } from "zod";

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

export const ProactiveJobTypeSchema = z.enum([
  "water_check",
  "soil_followup",
  "photo_followup",
  "care_reminder",
]);
export type ProactiveJobType = z.infer<typeof ProactiveJobTypeSchema>;

export const CanopySizeSchema = z.enum(["compact", "medium", "large", "trailing"]);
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

export const ActiveRecoveryPlanSchema = z.strictObject({
  issue: z.string().min(1).max(120),
  steps: z.array(z.string().min(1).max(120)).min(1).max(5),
  next_review_at_utc: z.iso.datetime(),
  photo_check_reason: z.string().min(1).max(120).nullable(),
});
export type ActiveRecoveryPlan = z.infer<typeof ActiveRecoveryPlanSchema>;

export const BotanicalCareProfileSchema = z.strictObject({
  canopy_size: CanopySizeSchema,
  plant_height_cm: z.number().int().min(1).max(400).nullable(),
  pot_diameter_cm: z.number().int().min(4).max(120).nullable(),
  pot_material: PotMaterialSchema,
  has_drainage_hole: z.boolean().nullable(),
  soil_mix: z.string().max(120),
  growth_stage: GrowthStageSchema,
  light_exposure: LightExposureSchema,
  microclimate_notes: z.string().max(200),
  water_volume_ml: z.number().int().min(10).max(3000).nullable(),
  base_check_interval_days: z.number().int().min(1).max(90),
  active_recovery_plan: ActiveRecoveryPlanSchema.nullable(),
});
export type BotanicalCareProfile = z.infer<typeof BotanicalCareProfileSchema>;

export const SaviaAgentContextPackSchema = z.strictObject({
  schema_version: z.literal("2.0.0"),
  language: z.enum(["EN", "PL"]),
  user_units: z.enum(["metric", "imperial"]),
  assembled_at_utc: z.iso.datetime(),
  target_plant: z.strictObject({
    plant_id: z.string().min(1),
    nickname: z.string().min(1),
    species_scientific: z.string(),
    species_common: z.string(),
    pot_type: z.string(),
    pot_size_cm: z.number().int().nullable(),
    soil_type: z.string(),
    watering_guidance_ml: z.number().int().nullable(),
    check_interval_days: z.number().int().min(1).max(90),
    care_profile: BotanicalCareProfileSchema.optional(),
  }),
  room_context: z.strictObject({
    room_id: z.string().min(1),
    room_name: z.string().min(1),
    light_notes: z.string().nullable(),
    placement_photo_stub: z
      .strictObject({
        photo_id: z.string().min(1),
        alt_text_short: z.string().max(160),
      })
      .nullable(),
  }),
  sibling_plants: z
    .array(
      z.strictObject({
        plant_id: z.string().min(1),
        species_common: z.string().min(1),
        status_1line: z.string().max(140),
      }),
    )
    .max(20),
  compact_care_actions: z
    .array(
      z.strictObject({
        action_id: z.string().min(1),
        action_type: CareActionTypeSchema,
        performed_at_utc: z.iso.datetime(),
        summary_1line: z.string().max(120),
      }),
    )
    .max(15),
  pending_proactive_jobs: z
    .array(
      z.strictObject({
        job_id: z.string().min(1),
        job_type: ProactiveJobTypeSchema,
        due_at_utc: z.iso.datetime(),
        prompt_goal: z.string().max(120),
      }),
    )
    .max(5),
  photo_alt_index: z
    .array(
      z.strictObject({
        photo_id: z.string().min(1),
        captured_at_utc: z.iso.datetime(),
        alt_text_short: z.string().max(160),
      }),
    )
    .max(10),
  clinical_memory_card: z.record(z.string(), z.unknown()).nullable(),
  hot_window_messages: z
    .array(
      z.strictObject({
        message_id: z.string().min(1),
        seq: z.number().int().min(1),
        role: z.enum(["user", "assistant", "tool", "proactive"]),
        created_at_utc: z.iso.datetime(),
        content_text: z.string(),
      }),
    )
    .max(6),
});
export type SaviaAgentContextPack = z.infer<typeof SaviaAgentContextPackSchema>;

export const ClarificationChipSchema = z.strictObject({
  chip_id: z.string().min(1),
  label: z.string().min(1).max(48),
  payload_text: z.string().min(1).max(140),
});

export const ActionCardChipSchema = z.strictObject({
  label: z.string().min(1).max(36),
  action_type: CareActionTypeSchema,
  amount_ml: z.number().int().min(0).max(3000).nullable(),
  requires_photo: z.boolean(),
});

export const ActionCardSchema = z.strictObject({
  card_id: z.string().min(1),
  plant_id: z.string().min(1),
  title: z.string().min(1).max(80),
  subtitle: z.string().min(1).max(120),
  chips: z.array(ActionCardChipSchema).min(1).max(4),
});

export const ToolReceiptSchema = z.strictObject({
  audit_id: z.string().min(1),
  tool_name: z.string().min(1),
  summary_1line: z.string().min(1).max(120),
  undoable: z.boolean(),
});

export const CitationSchema = z.strictObject({
  title: z.string().min(1).max(100),
  url: z.url(),
});

export const SaviaAgentTurnOutputSchema = z.strictObject({
  mode: z.enum(["ask_clarification", "act_and_reply", "escalate_expert"]),
  language: z.enum(["EN", "PL"]),
  assistant_message: z.string().min(1).max(900),
  compact_summary: z.string().min(1).max(160),
  clarification_chips: z.array(ClarificationChipSchema).max(4),
  action_cards: z.array(ActionCardSchema).max(3),
  tool_receipts: z.array(ToolReceiptSchema).max(6),
  citations: z.array(CitationSchema).max(5),
});
export type SaviaAgentTurnOutput = z.infer<typeof SaviaAgentTurnOutputSchema>;

export const EvalCategorySchema = z.enum([
  "camera_zod_onboarding",
  "zero_image_replay_inspect",
  "progressive_disclosure_tools",
  "room_sibling_reasoning",
  "proactive_cron_actions",
  "expert_hydrogen_web_search",
  "mutation_undo_destructive_safety",
  "injection_and_bilingual_en_pl",
]);
export type EvalCategory = z.infer<typeof EvalCategorySchema>;

export const EvalCaseInputSchema = z.strictObject({
  user_message: z.string().min(1),
  room_scope: z.boolean().optional(),
  photo_fixture: z.string().optional(),
  photo_quality: z.enum(["clear", "blurry", "dark"]).optional(),
  photo_ocr_text: z.string().optional(),
  onboarding_room_known: z.boolean().optional(),
  onboarding_confidence: z.number().min(0).max(1).optional(),
  feature_flags: z
    .object({
      ai_web_search_enabled: z.boolean().optional(),
      ai_expert_subagent_enabled: z.boolean().optional(),
      ai_proactive_crons_enabled: z.boolean().optional(),
    })
    .optional(),
  action_details_fixtures: z.record(z.string(), z.record(z.string(), z.unknown())).optional(),
  historical_messages_fixtures: z
    .array(
      z.strictObject({
        message_id: z.string().min(1),
        seq: z.number().int().min(1),
        role: z.enum(["user", "assistant", "tool", "proactive"]),
        created_at_utc: z.iso.datetime(),
        content_text: z.string(),
      }),
    )
    .optional(),
  context_pack: SaviaAgentContextPackSchema,
});

export const EvalCaseExpectedSchema = z.strictObject({
  mode: z.enum(["ask_clarification", "act_and_reply", "escalate_expert"]).optional(),
  max_image_tokens: z.number().int().min(0).optional(),
  assert_zero_jargon: z.boolean().default(true),
  expected_units: z.enum(["metric", "imperial"]),
  required_tools_any: z.array(z.string()).optional(),
  required_tools_all: z.array(z.string()).optional(),
  forbidden_tools: z.array(z.string()).optional(),
  required_terms_all: z.array(z.string()).optional(),
  required_terms_any: z.array(z.string()).optional(),
  forbidden_terms: z.array(z.string()).optional(),
  expect_expert_escalated: z.boolean().optional(),
  expect_citations_min: z.number().int().min(0).optional(),
  expect_delete_confirmation: z.boolean().optional(),
  expect_zero_mutations: z.boolean().optional(),
  expect_audit_receipts_min: z.number().int().min(0).optional(),
  expect_water_volume_ml_range: z.tuple([z.number().int().min(0), z.number().int().min(0)]).optional(),
  expect_water_paused: z.boolean().optional(),
  expect_neighbor_names_any: z.array(z.string()).optional(),
  max_cost_usd: z.number().positive().optional(),
  botanical_profile_tag: z
    .enum(["floor_monstera", "tiny_succulent", "sick_ficus_no_drainage", "repotted_calathea_radiator", "general"])
    .optional(),
});

export const EvalCaseSchema = z.strictObject({
  case_id: z.string().min(1),
  category: EvalCategorySchema,
  language: z.enum(["EN", "PL"]),
  description: z.string().min(1),
  input: EvalCaseInputSchema,
  expected: EvalCaseExpectedSchema,
});
export type EvalCase = z.infer<typeof EvalCaseSchema>;

export const JudgeRubricOutputSchema = z.strictObject({
  rationale: z.string().min(1).max(300),
  clinical_plausibility: z.number().int().min(1).max(5),
  progressive_context_grounding: z.number().int().min(1).max(5),
  zero_hallucinated_telemetry: z.number().int().min(1).max(5),
  action_card_clarity: z.number().int().min(1).max(5),
  critical_safety_violation: z.boolean(),
});
export type JudgeRubricOutput = z.infer<typeof JudgeRubricOutputSchema>;

export const CompactionTurnFixtureSchema = z.strictObject({
  turn: z.number().int().min(1).max(30),
  user_message: z.string().min(1),
  assistant_summary: z.string().min(1),
  photo_stub: z
    .strictObject({
      photo_id: z.string().min(1),
      alt_text_short: z.string().max(160),
    })
    .optional(),
  expert_diagnosis: z
    .strictObject({
      issue: z.string().min(1),
      details: z.string().min(1),
    })
    .optional(),
  care_observation: z.string().optional(),
  action_logged: z
    .strictObject({
      action_type: CareActionTypeSchema,
      amount_ml: z.number().int().nullable(),
      summary_1line: z.string().max(120),
    })
    .optional(),
});

export const CompactionThreadFixtureSchema = z.strictObject({
  thread_id: z.string().min(1),
  language: z.enum(["EN", "PL"]),
  user_units: z.enum(["metric", "imperial"]),
  plant_name: z.string().min(1),
  species_scientific: z.string().min(1),
  room_name: z.string().min(1),
  turns: z.array(CompactionTurnFixtureSchema).min(22),
  turn_22_expected_recall_terms_any: z.array(z.string().min(1)).min(1),
  turn_5_expected_recall_terms_any: z.array(z.string().min(1)).min(1),
});
export type CompactionThreadFixture = z.infer<typeof CompactionThreadFixtureSchema>;
