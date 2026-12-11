export type AdapterMode = "mock" | "live";
export type ApnsEnvironment = "sandbox" | "production";
export type StoreKitEnvironment = "Sandbox" | "Production";

export interface Env {
  // Cloudflare Infrastructure Bindings
  DB: D1Database;
  PHOTOS_BUCKET: R2Bucket;
  FLAGS_KV: KVNamespace;

  // Integration Adapter Swap Modes (docs/08-integration-swap-guide.md)
  LLM_GATEWAY_MODE?: string;
  AUTH_VERIFIER_MODE?: string;
  APNS_MODE?: string;
  STOREKIT_VERIFIER_MODE?: string;

  // Cost Circuit Breaker Budget
  AI_DAILY_BUDGET_USD?: string;

  // Apple SIWA, APNs, and StoreKit Non-Secret Configuration
  APPLE_BUNDLE_ID?: string;
  APPLE_TEAM_ID?: string;
  APPLE_KEY_ID?: string;
  APNS_KEY_ID?: string;
  APNS_ENVIRONMENT?: string;
  STOREKIT_ENVIRONMENT?: string;

  // Encrypted Worker Secrets (wrangler secret put)
  JWT_SIGNING_KEY?: string;
  TOKEN_ENC_KEY?: string;
  APPLE_PRIVATE_KEY_P8?: string;
  APNS_KEY_P8?: string;
  GEMINI_API_KEY?: string;
  OPENAI_API_KEY?: string;
  TRACE_HASH_SALT?: string;
  APPLE_APP_STORE_ISSUER_ID?: string;
  APPLE_APP_STORE_KEY_ID?: string;
  APPLE_APP_STORE_PRIVATE_KEY_P8?: string;
}

export const DEFAULT_AI_DAILY_BUDGET_USD = 5.0;
export const DEFAULT_APPLE_BUNDLE_ID = "com.piszeprogramy.savia";

export function parseAdapterMode(raw: string | undefined): AdapterMode {
  return raw?.trim().toLowerCase() === "live" ? "live" : "mock";
}

export function getDailyBudgetUsd(env: Env): number {
  const raw = env.AI_DAILY_BUDGET_USD;
  if (!raw) {
    return DEFAULT_AI_DAILY_BUDGET_USD;
  }
  const parsed = Number.parseFloat(raw);
  if (!Number.isFinite(parsed) || parsed <= 0) {
    return DEFAULT_AI_DAILY_BUDGET_USD;
  }
  return parsed;
}

export function getAppleBundleId(env: Env): string {
  return env.APPLE_BUNDLE_ID?.trim() || DEFAULT_APPLE_BUNDLE_ID;
}

export function getApnsEnvironment(env: Env): ApnsEnvironment {
  return env.APNS_ENVIRONMENT?.trim().toLowerCase() === "production"
    ? "production"
    : "sandbox";
}

export function getStoreKitEnvironment(env: Env): StoreKitEnvironment {
  return env.STOREKIT_ENVIRONMENT?.trim() === "Production"
    ? "Production"
    : "Sandbox";
}
