import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { createApp } from "../src/app";
import { generateId } from "../src/auth/crypto";
import {
  STALE_LOCK_MS,
  runProactiveSweep,
} from "../src/cron/proactive-sweep";
import { MockAPNsClient } from "../src/push/mock-apns-client";
import {
  createTestAIController,
  resetBackendState,
  seedRoomAndPlant,
  signInTestUser,
} from "./helpers";

describe("Proactive Cron Sweep: Atomic Claim Lock, Dead-Letter, Quiet Hours, Smart Silence, and 12h Spacing", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  async function seedDueJob(options: {
    userId: string;
    roomId: string;
    plantId: string;
    dueAtMs: number;
    status?: string;
    retryCount?: number;
    lockedAt?: number | null;
  }): Promise<string> {
    const jobId = generateId("job");
    await env.DB.prepare(
      `INSERT INTO proactive_jobs (
        id, user_id, room_id, plant_id, job_type, due_at,
        suggested_action_json, prompt_goal, status, retry_count,
        locked_at, last_error, created_at, updated_at
      ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Check soil moisture', ?, ?, ?, NULL, ?, ?)`,
    )
      .bind(
        jobId,
        options.userId,
        options.roomId,
        options.plantId,
        options.dueAtMs,
        options.status ?? "pending",
        options.retryCount ?? 0,
        options.lockedAt ?? null,
        options.dueAtMs - 10_000,
        options.dueAtMs - 10_000,
      )
      .run();
    return jobId;
  }

  it("claims due jobs atomically across overlapping Cron ticks (exactly 1 message & 1 push)", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    // 10:00 UTC is cleanly outside default 22:00-08:00 Quiet Hours and past 08:30 reminder_time
    const fixedMorningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);

    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: fixedMorningUtc - 86_400_000,
    });

    await env.DB.prepare(
      "UPDATE device_push_tokens SET apns_token = 'valid-apns-token-001' WHERE id = ?",
    )
      .bind(user.deviceId)
      .run();

    const jobId = await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: fixedMorningUtc - 60_000,
    });

    const [sweep1, sweep2] = await Promise.all([
      runProactiveSweep(env, ai.service, { nowMs: fixedMorningUtc }),
      runProactiveSweep(env, ai.service, { nowMs: fixedMorningUtc }),
    ]);

    expect(sweep1.messagesSent + sweep2.messagesSent).toBe(1);
    expect(sweep1.pushesDispatched + sweep2.pushesDispatched).toBe(1);
    expect(ai.triageCalls.length).toBe(1);
    expect(MockAPNsClient.getSentNotifications().length).toBe(1);

    const jobRow = await env.DB.prepare(
      "SELECT status, locked_at FROM proactive_jobs WHERE id = ?",
    )
      .bind(jobId)
      .first<{ status: string; locked_at: number | null }>();
    expect(jobRow?.status).toBe("sent");
    expect(jobRow?.locked_at).toBeNull();
  });

  it("recovers stale locks (>5m) and moves failing jobs permanently to dead_letter on 3rd failure", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const fixedMorningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);

    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: fixedMorningUtc - 86_400_000,
    });

    // 1. Seed a stale 'processing' job locked 10 minutes ago -> should be recovered & processed!
    const staleJobId = await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: fixedMorningUtc - 900_000,
      status: "processing",
      retryCount: 0,
      lockedAt: fixedMorningUtc - STALE_LOCK_MS - 120_000,
    });

    ai.failNextTriage = true;

    // Tick 1: stale lock recovered (retry_count = 1), then triage throws -> retry_count = 2 (still 'pending')
    const tick1 = await runProactiveSweep(env, ai.service, { nowMs: fixedMorningUtc });
    expect(tick1.recoveredStaleLocks).toBe(1);
    expect(tick1.failedBatches).toBe(1);

    const afterTick1 = await env.DB.prepare(
      "SELECT status, retry_count, last_error FROM proactive_jobs WHERE id = ?",
    )
      .bind(staleJobId)
      .first<{ status: string; retry_count: number; last_error: string | null }>();
    expect(afterTick1?.status).toBe("pending");
    expect(afterTick1?.retry_count).toBe(2);
    expect(afterTick1?.last_error).toContain("Simulated transient LLM timeout");

    // Tick 2: 3rd failure (retry_count becomes 3 > 2) -> permanently 'dead_letter'!
    const tick2 = await runProactiveSweep(env, ai.service, {
      nowMs: fixedMorningUtc + 60_000,
    });
    expect(tick2.failedBatches).toBe(1);

    const afterTick2 = await env.DB.prepare(
      "SELECT status, retry_count FROM proactive_jobs WHERE id = ?",
    )
      .bind(staleJobId)
      .first<{ status: string; retry_count: number }>();
    expect(afterTick2?.status).toBe("dead_letter");
    expect(afterTick2?.retry_count).toBe(3);

    // Tick 3: dead_letter job is NEVER claimed again
    ai.failNextTriage = false;
    const tick3 = await runProactiveSweep(env, ai.service, {
      nowMs: fixedMorningUtc + 120_000,
    });
    expect(tick3.batchesClaimed).toBe(0);
  });

  it("respects Quiet Hours, Smart Silence (0 alerts), and min_next_due_at >= now + 12h invariant", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env, { timezone: "Europe/Warsaw" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId);

    await env.DB.prepare(
      "UPDATE device_push_tokens SET apns_token = 'valid-apns-token-002' WHERE id = ?",
    )
      .bind(user.deviceId)
      .run();

    // 1. Quiet Hours check: 22:30 UTC == 23:30 CET in Europe/Warsaw (inside 22:00-08:00 Quiet Hours)
    const lateNightUtc = Date.UTC(2026, 11, 11, 22, 30, 0);
    const jobId = await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: lateNightUtc - 60_000,
    });

    const quietSweep = await runProactiveSweep(env, ai.service, {
      nowMs: lateNightUtc,
    });
    expect(quietSweep.skippedQuietHours).toBe(1);
    expect(quietSweep.messagesSent).toBe(0);
    expect(ai.triageCalls.length).toBe(0);

    // 2. Smart Silence: healthy room sends 0 messages and 0 pushes
    const morningUtc = Date.UTC(2026, 11, 12, 9, 0, 0); // 10:00 CET in Warsaw
    ai.smartSilence = true;
    const silentSweep = await runProactiveSweep(env, ai.service, {
      nowMs: morningUtc,
    });
    expect(silentSweep.smartSilenceBatches).toBe(1);
    expect(silentSweep.messagesSent).toBe(0);
    expect(silentSweep.pushesDispatched).toBe(0);
    expect(MockAPNsClient.getSentNotifications().length).toBe(0);

    const silentJob = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(jobId)
      .first<{ status: string }>();
    expect(silentJob?.status).toBe("completed");

    // 3. Enforce min_next_due_at >= +12h invariant on reschedule suggestions
    ai.smartSilence = false;
    ai.rescheduleOffsetMs = 4 * 60 * 60 * 1000; // 4h (< 12h — MUST be rejected!)
    await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: morningUtc - 10_000,
    });

    await runProactiveSweep(env, ai.service, { nowMs: morningUtc + 1000 });
    const pendingTooSoon = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM proactive_jobs WHERE status = 'pending'",
    ).first<{ cnt: number }>();
    expect(pendingTooSoon?.cnt).toBe(0);

    // Now suggest +24h (>= 12h — MUST be scheduled!)
    ai.rescheduleOffsetMs = 24 * 60 * 60 * 1000;
    await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: morningUtc + 2000,
    });
    await runProactiveSweep(env, ai.service, { nowMs: morningUtc + 3000 });
    const pendingValid = await env.DB.prepare(
      "SELECT COUNT(*) AS cnt FROM proactive_jobs WHERE status = 'pending'",
    ).first<{ cnt: number }>();
    expect(pendingValid?.cnt).toBe(1);
  });

  it("pauses proactive Crons at >= 80% daily USD budget and clears invalidated APNs tokens on 410", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const morningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);
    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: morningUtc - 86_400_000,
    });

    await env.DB.prepare(
      "UPDATE device_push_tokens SET apns_token = 'invalid-apns-gone-token' WHERE id = ?",
    )
      .bind(user.deviceId)
      .run();

    await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: morningUtc - 10_000,
    });

    // Trigger 410 BadDeviceToken -> clears apns_token in D1
    const pushInvalidSweep = await runProactiveSweep(env, ai.service, {
      nowMs: morningUtc,
    });
    expect(pushInvalidSweep.messagesSent).toBe(1);
    expect(pushInvalidSweep.pushesDispatched).toBe(0);

    const deviceRow = await env.DB.prepare(
      "SELECT apns_token FROM device_push_tokens WHERE id = ?",
    )
      .bind(user.deviceId)
      .first<{ apns_token: string | null }>();
    expect(deviceRow?.apns_token).toBeNull();

    // Seed >= 80% global USD spend -> Cron sweep pauses cleanly
    const threadId = generateId("thr");
    await env.DB.batch([
      env.DB.prepare(
        "INSERT OR IGNORE INTO ai_threads (id, user_id, plant_id, room_id, updated_at) VALUES (?, ?, ?, ?, ?)",
      ).bind(threadId, user.userId, plantId, roomId, morningUtc),
      env.DB.prepare(
        `INSERT INTO ai_runs (
          id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
        ) VALUES (?, ?, (SELECT id FROM ai_threads WHERE user_id = ? LIMIT 1), 'cron-budget-85', 'completed', 4.25, ?)`,
      ).bind(generateId("run"), user.userId, user.userId, morningUtc - 60_000),
    ]);

    const pausedSweep = await runProactiveSweep(
      { ...env, AI_DAILY_BUDGET_USD: "5.00" },
      ai.service,
      { nowMs: morningUtc + 10_000 },
    );
    expect(pausedSweep.skippedReason).toBe("budget_degraded");
  });

  it("enforces per-user daily proactive cap (MAX_PROACTIVE_JOBS_PER_USER_PER_DAY = 3)", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const morningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);
    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: morningUtc - 86_400_000,
    });

    // Seed 3 already-sent proactive jobs earlier today
    for (let i = 0; i < 3; i += 1) {
      await env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Already sent', 'sent', 0, NULL, NULL, ?, ?)`,
      )
        .bind(
          generateId("job"),
          user.userId,
          roomId,
          plantId,
          morningUtc - 3_600_000,
          morningUtc - 7_200_000,
          morningUtc - 3_000_000,
        )
        .run();
    }

    // Seed a 4th due pending job -> MUST be skipped by daily user cap
    await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: morningUtc - 10_000,
    });

    const cappedSweep = await runProactiveSweep(env, ai.service, {
      nowMs: morningUtc,
    });
    expect(cappedSweep.skippedDailyUserCap).toBe(1);
    expect(cappedSweep.messagesSent).toBe(0);
    expect(ai.triageCalls.length).toBe(0);
  });

  it("isolates throwing APNsClient after D1 commit (never reverts 'sent' jobs) and records cron_triage USD spend", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const morningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);
    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: morningUtc - 86_400_000,
    });

    await env.DB.prepare(
      "UPDATE device_push_tokens SET apns_token = 'valid-token-throws-network' WHERE id = ?",
    )
      .bind(user.deviceId)
      .run();

    const jobId = await seedDueJob({
      userId: user.userId,
      roomId,
      plantId,
      dueAtMs: morningUtc - 10_000,
    });

    const throwingApnsClient = {
      async sendNotification(): Promise<never> {
        throw new Error("Simulated APNs HTTP/2 socket reset");
      },
    };

    const sweep1 = await runProactiveSweep(env, ai.service, {
      nowMs: morningUtc,
      apnsClient: throwingApnsClient,
    });
    expect(sweep1.messagesSent).toBe(1);
    expect(sweep1.pushDispatchErrors).toBe(1);
    expect(sweep1.failedBatches).toBe(0);

    // Job MUST remain 'sent' (NOT reverted to 'pending')!
    const jobRow = await env.DB.prepare(
      "SELECT status, retry_count FROM proactive_jobs WHERE id = ?",
    )
      .bind(jobId)
      .first<{ status: string; retry_count: number }>();
    expect(jobRow?.status).toBe("sent");
    expect(jobRow?.retry_count).toBe(0);

    // Cron LLM spend trace was recorded under model_tier = 'cron_triage'
    const cronTrace = await env.DB.prepare(
      "SELECT model_tier, estimated_cost_usd FROM ai_traces WHERE model_tier = 'cron_triage' LIMIT 1",
    ).first<{ model_tier: string; estimated_cost_usd: number }>();
    expect(cronTrace?.model_tier).toBe("cron_triage");
    expect(cronTrace?.estimated_cost_usd).toBeGreaterThan(0);

    // Re-running sweep MUST NOT duplicate LLM call or proactive message
    const sweep2 = await runProactiveSweep(env, ai.service, {
      nowMs: morningUtc + 60_000,
      apnsClient: throwingApnsClient,
    });
    expect(sweep2.batchesClaimed).toBe(0);
    expect(ai.triageCalls.length).toBe(1);
  });
});
