import { env } from "cloudflare:workers";
import { CompactSign, SignJWT, exportJWK, exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import { beforeEach, describe, expect, it } from "vitest";
import { createApp } from "../src/app";
import { bytesToBase64Url, generateId, sha256Hex } from "../src/auth/crypto";
import { LiveAppleSIWAVerifier } from "../src/auth/live-siwa-verifier";
import { MockSIWAVerifier } from "../src/auth/mock-siwa-verifier";
import { LiveStoreKitJWSVerifier } from "../src/billing/live-storekit-verifier";
import { runDeletionSweep } from "../src/cron/deletion-sweep";
import type { Env } from "../src/env";
import { clearFlagCacheForTests } from "../src/flags/kv-flags";
import { LiveAPNsClient } from "../src/push/live-apns-client";
import {
  createTestAIController,
  makeJpegBytes,
  resetBackendState,
  seedRoomAndPlant,
  signInTestUser,
} from "./helpers";

/**
 * Builds a real cryptographically signed ASN.1 DER X.509 v3 certificate with
 * genuine Validity timestamps, ECDSA AlgorithmIdentifier OIDs, SubjectPublicKeyInfo,
 * and DER-encoded ECDSA signatureValue signed by `issuerPrivateKey`.
 */
async function buildSignedX509Der(options: {
  subjectSpkiDer: Uint8Array;
  issuerPrivateKey: CryptoKey;
  issuerCurve: "P-256" | "P-384";
  notBeforeMs: number;
  notAfterMs: number;
}): Promise<Uint8Array> {
  const derLen = (len: number): Uint8Array => {
    if (len < 0x80) {
      return new Uint8Array([len]);
    }
    if (len < 0x100) {
      return new Uint8Array([0x81, len]);
    }
    return new Uint8Array([0x82, (len >> 8) & 0xff, len & 0xff]);
  };

  const tlv = (tag: number, content: Uint8Array): Uint8Array => {
    const l = derLen(content.byteLength);
    const out = new Uint8Array(1 + l.byteLength + content.byteLength);
    out[0] = tag;
    out.set(l, 1);
    out.set(content, 1 + l.byteLength);
    return out;
  };

  const concat = (...arrays: Uint8Array[]): Uint8Array => {
    const total = arrays.reduce((acc, a) => acc + a.byteLength, 0);
    const out = new Uint8Array(total);
    let offset = 0;
    for (const a of arrays) {
      out.set(a, offset);
      offset += a.byteLength;
    }
    return out;
  };

  const encodeGeneralizedTime = (ms: number): Uint8Array => {
    const d = new Date(ms);
    const pad = (n: number, len = 2): string => String(n).padStart(len, "0");
    const str =
      `${pad(d.getUTCFullYear(), 4)}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}` +
      `${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}Z`;
    return tlv(0x18, new TextEncoder().encode(str));
  };

  const encodePositiveInteger = (bytes: Uint8Array): Uint8Array => {
    let start = 0;
    while (start < bytes.length - 1 && bytes[start] === 0x00) {
      start += 1;
    }
    const trimmed = bytes.slice(start);
    const needsLeadZero = (trimmed[0] ?? 0) >= 0x80;
    if (needsLeadZero) {
      const padded = new Uint8Array(trimmed.length + 1);
      padded[0] = 0x00;
      padded.set(trimmed, 1);
      return tlv(0x02, padded);
    }
    return tlv(0x02, trimmed);
  };

  // OID 1.2.840.10045.4.3.2 (ecdsa-with-SHA256) or 1.2.840.10045.4.3.3 (ecdsa-with-SHA384)
  const sigAlgOidBytes =
    options.issuerCurve === "P-384"
      ? new Uint8Array([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03])
      : new Uint8Array([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]);
  const sigAlg = tlv(0x30, tlv(0x06, sigAlgOidBytes));

  const version = tlv(0xa0, tlv(0x02, new Uint8Array([0x02]))); // v3
  const serial = tlv(0x02, new Uint8Array([0x01]));
  const issuer = tlv(0x30, new Uint8Array([]));
  const validity = tlv(
    0x30,
    concat(
      encodeGeneralizedTime(options.notBeforeMs),
      encodeGeneralizedTime(options.notAfterMs),
    ),
  );
  const subject = tlv(0x30, new Uint8Array([]));

  const tbsCert = tlv(
    0x30,
    concat(
      version,
      serial,
      sigAlg,
      issuer,
      validity,
      subject,
      options.subjectSpkiDer,
    ),
  );

  // Sign tbsCert with issuerPrivateKey (Web Crypto returns IEEE P1363 r || s)
  const hashName = options.issuerCurve === "P-384" ? "SHA-384" : "SHA-256";
  const coordSize = options.issuerCurve === "P-384" ? 48 : 32;
  const tbsCopy = new Uint8Array(tbsCert.byteLength);
  tbsCopy.set(tbsCert);
  const rawSigBuf = await crypto.subtle.sign(
    { name: "ECDSA", hash: hashName },
    options.issuerPrivateKey,
    tbsCopy.buffer,
  );
  const rawSig = new Uint8Array(rawSigBuf);
  const derEcdsaSig = tlv(
    0x30,
    concat(
      encodePositiveInteger(rawSig.slice(0, coordSize)),
      encodePositiveInteger(rawSig.slice(coordSize, coordSize * 2)),
    ),
  );
  const bitStringPayload = new Uint8Array(1 + derEcdsaSig.byteLength);
  bitStringPayload[0] = 0x00;
  bitStringPayload.set(derEcdsaSig, 1);
  const signatureValue = tlv(0x03, bitStringPayload);

  return tlv(0x30, concat(tbsCert, sigAlg, signatureValue));
}

describe("Auth, SIWA, Account Deletion, Preferences, KV Flags, and Billing", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  it("handles SIWA sign-in, encrypted refresh token storage, refresh rotation, and logout revocation", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);

    const session = await signInTestUser(app, env, {
      appleSub: "001234.abcdef",
      preferredLanguage: "pl",
      measurementUnit: "metric",
      timezone: "Europe/Warsaw",
    });

    // Verify encrypted Apple refresh token stored in D1 (never plaintext) and email is hashed
    const userRow = await env.DB.prepare("SELECT * FROM users WHERE id = ?")
      .bind(session.userId)
      .first<{ apple_refresh_token_enc: string; email_hash: string }>();

    expect(userRow?.apple_refresh_token_enc).toMatch(/^v1:/);
    expect(userRow?.apple_refresh_token_enc).not.toContain("code_001234");
    expect(userRow?.email_hash).toHaveLength(64);

    // Refresh token rotation succeeds once
    const refreshRes = await app.fetch(
      new Request("https://api.savia.test/v1/auth/refresh", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ refresh_token: session.refreshToken }),
      }),
      env,
    );
    expect(refreshRes.status).toBe(200);
    const rotated = (await refreshRes.json()) as {
      access_token: string;
      refresh_token: string;
    };
    expect(rotated.refresh_token).not.toBe(session.refreshToken);

    // Reusing old refresh token MUST fail with 401
    const replayRes = await app.fetch(
      new Request("https://api.savia.test/v1/auth/refresh", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ refresh_token: session.refreshToken }),
      }),
      env,
    );
    expect(replayRes.status).toBe(401);

    // Logout revokes device session immediately
    const logoutRes = await app.fetch(
      new Request("https://api.savia.test/v1/auth/logout", {
        method: "POST",
        headers: { authorization: `Bearer ${rotated.access_token}` },
      }),
      env,
    );
    expect(logoutRes.status).toBe(200);

    // Subsequent authenticated request with revoked device JWT fails with 401
    const afterLogoutRes = await app.fetch(
      new Request("https://api.savia.test/v1/me/preferences", {
        method: "PATCH",
        headers: {
          authorization: `Bearer ${rotated.access_token}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({ measurement_unit: "imperial" }),
      }),
      env,
    );
    expect(afterLogoutRes.status).toBe(401);
  });

  it("enforces fresh SIWA check on DELETE /v1/account, revokes Apple token, cascades D1, and purges R2", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);

    const session = await signInTestUser(app, env, { appleSub: "009999.delete" });
    await seedRoomAndPlant(env.DB, session.userId);

    // Upload a photo in R2 under this user's prefix
    const photoKey = `users/${session.userId}/photos/img_test/full.jpg`;
    await env.PHOTOS_BUCKET.put(photoKey, makeJpegBytes(128));

    // 1. Stale SIWA identity token (> 5 min) MUST be rejected
    const staleRes = await app.fetch(
      new Request("https://api.savia.test/v1/account", {
        method: "DELETE",
        headers: {
          authorization: `Bearer ${session.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          identity_token: `mock-siwa-stale:${session.appleSub}`,
        }),
      }),
      env,
    );
    expect(staleRes.status).toBe(401);

    // 2. Fresh SIWA token deletes everything cleanly
    const deleteRes = await app.fetch(
      new Request("https://api.savia.test/v1/account", {
        method: "DELETE",
        headers: {
          authorization: `Bearer ${session.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          identity_token: `mock-siwa:${session.appleSub}`,
        }),
      }),
      env,
    );
    expect(deleteRes.status).toBe(200);
    const deleteJson = (await deleteRes.json()) as {
      deleted: boolean;
      r2_objects_purged: number;
    };
    expect(deleteJson.deleted).toBe(true);
    expect(deleteJson.r2_objects_purged).toBe(1);

    // Apple refresh token was decrypted and sent to /auth/revoke
    expect(MockSIWAVerifier.getRevokedTokens()).toContain(
      `mock-apple-rt:code_${session.appleSub}`,
    );

    // D1 cascade deleted user, rooms, plants, and devices
    const remainingUser = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM users WHERE id = ?",
    )
      .bind(session.userId)
      .first<{ cnt: number }>();
    const remainingPlants = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM plants WHERE user_id = ?",
    )
      .bind(session.userId)
      .first<{ cnt: number }>();
    expect(remainingUser?.cnt).toBe(0);
    expect(remainingPlants?.cnt).toBe(0);

    // R2 prefix is empty
    const remainingR2 = await env.PHOTOS_BUCKET.list({
      prefix: `users/${session.userId}/`,
    });
    expect(remainingR2.objects.length).toBe(0);
  });

  it("cleans up pending deletion_jobs and prunes >30d ai_traces in hourly deletion sweep", async () => {
    const nowMs = Date.now();
    const prefix = "users/usr_deleted_overflow/";
    await env.PHOTOS_BUCKET.put(`${prefix}photos/a/full.jpg`, makeJpegBytes(64));
    await env.PHOTOS_BUCKET.put(`${prefix}photos/a/thumb.jpg`, makeJpegBytes(32));

    await env.DB.batch([
      env.DB.prepare(
        "INSERT INTO deletion_jobs (id, r2_prefix, status, created_at, completed_at) VALUES (?, ?, 'pending', ?, NULL)",
      ).bind(generateId("del"), prefix, nowMs - 1000),
      env.DB.prepare(
        `INSERT INTO ai_traces (
          trace_id, run_id, user_hash, plant_hash, locale, provider, model_id,
          model_tier, input_tokens, cached_input_tokens, output_tokens,
          estimated_cost_usd, latency_ms, schema_valid, created_at
        ) VALUES ('tr_old', 'r1', 'uh', 'ph', 'EN', 'gemini', 'gemini-3.1-flash-lite',
          'tier1_fast', 100, 0, 50, 0.0002, 400, 1, ?)`,
      ).bind(nowMs - 35 * 24 * 60 * 60 * 1000),
      env.DB.prepare(
        `INSERT INTO ai_traces (
          trace_id, run_id, user_hash, plant_hash, locale, provider, model_id,
          model_tier, input_tokens, cached_input_tokens, output_tokens,
          estimated_cost_usd, latency_ms, schema_valid, created_at
        ) VALUES ('tr_recent', 'r2', 'uh', 'ph', 'EN', 'gemini', 'gemini-3.1-flash-lite',
          'tier1_fast', 100, 0, 50, 0.0002, 400, 1, ?)`,
      ).bind(nowMs - 2 * 24 * 60 * 60 * 1000),
    ]);

    const sweep = await runDeletionSweep(env, { nowMs });
    expect(sweep.jobsCompletedAndRemoved).toBe(1);
    expect(sweep.r2ObjectsDeleted).toBe(2);
    expect(sweep.tracesPruned).toBe(1);

    const remainingJobs = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM deletion_jobs",
    ).first<{ cnt: number }>();
    const remainingTraces = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM ai_traces",
    ).first<{ cnt: number }>();
    expect(remainingJobs?.cnt).toBe(0);
    expect(remainingTraces?.cnt).toBe(1);
  });

  it("updates preferences, registers push token, and serves read-only KV flags with ZERO KV writes", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const session = await signInTestUser(app, env);

    // Update preferences (PL + imperial + Warsaw TZ)
    const prefRes = await app.fetch(
      new Request("https://api.savia.test/v1/me/preferences", {
        method: "PATCH",
        headers: {
          authorization: `Bearer ${session.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          preferred_language: "pl",
          measurement_unit: "imperial",
          reminder_time: "09:15",
          quiet_hours_start: "21:30",
          quiet_hours_end: "07:30",
          timezone: "Europe/Warsaw",
        }),
      }),
      env,
    );
    expect(prefRes.status).toBe(200);
    const prefJson = (await prefRes.json()) as {
      user: {
        preferred_language: string;
        measurement_unit: string;
        reminder_time: string;
        timezone: string;
      };
    };
    expect(prefJson.user.preferred_language).toBe("pl");
    expect(prefJson.user.measurement_unit).toBe("imperial");
    expect(prefJson.user.reminder_time).toBe("09:15");
    expect(prefJson.user.timezone).toBe("Europe/Warsaw");

    // Register APNs device token
    const pushRes = await app.fetch(
      new Request("https://api.savia.test/v1/devices/push-token", {
        method: "POST",
        headers: {
          authorization: `Bearer ${session.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          apns_token: "a".repeat(64),
          apns_env: "sandbox",
        }),
      }),
      env,
    );
    expect(pushRes.status).toBe(200);

    // Seed KV global flag and verify ZERO KV writes happen on GET /v1/flags
    await env.FLAGS_KV.put(
      "flags:global",
      JSON.stringify({ ai_web_search_enabled: false, ai_provider: "auto_failover" }),
    );
    clearFlagCacheForTests();

    let kvPutCalls = 0;
    const readOnlyKvProxy = new Proxy(env.FLAGS_KV, {
      get(target, prop, receiver) {
        if (prop === "put" || prop === "delete") {
          return () => {
            kvPutCalls += 1;
            throw new Error("KV writes are strictly forbidden on user paths!");
          };
        }
        const value = Reflect.get(target, prop, receiver);
        return typeof value === "function" ? value.bind(target) : value;
      },
    });

    const flagsEnv: Env = { ...env, FLAGS_KV: readOnlyKvProxy };
    const flagsRes = await app.fetch(
      new Request("https://api.savia.test/v1/flags", {
        method: "GET",
        headers: { authorization: `Bearer ${session.accessToken}` },
      }),
      flagsEnv,
    );
    expect(flagsRes.status).toBe(200);
    expect(kvPutCalls).toBe(0);
    const flagsJson = (await flagsRes.json()) as {
      flags: { ai_web_search_enabled: boolean; ai_provider: string };
    };
    expect(flagsJson.flags.ai_web_search_enabled).toBe(false);
    expect(flagsJson.flags.ai_provider).toBe("auto_failover");
  });

  it("syncs StoreKit 2 entitlements without ever overwriting owner ai_daily_quota = -1", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);

    const regularUser = await signInTestUser(app, env, { appleSub: "regular_u" });
    const ownerUser = await signInTestUser(app, env, { appleSub: "owner_u" });

    // Grant owner unlimited beta (-1)
    await env.DB.prepare("UPDATE users SET ai_daily_quota = -1 WHERE id = ?")
      .bind(ownerUser.userId)
      .run();

    // Regular user upgrades to Pro
    const proRes = await app.fetch(
      new Request("https://api.savia.test/v1/billing/verify", {
        method: "POST",
        headers: {
          authorization: `Bearer ${regularUser.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          signed_transaction_jws: "mock-jws:orig_tx_1001:com.piszeprogramy.savia.pro",
        }),
      }),
      env,
    );
    expect(proRes.status).toBe(200);
    const proJson = (await proRes.json()) as { active: boolean; daily_quota: number };
    expect(proJson.active).toBe(true);
    expect(proJson.daily_quota).toBe(120);

    // Owner verifies an expired receipt — ai_daily_quota MUST STAY -1!
    const ownerRes = await app.fetch(
      new Request("https://api.savia.test/v1/billing/verify", {
        method: "POST",
        headers: {
          authorization: `Bearer ${ownerUser.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          signed_transaction_jws: "mock-jws-expired:orig_tx_owner:com.piszeprogramy.savia.pro",
        }),
      }),
      env,
    );
    expect(ownerRes.status).toBe(200);
    const ownerJson = (await ownerRes.json()) as { active: boolean; daily_quota: number };
    expect(ownerJson.active).toBe(false);
    expect(ownerJson.daily_quota).toBe(-1);
  });

  it("cryptographically verifies full StoreKit 2 x5c cert chain + validity and rejects forged or expired chains", async () => {
    const nowMs = Date.now();
    // Generate P-384 root CA (mirroring Apple Root CA G3), P-256 leaf, and an attacker P-256 leaf
    const rootKeys = await generateKeyPair("ES384", { extractable: true });
    const leafKeys = await generateKeyPair("ES256", { extractable: true });
    const attackerKeys = await generateKeyPair("ES256", { extractable: true });

    const rootSpkiBuf = await crypto.subtle.exportKey("spki", rootKeys.publicKey);
    const leafSpkiBuf = await crypto.subtle.exportKey("spki", leafKeys.publicKey);
    const attackerSpkiBuf = await crypto.subtle.exportKey(
      "spki",
      attackerKeys.publicKey,
    );
    if (
      !(rootSpkiBuf instanceof ArrayBuffer) ||
      !(leafSpkiBuf instanceof ArrayBuffer) ||
      !(attackerSpkiBuf instanceof ArrayBuffer)
    ) {
      throw new Error("Expected ArrayBuffer SPKI exports");
    }

    const validNotBefore = nowMs - 86_400_000;
    const validNotAfter = nowMs + 86_400_000 * 30;

    // 1. Real self-signed P-384 root cert
    const rootCertDer = await buildSignedX509Der({
      subjectSpkiDer: new Uint8Array(rootSpkiBuf),
      issuerPrivateKey: rootKeys.privateKey,
      issuerCurve: "P-384",
      notBeforeMs: validNotBefore,
      notAfterMs: validNotAfter,
    });
    const trustedRootFingerprint = await sha256Hex(rootCertDer);

    // 2. Legitimate P-256 leaf cert signed by root CA
    const leafCertDer = await buildSignedX509Der({
      subjectSpkiDer: new Uint8Array(leafSpkiBuf),
      issuerPrivateKey: rootKeys.privateKey,
      issuerCurve: "P-384",
      notBeforeMs: validNotBefore,
      notAfterMs: validNotAfter,
    });

    // 3. Forged attacker self-signed leaf cert paired with the real trusted root
    const forgedLeafCertDer = await buildSignedX509Der({
      subjectSpkiDer: new Uint8Array(attackerSpkiBuf),
      issuerPrivateKey: attackerKeys.privateKey,
      issuerCurve: "P-256",
      notBeforeMs: validNotBefore,
      notAfterMs: validNotAfter,
    });

    // 4. Expired leaf cert signed by real root CA
    const expiredLeafCertDer = await buildSignedX509Der({
      subjectSpkiDer: new Uint8Array(leafSpkiBuf),
      issuerPrivateKey: rootKeys.privateKey,
      issuerCurve: "P-384",
      notBeforeMs: nowMs - 86_400_000 * 10,
      notAfterMs: nowMs - 10_000,
    });

    const payloadBytes = new TextEncoder().encode(
      JSON.stringify({
        originalTransactionId: "2000000123456789",
        transactionId: "2000000999999999",
        productId: "com.piszeprogramy.savia.pro.yearly",
        bundleId: "com.piszeprogramy.savia",
        environment: "Sandbox",
        expiresDate: nowMs + 86_400_000,
      }),
    );

    const toB64 = (bytes: Uint8Array): string =>
      btoa(String.fromCharCode(...bytes));

    const validJws = await new CompactSign(payloadBytes)
      .setProtectedHeader({
        alg: "ES256",
        x5c: [toB64(leafCertDer), toB64(rootCertDer)],
      })
      .sign(leafKeys.privateKey);

    const forgedChainJws = await new CompactSign(payloadBytes)
      .setProtectedHeader({
        alg: "ES256",
        x5c: [toB64(forgedLeafCertDer), toB64(rootCertDer)],
      })
      .sign(attackerKeys.privateKey);

    const expiredLeafJws = await new CompactSign(payloadBytes)
      .setProtectedHeader({
        alg: "ES256",
        x5c: [toB64(expiredLeafCertDer), toB64(rootCertDer)],
      })
      .sign(leafKeys.privateKey);

    const liveVerifier = new LiveStoreKitJWSVerifier(env, [trustedRootFingerprint]);

    // Legitimate chain succeeds
    const verified = await liveVerifier.verifySignedTransaction(validJws, nowMs);
    expect(verified.isActive).toBe(true);
    expect(verified.originalTransactionId).toBe("2000000123456789");

    // CRITICAL: Forged [attackerSelfSignedLeaf, trustedRoot] MUST be rejected!
    await expect(
      liveVerifier.verifySignedTransaction(forgedChainJws, nowMs),
    ).rejects.toThrow();

    // CRITICAL: Expired leaf cert in otherwise signed chain MUST be rejected!
    await expect(
      liveVerifier.verifySignedTransaction(expiredLeafJws, nowMs),
    ).rejects.toThrow();

    // Untrusted root (Apple Root CA G3 pinning without test root override) MUST be rejected
    const strictVerifier = new LiveStoreKitJWSVerifier(env);
    await expect(
      strictVerifier.verifySignedTransaction(validJws, nowMs),
    ).rejects.toThrow();
  });

  it("never lets StoreKit subscription or owner -1 bypass global ai_agent_enabled kill switch", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);

    const proUser = await signInTestUser(app, env, { appleSub: "pro_kill_test" });
    const ownerUser = await signInTestUser(app, env, { appleSub: "owner_kill_test" });
    const proSeed = await seedRoomAndPlant(env.DB, proUser.userId);
    const ownerSeed = await seedRoomAndPlant(env.DB, ownerUser.userId);

    await env.DB.batch([
      env.DB.prepare(
        "UPDATE users SET storekit_original_tx_id = 'orig_tx_pro' WHERE id = ?",
      ).bind(proUser.userId),
      env.DB.prepare("UPDATE users SET ai_daily_quota = -1 WHERE id = ?").bind(
        ownerUser.userId,
      ),
    ]);

    // Operator activates global emergency kill switch while paywall is enabled
    await env.FLAGS_KV.put(
      "flags:global",
      JSON.stringify({ ai_agent_enabled: false, ai_paywall_enabled: true }),
    );
    clearFlagCacheForTests();

    // Both Pro subscriber and Owner MUST receive ai_agent_enabled === false and HTTP 503 on chat turn
    for (const [acct, plantId] of [
      [proUser, proSeed.plantId],
      [ownerUser, ownerSeed.plantId],
    ] as const) {
      const flagRes = await app.fetch(
        new Request("https://api.savia.test/v1/flags", {
          headers: { authorization: `Bearer ${acct.accessToken}` },
        }),
        env,
      );
      const flagJson = (await flagRes.json()) as {
        flags: { ai_agent_enabled: boolean };
      };
      expect(flagJson.flags.ai_agent_enabled).toBe(false);

      const chatRes = await app.fetch(
        new Request("https://api.savia.test/v1/chat/turn", {
          method: "POST",
          headers: {
            authorization: `Bearer ${acct.accessToken}`,
            "content-type": "application/json",
            "idempotency-key": `kill-check-${crypto.randomUUID()}`,
          },
          body: JSON.stringify({ plant_id: plantId, message: "Hi Savia!" }),
        }),
        env,
      );
      expect(chatRes.status).toBe(503);
    }

    expect(ai.turnCalls.length).toBe(0);
  });

  it("caches Apple JWKS in KV and refreshes once on unknown kid in LiveAppleSIWAVerifier", async () => {
    const key1 = await generateKeyPair("RS256", { extractable: true });
    const key2 = await generateKeyPair("RS256", { extractable: true });
    const jwk1 = { ...(await exportJWK(key1.publicKey)), kid: "kid-old", alg: "RS256", use: "sig" };
    const jwk2 = { ...(await exportJWK(key2.publicKey)), kid: "kid-new", alg: "RS256", use: "sig" };

    // Pre-cache old JWKS in KV
    await env.FLAGS_KV.put("apple:jwks", JSON.stringify({ keys: [jwk1] }));

    let jwksFetchCount = 0;
    const mockFetch: typeof fetch = async (input) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
      if (url === "https://appleid.apple.com/auth/keys") {
        jwksFetchCount += 1;
        return new Response(JSON.stringify({ keys: [jwk1, jwk2] }), {
          status: 200,
          headers: { "content-type": "application/json" },
        });
      }
      return new Response("Not Found", { status: 404 });
    };

    const tokenSignedWithNewKid = await new SignJWT({ email: "botanist@example.com" })
      .setProtectedHeader({ alg: "RS256", kid: "kid-new" })
      .setIssuer("https://appleid.apple.com")
      .setAudience("com.piszeprogramy.savia")
      .setSubject("apple.live.sub.42")
      .setIssuedAt()
      .setExpirationTime("5m")
      .sign(key2.privateKey);

    const verifier = new LiveAppleSIWAVerifier(env, mockFetch);
    const verified = await verifier.verifyIdentityToken(tokenSignedWithNewKid, {
      maxAgeSeconds: 300,
    });

    expect(verified.appleSub).toBe("apple.live.sub.42");
    expect(jwksFetchCount).toBe(1);

    // Bogus unknown kid within 60s cooldown MUST NOT hammer Apple JWKS or burn KV writes
    const bogusToken = await new SignJWT({})
      .setProtectedHeader({ alg: "RS256", kid: "kid-bogus-flood" })
      .setIssuer("https://appleid.apple.com")
      .setAudience("com.piszeprogramy.savia")
      .setSubject("apple.live.sub.99")
      .setIssuedAt()
      .setExpirationTime("5m")
      .sign(key2.privateKey);
    await expect(verifier.verifyIdentityToken(bogusToken)).rejects.toThrow();
    expect(jwksFetchCount).toBe(1);

    expect(bytesToBase64Url(new Uint8Array([1, 2, 3])).length).toBeGreaterThan(0);
  });

  it("signs ES256 provider JWTs and handles 410 token invalidation in LiveAPNsClient", async () => {
    const { publicKey, privateKey } = await generateKeyPair("ES256", {
      extractable: true,
    });
    const pkcs8Pem = await exportPKCS8(privateKey);

    let capturedAuth = "";
    let capturedUrl = "";
    let callCount = 0;

    const mockFetch: typeof fetch = async (input, init) => {
      callCount += 1;
      capturedUrl =
        typeof input === "string"
          ? input
          : input instanceof URL
            ? input.toString()
            : input.url;
      const headers = new Headers(init?.headers);
      capturedAuth = headers.get("authorization") ?? "";

      if (callCount === 1) {
        return new Response(null, {
          status: 200,
          headers: { "apns-id": "apns-id-123" },
        });
      }
      return new Response(JSON.stringify({ reason: "Unregistered" }), {
        status: 410,
        headers: { "content-type": "application/json" },
      });
    };

    const apnsEnv: Env = {
      ...env,
      APNS_KEY_P8: pkcs8Pem,
      APNS_KEY_ID: "APNSKEY123",
      APPLE_TEAM_ID: "TEAM123456",
      APPLE_BUNDLE_ID: "com.piszeprogramy.savia",
    };

    const client = new LiveAPNsClient(apnsEnv, mockFetch);
    const okRes = await client.sendNotification("devtoken01", "sandbox", {
      title: "Morning check-in",
      body: "Time to check soil moisture in Living Room.",
      category: "SAVIA_MORNING_CHECKIN",
    });
    expect(okRes.ok).toBe(true);
    expect(okRes.apnsId).toBe("apns-id-123");
    expect(capturedUrl).toBe("https://api.sandbox.push.apple.com/3/device/devtoken01");

    const jwtToken = capturedAuth.replace(/^bearer\s+/i, "");
    const verified = await jwtVerify(jwtToken, publicKey, {
      algorithms: ["ES256"],
      issuer: "TEAM123456",
    });
    expect(verified.protectedHeader.kid).toBe("APNSKEY123");

    const goneRes = await client.sendNotification("devtoken02", "production", {
      title: "Morning check-in",
      body: "Check soil",
    });
    expect(goneRes.ok).toBe(false);
    expect(goneRes.status).toBe(410);
    expect(goneRes.shouldInvalidateToken).toBe(true);
    expect(capturedUrl).toBe("https://api.push.apple.com/3/device/devtoken02");
  });
});
