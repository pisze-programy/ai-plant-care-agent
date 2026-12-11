import { Hono } from "hono";
import { z } from "zod";
import {
  getAuthenticatedUser,
  optionalAuth,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import { sanitizeUser } from "../db/repository";
import type { Env } from "../env";
import { resolveFeatureFlags } from "../flags/kv-flags";
import { parseBoundedJson } from "../guardrails/payload";
import {
  AppError,
  MeasurementUnitSchema,
  PreferredLanguageSchema,
  consumerMessage,
  type UserRow,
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

const PreferencesPatchSchema = z
  .object({
    preferred_language: PreferredLanguageSchema.optional(),
    locale: PreferredLanguageSchema.optional(),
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
  })
  .strict()
  .refine(
    (data) =>
      data.preferred_language !== undefined ||
      data.locale !== undefined ||
      data.measurement_unit !== undefined ||
      data.reminder_time !== undefined ||
      data.quiet_hours_start !== undefined ||
      data.quiet_hours_end !== undefined ||
      data.timezone !== undefined,
    { message: "At least one preference field must be provided." },
  );

const PushTokenBodySchema = z
  .object({
    apns_token: z.string().min(16).max(256),
    apns_env: z.enum(["production", "sandbox"]).default("production"),
    device_name: z.string().min(1).max(120).optional(),
  })
  .strict();

export function createPreferencesRoutes(): Hono<{
  Bindings: Env;
  Variables: AppVariables;
}> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // PATCH /v1/me/preferences
  app.patch("/me/preferences", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const body = await parseBoundedJson(
      c.req.raw,
      PreferencesPatchSchema,
      user.preferred_language,
    );
    const nowMs = Date.now();

    const nextLang =
      body.preferred_language ?? body.locale ?? user.preferred_language;
    const nextUnit = body.measurement_unit ?? user.measurement_unit;
    const nextReminderTime = body.reminder_time ?? user.reminder_time;
    const nextQuietStart = body.quiet_hours_start ?? user.quiet_hours_start;
    const nextQuietEnd = body.quiet_hours_end ?? user.quiet_hours_end;
    const nextTimezone = body.timezone ?? user.timezone;

    await c.env.DB.prepare(
      `UPDATE users SET
        preferred_language = ?,
        measurement_unit = ?,
        reminder_time = ?,
        quiet_hours_start = ?,
        quiet_hours_end = ?,
        timezone = ?,
        updated_at = ?
       WHERE id = ?`,
    )
      .bind(
        nextLang,
        nextUnit,
        nextReminderTime,
        nextQuietStart,
        nextQuietEnd,
        nextTimezone,
        nowMs,
        user.id,
      )
      .run();

    const updated = await c.env.DB.prepare(
      "SELECT * FROM users WHERE id = ? LIMIT 1",
    )
      .bind(user.id)
      .first<UserRow>();

    if (!updated) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(nextLang, {
          en: "We couldn't find your account.",
          pl: "Nie znaleziono Twojego konta.",
        }),
      });
    }

    return c.json({
      user: sanitizeUser(updated),
    });
  });

  // GET /v1/flags (Bearer JWT or Anonymous; strictly read-only KV!)
  app.get("/flags", optionalAuth, async (c) => {
    const user = c.get("user") ?? null;
    const resolved = await resolveFeatureFlags(c.env, user);
    return c.json(resolved);
  });

  // POST /v1/devices/push-token
  app.post("/devices/push-token", requireAuth, async (c) => {
    const { auth, user } = getAuthenticatedUser(c);
    const body = await parseBoundedJson(
      c.req.raw,
      PushTokenBodySchema,
      user.preferred_language,
    );
    const nowMs = Date.now();

    await c.env.DB.prepare(
      `UPDATE device_push_tokens SET
        apns_token = ?,
        apns_env = ?,
        device_name = COALESCE(?, device_name),
        updated_at = ?
       WHERE id = ? AND user_id = ?`,
    )
      .bind(
        body.apns_token.trim(),
        body.apns_env,
        body.device_name ?? null,
        nowMs,
        auth.deviceId,
        auth.userId,
      )
      .run();

    return c.json({
      registered: true,
      device_id: auth.deviceId,
      apns_env: body.apns_env,
    });
  });

  return app;
}
