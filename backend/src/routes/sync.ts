import { Hono } from "hono";
import { z } from "zod";
import {
  getAuthenticatedUser,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import {
  computeNextCheckAfterWatering,
  sanitizeUser,
} from "../db/repository";
import type { Env } from "../env";
import { parseBoundedJson } from "../guardrails/payload";
import {
  AppError,
  CareActionSourceSchema,
  CareActionTypeSchema,
  MeasurementUnitSchema,
  PreferredLanguageSchema,
  consumerMessage,
  type AIMessageRow,
  type AIThreadRow,
  type CareActionRow,
  type PhotoRow,
  type PlantRow,
  type ProactiveJobRow,
  type RoomRow,
  type ToolAuditLogRow,
} from "../types";

const HHMM_REGEX = /^([01]\d|2[0-3]):[0-5]\d$/;

function isValidIanaTimezone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: tz }).format(new Date(0));
    return true;
  } catch {
    return false;
  }
}

const SyncPushPreferencesSchema = z
  .object({
    preferred_language: PreferredLanguageSchema.optional(),
    measurement_unit: MeasurementUnitSchema.optional(),
    reminder_time: z.string().regex(HHMM_REGEX).optional(),
    quiet_hours_start: z.string().regex(HHMM_REGEX).optional(),
    quiet_hours_end: z.string().regex(HHMM_REGEX).optional(),
    timezone: z
      .string()
      .min(1)
      .max(64)
      .refine(isValidIanaTimezone, "Invalid timezone")
      .optional(),
    updated_at: z.number().int().positive(),
  })
  .strict();

const SyncPushRoomSchema = z
  .object({
    id: z.string().min(1).max(64),
    name: z.string().trim().min(1).max(100),
    light_notes: z.string().max(500).nullable().optional(),
    updated_at: z.number().int().positive(),
    deleted_at: z.number().int().positive().nullable().optional(),
  })
  .strict();

const SyncPushCareActionSchema = z
  .object({
    id: z.string().min(1).max(64),
    plant_id: z.string().min(1).max(64),
    action_type: CareActionTypeSchema,
    amount_ml: z.number().int().min(0).max(5000).nullable().optional(),
    summary_1line: z.string().trim().min(1).max(120),
    details_json: z.record(z.string(), z.unknown()).optional(),
    photo_id: z.string().min(1).max(64).nullable().optional(),
    source: CareActionSourceSchema,
    performed_at: z.number().int().positive(),
    reverted_at: z.number().int().positive().nullable().optional(),
  })
  .strict();

const SyncPushJobUpdateSchema = z
  .object({
    job_id: z.string().min(1).max(64),
    status: z.enum(["completed", "snoozed", "cancelled"]),
    due_at: z.number().int().positive().optional(),
    updated_at: z.number().int().positive(),
  })
  .strict();

const SyncPushBodySchema = z
  .object({
    preferences: SyncPushPreferencesSchema.optional(),
    rooms: z.array(SyncPushRoomSchema).max(50).default([]),
    care_actions: z.array(SyncPushCareActionSchema).max(100).default([]),
    job_updates: z.array(SyncPushJobUpdateSchema).max(50).default([]),
  })
  .strict();

export function createSyncRoutes(): Hono<{
  Bindings: Env;
  Variables: AppVariables;
}> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // POST /v1/sync/push — Apply offline client delta updates (preferences, rooms, care actions, jobs)
  app.post("/push", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const body = await parseBoundedJson(
      c.req.raw,
      SyncPushBodySchema,
      user.preferred_language,
    );
    const nowMs = Date.now();
    const statements: D1PreparedStatement[] = [];

    let preferencesUpdated = false;
    if (body.preferences && body.preferences.updated_at >= user.updated_at) {
      statements.push(
        c.env.DB.prepare(
          `UPDATE users SET
            preferred_language = COALESCE(?, preferred_language),
            measurement_unit = COALESCE(?, measurement_unit),
            reminder_time = COALESCE(?, reminder_time),
            quiet_hours_start = COALESCE(?, quiet_hours_start),
            quiet_hours_end = COALESCE(?, quiet_hours_end),
            timezone = COALESCE(?, timezone),
            updated_at = ?
           WHERE id = ?`,
        ).bind(
          body.preferences.preferred_language ?? null,
          body.preferences.measurement_unit ?? null,
          body.preferences.reminder_time ?? null,
          body.preferences.quiet_hours_start ?? null,
          body.preferences.quiet_hours_end ?? null,
          body.preferences.timezone ?? null,
          Math.max(nowMs, body.preferences.updated_at),
          user.id,
        ),
      );
      preferencesUpdated = true;
    }

    let appliedRooms = 0;
    for (const room of body.rooms) {
      const existingRoom = await c.env.DB.prepare(
        "SELECT id, user_id, updated_at FROM rooms WHERE id = ? LIMIT 1",
      )
        .bind(room.id)
        .first<{ id: string; user_id: string; updated_at: number }>();

      if (existingRoom && existingRoom.user_id !== user.id) {
        continue; // Strictly ignore any cross-user ID collision
      }

      if (!existingRoom) {
        statements.push(
          c.env.DB.prepare(
            `INSERT INTO rooms (
              id, user_id, name, light_notes, placement_photo_id,
              agent_notes_json, created_at, updated_at, deleted_at
            ) VALUES (?, ?, ?, ?, NULL, '{}', ?, ?, ?)`,
          ).bind(
            room.id,
            user.id,
            room.name,
            room.light_notes ?? null,
            room.updated_at,
            nowMs,
            room.deleted_at ?? null,
          ),
        );
        appliedRooms += 1;
      } else if (room.updated_at >= existingRoom.updated_at) {
        statements.push(
          c.env.DB.prepare(
            `UPDATE rooms SET
              name = ?,
              light_notes = COALESCE(?, light_notes),
              deleted_at = ?,
              updated_at = ?
             WHERE id = ? AND user_id = ?`,
          ).bind(
            room.name,
            room.light_notes ?? null,
            room.deleted_at ?? null,
            nowMs,
            room.id,
            user.id,
          ),
        );
        appliedRooms += 1;
      }
    }

    let appliedActions = 0;
    const skippedActionIds: string[] = [];

    for (const action of body.care_actions) {
      const plant = await c.env.DB.prepare(
        `SELECT id, room_id, health_status, care_profile_json,
                last_watered_at, next_check_at, paused_until
         FROM plants WHERE id = ? AND user_id = ? LIMIT 1`,
      )
        .bind(action.plant_id, user.id)
        .first<
          Pick<
            PlantRow,
            | "id"
            | "room_id"
            | "health_status"
            | "care_profile_json"
            | "last_watered_at"
            | "next_check_at"
            | "paused_until"
          >
        >();

      if (!plant) {
        skippedActionIds.push(action.id);
        continue;
      }

      if (action.photo_id) {
        const photo = await c.env.DB.prepare(
          "SELECT id FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
        )
          .bind(action.photo_id, user.id)
          .first<{ id: string }>();
        if (!photo) {
          skippedActionIds.push(action.id);
          continue;
        }
      }

      statements.push(
        c.env.DB.prepare(
          `INSERT INTO care_actions (
            id, user_id, plant_id, room_id, action_type, amount_ml,
            summary_1line, details_json, photo_id, source,
            performed_at, reverted_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            reverted_at = COALESCE(excluded.reverted_at, care_actions.reverted_at),
            updated_at = excluded.updated_at
          WHERE care_actions.user_id = excluded.user_id`,
        ).bind(
          action.id,
          user.id,
          plant.id,
          plant.room_id,
          action.action_type,
          action.amount_ml ?? null,
          action.summary_1line,
          JSON.stringify(action.details_json ?? {}),
          action.photo_id ?? null,
          action.source,
          action.performed_at,
          action.reverted_at ?? null,
          nowMs,
        ),
      );

      if (action.action_type === "water" && !action.reverted_at) {
        if (
          plant.last_watered_at === null ||
          action.performed_at >= plant.last_watered_at
        ) {
          const nextCheckAt = computeNextCheckAfterWatering(
            plant,
            action.performed_at,
          );
          statements.push(
            c.env.DB.prepare(
              "UPDATE plants SET last_watered_at = ?, next_check_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
            ).bind(action.performed_at, nextCheckAt, nowMs, plant.id, user.id),
          );
        }
        statements.push(
          c.env.DB.prepare(
            `UPDATE proactive_jobs SET status = 'completed', locked_at = NULL, updated_at = ?
             WHERE user_id = ? AND plant_id = ? AND job_type = 'water_check' AND status = 'pending'`,
          ).bind(nowMs, user.id, plant.id),
        );
      }

      appliedActions += 1;
    }

    let appliedJobs = 0;
    for (const jobUpdate of body.job_updates) {
      statements.push(
        c.env.DB.prepare(
          `UPDATE proactive_jobs SET
            status = ?,
            due_at = COALESCE(?, due_at),
            updated_at = ?
           WHERE id = ? AND user_id = ? AND updated_at <= ?`,
        ).bind(
          jobUpdate.status,
          jobUpdate.due_at ?? null,
          nowMs,
          jobUpdate.job_id,
          user.id,
          jobUpdate.updated_at,
        ),
      );
      appliedJobs += 1;
    }

    if (statements.length > 0) {
      await c.env.DB.batch(statements);
    }

    return c.json({
      preferences_updated: preferencesUpdated,
      applied_rooms: appliedRooms,
      applied_actions: appliedActions,
      skipped_action_ids: skippedActionIds,
      applied_jobs: appliedJobs,
      server_time_ms: nowMs,
    });
  });

  // GET /v1/sync/pull?cursor=<epoch_ms> — Delta sync across all mirrored tables
  app.get("/pull", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const cursorRaw = c.req.query("cursor") ?? "0";
    const cursor = Number.parseInt(cursorRaw, 10);

    if (!Number.isFinite(cursor) || cursor < 0) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't sync right now. Please pull to refresh again.",
          pl: "Nie udało się teraz zsynchronizować danych. Spróbuj odświeżyć ponownie.",
        }),
        internalMessage: `Invalid sync cursor: ${cursorRaw}`,
      });
    }

    const nowMs = Date.now();
    const limitPerTable = 250;

    const [
      roomsRes,
      plantsRes,
      photosRes,
      actionsRes,
      threadsRes,
      messagesRes,
      jobsRes,
      auditsRes,
    ] = await c.env.DB.batch([
      c.env.DB.prepare(
        "SELECT * FROM rooms WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        "SELECT * FROM plants WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        `SELECT id, user_id, plant_id, room_id, kind, sha256, mime_type,
                width, height, captured_at, updated_at, deleted_at
         FROM photos WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?`,
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        "SELECT * FROM care_actions WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        "SELECT * FROM ai_threads WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        "SELECT * FROM ai_messages WHERE user_id = ? AND created_at > ? ORDER BY created_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        "SELECT * FROM proactive_jobs WHERE user_id = ? AND updated_at > ? ORDER BY updated_at ASC LIMIT ?",
      ).bind(user.id, cursor, limitPerTable),
      c.env.DB.prepare(
        `SELECT id, user_id, run_id, tool_name, entity_type, entity_id,
                undone_at, created_at
         FROM tool_audit_log WHERE user_id = ? AND (created_at > ? OR undone_at > ?)
         ORDER BY created_at ASC LIMIT ?`,
      ).bind(user.id, cursor, cursor, limitPerTable),
    ]);

    const rooms = (roomsRes?.results ?? []) as RoomRow[];
    const plants = (plantsRes?.results ?? []) as PlantRow[];
    const photos = (photosRes?.results ?? []) as Array<
      Pick<
        PhotoRow,
        | "id"
        | "user_id"
        | "plant_id"
        | "room_id"
        | "kind"
        | "sha256"
        | "mime_type"
        | "width"
        | "height"
        | "captured_at"
        | "updated_at"
        | "deleted_at"
      >
    >;
    const careActions = (actionsRes?.results ?? []) as CareActionRow[];
    const aiThreads = (threadsRes?.results ?? []) as AIThreadRow[];
    const aiMessages = (messagesRes?.results ?? []) as AIMessageRow[];
    const proactiveJobs = (jobsRes?.results ?? []) as ProactiveJobRow[];
    const toolAudits = (auditsRes?.results ?? []) as Array<
      Pick<
        ToolAuditLogRow,
        | "id"
        | "user_id"
        | "run_id"
        | "tool_name"
        | "entity_type"
        | "entity_id"
        | "undone_at"
        | "created_at"
      >
    >;

    const hasMore =
      rooms.length === limitPerTable ||
      plants.length === limitPerTable ||
      photos.length === limitPerTable ||
      careActions.length === limitPerTable ||
      aiThreads.length === limitPerTable ||
      aiMessages.length === limitPerTable ||
      proactiveJobs.length === limitPerTable ||
      toolAudits.length === limitPerTable;

    return c.json({
      cursor: nowMs,
      has_more: hasMore,
      changes: {
        user: user.updated_at > cursor ? sanitizeUser(user) : null,
        rooms,
        plants,
        photos,
        care_actions: careActions,
        ai_threads: aiThreads,
        ai_messages: aiMessages,
        proactive_jobs: proactiveJobs,
        tool_audit_log: toolAudits,
      },
    });
  });

  return app;
}
