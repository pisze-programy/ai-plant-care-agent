import { SignJWT, importPKCS8 } from "jose";
import { getAppleBundleId, type ApnsEnvironment, type Env } from "../env";
import { AppError } from "../types";
import type { APNsClient, APNsPushPayload, APNsSendResult } from "./apns-client";

const APNS_PRODUCTION_HOST = "https://api.push.apple.com";
const APNS_SANDBOX_HOST = "https://api.sandbox.push.apple.com";
const PROVIDER_TOKEN_CACHE_TTL_MS = 50 * 60 * 1000; // 50 minutes (Apple limit is 60 min)

interface CachedProviderToken {
  jwt: string;
  expiresAtMs: number;
}

interface APNsErrorBody {
  reason?: string;
}

/**
 * Direct Apple Push Notification service HTTP/2 client using ES256 `.p8` tokens
 * (docs/08-integration-swap-guide.md Section 5). Zero third-party push SDKs.
 */
export class LiveAPNsClient implements APNsClient {
  private readonly env: Env;
  private readonly fetchImpl: typeof fetch;
  private cachedToken: CachedProviderToken | null = null;

  constructor(env: Env, fetchImpl: typeof fetch = fetch) {
    this.env = env;
    this.fetchImpl = fetchImpl;
  }

  public async sendNotification(
    deviceToken: string,
    apnsEnv: ApnsEnvironment,
    payload: APNsPushPayload,
  ): Promise<APNsSendResult> {
    const providerJwt = await this.getProviderJwt();
    const host =
      apnsEnv === "production" ? APNS_PRODUCTION_HOST : APNS_SANDBOX_HOST;
    const bundleId = getAppleBundleId(this.env);
    const encodedToken = encodeURIComponent(deviceToken.trim());

    const aps: Record<string, unknown> = {
      alert: {
        title: payload.title,
        body: payload.body,
      },
      sound: "default",
    };

    if (payload.category) {
      aps["category"] = payload.category;
    }
    if (payload.threadId) {
      aps["thread-id"] = payload.threadId;
    }
    if (payload.badge !== undefined) {
      aps["badge"] = payload.badge;
    }

    const body: Record<string, unknown> = {
      aps,
      ...(payload.roomId ? { room_id: payload.roomId } : {}),
      ...(payload.plantIds ? { plant_ids: payload.plantIds } : {}),
      ...(payload.customData ?? {}),
    };

    const response = await this.fetchImpl(`${host}/3/device/${encodedToken}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${providerJwt}`,
        "apns-topic": bundleId,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "content-type": "application/json",
      },
      body: JSON.stringify(body),
    });

    const apnsId = response.headers.get("apns-id");

    if (response.ok) {
      return {
        ok: true,
        status: response.status,
        apnsId,
        reason: null,
        shouldInvalidateToken: false,
      };
    }

    let reason: string | null = null;
    try {
      const errorJson = (await response.json()) as APNsErrorBody;
      reason = typeof errorJson.reason === "string" ? errorJson.reason : null;
    } catch {
      reason = null;
    }

    const shouldInvalidateToken =
      response.status === 410 ||
      reason === "BadDeviceToken" ||
      reason === "Unregistered" ||
      reason === "DeviceTokenNotForTopic";

    return {
      ok: false,
      status: response.status,
      apnsId,
      reason,
      shouldInvalidateToken,
    };
  }

  private async getProviderJwt(): Promise<string> {
    const nowMs = Date.now();
    if (this.cachedToken && nowMs < this.cachedToken.expiresAtMs) {
      return this.cachedToken.jwt;
    }

    const privateKeyPem = this.env.APNS_KEY_P8?.trim();
    const keyId = this.env.APNS_KEY_ID?.trim();
    const teamId = this.env.APPLE_TEAM_ID?.trim();

    if (!privateKeyPem || !keyId || !teamId) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: "Push delivery is temporarily unavailable.",
        internalMessage: "Missing APNS_KEY_P8, APNS_KEY_ID, or APPLE_TEAM_ID.",
      });
    }

    const signingKey = await importPKCS8(privateKeyPem, "ES256");
    const iatSec = Math.floor(nowMs / 1000);

    const jwt = await new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: keyId })
      .setIssuer(teamId)
      .setIssuedAt(iatSec)
      .sign(signingKey);

    this.cachedToken = {
      jwt,
      expiresAtMs: nowMs + PROVIDER_TOKEN_CACHE_TTL_MS,
    };

    return jwt;
  }
}
