import { Hono } from "hono";
import { z } from "zod";
import type {
  AttachedPhotoMetadata,
  SaviaAIService,
} from "../ai/contracts";
import { generateId } from "../auth/crypto";
import {
  getAuthenticatedUser,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import {
  applyAuditUndo,
  computeNextCheckAfterWatering,
  derivePhotoQualityFromObservations,
  findOrCreateThreadForPlant,
  findOrCreateThreadForRoom,
} from "../db/repository";
import type { Env } from "../env";
import { resolveFeatureFlags } from "../flags/kv-flags";
import { checkUserAndBudgetCircuitBreakers } from "../guardrails/circuit-breaker";
import { parseBoundedJson } from "../guardrails/payload";
import {
  AppError,
  CareActionSourceSchema,
  CareActionTypeSchema,
  consumerMessage,
  type AIRunRow,
  type AIThreadRow,
  type CareActionRow,
  type MeasurementUnit,
  type PhotoRow,
  type PlantRow,
  type PreferredLanguage,
  type ProactiveJobRow,
  type RoomRow,
  type SaviaAgentTurnOutput,
} from "../types";

const ChatTurnBodySchema = z
  .object({
    thread_id: z.string().min(1).max(64).optional(),
    plant_id: z.string().min(1).max(64).optional(),
    room_id: z.string().min(1).max(64).optional(),
    message: z.string().trim().min(1).max(4000),
    attached_photo_ids: z.array(z.string().min(1).max(64)).max(4).default([]),
  })
  .strict()
  .refine(
    (data) =>
      data.thread_id !== undefined ||
      data.plant_id !== undefined ||
      data.room_id !== undefined,
    { message: "Provide thread_id, plant_id, or room_id." },
  );

const LogActionBodySchema = z
  .object({
    id: z.string().min(1).max(64).optional(),
    plant_id: z.string().min(1).max(64),
    action_type: CareActionTypeSchema,
    amount_ml: z.number().int().min(0).max(5000).nullable().optional(),
    summary_1line: z.string().trim().min(1).max(120).optional(),
    details_json: z.record(z.string(), z.unknown()).optional(),
    photo_id: z.string().min(1).max(64).nullable().optional(),
    source: CareActionSourceSchema.default("chat_chip"),
    performed_at: z.number().int().positive().optional(),
  })
  .strict();

function formatWaterAmount(
  amountMl: number,
  unit: MeasurementUnit,
): string {
  if (unit === "imperial") {
    if (amountMl <= 0) {
      return "0 fl oz";
    }
    const flOz = Math.max(1, Math.round(amountMl / 29.5735));
    return `${flOz} fl oz`;
  }
  return `${amountMl} ml`;
}

function buildDefaultActionSummary(
  actionType: CareActionRow["action_type"],
  amountMl: number | null,
  lang: PreferredLanguage,
  unit: MeasurementUnit,
): string {
  if (actionType === "water" && amountMl !== null) {
    const formatted = formatWaterAmount(amountMl, unit);
    return lang === "pl" ? `Podlano ${formatted}` : `Watered ${formatted}`;
  }

  const labels: Record<CareActionRow["action_type"], { en: string; pl: string }> = {
    water: { en: "Watered", pl: "Podlano" },
    soil_check: { en: "Checked soil", pl: "Sprawdzono ziemię" },
    mist: { en: "Misted leaves", pl: "Zroszono liście" },
    fertilize: { en: "Fed plant", pl: "Zasilono nawozem" },
    repot: { en: "Repotted plant", pl: "Przesadzono roślinę" },
    prune: { en: "Trimmed leaves", pl: "Przycięto liście" },
    move: { en: "Moved to new spot", pl: "Przeniesiono w nowe miejsce" },
    observe: { en: "Checked on plant", pl: "Sprawdzono stan rośliny" },
    custom: { en: "Care logged", pl: "Zapisano pielęgnację" },
  };

  return consumerMessage(lang, labels[actionType]);
}

interface RunCheckpointEnvelope {
  response?: SaviaAgentTurnOutput;
  assistant_message_id?: string;
}

function parseCheckpoint(raw: string | null): RunCheckpointEnvelope | null {
  if (!raw) {
    return null;
  }
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as RunCheckpointEnvelope;
    }
    return null;
  } catch {
    return null;
  }
}

function isUniqueConstraintError(err: unknown): boolean {
  const message = err instanceof Error ? err.message : String(err);
  return (
    message.includes("UNIQUE constraint failed") ||
    message.includes("SQLITE_CONSTRAINT_UNIQUE") ||
    message.includes("SQLITE_CONSTRAINT")
  );
}

function safeParseJson<T>(raw: string | null, fallback: T): T {
  if (!raw) {
    return fallback;
  }
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

export function createChatAndCareRoutes(
  aiService: SaviaAIService,
): Hono<{ Bindings: Env; Variables: AppVariables }> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // POST /v1/chat/turn — Idempotent plant or room-wide turn with circuit breakers
  app.post("/chat/turn", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const lang = user.preferred_language;
    const nowMs = Date.now();

    const idempotencyKey = c.req.header("idempotency-key")?.trim() ?? "";
    if (idempotencyKey.length < 8 || idempotencyKey.length > 128) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(lang, {
          en: "We couldn't send that message right now. Please try again.",
          pl: "Nie udało się wysłać tej wiadomości. Spróbuj ponownie.",
        }),
        internalMessage: "Missing or invalid Idempotency-Key header (8-128 chars required).",
      });
    }

    const body = await parseBoundedJson(c.req.raw, ChatTurnBodySchema, lang);
    const { flags } = await resolveFeatureFlags(c.env, user, { nowMs });

    if (!flags.ai_agent_enabled) {
      throw new AppError({
        status: 503,
        code: "FEATURE_DISABLED",
        userMessage: consumerMessage(lang, {
          en: "Plant chat is temporarily paused. Your plants and Care Journal remain available.",
          pl: "Czat o roślinach jest chwilowo wstrzymany. Twoje rośliny i Historia pielęgnacji są nadal dostępne.",
        }),
      });
    }

    // 1. Atomic Idempotency lookup BEFORE rate-limiting or calling LLM
    const existingRun = await c.env.DB.prepare(
      "SELECT * FROM ai_runs WHERE user_id = ? AND idempotency_key = ? LIMIT 1",
    )
      .bind(user.id, idempotencyKey)
      .first<AIRunRow>();

    if (existingRun) {
      const checkpoint = parseCheckpoint(existingRun.checkpoint_json);
      return c.json({
        run_id: existingRun.id,
        thread_id: existingRun.thread_id,
        state: existingRun.state,
        replayed: true,
        degraded_to_tier1: false,
        response: checkpoint?.response ?? null,
        assistant_message_id: checkpoint?.assistant_message_id ?? null,
      });
    }

    // 2. Resolve plant or room scope and verify strict ownership
    let thread: AIThreadRow;
    let scope: "plant" | "room";
    let resolvedPlantId: string | null = null;
    let resolvedRoomId: string | null = null;

    if (body.thread_id) {
      const foundThread = await c.env.DB.prepare(
        "SELECT * FROM ai_threads WHERE id = ? AND user_id = ? LIMIT 1",
      )
        .bind(body.thread_id, user.id)
        .first<AIThreadRow>();

      if (!foundThread) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find that conversation.",
            pl: "Nie znaleziono tej rozmowy.",
          }),
        });
      }

      thread = foundThread;
      if (foundThread.plant_id) {
        scope = "plant";
        resolvedPlantId = foundThread.plant_id;
        const plantRow = await c.env.DB.prepare(
          "SELECT room_id FROM plants WHERE id = ? AND user_id = ? LIMIT 1",
        )
          .bind(foundThread.plant_id, user.id)
          .first<{ room_id: string | null }>();
        resolvedRoomId = plantRow?.room_id ?? foundThread.room_id;
      } else {
        scope = "room";
        resolvedRoomId = foundThread.room_id ?? body.room_id ?? null;
      }
    } else if (body.plant_id) {
      const plant = await c.env.DB.prepare(
        "SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(body.plant_id, user.id)
        .first<PlantRow>();

      if (!plant) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find that plant in your home.",
            pl: "Nie znaleziono tej rośliny w Twoim domu.",
          }),
        });
      }

      scope = "plant";
      resolvedPlantId = plant.id;
      resolvedRoomId = plant.room_id;
      thread = await findOrCreateThreadForPlant(
        c.env.DB,
        user.id,
        plant.id,
        plant.room_id,
        nowMs,
      );
    } else {
      const targetRoomId = body.room_id ?? "";
      const room = await c.env.DB.prepare(
        "SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(targetRoomId, user.id)
        .first<RoomRow>();

      if (!room) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find that room.",
            pl: "Nie znaleziono tego pokoju.",
          }),
        });
      }

      scope = "room";
      resolvedRoomId = room.id;
      thread = await findOrCreateThreadForRoom(
        c.env.DB,
        user.id,
        room.id,
        nowMs,
      );
    }

    // Verify ownership of any attached photos and load quality / visual metadata for the AI harness
    const attachedPhotoMetadata: AttachedPhotoMetadata[] = [];
    for (const photoId of body.attached_photo_ids) {
      const photo = await c.env.DB.prepare(
        "SELECT id, alt_text_short, visual_observations_json FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(photoId, user.id)
        .first<{
          id: string;
          alt_text_short: string;
          visual_observations_json: string;
        }>();
      if (!photo) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "One of those attached photos couldn't be found.",
            pl: "Nie znaleziono jednego z załączonych zdjęć.",
          }),
        });
      }
      const parsedObs = safeParseJson<Record<string, unknown> | null>(
        photo.visual_observations_json,
        null,
      );
      attachedPhotoMetadata.push({
        photoId: photo.id,
        photoQuality: derivePhotoQualityFromObservations(
          parsedObs,
          photo.alt_text_short,
        ),
        altTextShort: photo.alt_text_short,
        visualObservationsJson: photo.visual_observations_json,
      });
    }

    // 3. Evaluate ironclad burst, daily quota, owner 250 cap, and USD budget circuit breakers
    const breaker = await checkUserAndBudgetCircuitBreakers(
      c.env.DB,
      c.env,
      user,
      nowMs,
    );

    // 4. Atomically claim run via UNIQUE(user_id, idempotency_key)
    const runId = generateId("run");
    try {
      await c.env.DB.prepare(
        `INSERT INTO ai_runs (
          id, user_id, thread_id, idempotency_key, state,
          checkpoint_json, model_tier, input_tokens, output_tokens,
          image_tokens, cost_microusd, estimated_cost_usd, error_code,
          created_at, completed_at
        ) VALUES (?, ?, ?, ?, 'queued', NULL, NULL, 0, 0, 0, 0, 0, NULL, ?, NULL)`,
      )
        .bind(runId, user.id, thread.id, idempotencyKey, nowMs)
        .run();
    } catch (err: unknown) {
      if (isUniqueConstraintError(err)) {
        const winner = await c.env.DB.prepare(
          "SELECT * FROM ai_runs WHERE user_id = ? AND idempotency_key = ? LIMIT 1",
        )
          .bind(user.id, idempotencyKey)
          .first<AIRunRow>();

        if (winner) {
          const checkpoint = parseCheckpoint(winner.checkpoint_json);
          return c.json({
            run_id: winner.id,
            thread_id: winner.thread_id,
            state: winner.state,
            replayed: true,
            degraded_to_tier1: breaker.degradedToTier1,
            response: checkpoint?.response ?? null,
            assistant_message_id: checkpoint?.assistant_message_id ?? null,
          });
        }
      }
      throw err;
    }

    // 5. Execute Botanical AI Harness turn (wire Cloudflare ExecutionContext.waitUntil for async compaction)
    let waitUntil: ((promise: Promise<unknown>) => void) | undefined;
    try {
      const execCtx = c.executionCtx;
      if (execCtx && typeof execCtx.waitUntil === "function") {
        waitUntil = (promise) => execCtx.waitUntil(promise);
      }
    } catch {
      // Direct app.fetch(req, env) unit tests without an ExecutionContext fall back cleanly
      waitUntil = undefined;
    }

    try {
      const turnOutput = await aiService.runAgentTurn({
        env: c.env,
        user,
        runId,
        threadId: thread.id,
        idempotencyKey,
        scope,
        plantId: resolvedPlantId,
        roomId: resolvedRoomId,
        userMessage: body.message,
        attachedPhotoIds: body.attached_photo_ids,
        attachedPhotoMetadata,
        flags,
        degradedToTier1: breaker.degradedToTier1,
        nowMs,
        waitUntil,
      });

      const finishedAtMs = Date.now();
      const costMicroUsd = Math.round(turnOutput.estimatedCostUsd * 1_000_000);
      const checkpoint: RunCheckpointEnvelope = {
        response: turnOutput.response,
        assistant_message_id: turnOutput.assistantMessageId,
      };

      await c.env.DB.prepare(
        `UPDATE ai_runs SET
          state = ?,
          checkpoint_json = ?,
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
          turnOutput.state,
          JSON.stringify(checkpoint),
          turnOutput.modelTier,
          turnOutput.inputTokens,
          turnOutput.outputTokens,
          turnOutput.imageTokens,
          costMicroUsd,
          turnOutput.estimatedCostUsd,
          turnOutput.errorCode,
          finishedAtMs,
          runId,
          user.id,
        )
        .run();

      return c.json({
        run_id: runId,
        thread_id: thread.id,
        state: turnOutput.state,
        replayed: false,
        degraded_to_tier1: breaker.degradedToTier1,
        response: turnOutput.response,
        assistant_message_id: turnOutput.assistantMessageId,
      });
    } catch (err: unknown) {
      const failedAtMs = Date.now();
      const errorCode =
        err instanceof AppError ? err.code : "TURN_EXECUTION_ERROR";
      await c.env.DB.prepare(
        `UPDATE ai_runs SET
          state = 'failed',
          error_code = ?,
          completed_at = ?
         WHERE id = ? AND user_id = ?`,
      )
        .bind(errorCode, failedAtMs, runId, user.id)
        .run();
      throw err;
    }
  });

  // GET /v1/runs/:id — Poll durable ai_runs state and warm consumer reply
  app.get("/runs/:id", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const runId = c.req.param("id");

    const run = await c.env.DB.prepare(
      "SELECT * FROM ai_runs WHERE id = ? AND user_id = ? LIMIT 1",
    )
      .bind(runId, user.id)
      .first<AIRunRow>();

    if (!run) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't find that message status.",
          pl: "Nie znaleziono statusu tej wiadomości.",
        }),
      });
    }

    const checkpoint = parseCheckpoint(run.checkpoint_json);
    return c.json({
      run_id: run.id,
      thread_id: run.thread_id,
      state: run.state,
      created_at: run.created_at,
      completed_at: run.completed_at,
      response: checkpoint?.response ?? null,
      assistant_message_id: checkpoint?.assistant_message_id ?? null,
    });
  });

  // POST /v1/actions/log — Log quick chip, home drop, or notification action
  app.post("/actions/log", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const lang = user.preferred_language;
    const body = await parseBoundedJson(c.req.raw, LogActionBodySchema, lang);
    const nowMs = Date.now();
    const performedAt = body.performed_at ?? nowMs;

    const plant = await c.env.DB.prepare(
      "SELECT * FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
    )
      .bind(body.plant_id, user.id)
      .first<PlantRow>();

    if (!plant) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(lang, {
          en: "We couldn't find that plant in your home.",
          pl: "Nie znaleziono tej rośliny w Twoim domu.",
        }),
      });
    }

    if (body.photo_id) {
      const photo = await c.env.DB.prepare(
        "SELECT id FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(body.photo_id, user.id)
        .first<{ id: string }>();
      if (!photo) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find the attached photo.",
            pl: "Nie znaleziono załączonego zdjęcia.",
          }),
        });
      }
    }

    const idempotencyHeader = c.req.header("idempotency-key")?.trim();
    const actionId =
      body.id ??
      (idempotencyHeader && idempotencyHeader.length >= 4 && idempotencyHeader.length <= 60
        ? `act_${idempotencyHeader}`
        : generateId("act"));

    // Idempotent retry check for POST /v1/actions/log (by body.id or Idempotency-Key)
    const existingAction = await c.env.DB.prepare(
      "SELECT * FROM care_actions WHERE id = ? LIMIT 1",
    )
      .bind(actionId)
      .first<CareActionRow>();

    if (existingAction) {
      if (existingAction.user_id !== user.id) {
        throw new AppError({
          status: 409,
          code: "CONFLICT",
          userMessage: consumerMessage(lang, {
            en: "We couldn't save that update. Please try again.",
            pl: "Nie udało się zapisać tej aktualizacji. Spróbuj ponownie.",
          }),
          internalMessage: `Care action ID conflict across users: ${actionId}`,
        });
      }
      const existingAudit = await c.env.DB.prepare(
        "SELECT id FROM tool_audit_log WHERE user_id = ? AND entity_id = ? AND tool_name = 'log_care_action' ORDER BY created_at DESC LIMIT 1",
      )
        .bind(user.id, existingAction.id)
        .first<{ id: string }>();

      return c.json({
        action: {
          id: existingAction.id,
          plant_id: existingAction.plant_id,
          room_id: existingAction.room_id,
          action_type: existingAction.action_type,
          amount_ml: existingAction.amount_ml,
          summary_1line: existingAction.summary_1line,
          source: existingAction.source,
          performed_at: existingAction.performed_at,
        },
        audit_id: existingAudit?.id ?? null,
        replayed: true,
      });
    }

    const amountMl = body.amount_ml ?? null;
    const summary1Line =
      body.summary_1line ??
      buildDefaultActionSummary(
        body.action_type,
        amountMl,
        lang,
        user.measurement_unit,
      );
    const detailsJson = JSON.stringify(body.details_json ?? {});
    const auditId = generateId("aud");

    let completedWaterCheckJobIds: string[] = [];
    if (body.action_type === "water") {
      const pendingWaterJobsRes = await c.env.DB.prepare(
        `SELECT id FROM proactive_jobs
         WHERE user_id = ? AND plant_id = ? AND job_type = 'water_check' AND status = 'pending'`,
      )
        .bind(user.id, plant.id)
        .all<{ id: string }>();
      completedWaterCheckJobIds = (pendingWaterJobsRes.results ?? []).map(
        (j) => j.id,
      );
    }

    const beforeSnapshot = {
      plant_last_watered_at: plant.last_watered_at,
      plant_next_check_at: plant.next_check_at,
      ...(completedWaterCheckJobIds.length > 0
        ? { completed_water_check_job_ids: completedWaterCheckJobIds }
        : {}),
    };

    const statements: D1PreparedStatement[] = [
      c.env.DB.prepare(
        `INSERT INTO care_actions (
          id, user_id, plant_id, room_id, action_type, amount_ml,
          summary_1line, details_json, photo_id, source,
          performed_at, reverted_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)`,
      ).bind(
        actionId,
        user.id,
        plant.id,
        plant.room_id,
        body.action_type,
        amountMl,
        summary1Line,
        detailsJson,
        body.photo_id ?? null,
        body.source,
        performedAt,
        nowMs,
      ),
      c.env.DB.prepare(
        `INSERT INTO tool_audit_log (
          id, user_id, run_id, tool_name, entity_type, entity_id,
          before_json, after_json, undone_at, created_at
        ) VALUES (?, ?, NULL, 'log_care_action', 'care_action', ?, ?, ?, NULL, ?)`,
      ).bind(
        auditId,
        user.id,
        actionId,
        JSON.stringify(beforeSnapshot),
        JSON.stringify({
          id: actionId,
          plant_id: plant.id,
          action_type: body.action_type,
          amount_ml: amountMl,
          summary_1line: summary1Line,
        }),
        nowMs,
      ),
    ];

    if (body.action_type === "water") {
      const nextCheckAt = computeNextCheckAfterWatering(plant, performedAt);
      statements.push(
        c.env.DB.prepare(
          "UPDATE plants SET last_watered_at = ?, next_check_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
        ).bind(performedAt, nextCheckAt, nowMs, plant.id, user.id),
      );
      if (completedWaterCheckJobIds.length > 0) {
        statements.push(
          c.env.DB.prepare(
            `UPDATE proactive_jobs SET status = 'completed', locked_at = NULL, updated_at = ?
             WHERE user_id = ? AND plant_id = ? AND job_type = 'water_check' AND status = 'pending'`,
          ).bind(nowMs, user.id, plant.id),
        );
      }
    }

    try {
      await c.env.DB.batch(statements);
    } catch (err: unknown) {
      if (isUniqueConstraintError(err)) {
        const winner = await c.env.DB.prepare(
          "SELECT * FROM care_actions WHERE id = ? AND user_id = ? LIMIT 1",
        )
          .bind(actionId, user.id)
          .first<CareActionRow>();
        if (winner) {
          const winnerAudit = await c.env.DB.prepare(
            "SELECT id FROM tool_audit_log WHERE user_id = ? AND entity_id = ? AND tool_name = 'log_care_action' ORDER BY created_at DESC LIMIT 1",
          )
            .bind(user.id, winner.id)
            .first<{ id: string }>();
          return c.json({
            action: {
              id: winner.id,
              plant_id: winner.plant_id,
              room_id: winner.room_id,
              action_type: winner.action_type,
              amount_ml: winner.amount_ml,
              summary_1line: winner.summary_1line,
              source: winner.source,
              performed_at: winner.performed_at,
            },
            audit_id: winnerAudit?.id ?? null,
            replayed: true,
          });
        }
      }
      throw err;
    }

    return c.json(
      {
        action: {
          id: actionId,
          plant_id: plant.id,
          room_id: plant.room_id,
          action_type: body.action_type,
          amount_ml: amountMl,
          summary_1line: summary1Line,
          source: body.source,
          performed_at: performedAt,
        },
        audit_id: auditId,
        replayed: false,
      },
      201,
    );
  });

  // POST /v1/tools/:auditId/undo — Silent atomic rollback via tool_audit_log.before_json
  app.post("/tools/:auditId/undo", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const auditId = c.req.param("auditId");
    const nowMs = Date.now();

    const result = await applyAuditUndo(
      c.env.DB,
      user.id,
      auditId,
      nowMs,
      user.preferred_language,
    );
    return c.json(result);
  });

  // GET /v1/rooms/:id/dossier — Care Journal data (room photo, plants, recent care, memory, upcoming)
  app.get("/rooms/:id/dossier", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const roomId = c.req.param("id");

    const room = await c.env.DB.prepare(
      "SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
    )
      .bind(roomId, user.id)
      .first<RoomRow>();

    if (!room) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't find that room.",
          pl: "Nie znaleziono tego pokoju.",
        }),
      });
    }

    const [photoRes, plantsRes, actionsRes, threadsRes, jobsRes] =
      await c.env.DB.batch([
        room.placement_photo_id
          ? c.env.DB.prepare(
              "SELECT id, width, height, captured_at FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
            ).bind(room.placement_photo_id, user.id)
          : c.env.DB.prepare(
              "SELECT id, width, height, captured_at FROM photos WHERE room_id = ? AND user_id = ? AND kind = 'room_placement' AND deleted_at IS NULL ORDER BY captured_at DESC LIMIT 1",
            ).bind(room.id, user.id),
        c.env.DB.prepare(
          "SELECT * FROM plants WHERE user_id = ? AND room_id = ? AND deleted_at IS NULL ORDER BY created_at ASC",
        ).bind(user.id, room.id),
        c.env.DB.prepare(
          `SELECT ca.* FROM care_actions ca
           INNER JOIN plants p ON p.id = ca.plant_id
           WHERE ca.user_id = ? AND p.room_id = ? AND ca.reverted_at IS NULL
           ORDER BY ca.performed_at DESC LIMIT 30`,
        ).bind(user.id, room.id),
        c.env.DB.prepare(
          `SELECT t.* FROM ai_threads t
           LEFT JOIN plants p ON p.id = t.plant_id
           WHERE t.user_id = ? AND (t.room_id = ? OR p.room_id = ?)`,
        ).bind(user.id, room.id, room.id),
        c.env.DB.prepare(
          `SELECT * FROM proactive_jobs
           WHERE user_id = ? AND room_id = ? AND status = 'pending'
           ORDER BY due_at ASC LIMIT 20`,
        ).bind(user.id, room.id),
      ]);

    const placementPhoto =
      (photoRes?.results?.[0] as
        | Pick<PhotoRow, "id" | "width" | "height" | "captured_at">
        | undefined) ?? null;
    const plants = (plantsRes?.results ?? []) as PlantRow[];
    const recentCare = (actionsRes?.results ?? []) as CareActionRow[];
    const threads = (threadsRes?.results ?? []) as AIThreadRow[];
    const upcomingJobs = (jobsRes?.results ?? []) as ProactiveJobRow[];

    const plantNameById = new Map(plants.map((p) => [p.id, p.nickname]));

    const memoryHighlights: Array<{
      plant_id: string | null;
      plant_name: string | null;
      notes: Record<string, unknown>;
      updated_at: number;
    }> = [];

    for (const thread of threads) {
      const parsedMem = safeParseJson<Record<string, unknown>>(
        thread.clinical_memory_json,
        {},
      );
      if (Object.keys(parsedMem).length > 0) {
        memoryHighlights.push({
          plant_id: thread.plant_id,
          plant_name: thread.plant_id
            ? (plantNameById.get(thread.plant_id) ?? null)
            : null,
          notes: parsedMem,
          updated_at: thread.updated_at,
        });
      }
    }

    return c.json({
      room: {
        id: room.id,
        name: room.name,
        light_notes: room.light_notes,
        placement_photo_id: placementPhoto?.id ?? room.placement_photo_id,
        updated_at: room.updated_at,
      },
      placement_photo: placementPhoto,
      plants: plants.map((p) => ({
        id: p.id,
        nickname: p.nickname,
        species_common: p.species_common,
        species_scientific: p.species_scientific,
        health_status: p.health_status,
        primary_photo_id: p.primary_photo_id,
        last_watered_at: p.last_watered_at,
        next_check_at: p.next_check_at,
        paused_until: p.paused_until,
        care_profile: safeParseJson<Record<string, unknown>>(
          p.care_profile_json,
          {},
        ),
        updated_at: p.updated_at,
      })),
      recent_care: recentCare.map((a) => ({
        id: a.id,
        plant_id: a.plant_id,
        plant_name: plantNameById.get(a.plant_id) ?? null,
        action_type: a.action_type,
        amount_ml: a.amount_ml,
        summary_1line: a.summary_1line,
        photo_id: a.photo_id,
        source: a.source,
        performed_at: a.performed_at,
      })),
      memory_summary: {
        room_notes: safeParseJson<Record<string, unknown>>(
          room.agent_notes_json,
          {},
        ),
        highlights: memoryHighlights,
      },
      upcoming_checks: upcomingJobs.map((j) => ({
        id: j.id,
        plant_id: j.plant_id,
        plant_name: plantNameById.get(j.plant_id) ?? null,
        job_type: j.job_type,
        due_at: j.due_at,
        prompt_goal: j.prompt_goal,
        status: j.status,
      })),
    });
  });

  return app;
}
