import {
  BotanicalCareProfileSchema,
  SaviaAgentContextPackSchema,
  toContextLanguage,
  type AIMessageRow,
  type AIThreadRow,
  type BotanicalCareProfile,
  type CareActionRow,
  type PhotoRow,
  type PlantRow,
  type ProactiveJobRow,
  type RoomRow,
  type SaviaAgentContextPack,
  type UserRow,
} from "../types";
import { estimateTextTokens } from "./gateway";
import { calculateBotanicalCareGuidance, type PhotoQuality } from "./prompts";

export interface AttachedPhotoContext {
  photoId: string;
  r2FullKey: string;
  altTextShort: string;
  visualObservationsJson: string;
  photoQuality: PhotoQuality;
  width: number;
  height: number;
}

export interface AssembledContextResult {
  contextPack: SaviaAgentContextPack;
  contextPackJson: string;
  estimatedTextTokens: number;
  /** Number of historical image tokens saved by Zero-Image-Replay (~560 tokens/photo) */
  imageTokensSaved: number;
  uncompactedMessageCount: number;
  /** Estimated delta tokens from uncompacted messages since `last_compacted_seq` */
  uncompactedDeltaTokens: number;
  latestMessageSeq: number;
  threadRow: AIThreadRow | null;
  hasExplicitCareProfile: boolean;
  attachedPhotoDetails: AttachedPhotoContext[];
}

export function inferPhotoQualityFromMetadata(
  altTextShort: string,
  visualObservationsJson: string,
  width?: number,
  height?: number,
): PhotoQuality {
  if (width !== undefined && height !== undefined && (width < 120 || height < 120)) {
    return "blurry";
  }
  const obs = parseJsonObject(visualObservationsJson);
  const explicitQuality = obs?.["photo_quality"];
  if (
    explicitQuality === "clear" ||
    explicitQuality === "blurry" ||
    explicitQuality === "dark" ||
    explicitQuality === "too_far"
  ) {
    return explicitQuality;
  }
  const combined = `${altTextShort} ${typeof obs?.["leaf_condition"] === "string" ? obs["leaf_condition"] : ""}`.toLowerCase();
  if (/(?:too far|far away|distant|za daleko|zbyt daleko)/i.test(combined)) {
    return "too_far";
  }
  if (/(?:too dark|low-light|underexposed|very dark|ciemne|za ciemne|niedoświetlon)/i.test(combined)) {
    return "dark";
  }
  if (
    obs?.["is_blurry_or_dark"] === true ||
    /(?:blurry|out of focus|unfocused|motion blur|rozmazan|nieostr)/i.test(combined)
  ) {
    return "blurry";
  }
  return "clear";
}

/**
 * Assemble a compact Zero-Image-Replay Context Pack (`1,200` to `2,450` tokens)
 * using batched D1 queries (stays well below the 50 queries/req Cloudflare Free Tier cap).
 * Historical raw photo bytes are NEVER included here — only `photo_alt_index` stubs.
 * Metadata for newly attached `attachedPhotoIds` (current turn only) is loaded separately.
 */
export async function assembleContextPack(params: {
  db: D1Database;
  user: UserRow;
  threadId: string;
  plantId: string | null;
  roomId: string | null;
  attachedPhotoIds?: string[];
  nowMs: number;
}): Promise<AssembledContextResult> {
  const { db, user, threadId, nowMs } = params;
  const language = toContextLanguage(user.preferred_language);

  // Resolve target plant (or primary room plant if room-scoped) + thread first in 1 batch
  const [threadRes, directPlantRes, directRoomRes] = await db.batch([
    db
      .prepare(`SELECT * FROM ai_threads WHERE id = ? AND user_id = ?`)
      .bind(threadId, user.id),
    params.plantId
      ? db
          .prepare(`SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
          .bind(params.plantId, user.id)
      : db
          .prepare(
            `SELECT * FROM plants WHERE user_id = ? AND (? IS NULL OR room_id = ?) AND deleted_at IS NULL ORDER BY created_at ASC LIMIT 1`,
          )
          .bind(user.id, params.roomId, params.roomId),
    params.roomId
      ? db
          .prepare(`SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
          .bind(params.roomId, user.id)
      : db
          .prepare(`SELECT * FROM rooms WHERE user_id = ? AND deleted_at IS NULL ORDER BY created_at ASC LIMIT 1`)
          .bind(user.id),
  ]);

  const threadRow = (threadRes?.results?.[0] ?? null) as AIThreadRow | null;
  const plantRow = (directPlantRes?.results?.[0] ?? null) as PlantRow | null;
  let roomRow = (directRoomRes?.results?.[0] ?? null) as RoomRow | null;

  const effectivePlantId = plantRow?.id ?? params.plantId ?? threadRow?.plant_id ?? "plt_unknown";
  const effectiveRoomId =
    plantRow?.room_id ?? roomRow?.id ?? params.roomId ?? threadRow?.room_id ?? "room_default";

  // Batch-read room, sibling plants, compact actions, pending proactive jobs, photo alt-text stubs,
  // hot window messages, uncompacted count, and any current-turn attached photos.
  const lastCompactedSeq = threadRow?.last_compacted_seq ?? 0;
  const currentTurnPhotoIds = (params.attachedPhotoIds ?? []).slice(0, 4);

  const batchQueries: D1PreparedStatement[] = [
    db
      .prepare(`SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
      .bind(effectiveRoomId, user.id),
    db
      .prepare(
        `SELECT id, species_common, nickname, health_status, last_watered_at, next_check_at
         FROM plants
         WHERE user_id = ? AND room_id = ? AND id != ? AND deleted_at IS NULL
         ORDER BY created_at ASC LIMIT 20`,
      )
      .bind(user.id, effectiveRoomId, effectivePlantId),
    db
      .prepare(
        `SELECT id, action_type, performed_at, summary_1line
         FROM care_actions
         WHERE user_id = ? AND plant_id = ? AND reverted_at IS NULL
         ORDER BY performed_at DESC LIMIT 15`,
      )
      .bind(user.id, effectivePlantId),
    db
      .prepare(
        `SELECT id, job_type, due_at, prompt_goal
         FROM proactive_jobs
         WHERE user_id = ? AND status = 'pending' AND (plant_id = ? OR room_id = ?)
         ORDER BY due_at ASC LIMIT 5`,
      )
      .bind(user.id, effectivePlantId, effectiveRoomId),
    db
      .prepare(
        `SELECT id, captured_at, alt_text_short
         FROM photos
         WHERE user_id = ? AND plant_id = ? AND deleted_at IS NULL
         ORDER BY captured_at DESC LIMIT 10`,
      )
      .bind(user.id, effectivePlantId),
    db
      .prepare(
        `SELECT id, alt_text_short
         FROM photos
         WHERE user_id = ? AND room_id = ? AND kind = 'room_placement' AND deleted_at IS NULL
         ORDER BY captured_at DESC LIMIT 1`,
      )
      .bind(user.id, effectiveRoomId),
    db
      .prepare(
        `SELECT id, seq, role, created_at, content_text, compact_summary
         FROM ai_messages
         WHERE thread_id = ? AND user_id = ?
         ORDER BY seq DESC LIMIT 6`,
      )
      .bind(threadId, user.id),
    db
      .prepare(
        `SELECT COUNT(*) AS cnt,
                COALESCE(MAX(seq), 0) AS max_seq,
                COALESCE(SUM(LENGTH(COALESCE(compact_summary, content_text))), 0) AS delta_chars
         FROM ai_messages
         WHERE thread_id = ? AND user_id = ? AND seq > ?`,
      )
      .bind(threadId, user.id, lastCompactedSeq),
  ];

  for (const photoId of currentTurnPhotoIds) {
    batchQueries.push(
      db
        .prepare(
          `SELECT id, r2_full_key, alt_text_short, visual_observations_json, width, height
           FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1`,
        )
        .bind(photoId, user.id),
    );
  }

  const batchResults = await db.batch(batchQueries);
  const [
    plantRoomRes,
    siblingsRes,
    actionsRes,
    jobsRes,
    photosRes,
    roomPlacementPhotoRes,
    hotMessagesRes,
    uncompactedCountRes,
    ...attachedPhotoResList
  ] = batchResults;

  const fetchedRoom = (plantRoomRes?.results?.[0] ?? null) as RoomRow | null;
  if (fetchedRoom) {
    roomRow = fetchedRoom;
  }

  const careProfile = parseBotanicalCareProfile(plantRow?.care_profile_json ?? "{}");
  const hasExplicitCareProfile = careProfile !== null;

  // When care_profile_json is empty ('{}'), compute genuine botanical interval instead of hardcoded 7 days!
  const inferredGuidance = !careProfile
    ? calculateBotanicalCareGuidance(
        plantRow?.species_scientific || plantRow?.species_common || plantRow?.nickname || "",
        {
          pot_diameter_cm: plantRow?.pot_size_cm ?? null,
          pot_material: parsePotMaterial(plantRow?.pot_type ?? null),
          soil_mix: plantRow?.soil_type ?? "",
          microclimate_notes: roomRow?.light_notes ?? "",
        },
      )
    : null;

  const siblingRows = (siblingsRes?.results ?? []) as Array<{
    id: string;
    species_common: string | null;
    nickname: string;
    health_status: string;
    last_watered_at: number | null;
  }>;
  const actionRows = (actionsRes?.results ?? []) as Array<
    Pick<CareActionRow, "id" | "action_type" | "performed_at" | "summary_1line">
  >;
  const jobRows = (jobsRes?.results ?? []) as Array<
    Pick<ProactiveJobRow, "id" | "job_type" | "due_at" | "prompt_goal">
  >;
  const photoRows = (photosRes?.results ?? []) as Array<
    Pick<PhotoRow, "id" | "captured_at" | "alt_text_short">
  >;
  const roomPhotoRow = (roomPlacementPhotoRes?.results?.[0] ?? null) as Pick<
    PhotoRow,
    "id" | "alt_text_short"
  > | null;
  const hotRows = ((hotMessagesRes?.results ?? []) as Array<
    Pick<AIMessageRow, "id" | "seq" | "role" | "created_at" | "content_text" | "compact_summary">
  >).reverse();

  const countMeta = (uncompactedCountRes?.results?.[0] ?? {
    cnt: 0,
    max_seq: 0,
    delta_chars: 0,
  }) as {
    cnt: number;
    max_seq: number;
    delta_chars?: number;
  };
  const deltaChars = Number(countMeta.delta_chars ?? 0);
  const uncompactedDeltaTokens = deltaChars > 0 ? Math.ceil(deltaChars / 4) : 0;

  const attachedPhotoDetails: AttachedPhotoContext[] = [];
  for (const res of attachedPhotoResList) {
    const row = (res?.results?.[0] ?? null) as Pick<
      PhotoRow,
      "id" | "r2_full_key" | "alt_text_short" | "visual_observations_json" | "width" | "height"
    > | null;
    if (!row) continue;
    attachedPhotoDetails.push({
      photoId: row.id,
      r2FullKey: row.r2_full_key,
      altTextShort: row.alt_text_short,
      visualObservationsJson: row.visual_observations_json,
      photoQuality: inferPhotoQualityFromMetadata(
        row.alt_text_short,
        row.visual_observations_json,
        row.width,
        row.height,
      ),
      width: row.width,
      height: row.height,
    });
  }

  const clinicalMemory = parseJsonObject(threadRow?.clinical_memory_json ?? null);

  const rawPack: SaviaAgentContextPack = {
    schema_version: "2.0.0",
    language,
    user_units: user.measurement_unit,
    assembled_at_utc: new Date(nowMs).toISOString(),
    target_plant: {
      plant_id: effectivePlantId,
      nickname: plantRow?.nickname ?? (language === "PL" ? "Roślina" : "Plant"),
      species_scientific: plantRow?.species_scientific ?? "",
      species_common: plantRow?.species_common ?? plantRow?.nickname ?? "",
      pot_type: careProfile?.pot_material ?? plantRow?.pot_type ?? "plastic",
      pot_size_cm: careProfile?.pot_diameter_cm ?? plantRow?.pot_size_cm ?? null,
      soil_type: careProfile?.soil_mix ?? plantRow?.soil_type ?? "universal houseplant mix",
      watering_guidance_ml:
        careProfile !== null
          ? careProfile.water_volume_ml
          : (inferredGuidance?.waterVolumeMl ?? null),
      check_interval_days:
        careProfile?.base_check_interval_days ?? inferredGuidance?.checkIntervalDays ?? 9,
      ...(careProfile ? { care_profile: careProfile } : {}),
    },
    room_context: {
      room_id: roomRow?.id ?? effectiveRoomId,
      room_name: roomRow?.name ?? (language === "PL" ? "Salon" : "Living Room"),
      light_notes: roomRow?.light_notes ?? null,
      placement_photo_stub: roomPhotoRow
        ? {
            photo_id: roomPhotoRow.id,
            alt_text_short: roomPhotoRow.alt_text_short.slice(0, 160),
          }
        : null,
    },
    sibling_plants: siblingRows.map((s) => ({
      plant_id: s.id,
      species_common: s.species_common ?? s.nickname,
      status_1line: `${s.health_status}; ${s.nickname}`.slice(0, 140),
    })),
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
    clinical_memory_card: clinicalMemory,
    hot_window_messages: hotRows.map((m) => ({
      message_id: m.id,
      seq: m.seq,
      role: m.role,
      created_at_utc: new Date(m.created_at).toISOString(),
      content_text: m.role === "tool" && m.compact_summary ? m.compact_summary : m.content_text,
    })),
  };

  const contextPack = SaviaAgentContextPackSchema.parse(rawPack);
  const contextPackJson = JSON.stringify(contextPack);
  const estimatedTextTokens = estimateTextTokens(contextPackJson);
  // Count only historical photos NOT loaded in the current turn as Zero-Image-Replay savings
  const attachedSet = new Set(currentTurnPhotoIds);
  const historicalStubCount = contextPack.photo_alt_index.filter(
    (p) => !attachedSet.has(p.photo_id),
  ).length;
  const imageTokensSaved = historicalStubCount * 560;

  return {
    contextPack,
    contextPackJson,
    estimatedTextTokens,
    imageTokensSaved,
    uncompactedMessageCount: countMeta.cnt ?? 0,
    uncompactedDeltaTokens,
    latestMessageSeq: countMeta.max_seq ?? 0,
    threadRow,
    hasExplicitCareProfile,
    attachedPhotoDetails,
  };
}

function parsePotMaterial(
  raw: string | null,
): BotanicalCareProfile["pot_material"] | undefined {
  if (
    raw === "terracotta" ||
    raw === "ceramic_glazed" ||
    raw === "plastic" ||
    raw === "self_watering" ||
    raw === "cachepot" ||
    raw === "other"
  ) {
    return raw;
  }
  return undefined;
}

function parseBotanicalCareProfile(rawJson: string): BotanicalCareProfile | null {
  try {
    const parsed: unknown = JSON.parse(rawJson);
    const validated = BotanicalCareProfileSchema.safeParse(parsed);
    return validated.success ? validated.data : null;
  } catch {
    return null;
  }
}

function parseJsonObject(rawJson: string | null): Record<string, unknown> | null {
  if (!rawJson) return null;
  try {
    const parsed: unknown = JSON.parse(rawJson);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      const obj = parsed as Record<string, unknown>;
      return Object.keys(obj).length > 0 ? obj : null;
    }
    return null;
  } catch {
    return null;
  }
}
