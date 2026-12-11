import { computeTraceHash } from "../auth/crypto";
import { getDailyBudgetUsd, type Env } from "../env";
import { AppError, consumerMessage, type UserRow } from "../types";

// ---------------------------------------------------------------------------
// Ironclad Anti-Loop & Spend Circuit Breaker Constants (docs/04 Section 8.4)
// ---------------------------------------------------------------------------

export const MAX_RUNS_PER_MINUTE = 6;
export const MAX_RUNS_PER_HOUR = 40;
export const OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY = 250;

export const MAX_PHOTO_INGESTS_PER_MINUTE = 15;
export const MAX_PHOTO_INGESTS_PER_HOUR = 60;
export const MAX_PHOTO_INGESTS_PER_DAY_REGULAR = 80;

export const BUDGET_DEGRADE_THRESHOLD = 0.8;
export const BUDGET_HARD_STOP_THRESHOLD = 1.0;

export const DEFAULT_TRACE_SALT = "savia-local-trace-salt";

export interface CircuitBreakerDecision {
  allowed: true;
  degradedToTier1: boolean;
  runsLastMinute: number;
  runsLastHour: number;
  runsToday: number;
  effectiveDailyLimit: number;
  dailySpendUsd: number;
  dailyBudgetUsd: number;
}

export interface PhotoIngestGuardrailDecision {
  allowed: true;
  degradedToTier1: boolean;
  ingestsLastMinute: number;
  ingestsLastHour: number;
  ingestsToday: number;
  effectiveDailyLimit: number;
  dailySpendUsd: number;
  dailyBudgetUsd: number;
}

export interface CronBudgetDecision {
  allowProactiveCron: boolean;
  dailySpendUsd: number;
  dailyBudgetUsd: number;
  utilizationRatio: number;
}

export function getUtcDayStartMs(nowMs: number): number {
  const date = new Date(nowMs);
  return Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
}

export function getSecondsUntilNextUtcDay(nowMs: number): number {
  const nextDayMs = getUtcDayStartMs(nowMs) + 24 * 60 * 60 * 1000;
  return Math.max(60, Math.ceil((nextDayMs - nowMs) / 1000));
}

export function getTraceSalt(env: Env): string {
  return env.TRACE_HASH_SALT?.trim() || DEFAULT_TRACE_SALT;
}

interface CountRow {
  cnt: number;
}

interface SumUsdRow {
  total_usd: number;
}

/**
 * Evaluates all per-user and global cost circuit breakers in ONE D1 batch:
 *   1. Sliding window burst cap: `MAX_RUNS_PER_MINUTE = 6`, `MAX_RUNS_PER_HOUR = 40` -> HTTP 429 + Retry-After
 *   2. Per-user daily D1 quota: regular users obey `users.ai_daily_quota`; owner `-1` STILL obeys
 *      `OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY = 250` so runaway bugs can never drain a credit card!
 *   3. Global daily USD budget (`AI_DAILY_BUDGET_USD`):
 *      Sums `ai_runs.estimated_cost_usd` (chat turns) PLUS `ai_traces.estimated_cost_usd`
 *      for `model_tier IN ('ingestion', 'cron_triage')` (zero double-counting!):
 *      - `>= 100%` -> HTTP 503 with calm, zero-jargon localized message
 *      - `>= 80%` -> `degradedToTier1 = true`
 */
export async function checkUserAndBudgetCircuitBreakers(
  db: D1Database,
  env: Env,
  user: UserRow,
  nowMs = Date.now(),
): Promise<CircuitBreakerDecision> {
  const oneMinuteAgoMs = nowMs - 60 * 1000;
  const oneHourAgoMs = nowMs - 60 * 60 * 1000;
  const utcDayStartMs = getUtcDayStartMs(nowMs);
  const dailyBudgetUsd = getDailyBudgetUsd(env);

  const [minuteRes, hourRes, dayRes, runSpendRes, traceSpendRes] =
    await db.batch([
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_runs WHERE user_id = ? AND created_at >= ?",
        )
        .bind(user.id, oneMinuteAgoMs),
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_runs WHERE user_id = ? AND created_at >= ?",
        )
        .bind(user.id, oneHourAgoMs),
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_runs WHERE user_id = ? AND created_at >= ?",
        )
        .bind(user.id, utcDayStartMs),
      db
        .prepare(
          "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_runs WHERE created_at >= ?",
        )
        .bind(utcDayStartMs),
      db
        .prepare(
          "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_traces WHERE created_at >= ? AND model_tier IN ('ingestion', 'cron_triage')",
        )
        .bind(utcDayStartMs),
    ]);

  const runsLastMinute = Number(
    (minuteRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const runsLastHour = Number(
    (hourRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const runsToday = Number(
    (dayRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const runsSpendUsd = Number(
    (runSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0,
  );
  const nonRunTraceSpendUsd = Number(
    (traceSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0,
  );
  const dailySpendUsd = runsSpendUsd + nonRunTraceSpendUsd;

  // 1. Burst rate limits (6/min, 40/hr)
  if (runsLastMinute >= MAX_RUNS_PER_MINUTE) {
    throw new AppError({
      status: 429,
      code: "RATE_LIMITED",
      retryAfterSeconds: 60,
      userMessage: consumerMessage(user.preferred_language, {
        en: "Let's take a quick breather — send your next message in about a minute.",
        pl: "Chwilka przerwy — wyślij kolejną wiadomość za około minutę.",
      }),
      internalMessage: `Per-minute burst cap reached (${runsLastMinute}/${MAX_RUNS_PER_MINUTE}).`,
    });
  }

  if (runsLastHour >= MAX_RUNS_PER_HOUR) {
    throw new AppError({
      status: 429,
      code: "RATE_LIMITED",
      retryAfterSeconds: 300,
      userMessage: consumerMessage(user.preferred_language, {
        en: "You've sent quite a few messages this hour. Please try again in a few minutes.",
        pl: "Wysłano sporo wiadomości w tej godzinie. Spróbuj ponownie za kilka minut.",
      }),
      internalMessage: `Per-hour burst cap reached (${runsLastHour}/${MAX_RUNS_PER_HOUR}).`,
    });
  }

  // 2. Per-user daily limit (owner -1 STILL capped at OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY = 250)
  const effectiveDailyLimit =
    user.ai_daily_quota === -1
      ? OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY
      : Math.max(0, user.ai_daily_quota);

  if (runsToday >= effectiveDailyLimit) {
    throw new AppError({
      status: 429,
      code: "DAILY_LIMIT_REACHED",
      retryAfterSeconds: getSecondsUntilNextUtcDay(nowMs),
      userMessage: consumerMessage(user.preferred_language, {
        en: "You've reached today's plant care message limit. You can still browse your Care Journal, and chat resets tomorrow.",
        pl: "Osiągnięto dzisiejszy limit wiadomości. Nadal możesz przeglądać Historię pielęgnacji, a czat odnowi się jutro.",
      }),
      internalMessage: `Daily run cap reached (${runsToday}/${effectiveDailyLimit}).`,
    });
  }

  // 3. Global daily USD spend breaker
  const utilization = dailyBudgetUsd > 0 ? dailySpendUsd / dailyBudgetUsd : 1;

  if (utilization >= BUDGET_HARD_STOP_THRESHOLD) {
    throw new AppError({
      status: 503,
      code: "SERVICE_BUSY",
      retryAfterSeconds: 900,
      userMessage: consumerMessage(user.preferred_language, {
        en: "Savia is taking a short rest because many plant lovers are chatting right now. Your plants and journal are safe — please try again later.",
        pl: "Savia potrzebuje krótkiej przerwy, bo teraz rozmawia z nią wielu miłośników roślin. Twoje rośliny i historia są bezpieczne — spróbuj ponownie za jakiś czas.",
      }),
      internalMessage: `Global daily USD spend ceiling reached ($${dailySpendUsd.toFixed(4)} / $${dailyBudgetUsd.toFixed(2)}).`,
    });
  }

  return {
    allowed: true,
    degradedToTier1: utilization >= BUDGET_DEGRADE_THRESHOLD,
    runsLastMinute,
    runsLastHour,
    runsToday,
    effectiveDailyLimit,
    dailySpendUsd,
    dailyBudgetUsd,
  };
}

/**
 * Enforces per-user burst/daily caps AND unified global USD budget breakers
 * before running LLM photo captioning / onboarding on `POST /v1/photos/ingest`.
 * Allows fast batch camera onboarding walks (up to 15/min, 60/hr) while stopping
 * runaway loops and capping owner `-1` at `OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY = 250`.
 */
export async function checkPhotoIngestGuardrails(
  db: D1Database,
  env: Env,
  user: UserRow,
  nowMs = Date.now(),
): Promise<PhotoIngestGuardrailDecision> {
  const oneMinuteAgoMs = nowMs - 60 * 1000;
  const oneHourAgoMs = nowMs - 60 * 60 * 1000;
  const utcDayStartMs = getUtcDayStartMs(nowMs);
  const dailyBudgetUsd = getDailyBudgetUsd(env);
  const userHash = await computeTraceHash(user.id, getTraceSalt(env));

  const [minuteRes, hourRes, dayRes, runSpendRes, traceSpendRes] =
    await db.batch([
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_traces WHERE user_hash = ? AND model_tier = 'ingestion' AND created_at >= ?",
        )
        .bind(userHash, oneMinuteAgoMs),
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_traces WHERE user_hash = ? AND model_tier = 'ingestion' AND created_at >= ?",
        )
        .bind(userHash, oneHourAgoMs),
      db
        .prepare(
          "SELECT COUNT(*) AS cnt FROM ai_traces WHERE user_hash = ? AND model_tier = 'ingestion' AND created_at >= ?",
        )
        .bind(userHash, utcDayStartMs),
      db
        .prepare(
          "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_runs WHERE created_at >= ?",
        )
        .bind(utcDayStartMs),
      db
        .prepare(
          "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_traces WHERE created_at >= ? AND model_tier IN ('ingestion', 'cron_triage')",
        )
        .bind(utcDayStartMs),
    ]);

  const ingestsLastMinute = Number(
    (minuteRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const ingestsLastHour = Number(
    (hourRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const ingestsToday = Number(
    (dayRes?.results?.[0] as CountRow | undefined)?.cnt ?? 0,
  );
  const dailySpendUsd =
    Number((runSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0) +
    Number(
      (traceSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0,
    );

  if (ingestsLastMinute >= MAX_PHOTO_INGESTS_PER_MINUTE) {
    throw new AppError({
      status: 429,
      code: "RATE_LIMITED",
      retryAfterSeconds: 60,
      userMessage: consumerMessage(user.preferred_language, {
        en: "You're adding photos quickly — pause for a minute and continue.",
        pl: "Dodajesz zdjęcia bardzo szybko — odczekaj minutę i kontynuuj.",
      }),
      internalMessage: `Photo ingest per-minute cap reached (${ingestsLastMinute}/${MAX_PHOTO_INGESTS_PER_MINUTE}).`,
    });
  }

  if (ingestsLastHour >= MAX_PHOTO_INGESTS_PER_HOUR) {
    throw new AppError({
      status: 429,
      code: "RATE_LIMITED",
      retryAfterSeconds: 300,
      userMessage: consumerMessage(user.preferred_language, {
        en: "You've added lots of photos this hour. Please try again in a few minutes.",
        pl: "Dodano sporo zdjęć w tej godzinie. Spróbuj ponownie za kilka minut.",
      }),
      internalMessage: `Photo ingest per-hour cap reached (${ingestsLastHour}/${MAX_PHOTO_INGESTS_PER_HOUR}).`,
    });
  }

  const effectiveDailyLimit =
    user.ai_daily_quota === -1
      ? OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY
      : Math.max(MAX_PHOTO_INGESTS_PER_DAY_REGULAR, user.ai_daily_quota);

  if (ingestsToday >= effectiveDailyLimit) {
    throw new AppError({
      status: 429,
      code: "DAILY_LIMIT_REACHED",
      retryAfterSeconds: getSecondsUntilNextUtcDay(nowMs),
      userMessage: consumerMessage(user.preferred_language, {
        en: "You've reached today's photo upload limit. You can add more plants tomorrow.",
        pl: "Osiągnięto dzisiejszy limit dodawania zdjęć. Kolejne rośliny dodasz jutro.",
      }),
      internalMessage: `Photo ingest daily cap reached (${ingestsToday}/${effectiveDailyLimit}).`,
    });
  }

  const utilization = dailyBudgetUsd > 0 ? dailySpendUsd / dailyBudgetUsd : 1;
  if (utilization >= BUDGET_HARD_STOP_THRESHOLD) {
    throw new AppError({
      status: 503,
      code: "SERVICE_BUSY",
      retryAfterSeconds: 900,
      userMessage: consumerMessage(user.preferred_language, {
        en: "Savia is taking a short rest right now. Please try adding your photo again in a little while.",
        pl: "Savia potrzebuje teraz krótkiej przerwy. Spróbuj dodać zdjęcie za chwilę.",
      }),
      internalMessage: `Global daily USD spend ceiling reached during photo ingest ($${dailySpendUsd.toFixed(4)} / $${dailyBudgetUsd.toFixed(2)}).`,
    });
  }

  return {
    allowed: true,
    degradedToTier1: utilization >= BUDGET_DEGRADE_THRESHOLD,
    ingestsLastMinute,
    ingestsLastHour,
    ingestsToday,
    effectiveDailyLimit,
    dailySpendUsd,
    dailyBudgetUsd,
  };
}

/**
 * Checks whether proactive morning check-in Crons may run (`< 80%` unified daily USD budget).
 */
export async function checkGlobalBudgetForCron(
  db: D1Database,
  env: Env,
  nowMs = Date.now(),
): Promise<CronBudgetDecision> {
  const utcDayStartMs = getUtcDayStartMs(nowMs);
  const dailyBudgetUsd = getDailyBudgetUsd(env);

  const [runSpendRes, traceSpendRes] = await db.batch([
    db
      .prepare(
        "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_runs WHERE created_at >= ?",
      )
      .bind(utcDayStartMs),
    db
      .prepare(
        "SELECT COALESCE(SUM(estimated_cost_usd), 0) AS total_usd FROM ai_traces WHERE created_at >= ? AND model_tier IN ('ingestion', 'cron_triage')",
      )
      .bind(utcDayStartMs),
  ]);

  const dailySpendUsd =
    Number((runSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0) +
    Number(
      (traceSpendRes?.results?.[0] as SumUsdRow | undefined)?.total_usd ?? 0,
    );
  const utilizationRatio =
    dailyBudgetUsd > 0 ? dailySpendUsd / dailyBudgetUsd : 1;

  return {
    allowProactiveCron: utilizationRatio < BUDGET_DEGRADE_THRESHOLD,
    dailySpendUsd,
    dailyBudgetUsd,
    utilizationRatio,
  };
}
