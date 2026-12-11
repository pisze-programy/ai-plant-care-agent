import { z } from "zod";
import type { Env } from "../env";
import {
  DEFAULT_FEATURE_FLAGS,
  FeatureFlagsSchema,
  type FeatureFlags,
  type UserRow,
} from "../types";

export const GLOBAL_FLAGS_KV_KEY = "flags:global";
const MEMORY_CACHE_TTL_MS = 60 * 1000; // 60 seconds (~1,440 KV reads/day per isolate)

const PartialFlagsSchema = FeatureFlagsSchema.partial();

interface CachedGlobalFlags {
  flags: FeatureFlags;
  expiresAtMs: number;
}

let cachedGlobalFlags: CachedGlobalFlags | null = null;

export interface ResolvedFlagsResult {
  flags: FeatureFlags;
  entitlements: {
    has_active_subscription: boolean;
    is_unlimited_beta: boolean;
    daily_limit: number;
  };
}

export function clearFlagCacheForTests(): void {
  cachedGlobalFlags = null;
}

/**
 * Reads `flags:global` strictly read-only from Workers KV (ZERO KV writes on user paths!).
 */
async function readGlobalFlagsReadOnly(
  env: Env,
  nowMs: number,
  bypassCache: boolean,
): Promise<FeatureFlags> {
  if (!bypassCache && cachedGlobalFlags && nowMs < cachedGlobalFlags.expiresAtMs) {
    return { ...cachedGlobalFlags.flags };
  }

  let merged: FeatureFlags = { ...DEFAULT_FEATURE_FLAGS };

  try {
    const raw = await env.FLAGS_KV.get(GLOBAL_FLAGS_KV_KEY);
    if (raw) {
      const parsedJson: unknown = JSON.parse(raw);
      const parsed = PartialFlagsSchema.safeParse(parsedJson);
      if (parsed.success) {
        merged = {
          ...merged,
          ...parsed.data,
        };
      }
    }
  } catch {
    // Gracefully fall back to compiled defaults if KV returns malformed JSON or is unavailable.
  }

  cachedGlobalFlags = {
    flags: merged,
    expiresAtMs: nowMs + MEMORY_CACHE_TTL_MS,
  };

  return { ...merged };
}

function parseUserOverrides(rawJson: string): Partial<FeatureFlags> {
  if (!rawJson || rawJson === "{}") {
    return {};
  }
  try {
    const parsedJson: unknown = JSON.parse(rawJson);
    const parsed = PartialFlagsSchema.safeParse(parsedJson);
    return parsed.success ? parsed.data : {};
  } catch {
    return {};
  }
}

/**
 * Evaluates feature flags in canonical priority order (docs/03-cloud-backend.md Section 9):
 *   1. Per-user override (`users.feature_overrides_json` and `users.ai_daily_quota`)
 *   2. Verified StoreKit 2 entitlement (`users.storekit_original_tx_id`)
 *   3. Global remote KV flags (`flags:global`, cached 60s, read-only)
 *   4. Local fallback defaults (`DEFAULT_FEATURE_FLAGS`)
 */
export async function resolveFeatureFlags(
  env: Env,
  user?: UserRow | null,
  options?: { nowMs?: number; bypassCache?: boolean },
): Promise<ResolvedFlagsResult> {
  const nowMs = options?.nowMs ?? Date.now();
  const bypassCache = options?.bypassCache ?? false;

  const globalFlags = await readGlobalFlagsReadOnly(env, nowMs, bypassCache);
  const userOverrides = user ? parseUserOverrides(user.feature_overrides_json) : {};

  const mergedFlags: FeatureFlags = {
    ...globalFlags,
    ...userOverrides,
  };

  const hasActiveSubscription = Boolean(user?.storekit_original_tx_id);
  const isUnlimitedBeta = user?.ai_daily_quota === -1;

  // Note: StoreKit 2 entitlements expand quota and unlock paywall tiers,
  // but NEVER override the global `ai_agent_enabled` emergency kill switch
  // (only explicit `users.feature_overrides_json` can override per user).
  const dailyLimit = user
    ? user.ai_daily_quota === -1
      ? 250
      : user.ai_daily_quota
    : 20;

  return {
    flags: mergedFlags,
    entitlements: {
      has_active_subscription: hasActiveSubscription,
      is_unlimited_beta: isUnlimitedBeta,
      daily_limit: dailyLimit,
    },
  };
}

export const PartialFeatureFlagsInputSchema = z.object({
  overrides: PartialFlagsSchema,
});
