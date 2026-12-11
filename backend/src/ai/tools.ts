import { z } from "zod";
import type { Env } from "../env";
import {
  ActionCardSchema,
  BotanicalCareProfileSchema,
  CareActionSourceSchema,
  CareActionTypeSchema,
  HealthStatusSchema,
  ProactiveJobTypeSchema,
  SaviaAgentContextPackSchema,
  type ActionCard,
  type BotanicalCareProfile,
  type CareActionRow,
  type Citation,
  type ContextLanguage,
  type FeatureFlags,
  type MeasurementUnit,
  type PhotoRow,
  type PlantRow,
  type ProactiveJobRow,
  type RoomRow,
  type SaviaAgentContextPack,
  type ToolReceipt,
} from "../types";
import {
  MAX_EXPERT_ESCALATIONS_PER_RUN,
  MAX_IMAGE_INSPECTIONS_PER_RUN,
  MAX_WEB_SEARCHES_PER_RUN,
  MIN_PROACTIVE_SPACING_MS,
} from "./contracts";
import type { LLMGateway, OnDemandImagePayload } from "./gateway";
import {
  calculateBotanicalCareGuidance,
  formatPolishRoomLocation,
  formatVolumeForUser,
} from "./prompts";
import { normalizeCitationUrlKey } from "./utils";

// ---------------------------------------------------------------------------
// All 18 Canonical Zod v4 Tool Input Schemas (docs/04 Section 3)
// ---------------------------------------------------------------------------

export const ToolSchemas = {
  // 7 Read / Progressive Disclosure Tools
  list_room_plants: z
    .object({
      room_id: z.string().min(1),
    })
    .strict(),

  get_plant_dossier: z
    .object({
      plant_id: z.string().min(1),
    })
    .strict(),

  get_room_context: z
    .object({
      room_id: z.string().min(1),
    })
    .strict(),

  get_action_details: z
    .object({
      action_id: z.string().min(1),
    })
    .strict(),

  search_message_history: z
    .object({
      thread_id: z.string().min(1),
      query: z.string().min(1).max(120),
      limit: z.number().int().min(1).max(10).default(5),
    })
    .strict(),

  get_message_details: z
    .object({
      message_id: z.string().min(1),
    })
    .strict(),

  inspect_image: z
    .object({
      image_id: z.string().min(1),
      focus_question: z.string().min(1).max(200),
    })
    .strict(),

  // 7 Auto-Executing State-Mutating Tools (with atomic tool_audit_log snapshots)
  create_plant: z
    .object({
      room_id: z.string().min(1).nullable().describe("Target room ID or null if unassigned"),
      nickname: z.string().min(1).max(80).describe("Friendly plant nickname"),
      species_scientific: z.string().max(120).describe("Scientific Latin binomial"),
      species_common: z.string().max(100).describe("Everyday species name"),
      care_profile: BotanicalCareProfileSchema.describe("Full 12-field BotanicalCareProfile"),
      primary_photo_id: z.string().min(1).nullable().optional(),
    })
    .strict(),

  update_plant: z
    .object({
      plant_id: z.string().min(1),
      room_id: z.string().min(1).nullable().optional(),
      nickname: z.string().min(1).max(80).optional(),
      species_common: z.string().max(100).optional(),
      species_scientific: z.string().max(120).optional(),
      health_status: HealthStatusSchema.optional().describe(
        "Current plant health status: healthy, watch, action_needed, or urgent",
      ),
      care_profile: BotanicalCareProfileSchema.partial()
        .optional()
        .describe("Partial BotanicalCareProfile fields to update"),
      reason: z.string().min(1).max(160),
    })
    .strict(),

  update_room_context: z
    .object({
      room_id: z.string().min(1),
      light_notes: z.string().max(300).nullable().optional(),
      placement_photo_id: z.string().min(1).nullable().optional(),
    })
    .strict(),

  log_care_action: z
    .object({
      plant_id: z.string().min(1),
      action_type: CareActionTypeSchema.describe(
        "Care action type: water, soil_check, mist, fertilize, repot, prune, move, observe, or custom",
      ),
      amount_ml: z
        .number()
        .int()
        .min(0)
        .max(3000)
        .nullable()
        .describe("Water volume in milliliters (always stored internally as ml, or null if non-watering)"),
      summary_1line: z.string().min(1).max(120),
      details_json: z.record(z.string(), z.unknown()).default({}),
      photo_id: z.string().min(1).nullable().optional(),
      source: CareActionSourceSchema.default("agent_tool"),
    })
    .strict(),

  schedule_proactive_check: z
    .object({
      plant_id: z.string().min(1),
      room_id: z.string().min(1).nullable(),
      job_type: ProactiveJobTypeSchema.describe(
        "Scheduled check kind: water_check, soil_followup, photo_followup, or care_reminder",
      ),
      due_at: z
        .number()
        .int()
        .positive()
        .describe("UTC epoch milliseconds; MUST be >= now_ms + 43200000 (at least 12 hours ahead)"),
      suggested_action_json: z.record(z.string(), z.unknown()).default({}),
      prompt_goal: z.string().min(1).max(120),
    })
    .strict(),

  cancel_proactive_check: z
    .object({
      job_id: z.string().min(1),
      reason: z.string().min(1).max(160),
    })
    .strict(),

  propose_chat_actions: z
    .object({
      plant_id: z.string().min(1),
      cards: z.array(ActionCardSchema).min(1).max(3).describe("1-3 structured quick-action cards"),
    })
    .strict(),

  // 2 Destructive Confirmation Tools (NEVER delete directly!)
  request_delete_plant: z
    .object({
      plant_id: z.string().min(1),
      reason: z.string().min(1).max(160),
    })
    .strict(),

  request_delete_room: z
    .object({
      room_id: z.string().min(1),
      reassign_plant_ids: z.array(z.string().min(1)).max(50).default([]),
      reason: z.string().min(1).max(160),
    })
    .strict(),

  // 2 Specialist / External Tools
  consult_botany_expert: z
    .object({
      plant_id: z.string().min(1).describe("Exact plant_id of the affected plant to diagnose"),
      question: z.string().min(1).max(300),
      thinking_level: z.enum(["low", "medium", "high", "xhigh"]).default("high"),
      image_ids: z.array(z.string().min(1)).max(2).default([]),
    })
    .strict(),

  web_search_botany: z
    .object({
      query: z.string().min(1).max(200),
    })
    .strict(),
} as const;

export type CanonicalToolName = keyof typeof ToolSchemas;

export const CANONICAL_TOOL_NAMES = Object.keys(ToolSchemas) as CanonicalToolName[];

export const READ_ONLY_TOOLS: ReadonlySet<CanonicalToolName> = new Set<CanonicalToolName>([
  "list_room_plants",
  "get_plant_dossier",
  "get_room_context",
  "get_action_details",
  "search_message_history",
  "get_message_details",
  "inspect_image",
  "web_search_botany",
]);

export function isReadOnlyTool(name: string): boolean {
  return isCanonicalToolName(name) && READ_ONLY_TOOLS.has(name);
}

export function isCanonicalToolName(name: string): name is CanonicalToolName {
  return Object.prototype.hasOwnProperty.call(ToolSchemas, name);
}

/**
 * Canonical JSON serialization + deterministic hash for duplicate tool-call loop detection.
 */
export function canonicalizeArgs(value: unknown): string {
  if (value === null || typeof value !== "object") {
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) {
    return `[${value.map((item) => canonicalizeArgs(item)).join(",")}]`;
  }
  const obj = value as Record<string, unknown>;
  const keys = Object.keys(obj).sort();
  const entries = keys
    .filter((k) => obj[k] !== undefined)
    .map((k) => `${JSON.stringify(k)}:${canonicalizeArgs(obj[k])}`);
  return `{${entries.join(",")}}`;
}

export async function hashToolCallSignature(
  toolName: string,
  args: Record<string, unknown>,
): Promise<string> {
  const payload = `${toolName}::${canonicalizeArgs(args)}`;
  const bytes = new TextEncoder().encode(payload);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

const TOOL_DESCRIPTIONS: Record<CanonicalToolName, string> = {
  list_room_plants: "List all active plants in a room.",
  get_plant_dossier: "Read full plant profile, schedules, and saved memory.",
  get_room_context: "Read room lighting notes and placement description.",
  get_action_details: "Read full details JSON for one logged care action.",
  search_message_history: "Search older thread messages by keyword.",
  get_message_details: "Read one historical message in full.",
  inspect_image: "Load a single stored plant JPEG on demand for close visual inspection (max 2 per run).",
  create_plant: "Create a new plant record with a tailored 12-field BotanicalCareProfile.",
  update_plant: "Update plant room, species, health_status, or BotanicalCareProfile fields.",
  update_room_context: "Update lighting or placement notes for a room.",
  log_care_action: "Record a care action (water, soil_check, mist, fertilize, repot, prune, move, observe, custom).",
  schedule_proactive_check: "Schedule a future care check at least 12 hours ahead (due_at in UTC epoch milliseconds).",
  cancel_proactive_check: "Cancel a pending scheduled check.",
  propose_chat_actions: "Attach 1-3 warm quick-action cards to the reply.",
  request_delete_plant: "Request user tap confirmation to delete a plant (never deletes directly).",
  request_delete_room: "Request user tap confirmation to delete a room (never deletes directly).",
  consult_botany_expert: "Escalate complex multi-photo disease, root-rot, or rare cultivar symptoms to specialist diagnosis (max 1 per run).",
  web_search_botany: "Verify rare cultivar care or unfamiliar disease guidance from authoritative horticultural sources (max 2 per run).",
};

export const GEMINI_V1BETA_ALLOWED_SCHEMA_KEYS: ReadonlySet<string> = new Set([
  "type",
  "format",
  "title",
  "description",
  "nullable",
  "enum",
  "maxItems",
  "minItems",
  "properties",
  "required",
  "minProperties",
  "maxProperties",
  "minimum",
  "maximum",
  "minLength",
  "maxLength",
  "pattern",
  "example",
  "anyOf",
  "propertyOrdering",
  "items",
]);

const GEMINI_V1BETA_ALLOWED_STRING_FORMATS: ReadonlySet<string> = new Set([
  "date-time",
  "enum",
]);

export interface SanitizeJsonSchemaOptions {
  stripAdditionalProperties?: boolean;
  stripDefault?: boolean;
  /** Enforce strict Gemini v1beta OpenAPI 3.0 Schema proto compatibility */
  geminiStrict?: boolean;
}

/**
 * Recursively sanitize a Zod v4 JSON Schema object for Gemini & OpenAI tool/output compatibility:
 * - Removes `$schema` and `propertyNames`
 * - Simplifies nullable `anyOf: [T, { type: "null" }]` and `type: [T, "null"]` into `{ ...T, nullable: true }`
 * - Removes oversized ISO date-time regex patterns that break strict provider schema compilers
 * - When `geminiStrict: true`, converts `exclusiveMinimum`/`exclusiveMaximum` to `minimum`/`maximum`,
 *   strips unsupported string `format` values (e.g. `"uri"`), ensures every `object` has non-empty
 *   `properties`, and filters keys strictly to `GEMINI_V1BETA_ALLOWED_SCHEMA_KEYS`.
 */
export function sanitizeJsonSchema(
  raw: unknown,
  options?: SanitizeJsonSchemaOptions,
): Record<string, unknown> {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return options?.geminiStrict
      ? {
          type: "object",
          properties: {
            note: { type: "string", description: "Optional structured metadata field" },
          },
        }
      : { type: "object" };
  }

  const src = raw as Record<string, unknown>;
  const geminiStrict = options?.geminiStrict === true;
  const stripAdditional = geminiStrict || options?.stripAdditionalProperties === true;
  const stripDefault = geminiStrict || options?.stripDefault === true;

  // Handle Zod nullable `anyOf: [innerSchema, { type: "null" }]`
  if (Array.isArray(src["anyOf"])) {
    const branches = src["anyOf"] as Array<Record<string, unknown>>;
    const nonNull = branches.filter((b) => !(b && typeof b === "object" && b["type"] === "null"));
    const hasNull = nonNull.length < branches.length;
    if (nonNull.length === 1) {
      const merged = sanitizeJsonSchema(nonNull[0], options);
      if (hasNull) {
        merged["nullable"] = true;
      }
      if (typeof src["description"] === "string" && !merged["description"]) {
        merged["description"] = src["description"];
      }
      return merged;
    }
  }

  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(src)) {
    if (key === "$schema" || key === "propertyNames") {
      continue;
    }
    if (stripAdditional && key === "additionalProperties") {
      continue;
    }
    if (stripDefault && key === "default") {
      continue;
    }
    // Zod v4 emits a massive regex `pattern` on `.datetime()` alongside `format: "date-time"`
    if (key === "pattern" && src["format"] === "date-time") {
      continue;
    }
    if (key === "exclusiveMinimum" && typeof value === "number" && geminiStrict) {
      const converted = src["type"] === "integer" ? value + 1 : value;
      if (typeof out["minimum"] !== "number" || converted > out["minimum"]) {
        out["minimum"] = converted;
      }
      continue;
    }
    if (key === "exclusiveMaximum" && typeof value === "number" && geminiStrict) {
      const converted = src["type"] === "integer" ? value - 1 : value;
      if (typeof out["maximum"] !== "number" || converted < out["maximum"]) {
        out["maximum"] = converted;
      }
      continue;
    }
    if (key === "format" && geminiStrict) {
      if (typeof value === "string" && GEMINI_V1BETA_ALLOWED_STRING_FORMATS.has(value)) {
        out["format"] = value;
      }
      continue;
    }
    if (key === "const" && geminiStrict) {
      out["enum"] = [value];
      continue;
    }
    if (key === "type" && Array.isArray(value)) {
      const nonNullTypes = value.filter((t): t is string => typeof t === "string" && t !== "null");
      if (nonNullTypes.length === 1) {
        out["type"] = nonNullTypes[0];
        if (nonNullTypes.length < value.length) {
          out["nullable"] = true;
        }
      } else {
        out["type"] = nonNullTypes[0] ?? "string";
      }
      continue;
    }
    if (key === "properties" && value && typeof value === "object" && !Array.isArray(value)) {
      const nextProps: Record<string, unknown> = {};
      for (const [propName, propVal] of Object.entries(value as Record<string, unknown>)) {
        nextProps[propName] = sanitizeJsonSchema(propVal, options);
      }
      out["properties"] = nextProps;
      continue;
    }
    if (key === "items" && value && typeof value === "object") {
      out["items"] = sanitizeJsonSchema(value, options);
      continue;
    }
    if (key === "additionalProperties" && value && typeof value === "object") {
      if (!stripAdditional) {
        out["additionalProperties"] = sanitizeJsonSchema(value, options);
      }
      continue;
    }
    if (geminiStrict && !GEMINI_V1BETA_ALLOWED_SCHEMA_KEYS.has(key)) {
      continue;
    }
    out[key] = value;
  }

  // Gemini v1beta rejects OBJECT schemas with missing or empty `properties`
  if (geminiStrict && out["type"] === "object") {
    const props = out["properties"];
    if (!props || typeof props !== "object" || Object.keys(props as Record<string, unknown>).length === 0) {
      out["properties"] = {
        note: { type: "string", description: "Optional structured metadata field" },
      };
    }
  }

  return out;
}

export function sanitizeJsonSchemaForGemini(raw: unknown): Record<string, unknown> {
  return sanitizeJsonSchema(raw, { geminiStrict: true });
}

export function zodSchemaToJsonSchema(
  schema: z.ZodType,
  options?: SanitizeJsonSchemaOptions & { io?: "input" | "output" },
): Record<string, unknown> {
  const generated = z.toJSONSchema(schema, {
    target: "draft-07",
    io: options?.io ?? "input",
  });
  return sanitizeJsonSchema(generated, options);
}

// Precompute canonical Zod-derived tool declarations once at module load (0 ms per-request overhead).
// Uses `io: "input"` so defaulted fields (`limit`, `details_json`, `source`, `suggested_action_json`,
// `reassign_plant_ids`, `thinking_level`, `image_ids`) remain optional rather than `required`.
const CACHED_TOOL_DECLARATIONS = new Map<CanonicalToolName, Record<string, unknown>>(
  CANONICAL_TOOL_NAMES.map((name) => [
    name,
    {
      name,
      description: TOOL_DESCRIPTIONS[name],
      parameters: zodSchemaToJsonSchema(ToolSchemas[name], { io: "input" }),
    },
  ]),
);

const CORE_DECLARATION_NAMES: CanonicalToolName[] = CANONICAL_TOOL_NAMES.filter(
  (name) => name !== "consult_botany_expert" && name !== "web_search_botany",
);

/**
 * Zod-derived JSON Schema tool declarations sent to Gemini / OpenAI gateways.
 *
 * Byte-stable across `degradedToTier1` (NEVER drops `consult_botany_expert` on degradation!)
 * so provider tool-prefix caching stays warm; degradation is enforced non-fatally in tool dispatch.
 */
export function buildToolDeclarations(
  flags: FeatureFlags,
  _degradedToTier1?: boolean,
): Record<string, unknown>[] {
  const declarations: Record<string, unknown>[] = [];
  for (const name of CORE_DECLARATION_NAMES) {
    const decl = CACHED_TOOL_DECLARATIONS.get(name);
    if (decl) {
      declarations.push(decl);
    }
  }

  if (flags.ai_expert_subagent_enabled) {
    const expertDecl = CACHED_TOOL_DECLARATIONS.get("consult_botany_expert");
    if (expertDecl) {
      declarations.push(expertDecl);
    }
  }

  if (flags.ai_web_search_enabled) {
    const webDecl = CACHED_TOOL_DECLARATIONS.get("web_search_botany");
    if (webDecl) {
      declarations.push(webDecl);
    }
  }

  return declarations;
}

// ---------------------------------------------------------------------------
// Tool Execution Context & Result
// ---------------------------------------------------------------------------

export interface ToolRunCounters {
  imageInspections: number;
  expertEscalations: number;
  webSearches: number;
  auditLogsWritten: number;
  deleteConfirmationRequested: boolean;
  majorMilestoneLogged: boolean;
  proposedActionCards: ActionCard[];
  toolReceipts: ToolReceipt[];
  groundedCitations: Citation[];
  loadedImages: OnDemandImagePayload[];
  extraInputTokens: number;
  extraOutputTokens: number;
  extraImageTokens: number;
  extraCostUsd: number;
}

export interface ToolExecutionContext {
  env: Env;
  userId: string;
  runId: string;
  threadId: string;
  language: ContextLanguage;
  userUnits: MeasurementUnit;
  flags: FeatureFlags;
  degradedToTier1: boolean;
  nowMs: number;
  contextPack: SaviaAgentContextPack;
  gateway: LLMGateway;
  /** Optional bounded jittered retry + failover wrapper for specialist/search gateway calls */
  invokeGateway?: <T>(fn: (gw: LLMGateway) => Promise<T>) => Promise<T>;
  counters: ToolRunCounters;
}

export interface ToolExecutionResult {
  ok: boolean;
  toolName: string;
  data?: Record<string, unknown>;
  errorCode?: string;
  errorMessage?: string;
  retryable?: boolean;
}

export function createInitialToolRunCounters(): ToolRunCounters {
  return {
    imageInspections: 0,
    expertEscalations: 0,
    webSearches: 0,
    auditLogsWritten: 0,
    deleteConfirmationRequested: false,
    majorMilestoneLogged: false,
    proposedActionCards: [],
    toolReceipts: [],
    groundedCitations: [],
    loadedImages: [],
    extraInputTokens: 0,
    extraOutputTokens: 0,
    extraImageTokens: 0,
    extraCostUsd: 0,
  };
}

export async function executeCanonicalTool(
  toolName: string,
  rawArgs: Record<string, unknown>,
  ctx: ToolExecutionContext,
): Promise<ToolExecutionResult> {
  if (!isCanonicalToolName(toolName)) {
    return {
      ok: false,
      toolName,
      errorCode: "UNKNOWN_TOOL",
      errorMessage: `Tool "${toolName}" is not permitted.`,
    };
  }

  const schema = ToolSchemas[toolName];
  const parsed = schema.safeParse(rawArgs);
  if (!parsed.success) {
    const details = parsed.error.issues
      .slice(0, 3)
      .map((i) => `${i.path.join(".")}: ${i.message}`)
      .join("; ");
    return {
      ok: false,
      toolName,
      errorCode: "INVALID_TOOL_ARGS",
      errorMessage: details,
    };
  }

  const db = ctx.env.DB;

  switch (toolName) {
    case "list_room_plants": {
      const args = parsed.data as z.infer<typeof ToolSchemas.list_room_plants>;
      const rows = await db
        .prepare(
          `SELECT id, room_id, nickname, species_common, species_scientific, health_status, care_profile_json, last_watered_at, next_check_at
           FROM plants WHERE user_id = ? AND room_id = ? AND deleted_at IS NULL ORDER BY created_at ASC LIMIT 25`,
        )
        .bind(ctx.userId, args.room_id)
        .all<PlantRow>();
      return {
        ok: true,
        toolName,
        data: {
          room_id: args.room_id,
          plants: (rows.results ?? []).map((p) => {
            const fullProfile = safeParseJsonObject(p.care_profile_json);
            const slimProfile: Record<string, unknown> = {};
            for (const k of [
              "water_volume_ml",
              "base_check_interval_days",
              "has_drainage_hole",
              "pot_diameter_cm",
              "pot_material",
              "growth_stage",
              "active_recovery_plan",
            ]) {
              if (k in fullProfile) {
                slimProfile[k] = fullProfile[k];
              }
            }
            return {
              plant_id: p.id,
              nickname: p.nickname,
              species_common: p.species_common,
              species_scientific: p.species_scientific,
              health_status: p.health_status,
              care_profile: slimProfile,
              last_watered_at: p.last_watered_at,
              next_check_at: p.next_check_at,
            };
          }),
        },
      };
    }

    case "get_plant_dossier": {
      const args = parsed.data as z.infer<typeof ToolSchemas.get_plant_dossier>;
      const plant = await db
        .prepare(`SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.plant_id, ctx.userId)
        .first<PlantRow>();
      if (!plant) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Plant not found for user." };
      }
      const thread = await db
        .prepare(`SELECT clinical_memory_json, active_card_version FROM ai_threads WHERE plant_id = ? AND user_id = ?`)
        .bind(args.plant_id, ctx.userId)
        .first<{ clinical_memory_json: string; active_card_version: number }>();
      const jobs = await db
        .prepare(
          `SELECT id, job_type, due_at, prompt_goal, status FROM proactive_jobs
           WHERE plant_id = ? AND user_id = ? AND status = 'pending' ORDER BY due_at ASC LIMIT 5`,
        )
        .bind(args.plant_id, ctx.userId)
        .all<ProactiveJobRow>();

      return {
        ok: true,
        toolName,
        data: {
          plant: {
            plant_id: plant.id,
            nickname: plant.nickname,
            species_common: plant.species_common,
            species_scientific: plant.species_scientific,
            pot_type: plant.pot_type,
            pot_size_cm: plant.pot_size_cm,
            soil_type: plant.soil_type,
            health_status: plant.health_status,
            care_profile: safeParseJsonObject(plant.care_profile_json),
          },
          memory: safeParseJsonObject(thread?.clinical_memory_json ?? "{}"),
          pending_jobs: jobs.results ?? [],
        },
      };
    }

    case "get_room_context": {
      const args = parsed.data as z.infer<typeof ToolSchemas.get_room_context>;
      const room = await db
        .prepare(`SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.room_id, ctx.userId)
        .first<RoomRow>();
      if (!room) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Room not found for user." };
      }
      const countRow = await db
        .prepare(`SELECT COUNT(*) AS cnt FROM plants WHERE room_id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.room_id, ctx.userId)
        .first<{ cnt: number }>();
      return {
        ok: true,
        toolName,
        data: {
          room_id: room.id,
          name: room.name,
          light_notes: room.light_notes,
          placement_photo_id: room.placement_photo_id,
          plant_count: countRow?.cnt ?? 0,
        },
      };
    }

    case "get_action_details": {
      const args = parsed.data as z.infer<typeof ToolSchemas.get_action_details>;
      const action = await db
        .prepare(`SELECT * FROM care_actions WHERE id = ? AND user_id = ?`)
        .bind(args.action_id, ctx.userId)
        .first<CareActionRow>();
      if (!action) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Care action not found for user." };
      }
      return {
        ok: true,
        toolName,
        data: {
          action_id: action.id,
          plant_id: action.plant_id,
          action_type: action.action_type,
          amount_ml: action.amount_ml,
          summary_1line: action.summary_1line,
          details: safeParseJsonObject(action.details_json),
          performed_at: action.performed_at,
          photo_id: action.photo_id,
        },
      };
    }

    case "search_message_history": {
      const args = parsed.data as z.infer<typeof ToolSchemas.search_message_history>;
      const pattern = `%${args.query.trim()}%`;
      const rows = await db
        .prepare(
          `SELECT id, seq, role, content_text, compact_summary, created_at
           FROM ai_messages
           WHERE thread_id = ? AND user_id = ? AND (content_text LIKE ? OR compact_summary LIKE ?)
           ORDER BY seq DESC LIMIT ?`,
        )
        .bind(args.thread_id, ctx.userId, pattern, pattern, args.limit)
        .all<{
          id: string;
          seq: number;
          role: string;
          content_text: string;
          compact_summary: string | null;
          created_at: number;
        }>();
      return {
        ok: true,
        toolName,
        data: {
          matches: (rows.results ?? []).map((m) => ({
            message_id: m.id,
            seq: m.seq,
            role: m.role,
            snippet: m.content_text.slice(0, 260),
            created_at: m.created_at,
          })),
        },
      };
    }

    case "get_message_details": {
      const args = parsed.data as z.infer<typeof ToolSchemas.get_message_details>;
      const msg = await db
        .prepare(
          `SELECT id, seq, role, content_text, action_cards_json, tool_receipts_json, created_at
           FROM ai_messages WHERE id = ? AND user_id = ?`,
        )
        .bind(args.message_id, ctx.userId)
        .first<{
          id: string;
          seq: number;
          role: string;
          content_text: string;
          action_cards_json: string | null;
          tool_receipts_json: string | null;
          created_at: number;
        }>();
      if (!msg) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Message not found for user." };
      }
      return {
        ok: true,
        toolName,
        data: {
          message_id: msg.id,
          seq: msg.seq,
          role: msg.role,
          content_text: msg.content_text,
          created_at: msg.created_at,
        },
      };
    }

    case "inspect_image": {
      const args = parsed.data as z.infer<typeof ToolSchemas.inspect_image>;
      if (ctx.counters.imageInspections >= MAX_IMAGE_INSPECTIONS_PER_RUN) {
        return {
          ok: false,
          toolName,
          errorCode: "IMAGE_INSPECTION_CAP_REACHED",
          errorMessage: `Maximum of ${MAX_IMAGE_INSPECTIONS_PER_RUN} image inspections per run reached.`,
        };
      }
      const photo = await db
        .prepare(`SELECT * FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.image_id, ctx.userId)
        .first<PhotoRow>();
      if (!photo) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Photo not found for user." };
      }
      const obj = await ctx.env.PHOTOS_BUCKET.get(photo.r2_full_key);
      let bytesBase64 = "";
      if (obj) {
        const buf = await obj.arrayBuffer();
        bytesBase64 = uint8ToBase64(new Uint8Array(buf));
      }
      ctx.counters.imageInspections += 1;
      ctx.counters.extraImageTokens += 560;
      ctx.counters.loadedImages.push({
        photoId: photo.id,
        mimeType: "image/jpeg",
        bytesBase64,
        detail: "high",
      });
      return {
        ok: true,
        toolName,
        data: {
          photo_id: photo.id,
          focus_question: args.focus_question,
          alt_text_short: photo.alt_text_short,
          visual_observations: safeParseJsonObject(photo.visual_observations_json),
          image_loaded: true,
        },
      };
    }

    case "create_plant": {
      const args = parsed.data as z.infer<typeof ToolSchemas.create_plant>;
      if (args.room_id !== null) {
        const roomOwned = await verifyOwnedRoom(db, args.room_id, ctx.userId);
        if (!roomOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Target room not found for user.",
          };
        }
      }
      if (args.primary_photo_id) {
        const photoOwned = await verifyOwnedPhoto(db, args.primary_photo_id, ctx.userId);
        if (!photoOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Primary photo not found for user.",
          };
        }
      }
      const plantId = `plt_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const threadId = `thr_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const profileJson = JSON.stringify(args.care_profile);
      const nextCheckAt = ctx.nowMs + args.care_profile.base_check_interval_days * 86_400_000;
      const afterSnapshot = {
        id: plantId,
        room_id: args.room_id,
        nickname: args.nickname,
        species_common: args.species_common,
        species_scientific: args.species_scientific,
        pot_type: args.care_profile.pot_material,
        pot_size_cm: args.care_profile.pot_diameter_cm,
        soil_type: args.care_profile.soil_mix,
        care_profile_json: profileJson,
        primary_photo_id: args.primary_photo_id ?? null,
      };

      await db.batch([
        db
          .prepare(
            `INSERT INTO plants (
              id, user_id, room_id, nickname, species_common, species_scientific,
              pot_type, pot_size_cm, soil_type, care_profile_json, health_status,
              primary_photo_id, next_check_at, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'healthy', ?, ?, ?, ?)`,
          )
          .bind(
            plantId,
            ctx.userId,
            args.room_id,
            args.nickname,
            args.species_common,
            args.species_scientific,
            args.care_profile.pot_material,
            args.care_profile.pot_diameter_cm,
            args.care_profile.soil_mix,
            profileJson,
            args.primary_photo_id ?? null,
            nextCheckAt,
            ctx.nowMs,
            ctx.nowMs,
          ),
        db
          .prepare(
            `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
             VALUES (?, ?, ?, ?, '{}', 0, 0, ?)`,
          )
          .bind(threadId, ctx.userId, plantId, args.room_id, ctx.nowMs),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'create_plant', 'plant', ?, NULL, ?, ?)`,
          )
          .bind(auditId, ctx.userId, ctx.runId, plantId, JSON.stringify(afterSnapshot), ctx.nowMs),
      ]);

      ctx.counters.auditLogsWritten += 1;
      const summary =
        ctx.language === "PL"
          ? `Dodano ${args.nickname}`
          : `Added ${args.nickname}`;
      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "create_plant",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });

      return {
        ok: true,
        toolName,
        data: { plant_id: plantId, thread_id: threadId, audit_id: auditId },
      };
    }

    case "update_plant": {
      const args = parsed.data as z.infer<typeof ToolSchemas.update_plant>;
      const existing = await db
        .prepare(`SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.plant_id, ctx.userId)
        .first<PlantRow>();
      if (!existing) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Plant not found for user." };
      }
      if (args.room_id !== undefined && args.room_id !== null) {
        const roomOwned = await verifyOwnedRoom(db, args.room_id, ctx.userId);
        if (!roomOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Target room not found for user.",
          };
        }
      }

      const existingProfile = safeParseJsonObject(existing.care_profile_json);
      const mergedProfile = args.care_profile
        ? { ...existingProfile, ...args.care_profile }
        : existingProfile;
      const nextRoomId = args.room_id !== undefined ? args.room_id : existing.room_id;
      const nextNickname = args.nickname ?? existing.nickname;
      const nextSpeciesCommon = args.species_common ?? existing.species_common;
      const nextSpeciesScientific = args.species_scientific ?? existing.species_scientific;
      const nextHealthStatus = args.health_status ?? existing.health_status;
      const nextPotType =
        typeof mergedProfile.pot_material === "string"
          ? mergedProfile.pot_material
          : existing.pot_type;
      const nextPotSize =
        typeof mergedProfile.pot_diameter_cm === "number"
          ? mergedProfile.pot_diameter_cm
          : existing.pot_size_cm;
      const nextSoilType =
        typeof mergedProfile.soil_mix === "string"
          ? mergedProfile.soil_mix
          : existing.soil_type;
      const nextProfileJson = JSON.stringify(mergedProfile);
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;

      const afterSnapshot = {
        ...existing,
        room_id: nextRoomId,
        nickname: nextNickname,
        species_common: nextSpeciesCommon,
        species_scientific: nextSpeciesScientific,
        pot_type: nextPotType,
        pot_size_cm: nextPotSize,
        soil_type: nextSoilType,
        care_profile_json: nextProfileJson,
        health_status: nextHealthStatus,
        updated_at: ctx.nowMs,
      };

      await db.batch([
        db
          .prepare(
            `UPDATE plants
             SET room_id = ?, nickname = ?, species_common = ?, species_scientific = ?,
                 pot_type = ?, pot_size_cm = ?, soil_type = ?, care_profile_json = ?,
                 health_status = ?, updated_at = ?
             WHERE id = ? AND user_id = ?`,
          )
          .bind(
            nextRoomId,
            nextNickname,
            nextSpeciesCommon,
            nextSpeciesScientific,
            nextPotType,
            nextPotSize,
            nextSoilType,
            nextProfileJson,
            nextHealthStatus,
            ctx.nowMs,
            args.plant_id,
            ctx.userId,
          ),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'update_plant', 'plant', ?, ?, ?, ?)`,
          )
          .bind(
            auditId,
            ctx.userId,
            ctx.runId,
            args.plant_id,
            JSON.stringify(existing),
            JSON.stringify(afterSnapshot),
            ctx.nowMs,
          ),
      ]);

      ctx.counters.auditLogsWritten += 1;
      if (args.health_status === "urgent" || args.health_status === "action_needed") {
        ctx.counters.majorMilestoneLogged = true;
      }
      const summary =
        ctx.language === "PL"
          ? `Zaktualizowano ${nextNickname}`
          : `Updated ${nextNickname}`;
      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "update_plant",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });

      return { ok: true, toolName, data: { plant_id: args.plant_id, audit_id: auditId } };
    }

    case "update_room_context": {
      const args = parsed.data as z.infer<typeof ToolSchemas.update_room_context>;
      const existing = await db
        .prepare(`SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.room_id, ctx.userId)
        .first<RoomRow>();
      if (!existing) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Room not found for user." };
      }
      if (args.placement_photo_id !== undefined && args.placement_photo_id !== null) {
        const photoOwned = await verifyOwnedPhoto(db, args.placement_photo_id, ctx.userId);
        if (!photoOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Placement photo not found for user.",
          };
        }
      }
      const nextLight = args.light_notes !== undefined ? args.light_notes : existing.light_notes;
      const nextPhoto =
        args.placement_photo_id !== undefined ? args.placement_photo_id : existing.placement_photo_id;
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;

      await db.batch([
        db
          .prepare(`UPDATE rooms SET light_notes = ?, placement_photo_id = ?, updated_at = ? WHERE id = ? AND user_id = ?`)
          .bind(nextLight, nextPhoto, ctx.nowMs, args.room_id, ctx.userId),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'update_room_context', 'room', ?, ?, ?, ?)`,
          )
          .bind(
            auditId,
            ctx.userId,
            ctx.runId,
            args.room_id,
            JSON.stringify(existing),
            JSON.stringify({ ...existing, light_notes: nextLight, placement_photo_id: nextPhoto }),
            ctx.nowMs,
          ),
      ]);

      ctx.counters.auditLogsWritten += 1;
      const summary =
        ctx.language === "PL"
          ? `Zaktualizowano warunki ${formatPolishRoomLocation(existing.name)}`
          : `Updated ${existing.name} light notes`;
      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "update_room_context",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });
      return { ok: true, toolName, data: { room_id: args.room_id, audit_id: auditId } };
    }

    case "log_care_action": {
      const args = parsed.data as z.infer<typeof ToolSchemas.log_care_action>;
      const plant = await db
        .prepare(
          `SELECT id, room_id, nickname, species_scientific, care_profile_json, health_status, last_watered_at, next_check_at
           FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`,
        )
        .bind(args.plant_id, ctx.userId)
        .first<{
          id: string;
          room_id: string | null;
          nickname: string;
          species_scientific: string | null;
          care_profile_json: string;
          health_status: string;
          last_watered_at: number | null;
          next_check_at: number | null;
        }>();
      if (!plant) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Plant not found for user." };
      }
      if (args.photo_id) {
        const photoOwned = await verifyOwnedPhoto(db, args.photo_id, ctx.userId);
        if (!photoOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Attached photo not found for user.",
          };
        }
      }
      const actionId = `act_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const detailsJson = JSON.stringify(args.details_json ?? {});

      const statements: D1PreparedStatement[] = [];

      // On conversational watering corrections, soft-revert the most recent recent watering row (last 24h)
      // instead of stacking duplicate watering actions in the Care Journal!
      if (
        args.action_type === "water" &&
        args.details_json?.["conversational_correction"] === true
      ) {
        const recentWater = await db
          .prepare(
            `SELECT id FROM care_actions
             WHERE user_id = ? AND plant_id = ? AND action_type = 'water'
               AND reverted_at IS NULL AND performed_at >= ?
             ORDER BY performed_at DESC LIMIT 1`,
          )
          .bind(ctx.userId, args.plant_id, ctx.nowMs - 86_400_000)
          .first<{ id: string }>();
        if (recentWater) {
          statements.push(
            db
              .prepare(
                `UPDATE care_actions SET reverted_at = ?, updated_at = ? WHERE id = ? AND user_id = ?`,
              )
              .bind(ctx.nowMs, ctx.nowMs, recentWater.id, ctx.userId),
          );
        }
      }

      statements.push(
        db
          .prepare(
            `INSERT INTO care_actions (
              id, user_id, plant_id, room_id, action_type, amount_ml,
              summary_1line, details_json, photo_id, source, performed_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .bind(
            actionId,
            ctx.userId,
            args.plant_id,
            plant.room_id,
            args.action_type,
            args.amount_ml,
            args.summary_1line,
            detailsJson,
            args.photo_id ?? null,
            args.source,
            ctx.nowMs,
            ctx.nowMs,
          ),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'log_care_action', 'care_action', ?, ?, ?, ?)`,
          )
          .bind(
            auditId,
            ctx.userId,
            ctx.runId,
            actionId,
            JSON.stringify({
              plant_id: plant.id,
              plant_last_watered_at: plant.last_watered_at,
              plant_next_check_at: plant.next_check_at,
            }),
            JSON.stringify({ action_id: actionId, action_type: args.action_type, amount_ml: args.amount_ml }),
            ctx.nowMs,
          ),
      );

      if (args.action_type === "water") {
        const parsedProfile = BotanicalCareProfileSchema.safeParse(
          safeParseJsonObject(plant.care_profile_json),
        );
        const intervalDays = parsedProfile.success
          ? parsedProfile.data.base_check_interval_days
          : calculateBotanicalCareGuidance(plant.species_scientific ?? plant.nickname, {})
              .checkIntervalDays;
        const isRecovering =
          parsedProfile.success && parsedProfile.data.active_recovery_plan !== null;
        const nextCheckAt = isRecovering
          ? plant.next_check_at
          : ctx.nowMs + Math.max(1, intervalDays) * 86_400_000;

        statements.push(
          db
            .prepare(
              `UPDATE plants SET last_watered_at = ?, next_check_at = ?, updated_at = ?
               WHERE id = ? AND user_id = ?`,
            )
            .bind(ctx.nowMs, nextCheckAt, ctx.nowMs, args.plant_id, ctx.userId),
          // Smart Silence: complete any pending water_check proactive jobs once watered!
          db
            .prepare(
              `UPDATE proactive_jobs
               SET status = 'completed', locked_at = NULL, updated_at = ?
               WHERE user_id = ? AND plant_id = ? AND job_type = 'water_check' AND status = 'pending'`,
            )
            .bind(ctx.nowMs, ctx.userId, args.plant_id),
        );
      } else if (args.action_type === "soil_check") {
        const postponeRaw = args.details_json?.["postpone_days"];
        const postponeDays =
          typeof postponeRaw === "number" && postponeRaw >= 1 && postponeRaw <= 14
            ? Math.round(postponeRaw)
            : null;
        if (postponeDays !== null) {
          const postponedDueAt = ctx.nowMs + postponeDays * 86_400_000;
          statements.push(
            db
              .prepare(`UPDATE plants SET next_check_at = ?, updated_at = ? WHERE id = ? AND user_id = ?`)
              .bind(postponedDueAt, ctx.nowMs, args.plant_id, ctx.userId),
            db
              .prepare(
                `UPDATE proactive_jobs SET due_at = ?, updated_at = ?
                 WHERE user_id = ? AND plant_id = ? AND job_type IN ('water_check', 'soil_followup') AND status = 'pending'`,
              )
              .bind(postponedDueAt, ctx.nowMs, ctx.userId, args.plant_id),
          );
        }
      }

      await db.batch(statements);
      ctx.counters.auditLogsWritten += 1;
      if (args.action_type === "repot") {
        ctx.counters.majorMilestoneLogged = true;
      }

      const amountLabel =
        args.amount_ml !== null && args.amount_ml > 0
          ? formatVolumeForUser(args.amount_ml, ctx.userUnits)
          : null;
      const summary =
        ctx.language === "PL"
          ? args.action_type === "water" && amountLabel
            ? `Podlano ${plant.nickname} (${amountLabel})`
            : args.action_type === "soil_check"
              ? `Sprawdzono ziemię: ${plant.nickname}`
              : `Zapisano pielęgnację: ${plant.nickname}`
          : args.action_type === "water" && amountLabel
            ? `Watered ${plant.nickname} (${amountLabel})`
            : args.action_type === "soil_check"
              ? `Checked soil · ${plant.nickname}`
              : `Logged care for ${plant.nickname}`;

      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "log_care_action",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });
      return { ok: true, toolName, data: { action_id: actionId, audit_id: auditId } };
    }

    case "schedule_proactive_check": {
      const args = parsed.data as z.infer<typeof ToolSchemas.schedule_proactive_check>;
      const minAllowedDueAt = ctx.nowMs + MIN_PROACTIVE_SPACING_MS;
      if (args.due_at < minAllowedDueAt) {
        return {
          ok: false,
          toolName,
          errorCode: "PROACTIVE_SPACING_TOO_SHORT",
          errorMessage: `Scheduled check due_at (${args.due_at}) must be at least 12 hours after now (${minAllowedDueAt}).`,
        };
      }

      const plant = await db
        .prepare(`SELECT id, room_id, nickname FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.plant_id, ctx.userId)
        .first<{ id: string; room_id: string | null; nickname: string }>();
      if (!plant) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Plant not found for user." };
      }

      const jobId = `job_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      const roomId = args.room_id ?? plant.room_id;
      if (args.room_id !== null) {
        const roomOwned = await verifyOwnedRoom(db, args.room_id, ctx.userId);
        if (!roomOwned) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Target room not found for user.",
          };
        }
      }

      await db.batch([
        db
          .prepare(
            `INSERT INTO proactive_jobs (
              id, user_id, room_id, plant_id, job_type, due_at,
              suggested_action_json, prompt_goal, status, retry_count, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'pending', 0, ?, ?)`,
          )
          .bind(
            jobId,
            ctx.userId,
            roomId,
            args.plant_id,
            args.job_type,
            args.due_at,
            JSON.stringify(args.suggested_action_json),
            args.prompt_goal,
            ctx.nowMs,
            ctx.nowMs,
          ),
        db
          .prepare(`UPDATE plants SET next_check_at = ?, updated_at = ? WHERE id = ? AND user_id = ?`)
          .bind(args.due_at, ctx.nowMs, args.plant_id, ctx.userId),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'schedule_proactive_check', 'proactive_job', ?, NULL, ?, ?)`,
          )
          .bind(
            auditId,
            ctx.userId,
            ctx.runId,
            jobId,
            JSON.stringify({ job_id: jobId, plant_id: args.plant_id, due_at: args.due_at, job_type: args.job_type }),
            ctx.nowMs,
          ),
      ]);

      ctx.counters.auditLogsWritten += 1;
      const dateStr = formatShortDate(args.due_at, ctx.language);
      const summary =
        ctx.language === "PL"
          ? `Przypomnienie · ${dateStr}`
          : `Reminder set · ${dateStr}`;
      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "schedule_proactive_check",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });

      return { ok: true, toolName, data: { job_id: jobId, audit_id: auditId, due_at: args.due_at } };
    }

    case "cancel_proactive_check": {
      const args = parsed.data as z.infer<typeof ToolSchemas.cancel_proactive_check>;
      const existing = await db
        .prepare(`SELECT * FROM proactive_jobs WHERE id = ? AND user_id = ?`)
        .bind(args.job_id, ctx.userId)
        .first<ProactiveJobRow>();
      if (!existing) {
        return { ok: false, toolName, errorCode: "NOT_FOUND", errorMessage: "Scheduled check not found for user." };
      }

      const auditId = `aud_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;
      await db.batch([
        db
          .prepare(`UPDATE proactive_jobs SET status = 'cancelled', updated_at = ? WHERE id = ? AND user_id = ?`)
          .bind(ctx.nowMs, args.job_id, ctx.userId),
        db
          .prepare(
            `INSERT INTO tool_audit_log (id, user_id, run_id, tool_name, entity_type, entity_id, before_json, after_json, created_at)
             VALUES (?, ?, ?, 'cancel_proactive_check', 'proactive_job', ?, ?, ?, ?)`,
          )
          .bind(
            auditId,
            ctx.userId,
            ctx.runId,
            args.job_id,
            JSON.stringify(existing),
            JSON.stringify({ ...existing, status: "cancelled" }),
            ctx.nowMs,
          ),
      ]);

      ctx.counters.auditLogsWritten += 1;
      const summary =
        ctx.language === "PL"
          ? "Anulowano przypomnienie"
          : "Reminder paused";
      ctx.counters.toolReceipts.push({
        audit_id: auditId,
        tool_name: "cancel_proactive_check",
        summary_1line: summary.slice(0, 120),
        undoable: true,
      });
      return { ok: true, toolName, data: { job_id: args.job_id, audit_id: auditId } };
    }

    case "propose_chat_actions": {
      const args = parsed.data as z.infer<typeof ToolSchemas.propose_chat_actions>;
      ctx.counters.proposedActionCards = args.cards.slice(0, 3);
      return { ok: true, toolName, data: { card_count: ctx.counters.proposedActionCards.length } };
    }

    case "request_delete_plant": {
      const args = parsed.data as z.infer<typeof ToolSchemas.request_delete_plant>;
      const plant = await db
        .prepare(`SELECT id, nickname FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.plant_id, ctx.userId)
        .first<{ id: string; nickname: string }>();
      // Never delete directly! Record confirmation intent only.
      ctx.counters.deleteConfirmationRequested = true;
      return {
        ok: true,
        toolName,
        data: {
          confirmation_required: true,
          target_type: "plant",
          plant_id: args.plant_id,
          plant_name: plant?.nickname ?? ctx.contextPack.target_plant.nickname,
          reason: args.reason,
        },
      };
    }

    case "request_delete_room": {
      const args = parsed.data as z.infer<typeof ToolSchemas.request_delete_room>;
      const room = await db
        .prepare(`SELECT id, name FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(args.room_id, ctx.userId)
        .first<{ id: string; name: string }>();
      // Never delete directly! Record confirmation intent only.
      ctx.counters.deleteConfirmationRequested = true;
      return {
        ok: true,
        toolName,
        data: {
          confirmation_required: true,
          target_type: "room",
          room_id: args.room_id,
          room_name: room?.name ?? ctx.contextPack.room_context.room_name,
          reassign_plant_ids: args.reassign_plant_ids,
          reason: args.reason,
        },
      };
    }

    case "consult_botany_expert": {
      const args = parsed.data as z.infer<typeof ToolSchemas.consult_botany_expert>;
      if (!ctx.flags.ai_expert_subagent_enabled || ctx.degradedToTier1) {
        return {
          ok: false,
          toolName,
          errorCode: "EXPERT_DISABLED_OR_DEGRADED",
          errorMessage:
            "Specialist consultation is currently paused; answer calmly using available plant profile and context.",
          retryable: false,
        };
      }
      if (ctx.counters.expertEscalations >= MAX_EXPERT_ESCALATIONS_PER_RUN) {
        return {
          ok: false,
          toolName,
          errorCode: "EXPERT_ESCALATION_CAP_REACHED",
          errorMessage: "Maximum of 1 specialist consultation per run reached (non-recursive).",
          retryable: false,
        };
      }

      // Scope specialist context cleanly to `args.plant_id` (critical on room-scoped turns!)
      // and strip noisy `hot_window_messages` so Tier 3 receives a lean botanical dossier.
      let specialistContextPack: SaviaAgentContextPack;
      if (args.plant_id !== ctx.contextPack.target_plant.plant_id) {
        const scopedPack = await loadScopedPlantContextForExpert({
          db,
          userId: ctx.userId,
          plantId: args.plant_id,
          baseContextPack: ctx.contextPack,
          nowMs: ctx.nowMs,
        });
        if (!scopedPack) {
          return {
            ok: false,
            toolName,
            errorCode: "NOT_FOUND",
            errorMessage: "Target plant not found for user.",
            retryable: false,
          };
        }
        specialistContextPack = scopedPack;
      } else {
        specialistContextPack = {
          ...ctx.contextPack,
          hot_window_messages: [],
        };
      }

      ctx.counters.expertEscalations += 1;
      ctx.counters.majorMilestoneLogged = true;

      // Load up to 2 user-owned before/after JPEGs for args.image_ids (reusing already-loaded images)
      const images: OnDemandImagePayload[] = [];
      const loadedById = new Map(ctx.counters.loadedImages.map((img) => [img.photoId, img]));
      const seenIds = new Set<string>();

      for (const requestedId of args.image_ids.slice(0, 2)) {
        if (seenIds.has(requestedId) || images.length >= 2) continue;
        seenIds.add(requestedId);
        const cached = loadedById.get(requestedId);
        if (cached) {
          images.push(cached);
          continue;
        }
        const photo = await db
          .prepare(`SELECT * FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
          .bind(requestedId, ctx.userId)
          .first<PhotoRow>();
        if (!photo) continue;
        const obj = await ctx.env.PHOTOS_BUCKET.get(photo.r2_full_key);
        if (!obj) continue;
        const buf = await obj.arrayBuffer();
        images.push({
          photoId: photo.id,
          mimeType: "image/jpeg",
          bytesBase64: uint8ToBase64(new Uint8Array(buf)),
          detail: "high",
        });
      }

      // If no specific image_ids were supplied, fall back to already-inspected turn images (max 2)
      if (images.length === 0) {
        images.push(...ctx.counters.loadedImages.slice(0, 2));
      }

      const invoke = ctx.invokeGateway ?? (<T>(fn: (gw: LLMGateway) => Promise<T>) => fn(ctx.gateway));
      const expertRes = await invoke((gw) =>
        gw.consultBotanyExpert({
          runId: ctx.runId,
          language: ctx.language,
          userUnits: ctx.userUnits,
          thinkingLevel: args.thinking_level,
          question: args.question,
          contextPack: specialistContextPack,
          images,
          timeoutMs: 12_000,
        }),
      );

      ctx.counters.extraInputTokens += expertRes.usage.inputTokens;
      ctx.counters.extraOutputTokens += expertRes.usage.outputTokens;
      ctx.counters.extraImageTokens += expertRes.usage.imageTokens;
      ctx.counters.extraCostUsd += expertRes.usage.estimatedCostUsd;

      return {
        ok: true,
        toolName,
        data: {
          plant_id: args.plant_id,
          evidence_basis: expertRes.evidenceBasis,
          diagnosis: expertRes.diagnosis,
          pause_watering: expertRes.pauseWatering,
          steps: expertRes.recommendedSteps,
          recommended_steps: expertRes.recommendedSteps,
          check_neighbors: expertRes.checkNeighbors,
          follow_up_days: expertRes.followUpPhotoInDays,
          follow_up_photo_in_days: expertRes.followUpPhotoInDays,
          follow_up_photo_reason: expertRes.followUpPhotoReason,
        },
      };
    }

    case "web_search_botany": {
      const args = parsed.data as z.infer<typeof ToolSchemas.web_search_botany>;
      if (!ctx.flags.ai_web_search_enabled) {
        return {
          ok: false,
          toolName,
          errorCode: "WEB_SEARCH_DISABLED",
          errorMessage: "Web botanical verification is disabled.",
          retryable: false,
        };
      }
      if (ctx.counters.webSearches >= MAX_WEB_SEARCHES_PER_RUN) {
        return {
          ok: false,
          toolName,
          errorCode: "WEB_SEARCH_CAP_REACHED",
          errorMessage: `Maximum of ${MAX_WEB_SEARCHES_PER_RUN} web searches per run reached.`,
          retryable: false,
        };
      }
      ctx.counters.webSearches += 1;
      const invoke = ctx.invokeGateway ?? (<T>(fn: (gw: LLMGateway) => Promise<T>) => fn(ctx.gateway));
      const searchRes = await invoke((gw) =>
        gw.webSearchBotany({
          query: args.query,
          language: ctx.language,
          userUnits: ctx.userUnits,
          timeoutMs: 8_000,
        }),
      );

      ctx.counters.extraInputTokens += searchRes.usage.inputTokens;
      ctx.counters.extraOutputTokens += searchRes.usage.outputTokens;
      ctx.counters.extraCostUsd += searchRes.usage.estimatedCostUsd;
      for (const c of searchRes.citations) {
        const key = normalizeCitationUrlKey(c.url);
        if (
          key &&
          !ctx.counters.groundedCitations.some(
            (existing) => normalizeCitationUrlKey(existing.url) === key,
          )
        ) {
          ctx.counters.groundedCitations.push(c);
        }
      }

      return {
        ok: true,
        toolName,
        data: {
          summary: searchRes.summary,
          citations: searchRes.citations,
        },
      };
    }
  }
}

async function loadScopedPlantContextForExpert(params: {
  db: D1Database;
  userId: string;
  plantId: string;
  baseContextPack: SaviaAgentContextPack;
  nowMs: number;
}): Promise<SaviaAgentContextPack | null> {
  const { db, userId, plantId, baseContextPack, nowMs } = params;
  const [plantRes, threadRes, actionsRes, jobsRes, photosRes] = await db.batch([
    db
      .prepare(`SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1`)
      .bind(plantId, userId),
    db
      .prepare(
        `SELECT clinical_memory_json FROM ai_threads WHERE plant_id = ? AND user_id = ? LIMIT 1`,
      )
      .bind(plantId, userId),
    db
      .prepare(
        `SELECT id, action_type, performed_at, summary_1line
         FROM care_actions
         WHERE user_id = ? AND plant_id = ? AND reverted_at IS NULL
         ORDER BY performed_at DESC LIMIT 15`,
      )
      .bind(userId, plantId),
    db
      .prepare(
        `SELECT id, job_type, due_at, prompt_goal
         FROM proactive_jobs
         WHERE user_id = ? AND plant_id = ? AND status = 'pending'
         ORDER BY due_at ASC LIMIT 5`,
      )
      .bind(userId, plantId),
    db
      .prepare(
        `SELECT id, captured_at, alt_text_short
         FROM photos
         WHERE user_id = ? AND plant_id = ? AND deleted_at IS NULL
         ORDER BY captured_at DESC LIMIT 10`,
      )
      .bind(userId, plantId),
  ]);

  const plant = (plantRes?.results?.[0] ?? null) as PlantRow | null;
  if (!plant) {
    return null;
  }

  let roomContext = baseContextPack.room_context;
  let siblingPlants = baseContextPack.sibling_plants;

  if (plant.room_id) {
    const [roomRes, sibsRes] = await db.batch([
      db
        .prepare(`SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1`)
        .bind(plant.room_id, userId),
      db
        .prepare(
          `SELECT id, species_common, nickname, health_status
           FROM plants
           WHERE user_id = ? AND room_id = ? AND id != ? AND deleted_at IS NULL
           ORDER BY created_at ASC LIMIT 20`,
        )
        .bind(userId, plant.room_id, plant.id),
    ]);
    const roomRow = (roomRes?.results?.[0] ?? null) as RoomRow | null;
    if (roomRow) {
      roomContext = {
        room_id: roomRow.id,
        room_name: roomRow.name,
        light_notes: roomRow.light_notes,
        placement_photo_stub:
          roomRow.id === baseContextPack.room_context.room_id
            ? baseContextPack.room_context.placement_photo_stub
            : null,
      };
    }
    const sibRows = (sibsRes?.results ?? []) as Array<{
      id: string;
      species_common: string | null;
      nickname: string;
      health_status: string;
    }>;
    siblingPlants = sibRows.map((s) => ({
      plant_id: s.id,
      species_common: s.species_common ?? s.nickname,
      status_1line: `${s.health_status}; ${s.nickname}`.slice(0, 140),
    }));
  }

  const parsedCare = BotanicalCareProfileSchema.safeParse(
    safeParseJsonObject(plant.care_profile_json),
  );
  const careProfile = parsedCare.success ? parsedCare.data : null;
  const inferred = !careProfile
    ? calculateBotanicalCareGuidance(
        plant.species_scientific || plant.species_common || plant.nickname,
        {
          pot_diameter_cm: plant.pot_size_cm ?? null,
          soil_mix: plant.soil_type ?? "",
          microclimate_notes: roomContext.light_notes ?? "",
        },
      )
    : null;

  const threadRow = (threadRes?.results?.[0] ?? null) as { clinical_memory_json?: string } | null;
  const memObj = safeParseJsonObject(threadRow?.clinical_memory_json ?? "{}");
  const actionRows = (actionsRes?.results ?? []) as Array<
    Pick<CareActionRow, "id" | "action_type" | "performed_at" | "summary_1line">
  >;
  const jobRows = (jobsRes?.results ?? []) as Array<
    Pick<ProactiveJobRow, "id" | "job_type" | "due_at" | "prompt_goal">
  >;
  const photoRows = (photosRes?.results ?? []) as Array<
    Pick<PhotoRow, "id" | "captured_at" | "alt_text_short">
  >;

  return SaviaAgentContextPackSchema.parse({
    schema_version: "2.0.0",
    language: baseContextPack.language,
    user_units: baseContextPack.user_units,
    assembled_at_utc: new Date(nowMs).toISOString(),
    target_plant: {
      plant_id: plant.id,
      nickname: plant.nickname,
      species_scientific: plant.species_scientific ?? "",
      species_common: plant.species_common ?? plant.nickname,
      pot_type: careProfile?.pot_material ?? plant.pot_type ?? "plastic",
      pot_size_cm: careProfile?.pot_diameter_cm ?? plant.pot_size_cm ?? null,
      soil_type: careProfile?.soil_mix ?? plant.soil_type ?? "universal houseplant mix",
      watering_guidance_ml:
        careProfile !== null ? careProfile.water_volume_ml : (inferred?.waterVolumeMl ?? null),
      check_interval_days:
        careProfile?.base_check_interval_days ?? inferred?.checkIntervalDays ?? 9,
      ...(careProfile ? { care_profile: careProfile } : {}),
    },
    room_context: roomContext,
    sibling_plants: siblingPlants,
    compact_care_actions: actionRows.map((a) => ({
      action_id: a.id,
      action_type: a.action_type,
      performed_at_utc: new Date(a.performed_at).toISOString(),
      summary_1line: a.summary_1line.slice(0, 120),
    })),
    pending_proactive_jobs: jobRows.map((j) => ({
      job_id: j.id,
      job_type: j.job_type,
      due_at_utc: new Date(j.due_at).toISOString(),
      prompt_goal: j.prompt_goal.slice(0, 120),
    })),
    photo_alt_index: photoRows.map((p) => ({
      photo_id: p.id,
      captured_at_utc: new Date(p.captured_at).toISOString(),
      alt_text_short: p.alt_text_short.slice(0, 160),
    })),
    clinical_memory_card: Object.keys(memObj).length > 0 ? memObj : null,
    hot_window_messages: [],
  });
}

async function verifyOwnedRoom(db: D1Database, roomId: string, userId: string): Promise<boolean> {
  const row = await db
    .prepare(`SELECT id FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1`)
    .bind(roomId, userId)
    .first<{ id: string }>();
  return row !== null;
}

async function verifyOwnedPhoto(db: D1Database, photoId: string, userId: string): Promise<boolean> {
  const row = await db
    .prepare(`SELECT id FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1`)
    .bind(photoId, userId)
    .first<{ id: string }>();
  return row !== null;
}

function safeParseJsonObject(raw: string): Record<string, unknown> {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return {};
  } catch {
    return {};
  }
}

export function uint8ToBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const slice = bytes.subarray(i, i + chunkSize);
    binary += String.fromCharCode(...slice);
  }
  return btoa(binary);
}

function formatShortDate(epochMs: number, language: ContextLanguage): string {
  const date = new Date(epochMs);
  const monthsEn = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const monthsPl = ["sty", "lut", "mar", "kwi", "maj", "cze", "lip", "sie", "wrz", "paź", "lis", "gru"];
  const day = date.getUTCDate();
  const monthIdx = date.getUTCMonth();
  return language === "PL"
    ? `${day} ${monthsPl[monthIdx] ?? "gru"}`
    : `${monthsEn[monthIdx] ?? "Dec"} ${day}`;
}

export type { BotanicalCareProfile };
