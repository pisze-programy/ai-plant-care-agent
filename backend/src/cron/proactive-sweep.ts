import {
  MIN_PROACTIVE_SPACING_MS,
  type SaviaAIService,
} from "../ai/contracts";
import { redactBeforeTruncate } from "../ai/utils";
import { computeTraceHash, generateId } from "../auth/crypto";
import {
  findOrCreateThreadForPlant,
  findOrCreateThreadForRoom,
  getNextMessageSeq,
} from "../db/repository";
import type { Env } from "../env";
import { resolveFeatureFlags } from "../flags/kv-flags";
import {
  BUDGET_DEGRADE_THRESHOLD,
  checkGlobalBudgetForCron,
  getTraceSalt,
  getUtcDayStartMs,
} from "../guardrails/circuit-breaker";
import { createAPNsClient, type APNsClient } from "../push/apns-client";
import {
  toContextLanguage,
  type DevicePushTokenRow,
  type PlantRow,
  type ProactiveJobRow,
  type RoomRow,
  type UserRow,
} from "../types";

export const MAX_CRON_LLM_CALLS_PER_TICK = 25;
export const MAX_PROACTIVE_JOBS_PER_USER_PER_DAY = 3;
export const STALE_LOCK_MS = 5 * 60 * 1000; // 5 minutes
export const MAX_PROACTIVE_RETRY_COUNT = 2; // Permanently 'dead_letter' on 3rd failure

export interface ProactiveSweepSummary {
  skippedReason: "flag_disabled" | "budget_degraded" | null;
  recoveredStaleLocks: number;
  deadLetteredStaleLocks: number;
  batchesClaimed: number;
  llmCallsMade: number;
  messagesSent: number;
  pushesDispatched: number;
  pushDispatchErrors: number;
  smartSilenceBatches: number;
  skippedQuietHours: number;
  skippedDailyUserCap: number;
  failedBatches: number;
}

function parseHhMmToMinutes(hhmm: string): number {
  const parts = hhmm.split(":");
  const hours = Number.parseInt(parts[0] ?? "0", 10);
  const mins = Number.parseInt(parts[1] ?? "0", 10);
  if (!Number.isFinite(hours) || !Number.isFinite(mins)) {
    return 0;
  }
  return Math.max(0, Math.min(1439, hours * 60 + mins));
}

export function getLocalMinutesOfDay(nowMs: number, timeZone: string): number {
  let effectiveTz = timeZone;
  try {
    new Intl.DateTimeFormat("en-GB", { timeZone: effectiveTz }).format(new Date(0));
  } catch {
    effectiveTz = "UTC";
  }

  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: effectiveTz,
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).formatToParts(new Date(nowMs));

  const hourStr = parts.find((p) => p.type === "hour")?.value ?? "00";
  const minStr = parts.find((p) => p.type === "minute")?.value ?? "00";
  const hour = Number.parseInt(hourStr, 10) % 24;
  const min = Number.parseInt(minStr, 10) % 60;
  return hour * 60 + min;
}

/**
 * Returns true if the user is currently inside their Quiet Hours window OR before
 * their configured morning `reminder_time` in their local `timezone`.
 */
export function isWithinQuietHoursOrBeforeReminder(
  nowMs: number,
  user: Pick<
    UserRow,
    "timezone" | "quiet_hours_start" | "quiet_hours_end" | "reminder_time"
  >,
): boolean {
  const localMin = getLocalMinutesOfDay(nowMs, user.timezone);
  const quietStart = parseHhMmToMinutes(user.quiet_hours_start);
  const quietEnd = parseHhMmToMinutes(user.quiet_hours_end);
  const reminderMin = parseHhMmToMinutes(user.reminder_time);

  let inQuietHours = false;
  if (quietStart > quietEnd) {
    // Overnight window, e.g., 22:00 -> 08:00
    inQuietHours = localMin >= quietStart || localMin < quietEnd;
  } else if (quietStart < quietEnd) {
    // Same-day window, e.g., 13:00 -> 15:00
    inQuietHours = localMin >= quietStart && localMin < quietEnd;
  }

  if (inQuietHours) {
    return true;
  }

  // Wait until the user's preferred morning check-in time.
  return localMin < reminderMin;
}

/**
 * Validates that a scheduled proactive check obeys `due_at >= nowMs + 12h`.
 */
export function isValidProactiveSpacing(dueAtMs: number, nowMs: number): boolean {
  return dueAtMs >= nowMs + MIN_PROACTIVE_SPACING_MS;
}

/**
 * Calm Morning Check-In Sweep (`* /15 * * * *`).
 *
 * Enforces:
 * - Global KV flag `ai_proactive_crons_enabled` and `< 80%` USD daily budget gate
 * - Stale lock recovery (> 5 min) with `retry_count <= 2` -> `'dead_letter'` on 3rd failure
 * - Atomic claim lock (`UPDATE ... WHERE id = ? AND status = 'pending'`)
 * - Per-tick LLM ceiling (`MAX_CRON_LLM_CALLS_PER_TICK = 25`)
 * - Per-user daily cap (`MAX_PROACTIVE_JOBS_PER_USER_PER_DAY = 3`)
 * - Quiet Hours & morning reminder_time in user's local timezone
 * - Room-level grouping (at most 1 calm brief per room) and Smart Silence (0 alerts when healthy)
 * - Minimum `+12h` spacing on rescheduled checks
 */
export async function runProactiveSweep(
  env: Env,
  aiService: SaviaAIService,
  options?: { nowMs?: number; apnsClient?: APNsClient },
): Promise<ProactiveSweepSummary> {
  const nowMs = options?.nowMs ?? Date.now();
  const apnsClient = options?.apnsClient ?? createAPNsClient(env);

  const summary: ProactiveSweepSummary = {
    skippedReason: null,
    recoveredStaleLocks: 0,
    deadLetteredStaleLocks: 0,
    batchesClaimed: 0,
    llmCallsMade: 0,
    messagesSent: 0,
    pushesDispatched: 0,
    pushDispatchErrors: 0,
    smartSilenceBatches: 0,
    skippedQuietHours: 0,
    skippedDailyUserCap: 0,
    failedBatches: 0,
  };

  // 1. Check global KV feature flag (read-only)
  const { flags: globalFlags } = await resolveFeatureFlags(env, null, { nowMs });
  if (!globalFlags.ai_proactive_crons_enabled) {
    summary.skippedReason = "flag_disabled";
    return summary;
  }

  // 2. Check global daily USD budget (< 80% required for proactive crons)
  const budget = await checkGlobalBudgetForCron(env.DB, env, nowMs);
  if (!budget.allowProactiveCron) {
    summary.skippedReason = "budget_degraded";
    return summary;
  }

  // 3. Stale lock recovery (> 5 min)
  const staleCutoffMs = nowMs - STALE_LOCK_MS;
  const deadLetterStaleRes = await env.DB.prepare(
    `UPDATE proactive_jobs SET
      status = 'dead_letter',
      retry_count = retry_count + 1,
      locked_at = NULL,
      last_error = 'stale_lock_exceeded_retries',
      updated_at = ?
     WHERE status = 'processing' AND locked_at IS NOT NULL AND locked_at < ?
       AND retry_count >= ?`,
  )
    .bind(nowMs, staleCutoffMs, MAX_PROACTIVE_RETRY_COUNT)
    .run();
  summary.deadLetteredStaleLocks = deadLetterStaleRes.meta.changes ?? 0;

  const recoverStaleRes = await env.DB.prepare(
    `UPDATE proactive_jobs SET
      status = 'pending',
      retry_count = retry_count + 1,
      locked_at = NULL,
      last_error = 'recovered_stale_lock',
      updated_at = ?
     WHERE status = 'processing' AND locked_at IS NOT NULL AND locked_at < ?
       AND retry_count < ?`,
  )
    .bind(nowMs, staleCutoffMs, MAX_PROACTIVE_RETRY_COUNT)
    .run();
  summary.recoveredStaleLocks = recoverStaleRes.meta.changes ?? 0;

  // 4. Query due pending jobs using idx_proactive_jobs_due
  const dueResult = await env.DB.prepare(
    `SELECT * FROM proactive_jobs
     WHERE status = 'pending' AND due_at <= ?
     ORDER BY due_at ASC
     LIMIT 100`,
  )
    .bind(nowMs)
    .all<ProactiveJobRow>();

  const dueJobs = dueResult.results ?? [];
  if (dueJobs.length === 0) {
    return summary;
  }

  // 5. Group due jobs by (user_id, room_id) so each room receives at most 1 calm brief
  const grouped = new Map<string, ProactiveJobRow[]>();
  for (const job of dueJobs) {
    const key = `${job.user_id}::${job.room_id ?? "__unassigned__"}`;
    const list = grouped.get(key) ?? [];
    list.push(job);
    grouped.set(key, list);
  }

  const utcDayStartMs = getUtcDayStartMs(nowMs);
  const traceSalt = getTraceSalt(env);
  let cumulativeDailySpendUsd = budget.dailySpendUsd;
  const maxCronSpendCeilingUsd = budget.dailyBudgetUsd * BUDGET_DEGRADE_THRESHOLD;
  const userCache = new Map<string, UserRow | null>();
  const userDailySentCountCache = new Map<string, number>();

  for (const batchJobs of grouped.values()) {
    if (
      summary.llmCallsMade >= MAX_CRON_LLM_CALLS_PER_TICK ||
      cumulativeDailySpendUsd >= maxCronSpendCeilingUsd
    ) {
      break;
    }

    const firstJob = batchJobs[0];
    if (!firstJob) {
      continue;
    }

    const userId = firstJob.user_id;
    const roomId = firstJob.room_id;

    let user = userCache.get(userId);
    if (user === undefined) {
      user = await env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1")
        .bind(userId)
        .first<UserRow>();
      userCache.set(userId, user ?? null);
    }
    if (!user) {
      continue;
    }

    // Per-user flag override check
    const { flags: userFlags } = await resolveFeatureFlags(env, user, { nowMs });
    if (!userFlags.ai_proactive_crons_enabled) {
      continue;
    }

    // Quiet Hours & reminder_time check in user's local timezone
    if (isWithinQuietHoursOrBeforeReminder(nowMs, user)) {
      summary.skippedQuietHours += 1;
      continue;
    }

    // Per-user daily proactive cap (MAX_PROACTIVE_JOBS_PER_USER_PER_DAY = 3)
    let sentToday = userDailySentCountCache.get(userId);
    if (sentToday === undefined) {
      const countRow = await env.DB.prepare(
        `SELECT COUNT(*) AS cnt FROM proactive_jobs
         WHERE user_id = ? AND status = 'sent' AND updated_at >= ?`,
      )
        .bind(userId, utcDayStartMs)
        .first<{ cnt: number }>();
      sentToday = Number(countRow?.cnt ?? 0);
      userDailySentCountCache.set(userId, sentToday);
    }

    if (sentToday >= MAX_PROACTIVE_JOBS_PER_USER_PER_DAY) {
      summary.skippedDailyUserCap += 1;
      continue;
    }

    const remainingForUser = MAX_PROACTIVE_JOBS_PER_USER_PER_DAY - sentToday;
    const eligibleJobs = batchJobs.slice(0, remainingForUser);

    // 6. Atomic claim lock on each job in the room batch
    const claimedJobs: ProactiveJobRow[] = [];
    for (const job of eligibleJobs) {
      const claimRes = await env.DB.prepare(
        `UPDATE proactive_jobs SET
          status = 'processing',
          locked_at = ?,
          updated_at = ?
         WHERE id = ? AND status = 'pending'`,
      )
        .bind(nowMs, nowMs, job.id)
        .run();

      if ((claimRes.meta.changes ?? 0) === 1) {
        claimedJobs.push(job);
      }
    }

    if (claimedJobs.length === 0) {
      continue; // Another concurrent Cron tick already claimed these jobs
    }

    summary.batchesClaimed += 1;

    // Track whether the proactive message & job status were durably committed to D1
    let pushDispatchTarget: {
      threadId: string;
      title: string;
      body: string;
      plantIds: string[];
    } | null = null;

    try {
      // Load room and active plants for this batch
      const room = roomId
        ? await env.DB.prepare(
            "SELECT * FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
          )
            .bind(roomId, userId)
            .first<RoomRow>()
        : null;

      const plantsResult = roomId
        ? await env.DB.prepare(
            "SELECT * FROM plants WHERE user_id = ? AND room_id = ? AND deleted_at IS NULL",
          )
            .bind(userId, roomId)
            .all<PlantRow>()
        : await env.DB.prepare(
            "SELECT * FROM plants WHERE user_id = ? AND id = ? AND deleted_at IS NULL",
          )
            .bind(userId, firstJob.plant_id)
            .all<PlantRow>();

      const plants = plantsResult.results ?? [];
      const activePlants = plants.filter(
        (p) => p.paused_until === null || p.paused_until <= nowMs,
      );

      // If every target plant is paused or soft-deleted, silently complete without calling LLM or alerting
      const activePlantIds = new Set(activePlants.map((p) => p.id));
      const activeClaimedJobs = claimedJobs.filter((j) =>
        activePlantIds.has(j.plant_id),
      );

      if (activeClaimedJobs.length === 0) {
        const cancelStatements = claimedJobs.map((j) =>
          env.DB.prepare(
            "UPDATE proactive_jobs SET status = 'cancelled', locked_at = NULL, updated_at = ? WHERE id = ?",
          ).bind(nowMs, j.id),
        );
        await env.DB.batch(cancelStatements);
        summary.smartSilenceBatches += 1;
        continue;
      }

      // 7. Call Botanical AI Triage (Tier 1)
      summary.llmCallsMade += 1;
      const triageStartedMs = Date.now();
      const triage = await aiService.triageProactiveRoom({
        env,
        user,
        room: room ?? null,
        plants: activePlants,
        dueJobs: activeClaimedJobs,
        flags: userFlags,
        nowMs,
      });
      const triageLatencyMs = Math.max(0, Date.now() - triageStartedMs);
      cumulativeDailySpendUsd += triage.estimatedCostUsd;

      const primaryJob = activeClaimedJobs[0] ?? claimedJobs[0];
      if (!primaryJob) {
        continue;
      }

      const [userHash, plantHash] = await Promise.all([
        computeTraceHash(userId, traceSalt),
        computeTraceHash(primaryJob.plant_id, traceSalt),
      ]);

      const cronTraceStatement = env.DB.prepare(
        `INSERT INTO ai_traces (
          trace_id, run_id, user_hash, plant_hash, locale, provider, model_id,
          model_tier, input_tokens, cached_input_tokens, output_tokens,
          image_tokens, image_tokens_saved, expert_escalated, web_search_used,
          tools_called_json, estimated_cost_usd, latency_ms, compaction_triggered,
          retry_count, failover_used, schema_valid, error_code, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, 'cron_triage', ?, 0, ?, 0, 0, 0, 0, '[]', ?, ?, 0, 0, 0, 1, NULL, ?)`,
      ).bind(
        generateId("trc"),
        `cron_${primaryJob.id}`,
        userHash,
        plantHash,
        toContextLanguage(user.preferred_language),
        triage.provider,
        triage.modelId,
        triage.inputTokens,
        triage.outputTokens,
        triage.estimatedCostUsd,
        triageLatencyMs,
        nowMs,
      );

      // 8. Smart Silence: healthy room sends 0 alerts and 0 messages!
      if (triage.smartSilence) {
        const silenceStatements: D1PreparedStatement[] = claimedJobs.map((j) =>
          env.DB.prepare(
            "UPDATE proactive_jobs SET status = 'completed', locked_at = NULL, last_error = NULL, updated_at = ? WHERE id = ?",
          ).bind(nowMs, j.id),
        );
        silenceStatements.push(cronTraceStatement);
        await env.DB.batch(silenceStatements);
        summary.smartSilenceBatches += 1;
        continue;
      }

      // 9. Commit 1 calm proactive message in D1 + mark jobs 'sent' + record cron_triage spend trace
      const thread = room
        ? await findOrCreateThreadForRoom(env.DB, userId, room.id, nowMs)
        : await findOrCreateThreadForPlant(
            env.DB,
            userId,
            primaryJob.plant_id,
            roomId,
            nowMs,
          );

      const nextSeq = await getNextMessageSeq(env.DB, thread.id);
      const messageId = generateId("msg");

      const commitStatements: D1PreparedStatement[] = [
        env.DB.prepare(
          `INSERT INTO ai_messages (
            id, user_id, thread_id, seq, role, content_text, compact_summary,
            action_cards_json, tool_receipts_json, attached_photo_ids_json,
            model_used, created_at
          ) VALUES (?, ?, ?, ?, 'proactive', ?, ?, ?, NULL, NULL, ?, ?)`,
        ).bind(
          messageId,
          userId,
          thread.id,
          nextSeq,
          triage.body,
          triage.compactSummary.slice(0, 160),
          JSON.stringify(triage.actionCards),
          triage.modelId,
          nowMs,
        ),
        cronTraceStatement,
      ];

      for (const job of claimedJobs) {
        commitStatements.push(
          env.DB.prepare(
            `UPDATE proactive_jobs SET
              status = 'sent',
              locked_at = NULL,
              last_error = NULL,
              updated_at = ?
             WHERE id = ?`,
          ).bind(nowMs, job.id),
        );
      }

      // Apply any rescheduled follow-ups STRICTLY enforcing min_next_due_at >= now + 12h
      for (const suggestion of triage.rescheduleSuggestions) {
        if (!isValidProactiveSpacing(suggestion.dueAtMs, nowMs)) {
          continue; // Hard invariant: reject spacing < 12h
        }
        if (!activePlantIds.has(suggestion.plantId)) {
          continue;
        }
        commitStatements.push(
          env.DB.prepare(
            `INSERT INTO proactive_jobs (
              id, user_id, room_id, plant_id, job_type, due_at,
              suggested_action_json, prompt_goal, status, retry_count,
              locked_at, last_error, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, '{}', ?, 'pending', 0, NULL, NULL, ?, ?)`,
          ).bind(
            generateId("job"),
            userId,
            roomId,
            suggestion.plantId,
            suggestion.jobType,
            suggestion.dueAtMs,
            suggestion.promptGoal.slice(0, 240),
            nowMs,
            nowMs,
          ),
        );
      }

      await env.DB.batch(commitStatements);
      summary.messagesSent += 1;
      userDailySentCountCache.set(userId, sentToday + claimedJobs.length);

      pushDispatchTarget = {
        threadId: thread.id,
        title: triage.title,
        body: triage.body,
        plantIds: activeClaimedJobs.map((j) => j.plant_id),
      };
    } catch (err: unknown) {
      // Failure BEFORE D1 commit: increment retry_count, record redacted last_error, dead-letter on 3rd failure (> 2)
      summary.failedBatches += 1;
      const errorText = redactBeforeTruncate(
        err instanceof Error ? err.message : "Unknown proactive sweep error",
        400,
      );

      const retryStatements = claimedJobs.map((job) => {
        const nextRetryCount = job.retry_count + 1;
        const nextStatus =
          nextRetryCount > MAX_PROACTIVE_RETRY_COUNT ? "dead_letter" : "pending";
        return env.DB.prepare(
          `UPDATE proactive_jobs SET
            status = ?,
            retry_count = ?,
            locked_at = NULL,
            last_error = ?,
            updated_at = ?
           WHERE id = ?`,
        ).bind(nextStatus, nextRetryCount, errorText, nowMs, job.id);
      });

      await env.DB.batch(retryStatements);
    }

    // 10. Isolated Direct APNs push dispatch AFTER durable D1 commit.
    // A network throw here MUST NEVER revert already-committed 'sent' jobs or duplicate messages.
    if (pushDispatchTarget) {
      try {
        const devicesRes = await env.DB.prepare(
          `SELECT * FROM device_push_tokens
           WHERE user_id = ? AND revoked_at IS NULL AND apns_token IS NOT NULL`,
        )
          .bind(userId)
          .all<DevicePushTokenRow>();

        const devices = devicesRes.results ?? [];
        for (const device of devices) {
          if (!device.apns_token) {
            continue;
          }
          try {
            const pushResult = await apnsClient.sendNotification(
              device.apns_token,
              device.apns_env,
              {
                title: pushDispatchTarget.title,
                body: pushDispatchTarget.body,
                category: "SAVIA_MORNING_CHECKIN",
                threadId: pushDispatchTarget.threadId,
                roomId: roomId ?? undefined,
                plantIds: pushDispatchTarget.plantIds,
              },
            );

            if (pushResult.ok) {
              summary.pushesDispatched += 1;
            } else if (pushResult.shouldInvalidateToken) {
              await env.DB.prepare(
                "UPDATE device_push_tokens SET apns_token = NULL, updated_at = ? WHERE id = ?",
              )
                .bind(nowMs, device.id)
                .run();
            } else {
              summary.pushDispatchErrors += 1;
            }
          } catch {
            // Isolate individual device push transport failure without reverting D1 commit.
            summary.pushDispatchErrors += 1;
          }
        }
      } catch {
        summary.pushDispatchErrors += 1;
      }
    }
  }

  return summary;
}
