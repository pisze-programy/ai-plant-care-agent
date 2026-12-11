import { Hono } from "hono";
import { z } from "zod";
import {
  REFRESH_TOKEN_TTL_MS,
  createSessionJwt,
  decryptRefreshToken,
  encryptRefreshToken,
  generateId,
  generateOpaqueToken,
  sha256Hex,
} from "../auth/crypto";
import {
  getAuthenticatedUser,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import { createSIWAVerifier } from "../auth/siwa-verifier";
import {
  MAX_R2_DELETE_SUBREQUESTS_PER_HTTP,
  purgeR2PrefixBatched,
  sanitizeUser,
} from "../db/repository";
import type { Env } from "../env";
import { parseBoundedJson } from "../guardrails/payload";
import {
  AppError,
  MeasurementUnitSchema,
  PreferredLanguageSchema,
  consumerMessage,
  type DevicePushTokenRow,
  type UserRow,
} from "../types";

const AppleSignInBodySchema = z.object({
  identity_token: z.string().min(1).max(8192),
  authorization_code: z.string().min(1).max(2048).optional(),
  device_name: z.string().min(1).max(120).optional(),
  preferred_language: PreferredLanguageSchema.optional(),
  measurement_unit: MeasurementUnitSchema.optional(),
  timezone: z.string().min(1).max(64).optional(),
});

const RefreshBodySchema = z.object({
  refresh_token: z.string().min(16).max(512),
});

const DeleteAccountBodySchema = z.object({
  identity_token: z.string().min(1).max(8192),
});

const ACCOUNT_DELETION_FRESHNESS_SECONDS = 5 * 60; // 5 minutes (Apple Guideline 5.1.1(v))

export function createAuthRoutes(): Hono<{
  Bindings: Env;
  Variables: AppVariables;
}> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // POST /v1/auth/apple — Verify SIWA identityToken, exchange authorizationCode, mint tokens
  app.post("/apple", async (c) => {
    const lang = c.get("requestLang");
    const body = await parseBoundedJson(c.req.raw, AppleSignInBodySchema, lang);
    const nowMs = Date.now();

    const verifier = createSIWAVerifier(c.env);
    const verified = await verifier.verifyIdentityToken(body.identity_token, {
      nowMs,
    });

    let encryptedAppleRefresh: string | null = null;
    if (body.authorization_code) {
      const exchanged = await verifier.exchangeAuthorizationCode(
        body.authorization_code,
      );
      if (exchanged.refreshToken) {
        encryptedAppleRefresh = await encryptRefreshToken(
          exchanged.refreshToken,
          c.env,
        );
      }
    }

    const emailHash = verified.email
      ? await sha256Hex(verified.email.trim().toLowerCase())
      : null;

    let user = await c.env.DB.prepare(
      "SELECT * FROM users WHERE apple_sub = ? LIMIT 1",
    )
      .bind(verified.appleSub)
      .first<UserRow>();

    if (!user) {
      const userId = generateId("usr");
      const preferredLanguage = body.preferred_language ?? lang;
      const measurementUnit = body.measurement_unit ?? "metric";
      const timezone = body.timezone ?? "UTC";

      await c.env.DB.prepare(
        `INSERT INTO users (
          id, apple_sub, email_hash, preferred_language, measurement_unit,
          apple_refresh_token_enc, ai_daily_quota, feature_overrides_json,
          reminder_time, quiet_hours_start, quiet_hours_end, timezone,
          created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, 20, '{}', '08:30', '22:00', '08:00', ?, ?, ?)`,
      )
        .bind(
          userId,
          verified.appleSub,
          emailHash,
          preferredLanguage,
          measurementUnit,
          encryptedAppleRefresh,
          timezone,
          nowMs,
          nowMs,
        )
        .run();

      user = await c.env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1")
        .bind(userId)
        .first<UserRow>();
    } else if (encryptedAppleRefresh || emailHash) {
      await c.env.DB.prepare(
        `UPDATE users SET
          apple_refresh_token_enc = COALESCE(?, apple_refresh_token_enc),
          email_hash = COALESCE(?, email_hash),
          updated_at = ?
        WHERE id = ?`,
      )
        .bind(encryptedAppleRefresh, emailHash, nowMs, user.id)
        .run();

      user = await c.env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1")
        .bind(user.id)
        .first<UserRow>();
    }

    if (!user) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: consumerMessage(lang, {
          en: "We couldn't sign you in right now. Please try again.",
          pl: "Nie udało się zalogować. Spróbuj ponownie.",
        }),
        internalMessage: "Upserted user row missing after insert/update.",
      });
    }

    const deviceId = generateId("dev");
    const refreshToken = generateOpaqueToken(32);
    const refreshTokenHash = await sha256Hex(refreshToken);
    const refreshExpiresAt = nowMs + REFRESH_TOKEN_TTL_MS;

    await c.env.DB.prepare(
      `INSERT INTO device_push_tokens (
        id, user_id, device_name, apns_token, apns_env,
        refresh_token_hash, refresh_expires_at, revoked_at, created_at, updated_at
      ) VALUES (?, ?, ?, NULL, 'production', ?, ?, NULL, ?, ?)`,
    )
      .bind(
        deviceId,
        user.id,
        body.device_name ?? "iPhone",
        refreshTokenHash,
        refreshExpiresAt,
        nowMs,
        nowMs,
      )
      .run();

    const { accessToken, expiresInSeconds } = await createSessionJwt(
      { userId: user.id, deviceId, appleSub: user.apple_sub },
      c.env,
      nowMs,
    );

    return c.json({
      access_token: accessToken,
      expires_in: expiresInSeconds,
      refresh_token: refreshToken,
      device_id: deviceId,
      user: sanitizeUser(user),
    });
  });

  // POST /v1/auth/refresh — Rotate device refresh token and mint 15-minute access JWT
  app.post("/refresh", async (c) => {
    const lang = c.get("requestLang");
    const body = await parseBoundedJson(c.req.raw, RefreshBodySchema, lang);
    const nowMs = Date.now();
    const tokenHash = await sha256Hex(body.refresh_token);

    const device = await c.env.DB.prepare(
      `SELECT * FROM device_push_tokens
       WHERE refresh_token_hash = ? AND revoked_at IS NULL AND refresh_expires_at > ?
       LIMIT 1`,
    )
      .bind(tokenHash, nowMs)
      .first<DevicePushTokenRow>();

    if (!device) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: consumerMessage(lang, {
          en: "Your session has expired. Please sign in again.",
          pl: "Twoja sesja wygasła. Zaloguj się ponownie.",
        }),
        internalMessage: "Refresh token not found, revoked, or expired.",
      });
    }

    const user = await c.env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1")
      .bind(device.user_id)
      .first<UserRow>();

    if (!user) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: consumerMessage(lang, {
          en: "Your session has expired. Please sign in again.",
          pl: "Twoja sesja wygasła. Zaloguj się ponownie.",
        }),
        internalMessage: "User associated with refresh token no longer exists.",
      });
    }

    const nextRefreshToken = generateOpaqueToken(32);
    const nextRefreshHash = await sha256Hex(nextRefreshToken);
    const nextExpiresAt = nowMs + REFRESH_TOKEN_TTL_MS;

    const updateRes = await c.env.DB.prepare(
      `UPDATE device_push_tokens SET
        refresh_token_hash = ?, refresh_expires_at = ?, updated_at = ?
       WHERE id = ? AND refresh_token_hash = ? AND revoked_at IS NULL`,
    )
      .bind(nextRefreshHash, nextExpiresAt, nowMs, device.id, tokenHash)
      .run();

    if ((updateRes.meta.changes ?? 0) === 0) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: consumerMessage(lang, {
          en: "Your session was refreshed elsewhere. Please sign in again.",
          pl: "Twoja sesja została odświeżona w innym miejscu. Zaloguj się ponownie.",
        }),
        internalMessage: "Concurrent refresh token reuse detected.",
      });
    }

    const { accessToken, expiresInSeconds } = await createSessionJwt(
      { userId: user.id, deviceId: device.id, appleSub: user.apple_sub },
      c.env,
      nowMs,
    );

    return c.json({
      access_token: accessToken,
      expires_in: expiresInSeconds,
      refresh_token: nextRefreshToken,
      device_id: device.id,
    });
  });

  // POST /v1/auth/logout — Revoke current device session row
  app.post("/logout", requireAuth, async (c) => {
    const { auth } = getAuthenticatedUser(c);
    const nowMs = Date.now();

    await c.env.DB.prepare(
      "UPDATE device_push_tokens SET revoked_at = ?, updated_at = ? WHERE id = ? AND user_id = ?",
    )
      .bind(nowMs, nowMs, auth.deviceId, auth.userId)
      .run();

    return c.json({ ok: true });
  });

  return app;
}

export function createAccountRoutes(): Hono<{
  Bindings: Env;
  Variables: AppVariables;
}> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // DELETE /v1/account — Apple Guideline 5.1.1(v) Hard Account Deletion
  app.delete("/", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const lang = user.preferred_language;
    const nowMs = Date.now();

    const headerToken = c.req.header("x-apple-identity-token")?.trim();
    let identityToken = headerToken ?? "";
    if (!identityToken) {
      const body = await parseBoundedJson(
        c.req.raw,
        DeleteAccountBodySchema,
        lang,
      );
      identityToken = body.identity_token;
    }

    const verifier = createSIWAVerifier(c.env);
    const verified = await verifier.verifyIdentityToken(identityToken, {
      maxAgeSeconds: ACCOUNT_DELETION_FRESHNESS_SECONDS,
      nowMs,
    });

    if (verified.appleSub !== user.apple_sub) {
      throw new AppError({
        status: 403,
        code: "FORBIDDEN",
        userMessage: consumerMessage(lang, {
          en: "Please confirm with the same Apple Account you used to sign in.",
          pl: "Potwierdź tym samym kontem Apple, którego użyto do logowania.",
        }),
        internalMessage: "SIWA appleSub mismatch during DELETE /v1/account.",
      });
    }

    // Revoke Apple refresh token at https://appleid.apple.com/auth/revoke
    if (user.apple_refresh_token_enc) {
      const plainRefresh = await decryptRefreshToken(
        user.apple_refresh_token_enc,
        c.env,
      );
      await verifier.revokeRefreshToken(plainRefresh);
    }

    // Purge user R2 photo prefix within Free Tier subrequest ceiling (<= 40 subrequests)
    const r2Prefix = `users/${user.id}/`;
    const r2Purge = await purgeR2PrefixBatched(
      c.env.PHOTOS_BUCKET,
      r2Prefix,
      MAX_R2_DELETE_SUBREQUESTS_PER_HTTP,
    );

    const statements: D1PreparedStatement[] = [];
    if (r2Purge.hasMore) {
      statements.push(
        c.env.DB.prepare(
          `INSERT INTO deletion_jobs (id, r2_prefix, status, created_at, completed_at)
           VALUES (?, ?, 'pending', ?, NULL)`,
        ).bind(generateId("del"), r2Prefix, nowMs),
      );
    }

    // Cascade-delete user and all user-owned child tables in D1 (PRAGMA foreign_keys = ON)
    statements.push(
      c.env.DB.prepare("DELETE FROM users WHERE id = ?").bind(user.id),
    );

    await c.env.DB.batch(statements);

    return c.json({
      deleted: true,
      deleted_at_utc: new Date(nowMs).toISOString(),
      r2_objects_purged: r2Purge.deletedCount,
      cleanup_queued: r2Purge.hasMore,
    });
  });

  return app;
}
