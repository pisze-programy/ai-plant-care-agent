import { generateId } from "../auth/crypto";
import {
  AppError,
  consumerMessage,
  type AIThreadRow,
  type CareActionRow,
  type PlantRow,
  type PreferredLanguage,
  type ProactiveJobRow,
  type RoomRow,
  type ToolAuditLogRow,
  type UserRow,
} from "../types";

export const MAX_R2_DELETE_SUBREQUESTS_PER_HTTP = 40;

export interface SanitizedUser {
  id: string;
  preferred_language: UserRow["preferred_language"];
  measurement_unit: UserRow["measurement_unit"];
  reminder_time: string;
  quiet_hours_start: string;
  quiet_hours_end: string;
  timezone: string;
  has_active_subscription: boolean;
  ai_daily_quota: number;
  created_at: number;
  updated_at: number;
}

export function sanitizeUser(user: UserRow): SanitizedUser {
  return {
    id: user.id,
    preferred_language: user.preferred_language,
    measurement_unit: user.measurement_unit,
    reminder_time: user.reminder_time,
    quiet_hours_start: user.quiet_hours_start,
    quiet_hours_end: user.quiet_hours_end,
    timezone: user.timezone,
    has_active_subscription: Boolean(user.storekit_original_tx_id),
    ai_daily_quota: user.ai_daily_quota,
    created_at: user.created_at,
    updated_at: user.updated_at,
  };
}

export async function findOrCreateThreadForPlant(
  db: D1Database,
  userId: string,
  plantId: string,
  roomId: string | null,
  nowMs: number,
): Promise<AIThreadRow> {
  const existing = await db
    .prepare("SELECT * FROM ai_threads WHERE user_id = ? AND plant_id = ? LIMIT 1")
    .bind(userId, plantId)
    .first<AIThreadRow>();

  if (existing) {
    return existing;
  }

  const threadId = generateId("thr");
  await db
    .prepare(
      `INSERT OR IGNORE INTO ai_threads (
        id, user_id, plant_id, room_id, clinical_memory_json,
        active_card_version, last_compacted_seq, updated_at
      ) VALUES (?, ?, ?, ?, '{}', 0, 0, ?)`,
    )
    .bind(threadId, userId, plantId, roomId, nowMs)
    .run();

  const resolved = await db
    .prepare("SELECT * FROM ai_threads WHERE user_id = ? AND plant_id = ? LIMIT 1")
    .bind(userId, plantId)
    .first<AIThreadRow>();

  if (!resolved) {
    throw new AppError({
      status: 500,
      code: "INTERNAL_ERROR",
      userMessage: "Unable to open this plant conversation right now.",
      internalMessage: `Failed to resolve ai_threads row for plant ${plantId}.`,
    });
  }
  return resolved;
}

export async function findOrCreateThreadForRoom(
  db: D1Database,
  userId: string,
  roomId: string,
  nowMs: number,
): Promise<AIThreadRow> {
  const existing = await db
    .prepare(
      "SELECT * FROM ai_threads WHERE user_id = ? AND room_id = ? AND plant_id IS NULL LIMIT 1",
    )
    .bind(userId, roomId)
    .first<AIThreadRow>();

  if (existing) {
    return existing;
  }

  const threadId = generateId("thr");
  await db
    .prepare(
      `INSERT OR IGNORE INTO ai_threads (
        id, user_id, plant_id, room_id, clinical_memory_json,
        active_card_version, last_compacted_seq, updated_at
      ) VALUES (?, ?, NULL, ?, '{}', 0, 0, ?)`,
    )
    .bind(threadId, userId, roomId, nowMs)
    .run();

  const resolved = await db
    .prepare(
      "SELECT * FROM ai_threads WHERE user_id = ? AND room_id = ? AND plant_id IS NULL LIMIT 1",
    )
    .bind(userId, roomId)
    .first<AIThreadRow>();

  if (!resolved) {
    throw new AppError({
      status: 500,
      code: "INTERNAL_ERROR",
      userMessage: "Unable to open this room conversation right now.",
      internalMessage: `Failed to resolve room-scoped ai_threads row for room ${roomId}.`,
    });
  }
  return resolved;
}

export async function getNextMessageSeq(
  db: D1Database,
  threadId: string,
): Promise<number> {
  const row = await db
    .prepare("SELECT COALESCE(MAX(seq), 0) AS max_seq FROM ai_messages WHERE thread_id = ?")
    .bind(threadId)
    .first<{ max_seq: number }>();

  return Number(row?.max_seq ?? 0) + 1;
}

/**
 * Deletes R2 objects under a prefix using at most `maxSubrequests` R2 API operations
 * (list + bulk delete calls) so Cloudflare Free Tier's 50-subrequest budget is never breached.
 */
export async function purgeR2PrefixBatched(
  bucket: R2Bucket,
  prefix: string,
  maxSubrequests = MAX_R2_DELETE_SUBREQUESTS_PER_HTTP,
): Promise<{ deletedCount: number; subrequestsUsed: number; hasMore: boolean }> {
  let deletedCount = 0;
  let subrequestsUsed = 0;
  let cursor: string | undefined;
  let hasMore = false;

  // Each loop uses up to 2 subrequests: 1 list + 1 batch delete (R2 supports deleting up to 1000 keys/call).
  while (subrequestsUsed + 2 <= maxSubrequests) {
    const listed = await bucket.list({
      prefix,
      limit: 500,
      cursor,
    });
    subrequestsUsed += 1;

    const keys = listed.objects.map((obj) => obj.key);
    if (keys.length > 0) {
      await bucket.delete(keys);
      subrequestsUsed += 1;
      deletedCount += keys.length;
    }

    if (!listed.truncated) {
      hasMore = false;
      break;
    }

    cursor = listed.cursor;
    hasMore = true;
  }

  return { deletedCount, subrequestsUsed, hasMore };
}

export interface UndoResult {
  audit_id: string;
  undone: boolean;
  already_undone: boolean;
  entity_type: string;
  entity_id: string;
  restored_entity: Record<string, unknown> | null;
}

function safeParseJsonObject(raw: string | null): Record<string, unknown> | null {
  if (!raw) {
    return null;
  }
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return null;
  } catch {
    return null;
  }
}

/**
 * Atomically rolls back a state-mutating tool via `tool_audit_log.before_json`.
 * Safe against concurrent duplicate undo taps (`UPDATE ... WHERE undone_at IS NULL`).
 */
export async function applyAuditUndo(
  db: D1Database,
  userId: string,
  auditId: string,
  nowMs: number,
  lang: PreferredLanguage,
): Promise<UndoResult> {
  const audit = await db
    .prepare("SELECT * FROM tool_audit_log WHERE id = ? AND user_id = ? LIMIT 1")
    .bind(auditId, userId)
    .first<ToolAuditLogRow>();

  if (!audit) {
    throw new AppError({
      status: 404,
      code: "NOT_FOUND",
      userMessage: consumerMessage(lang, {
        en: "We couldn't find that update to change.",
        pl: "Nie znaleziono tej zmiany do cofnięcia.",
      }),
      internalMessage: `Audit log ${auditId} not found for user ${userId}.`,
    });
  }

  if (audit.undone_at !== null) {
    return {
      audit_id: audit.id,
      undone: true,
      already_undone: true,
      entity_type: audit.entity_type,
      entity_id: audit.entity_id,
      restored_entity: safeParseJsonObject(audit.before_json),
    };
  }

  // Atomic idempotency claim so concurrent undo taps execute rollback at most once.
  const claimResult = await db
    .prepare(
      "UPDATE tool_audit_log SET undone_at = ? WHERE id = ? AND user_id = ? AND undone_at IS NULL",
    )
    .bind(nowMs, audit.id, userId)
    .run();

  if ((claimResult.meta.changes ?? 0) === 0) {
    return {
      audit_id: audit.id,
      undone: true,
      already_undone: true,
      entity_type: audit.entity_type,
      entity_id: audit.entity_id,
      restored_entity: safeParseJsonObject(audit.before_json),
    };
  }

  const before = safeParseJsonObject(audit.before_json);
  const statements: D1PreparedStatement[] = [];
  let restoredEntity: Record<string, unknown> | null = before;

  switch (audit.tool_name) {
    case "create_plant": {
      statements.push(
        db
          .prepare(
            "UPDATE plants SET deleted_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
          )
          .bind(nowMs, nowMs, audit.entity_id, userId),
        db
          .prepare(
            "UPDATE proactive_jobs SET status = 'cancelled', updated_at = ? WHERE plant_id = ? AND user_id = ? AND status = 'pending'",
          )
          .bind(nowMs, audit.entity_id, userId),
      );
      restoredEntity = { id: audit.entity_id, deleted_at: nowMs };
      break;
    }

    case "update_plant": {
      if (before) {
        const currentPlant = await db
          .prepare("SELECT * FROM plants WHERE id = ? AND user_id = ? LIMIT 1")
          .bind(audit.entity_id, userId)
          .first<PlantRow>();

        if (currentPlant) {
          statements.push(
            db
              .prepare(
                `UPDATE plants SET
                  room_id = ?, nickname = ?, species_common = ?, species_scientific = ?,
                  pot_type = ?, pot_size_cm = ?, soil_type = ?, care_profile_json = ?,
                  health_status = ?, primary_photo_id = ?, last_watered_at = ?,
                  next_check_at = ?, paused_until = ?, deleted_at = ?, updated_at = ?
                WHERE id = ? AND user_id = ?`,
              )
              .bind(
                "room_id" in before ? (before["room_id"] as string | null) : currentPlant.room_id,
                typeof before["nickname"] === "string"
                  ? before["nickname"]
                  : currentPlant.nickname,
                "species_common" in before
                  ? (before["species_common"] as string | null)
                  : currentPlant.species_common,
                "species_scientific" in before
                  ? (before["species_scientific"] as string | null)
                  : currentPlant.species_scientific,
                "pot_type" in before
                  ? (before["pot_type"] as string | null)
                  : currentPlant.pot_type,
                "pot_size_cm" in before
                  ? (before["pot_size_cm"] as number | null)
                  : currentPlant.pot_size_cm,
                "soil_type" in before
                  ? (before["soil_type"] as string | null)
                  : currentPlant.soil_type,
                typeof before["care_profile_json"] === "string"
                  ? before["care_profile_json"]
                  : currentPlant.care_profile_json,
                typeof before["health_status"] === "string"
                  ? before["health_status"]
                  : currentPlant.health_status,
                "primary_photo_id" in before
                  ? (before["primary_photo_id"] as string | null)
                  : currentPlant.primary_photo_id,
                "last_watered_at" in before
                  ? (before["last_watered_at"] as number | null)
                  : currentPlant.last_watered_at,
                "next_check_at" in before
                  ? (before["next_check_at"] as number | null)
                  : currentPlant.next_check_at,
                "paused_until" in before
                  ? (before["paused_until"] as number | null)
                  : currentPlant.paused_until,
                "deleted_at" in before
                  ? (before["deleted_at"] as number | null)
                  : currentPlant.deleted_at,
                nowMs,
                audit.entity_id,
                userId,
              ),
          );
        }
      }
      break;
    }

    case "update_room_context": {
      if (before) {
        const currentRoom = await db
          .prepare("SELECT * FROM rooms WHERE id = ? AND user_id = ? LIMIT 1")
          .bind(audit.entity_id, userId)
          .first<RoomRow>();

        if (currentRoom) {
          statements.push(
            db
              .prepare(
                `UPDATE rooms SET
                  name = ?, light_notes = ?, placement_photo_id = ?,
                  agent_notes_json = ?, deleted_at = ?, updated_at = ?
                WHERE id = ? AND user_id = ?`,
              )
              .bind(
                typeof before["name"] === "string" ? before["name"] : currentRoom.name,
                "light_notes" in before
                  ? (before["light_notes"] as string | null)
                  : currentRoom.light_notes,
                "placement_photo_id" in before
                  ? (before["placement_photo_id"] as string | null)
                  : currentRoom.placement_photo_id,
                typeof before["agent_notes_json"] === "string"
                  ? before["agent_notes_json"]
                  : currentRoom.agent_notes_json,
                "deleted_at" in before
                  ? (before["deleted_at"] as number | null)
                  : currentRoom.deleted_at,
                nowMs,
                audit.entity_id,
                userId,
              ),
          );
        }
      }
      break;
    }

    case "log_care_action": {
      const action = await db
        .prepare("SELECT * FROM care_actions WHERE id = ? AND user_id = ? LIMIT 1")
        .bind(audit.entity_id, userId)
        .first<CareActionRow>();

      statements.push(
        db
          .prepare(
            "UPDATE care_actions SET reverted_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
          )
          .bind(nowMs, nowMs, audit.entity_id, userId),
      );

      if (action && before) {
        const hasLastWatered = "plant_last_watered_at" in before;
        const hasNextCheck = "plant_next_check_at" in before;

        if (hasLastWatered || hasNextCheck) {
          const currentPlant = await db
            .prepare(
              "SELECT last_watered_at, next_check_at FROM plants WHERE id = ? AND user_id = ? LIMIT 1",
            )
            .bind(action.plant_id, userId)
            .first<{ last_watered_at: number | null; next_check_at: number | null }>();

          if (currentPlant) {
            const restoredLastWatered = hasLastWatered
              ? (before["plant_last_watered_at"] as number | null)
              : currentPlant.last_watered_at;
            const restoredNextCheck = hasNextCheck
              ? (before["plant_next_check_at"] as number | null)
              : currentPlant.next_check_at;

            statements.push(
              db
                .prepare(
                  `UPDATE plants SET
                    last_watered_at = ?,
                    next_check_at = ?,
                    updated_at = ?
                  WHERE id = ? AND user_id = ?`,
                )
                .bind(
                  restoredLastWatered,
                  restoredNextCheck,
                  nowMs,
                  action.plant_id,
                  userId,
                ),
            );
          }
        }
      }
      restoredEntity = { id: audit.entity_id, reverted_at: nowMs };
      break;
    }

    case "schedule_proactive_check": {
      statements.push(
        db
          .prepare(
            "UPDATE proactive_jobs SET status = 'cancelled', updated_at = ? WHERE id = ? AND user_id = ?",
          )
          .bind(nowMs, audit.entity_id, userId),
      );
      restoredEntity = { id: audit.entity_id, status: "cancelled" };
      break;
    }

    case "cancel_proactive_check": {
      const priorStatus =
        typeof before?.["status"] === "string" ? before["status"] : "pending";
      const existingJob = await db
        .prepare("SELECT * FROM proactive_jobs WHERE id = ? AND user_id = ? LIMIT 1")
        .bind(audit.entity_id, userId)
        .first<ProactiveJobRow>();

      if (existingJob) {
        const restoredDueAt =
          typeof before?.["due_at"] === "number" ? before["due_at"] : existingJob.due_at;
        statements.push(
          db
            .prepare(
              "UPDATE proactive_jobs SET status = ?, due_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
            )
            .bind(priorStatus, restoredDueAt, nowMs, audit.entity_id, userId),
        );
        restoredEntity = {
          id: audit.entity_id,
          status: priorStatus,
          due_at: restoredDueAt,
        };
      }
      break;
    }

    default: {
      // Non-destructive tool (e.g., propose_chat_actions) needs no table mutation.
      break;
    }
  }

  // Record calm adjustment note in ai_messages if this audit belongs to a run/thread.
  if (audit.run_id) {
    const runRow = await db
      .prepare("SELECT thread_id FROM ai_runs WHERE id = ? AND user_id = ? LIMIT 1")
      .bind(audit.run_id, userId)
      .first<{ thread_id: string }>();

    if (runRow) {
      const nextSeq = await getNextMessageSeq(db, runRow.thread_id);
      const calmAdjustment = consumerMessage(lang, {
        en: "Got it — I've removed that update for you.",
        pl: "Jasne — cofnęłam tę aktualizację.",
      });
      statements.push(
        db
          .prepare(
            `INSERT INTO ai_messages (
              id, user_id, thread_id, seq, role, content_text, compact_summary, created_at
            ) VALUES (?, ?, ?, ?, 'assistant', ?, ?, ?)`,
          )
          .bind(
            generateId("msg"),
            userId,
            runRow.thread_id,
            nextSeq,
            calmAdjustment,
            calmAdjustment,
            nowMs,
          ),
      );
    }
  }

  if (statements.length > 0) {
    await db.batch(statements);
  }

  return {
    audit_id: audit.id,
    undone: true,
    already_undone: false,
    entity_type: audit.entity_type,
    entity_id: audit.entity_id,
    restored_entity: restoredEntity,
  };
}
