import { Hono } from "hono";
import { z } from "zod";
import {
  getAuthenticatedUser,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import {
  FREE_USER_DAILY_QUOTA,
  PRO_SUBSCRIBER_DAILY_QUOTA,
  createStoreKitVerifier,
} from "../billing/storekit-verifier";
import type { Env } from "../env";
import { parseBoundedJson } from "../guardrails/payload";

const VerifyBillingBodySchema = z
  .object({
    signed_transaction_jws: z.string().min(1).max(32_768),
  })
  .strict();

export function createBillingRoutes(): Hono<{
  Bindings: Env;
  Variables: AppVariables;
}> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // POST /v1/billing/verify — Sync StoreKit 2 JWS entitlement without overwriting owner `-1`
  app.post("/verify", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const body = await parseBoundedJson(
      c.req.raw,
      VerifyBillingBodySchema,
      user.preferred_language,
    );
    const nowMs = Date.now();

    const verifier = createStoreKitVerifier(c.env);
    const verified = await verifier.verifySignedTransaction(
      body.signed_transaction_jws,
      nowMs,
    );

    const isOwnerUnlimited = user.ai_daily_quota === -1;
    const nextQuota = isOwnerUnlimited
      ? -1
      : verified.isActive
        ? Math.max(user.ai_daily_quota, PRO_SUBSCRIBER_DAILY_QUOTA)
        : FREE_USER_DAILY_QUOTA;

    const nextOriginalTxId = verified.isActive
      ? verified.originalTransactionId
      : null;

    await c.env.DB.prepare(
      `UPDATE users SET
        storekit_original_tx_id = ?,
        ai_daily_quota = ?,
        updated_at = ?
       WHERE id = ?`,
    )
      .bind(nextOriginalTxId, nextQuota, nowMs, user.id)
      .run();

    return c.json({
      active: verified.isActive,
      product_id: verified.productId,
      original_transaction_id: verified.originalTransactionId,
      expires_at_utc: verified.expiresAtMs
        ? new Date(verified.expiresAtMs).toISOString()
        : null,
      daily_quota: nextQuota,
    });
  });

  return app;
}
