import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { createApp } from "../src/app";
import { generateId } from "../src/auth/crypto";
import { findOrCreateThreadForPlant } from "../src/db/repository";
import type { Env } from "../src/env";
import {
  MAX_RUNS_PER_HOUR,
  MAX_RUNS_PER_MINUTE,
  OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY,
} from "../src/guardrails/circuit-breaker";
import {
  TEST_FORBIDDEN_JARGON,
  createTestAIController,
  resetBackendState,
  seedRoomAndPlant,
  signInTestUser,
} from "./helpers";

describe("Chat Turns, Circuit Breakers, Idempotency, Undo Rollback, Care Journal Dossier, and Sync", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  it("supports plant and room-scoped chat turns, GET /v1/runs/:id, and atomic Idempotency-Key deduplication", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env);
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId);

    const idempKey = `idem-${crypto.randomUUID()}`;

    // Fire 3 concurrent requests with the exact same Idempotency-Key
    const responses = await Promise.all(
      [1, 2, 3].map(() =>
        app.fetch(
          new Request("https://api.savia.test/v1/chat/turn", {
            method: "POST",
            headers: {
              authorization: `Bearer ${user.accessToken}`,
              "content-type": "application/json",
              "idempotency-key": idempKey,
            },
            body: JSON.stringify({
              room_id: roomId,
              message: "I watered everything in the living room",
            }),
          }),
          env,
        ),
      ),
    );

    const payloads = await Promise.all(
      responses.map(async (r) => {
        expect(r.status).toBe(200);
        return (await r.json()) as { run_id: string; thread_id: string; replayed: boolean };
      }),
    );

    // Exactly ONE LLM invocation across all 3 concurrent identical requests!
    expect(ai.turnCalls.length).toBe(1);
    expect(ai.turnCalls[0]?.scope).toBe("room");
    expect(new Set(payloads.map((p) => p.run_id)).size).toBe(1);

    // Poll GET /v1/runs/:id
    const runId = payloads[0]?.run_id ?? "";
    const runRes = await app.fetch(
      new Request(`https://api.savia.test/v1/runs/${runId}`, {
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(runRes.status).toBe(200);
    const runJson = (await runRes.json()) as { state: string; response: { assistant_message: string } };
    expect(runJson.state).toBe("completed");
    expect(runJson.response.assistant_message.length).toBeGreaterThan(0);

    // Also test plant-scoped turn
    const plantRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({
          plant_id: plantId,
          message: "When should I check the soil next?",
        }),
      }),
      env,
    );
    expect(plantRes.status).toBe(200);
    expect(ai.turnCalls[1]?.scope).toBe("plant");
    expect(ai.turnCalls[1]?.plantId).toBe(plantId);
  });

  it("enforces per-minute (6) and per-hour (40) burst caps with HTTP 429 + Retry-After", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env);
    const { plantId, roomId } = await seedRoomAndPlant(env.DB, user.userId);
    const thread = await findOrCreateThreadForPlant(
      env.DB,
      user.userId,
      plantId,
      roomId,
      Date.now(),
    );

    // Seed 6 runs within the last 30 seconds -> next run hits 6/min cap
    const nowMs = Date.now();
    const minuteStatements = Array.from({ length: MAX_RUNS_PER_MINUTE }, (_, idx) =>
      env.DB.prepare(
        `INSERT INTO ai_runs (
          id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
        ) VALUES (?, ?, ?, ?, 'completed', 0.001, ?)`,
      ).bind(generateId("run"), user.userId, thread.id, `min-${idx}`, nowMs - 10_000),
    );
    await env.DB.batch(minuteStatements);

    const minuteRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-minute-over-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "Hello!" }),
      }),
      env,
    );
    expect(minuteRes.status).toBe(429);
    expect(Number(minuteRes.headers.get("retry-after"))).toBeGreaterThan(0);

    // Move those runs back 5 minutes and add up to 40 within the last hour -> hits 40/hr cap
    await env.DB.prepare("DELETE FROM ai_runs WHERE user_id = ?")
      .bind(user.userId)
      .run();
    const hourStatements = Array.from({ length: MAX_RUNS_PER_HOUR }, (_, idx) =>
      env.DB.prepare(
        `INSERT INTO ai_runs (
          id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
        ) VALUES (?, ?, ?, ?, 'completed', 0.001, ?)`,
      ).bind(
        generateId("run"),
        user.userId,
        thread.id,
        `hr-${idx}`,
        nowMs - 10 * 60 * 1000,
      ),
    );
    await env.DB.batch(hourStatements);

    const hourRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-hour-over-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "Still chatting!" }),
      }),
      env,
    );
    expect(hourRes.status).toBe(429);
    expect(Number(hourRes.headers.get("retry-after"))).toBeGreaterThan(0);
    expect(ai.turnCalls.length).toBe(0);
  });

  it("enforces owner -1 safety hard cap (250/day), 80% USD degrade, and 100% USD hard stop with zero jargon", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const owner = await signInTestUser(app, env, {
      appleSub: "owner_cap_test",
      preferredLanguage: "pl",
    });
    const { plantId, roomId } = await seedRoomAndPlant(env.DB, owner.userId);
    const thread = await findOrCreateThreadForPlant(
      env.DB,
      owner.userId,
      plantId,
      roomId,
      Date.now(),
    );

    // Mark account as owner (-1)
    await env.DB.prepare("UPDATE users SET ai_daily_quota = -1 WHERE id = ?")
      .bind(owner.userId)
      .run();

    // Use a timestamp safely past 02:00 UTC or place runs inside today's UTC day older than 1 hour
    const nowMs = Date.now();
    const utcDayStart = Date.UTC(
      new Date(nowMs).getUTCFullYear(),
      new Date(nowMs).getUTCMonth(),
      new Date(nowMs).getUTCDate(),
    );
    // Place seeded runs at utcDayStart (if within 1h of midnight, still keep < 40 in last hour only when > 1h past midnight;
    // for deterministic testing regardless of wall clock hour, test 80%/100% first, then 250 owner cap with explicit count check!)
    const budgetEnv: Env = { ...env, AI_DAILY_BUDGET_USD: "5.00" };

    // 1. Seed $4.10 global spend today (82% of $5.00) on a different user -> triggers degradedToTier1 = true
    const otherUser = await signInTestUser(app, env, { appleSub: "other_spender" });
    const otherSeed = await seedRoomAndPlant(env.DB, otherUser.userId);
    const otherThread = await findOrCreateThreadForPlant(
      env.DB,
      otherUser.userId,
      otherSeed.plantId,
      otherSeed.roomId,
      nowMs,
    );

    await env.DB.prepare(
      `INSERT INTO ai_runs (
        id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
      ) VALUES (?, ?, ?, 'spend-82pct', 'completed', 4.10, ?)`,
    )
      .bind(generateId("run"), otherUser.userId, otherThread.id, utcDayStart + 1000)
      .run();

    const degradedRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${owner.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-degrade-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "Jak się ma moja monstera?" }),
      }),
      budgetEnv,
    );
    expect(degradedRes.status).toBe(200);
    const degradedJson = (await degradedRes.json()) as { degraded_to_tier1: boolean };
    expect(degradedJson.degraded_to_tier1).toBe(true);
    expect(ai.turnCalls[0]?.degradedToTier1).toBe(true);

    // 2. Push global spend to $5.05 (>= 100%) -> hard stop 503 with calm Polish zero-jargon copy
    await env.DB.prepare(
      `INSERT INTO ai_runs (
        id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
      ) VALUES (?, ?, ?, 'spend-100pct', 'completed', 0.95, ?)`,
    )
      .bind(generateId("run"), otherUser.userId, otherThread.id, utcDayStart + 2000)
      .run();

    const hardStopRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${owner.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-hardstop-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "Czy mam ją podlać?" }),
      }),
      budgetEnv,
    );
    expect(hardStopRes.status).toBe(503);
    const hardStopJson = (await hardStopRes.json()) as { error: { message: string } };
    expect(hardStopJson.error.message.match(TEST_FORBIDDEN_JARGON)).toBeNull();

    // 3. Test Owner 250/day hard cap directly at deterministic noon UTC via checkUserAndBudgetCircuitBreakers
    await env.DB.prepare("DELETE FROM ai_runs").run();
    const fixedNoonUtc = Date.UTC(2026, 11, 11, 12, 0, 0);
    const fixedMidnightUtc = Date.UTC(2026, 11, 11, 0, 0, 0);

    // Insert 250 runs for owner earlier in the same UTC day (01:00 UTC — outside 1-hour burst window!)
    const ownerRunStmts = Array.from(
      { length: OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY },
      (_, i) =>
        env.DB.prepare(
          `INSERT INTO ai_runs (
            id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at
          ) VALUES (?, ?, ?, ?, 'completed', 0.001, ?)`,
        ).bind(
          generateId("run"),
          owner.userId,
          thread.id,
          `owner-cap-${i}`,
          fixedMidnightUtc + 3_600_000 + i * 1000,
        ),
    );
    // Execute in chunks of 50 statements
    for (let i = 0; i < ownerRunStmts.length; i += 50) {
      await env.DB.batch(ownerRunStmts.slice(i, i + 50));
    }

    const { checkUserAndBudgetCircuitBreakers } = await import(
      "../src/guardrails/circuit-breaker"
    );
    const ownerRow = await env.DB.prepare("SELECT * FROM users WHERE id = ?")
      .bind(owner.userId)
      .first<import("../src/types").UserRow>();
    if (!ownerRow) {
      throw new Error("Owner user row missing");
    }

    await expect(
      checkUserAndBudgetCircuitBreakers(
        env.DB,
        { ...env, AI_DAILY_BUDGET_USD: "50.00" },
        ownerRow,
        fixedNoonUtc,
      ),
    ).rejects.toMatchObject({ status: 429, code: "DAILY_LIMIT_REACHED" });

    // 4. Reject oversized JSON payloads > 128 KB with HTTP 413
    const hugeRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${owner.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-huge-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({
          plant_id: plantId,
          message: "x".repeat(135 * 1024),
        }),
      }),
      env,
    );
    expect(hugeRes.status).toBe(413);
  });

  it("logs care actions with unit formatting, rolls back atomically & idempotently via undo, and serves Care Journal dossier + sync", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env, {
      measurementUnit: "imperial",
    });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId);

    // 1. Log watering action (500 ml internal -> formatted as 17 oz for imperial user!)
    const logRes = await app.fetch(
      new Request("https://api.savia.test/v1/actions/log", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          plant_id: plantId,
          action_type: "water",
          amount_ml: 500,
          source: "chat_chip",
        }),
      }),
      env,
    );
    expect(logRes.status).toBe(201);
    const logJson = (await logRes.json()) as {
      action: { id: string; summary_1line: string };
      audit_id: string;
    };
    expect(logJson.action.summary_1line).toBe("Watered 17 fl oz");

    // 2. Care Journal Dossier includes plant, care_profile, and logged action
    const dossierRes = await app.fetch(
      new Request(`https://api.savia.test/v1/rooms/${roomId}/dossier`, {
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(dossierRes.status).toBe(200);
    const dossier = (await dossierRes.json()) as {
      room: { name: string };
      plants: Array<{ nickname: string }>;
      recent_care: Array<{ id: string }>;
    };
    expect(dossier.room.name).toBe("Living Room");
    expect(dossier.plants).toHaveLength(1);
    expect(dossier.recent_care).toHaveLength(1);

    // 3. Concurrent double-tap undo rolls back cleanly and idempotently
    const [undo1, undo2] = await Promise.all([
      app.fetch(
        new Request(`https://api.savia.test/v1/tools/${logJson.audit_id}/undo`, {
          method: "POST",
          headers: { authorization: `Bearer ${user.accessToken}` },
        }),
        env,
      ),
      app.fetch(
        new Request(`https://api.savia.test/v1/tools/${logJson.audit_id}/undo`, {
          method: "POST",
          headers: { authorization: `Bearer ${user.accessToken}` },
        }),
        env,
      ),
    ]);
    expect(undo1.status).toBe(200);
    expect(undo2.status).toBe(200);

    const revertedAction = await env.DB.prepare(
      "SELECT reverted_at FROM care_actions WHERE id = ?",
    )
      .bind(logJson.action.id)
      .first<{ reverted_at: number | null }>();
    const restoredPlant = await env.DB.prepare(
      "SELECT last_watered_at FROM plants WHERE id = ?",
    )
      .bind(plantId)
      .first<{ last_watered_at: number | null }>();
    expect(revertedAction?.reverted_at).not.toBeNull();
    expect(restoredPlant?.last_watered_at).toBeNull();

    // 4. Offline Sync Push & Delta Pull
    const offlineActionId = generateId("act");
    const pushRes = await app.fetch(
      new Request("https://api.savia.test/v1/sync/push", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          preferences: {
            measurement_unit: "metric",
            updated_at: Date.now() + 1000,
          },
          care_actions: [
            {
              id: offlineActionId,
              plant_id: plantId,
              action_type: "mist",
              summary_1line: "Misted leaves",
              source: "notification_action",
              performed_at: Date.now(),
            },
          ],
        }),
      }),
      env,
    );
    expect(pushRes.status).toBe(200);
    const pushJson = (await pushRes.json()) as {
      applied_actions: number;
      preferences_updated: boolean;
    };
    expect(pushJson.applied_actions).toBe(1);
    expect(pushJson.preferences_updated).toBe(true);

    const pullRes = await app.fetch(
      new Request("https://api.savia.test/v1/sync/pull?cursor=0", {
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(pullRes.status).toBe(200);
    const pullJson = (await pullRes.json()) as {
      changes: {
        user: { measurement_unit: string } | null;
        rooms: unknown[];
        plants: unknown[];
        care_actions: Array<{ id: string }>;
      };
    };
    expect(pullJson.changes.user?.measurement_unit).toBe("metric");
    expect(pullJson.changes.rooms).toHaveLength(1);
    expect(pullJson.changes.plants).toHaveLength(1);
    expect(
      pullJson.changes.care_actions.some((a) => a.id === offlineActionId),
    ).toBe(true);
  });

  it("rolls back update_plant, create_plant, update_room_context, and proactive check mutations atomically", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env);
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId);
    const nowMs = Date.now();

    // 1. Simulate update_plant audit entry and undo it
    const updateAuditId = generateId("aud");
    await env.DB.batch([
      env.DB.prepare(
        "UPDATE plants SET nickname = 'Renamed Plant', health_status = 'watch', updated_at = ? WHERE id = ?",
      ).bind(nowMs, plantId),
      env.DB.prepare(
        `INSERT INTO tool_audit_log (
          id, user_id, run_id, tool_name, entity_type, entity_id,
          before_json, after_json, undone_at, created_at
        ) VALUES (?, ?, NULL, 'update_plant', 'plant', ?, ?, ?, NULL, ?)`,
      ).bind(
        updateAuditId,
        user.userId,
        plantId,
        JSON.stringify({ nickname: "Window Monstera", health_status: "healthy" }),
        JSON.stringify({ nickname: "Renamed Plant", health_status: "watch" }),
        nowMs,
      ),
    ]);

    const undoUpdateRes = await app.fetch(
      new Request(`https://api.savia.test/v1/tools/${updateAuditId}/undo`, {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(undoUpdateRes.status).toBe(200);
    const plantAfterUndo = await env.DB.prepare(
      "SELECT nickname, health_status FROM plants WHERE id = ?",
    )
      .bind(plantId)
      .first<{ nickname: string; health_status: string }>();
    expect(plantAfterUndo).toEqual({
      nickname: "Window Monstera",
      health_status: "healthy",
    });

    // 2. Simulate update_room_context audit entry and undo it
    const roomAuditId = generateId("aud");
    await env.DB.batch([
      env.DB.prepare(
        "UPDATE rooms SET light_notes = 'Dim hallway', updated_at = ? WHERE id = ?",
      ).bind(nowMs, roomId),
      env.DB.prepare(
        `INSERT INTO tool_audit_log (
          id, user_id, run_id, tool_name, entity_type, entity_id,
          before_json, after_json, undone_at, created_at
        ) VALUES (?, ?, NULL, 'update_room_context', 'room', ?, ?, ?, NULL, ?)`,
      ).bind(
        roomAuditId,
        user.userId,
        roomId,
        JSON.stringify({ light_notes: "Bright east-facing window" }),
        JSON.stringify({ light_notes: "Dim hallway" }),
        nowMs,
      ),
    ]);
    const undoRoomRes = await app.fetch(
      new Request(`https://api.savia.test/v1/tools/${roomAuditId}/undo`, {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(undoRoomRes.status).toBe(200);
    const roomAfterUndo = await env.DB.prepare(
      "SELECT light_notes FROM rooms WHERE id = ?",
    )
      .bind(roomId)
      .first<{ light_notes: string }>();
    expect(roomAfterUndo?.light_notes).toBe("Bright east-facing window");

    // 3. Simulate create_plant + pending job -> undo soft-deletes plant AND cancels pending job
    const jobId = generateId("job");
    const createAuditId = generateId("aud");
    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Check soil', 'pending', 0, NULL, NULL, ?, ?)`,
      ).bind(jobId, user.userId, roomId, plantId, nowMs + 86_400_000, nowMs, nowMs),
      env.DB.prepare(
        `INSERT INTO tool_audit_log (
          id, user_id, run_id, tool_name, entity_type, entity_id,
          before_json, after_json, undone_at, created_at
        ) VALUES (?, ?, NULL, 'create_plant', 'plant', ?, NULL, '{}', NULL, ?)`,
      ).bind(createAuditId, user.userId, plantId, nowMs),
    ]);

    const undoCreateRes = await app.fetch(
      new Request(`https://api.savia.test/v1/tools/${createAuditId}/undo`, {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(undoCreateRes.status).toBe(200);

    const deletedPlant = await env.DB.prepare(
      "SELECT deleted_at FROM plants WHERE id = ?",
    )
      .bind(plantId)
      .first<{ deleted_at: number | null }>();
    const cancelledJob = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(jobId)
      .first<{ status: string }>();
    expect(deletedPlant?.deleted_at).not.toBeNull();
    expect(cancelledJob?.status).toBe("cancelled");
  });

  it("handles idempotent POST /v1/actions/log retries, clears next_check_at to NULL on undo, and validates photo_id & timezone in /v1/sync/push", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user1 = await signInTestUser(app, env, { appleSub: "edge_user_1" });
    const user2 = await signInTestUser(app, env, { appleSub: "edge_user_2" });
    const { plantId } = await seedRoomAndPlant(env.DB, user1.userId);
    const nowMs = Date.now();

    // 1. Duplicate POST /v1/actions/log with same body.id returns 200 replayed instead of 500
    const fixedActionId = generateId("act");
    const log1 = await app.fetch(
      new Request("https://api.savia.test/v1/actions/log", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user1.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          id: fixedActionId,
          plant_id: plantId,
          action_type: "water",
          amount_ml: 300,
          source: "chat_chip",
        }),
      }),
      env,
    );
    expect(log1.status).toBe(201);
    const log1Json = (await log1.json()) as { audit_id: string; replayed: boolean };
    expect(log1Json.replayed).toBe(false);

    const log2 = await app.fetch(
      new Request("https://api.savia.test/v1/actions/log", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user1.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          id: fixedActionId,
          plant_id: plantId,
          action_type: "water",
          amount_ml: 300,
          source: "chat_chip",
        }),
      }),
      env,
    );
    expect(log2.status).toBe(200);
    const log2Json = (await log2.json()) as { audit_id: string; replayed: boolean };
    expect(log2Json.replayed).toBe(true);
    expect(log2Json.audit_id).toBe(log1Json.audit_id);

    // 2. Undo clears plant.next_check_at back to NULL when before_json had plant_next_check_at: null
    await env.DB.prepare("UPDATE plants SET next_check_at = ? WHERE id = ?")
      .bind(nowMs + 86_400_000, plantId)
      .run();
    const undoRes = await app.fetch(
      new Request(`https://api.savia.test/v1/tools/${log1Json.audit_id}/undo`, {
        method: "POST",
        headers: { authorization: `Bearer ${user1.accessToken}` },
      }),
      env,
    );
    expect(undoRes.status).toBe(200);
    const plantAfterUndo = await env.DB.prepare(
      "SELECT last_watered_at, next_check_at FROM plants WHERE id = ?",
    )
      .bind(plantId)
      .first<{ last_watered_at: number | null; next_check_at: number | null }>();
    expect(plantAfterUndo?.last_watered_at).toBeNull();
    expect(plantAfterUndo?.next_check_at).toBeNull();

    // 3. POST /v1/sync/push rejects invalid IANA timezone with 400
    const badTzRes = await app.fetch(
      new Request("https://api.savia.test/v1/sync/push", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user1.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          preferences: {
            timezone: "Mars/Olympus_Mons",
            updated_at: nowMs + 5000,
          },
        }),
      }),
      env,
    );
    expect(badTzRes.status).toBe(400);

    // 4. POST /v1/sync/push skips care_actions referencing another user's photo_id
    const foreignPhotoId = generateId("img");
    await env.DB.prepare(
      `INSERT INTO photos (
        id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key,
        sha256, mime_type, bytes_full, bytes_thumb, width, height,
        alt_text_short, visual_observations_json, caption_model,
        captured_at, updated_at, deleted_at
      ) VALUES (?, ?, NULL, NULL, 'onboarding', 'k1', 'k2', 'abc', 'image/jpeg',
        100, 20, 100, 100, 'other user photo', '{}', 'mock', ?, ?, NULL)`,
    )
      .bind(foreignPhotoId, user2.userId, nowMs, nowMs)
      .run();

    const foreignActionId = generateId("act");
    const syncForeignRes = await app.fetch(
      new Request("https://api.savia.test/v1/sync/push", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user1.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          care_actions: [
            {
              id: foreignActionId,
              plant_id: plantId,
              action_type: "observe",
              summary_1line: "Checked leaves",
              photo_id: foreignPhotoId,
              source: "chat_chip",
              performed_at: nowMs,
            },
          ],
        }),
      }),
      env,
    );
    expect(syncForeignRes.status).toBe(200);
    const syncForeignJson = (await syncForeignRes.json()) as {
      applied_actions: number;
      skipped_action_ids: string[];
    };
    expect(syncForeignJson.applied_actions).toBe(0);
    expect(syncForeignJson.skipped_action_ids).toContain(foreignActionId);
  });

  it("formats 0 ml as '0 fl oz' (never '1 oz'), advances next_check_at & completes water_check jobs on watering, preserves recovering pause, and returns prompt_goal in dossier", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env, {
      appleSub: "smart_silence_water_user",
      measurementUnit: "imperial",
    });
    const { roomId, plantId: healthyPlantId } = await seedRoomAndPlant(
      env.DB,
      user.userId,
      { plantNickname: "Healthy Monstera" },
    );

    const nowMs = Date.now();
    const recoveringPlantId = generateId("plt");
    const recoveringNextCheck = nowMs + 5 * 86_400_000;
    const pausedUntil = nowMs + 6 * 86_400_000;

    // Seed a recovering/paused Ficus plus pending water_check & photo_followup jobs
    const healthyWaterJobId = generateId("job");
    const healthyPhotoJobId = generateId("job");
    const recoveringWaterJobId = generateId("job");

    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO plants (
          id, user_id, room_id, nickname, species_common, species_scientific,
          pot_type, pot_size_cm, soil_type, care_profile_json, health_status,
          primary_photo_id, last_watered_at, next_check_at, paused_until,
          created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, 'Recovering Ficus', 'Fiddle Leaf Fig', 'Ficus lyrata',
          'ceramic_glazed', 20, 'peat mix',
          '{"growth_stage":"recovering","water_volume_ml":null,"base_check_interval_days":8,"active_recovery_plan":{"issue":"Overwatered","steps":["Pause water"],"next_review_at_utc":"2026-12-18T09:00:00Z","photo_check_reason":"Check leaves"}}',
          'watch', NULL, NULL, ?, ?, ?, ?, NULL)`,
      ).bind(
        recoveringPlantId,
        user.userId,
        roomId,
        recoveringNextCheck,
        pausedUntil,
        nowMs,
        nowMs,
      ),
      env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Check Monstera topsoil moisture', 'pending', 0, NULL, NULL, ?, ?)`,
      ).bind(healthyWaterJobId, user.userId, roomId, healthyPlantId, nowMs - 1000, nowMs, nowMs),
      env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'photo_followup', ?, '{}', 'Check new leaf unfurling', 'pending', 0, NULL, NULL, ?, ?)`,
      ).bind(healthyPhotoJobId, user.userId, roomId, healthyPlantId, nowMs + 86_400_000, nowMs, nowMs),
      env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Stale Ficus check', 'pending', 0, NULL, NULL, ?, ?)`,
      ).bind(recoveringWaterJobId, user.userId, roomId, recoveringPlantId, nowMs - 1000, nowMs, nowMs),
    ]);

    // 1. Dossier returns prompt_goal on upcoming_checks
    const dossierRes = await app.fetch(
      new Request(`https://api.savia.test/v1/rooms/${roomId}/dossier`, {
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(dossierRes.status).toBe(200);
    const dossier = (await dossierRes.json()) as {
      upcoming_checks: Array<{ id: string; prompt_goal: string }>;
    };
    const photoCheck = dossier.upcoming_checks.find((j) => j.id === healthyPhotoJobId);
    expect(photoCheck?.prompt_goal).toBe("Check new leaf unfurling");

    // 2. Logging 0 ml watering in Imperial MUST format as "Watered 0 fl oz" (NEVER "1 oz")
    // AND preserve recovering/paused plant's next_check_at & paused_until while completing stale water_check
    const zeroWaterRes = await app.fetch(
      new Request("https://api.savia.test/v1/actions/log", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          plant_id: recoveringPlantId,
          action_type: "water",
          amount_ml: 0,
          source: "chat_chip",
          performed_at: nowMs,
        }),
      }),
      env,
    );
    expect(zeroWaterRes.status).toBe(201);
    const zeroWaterJson = (await zeroWaterRes.json()) as {
      action: { summary_1line: string };
    };
    expect(zeroWaterJson.action.summary_1line).toBe("Watered 0 fl oz");

    const recoveringAfter = await env.DB.prepare(
      "SELECT next_check_at, paused_until FROM plants WHERE id = ?",
    )
      .bind(recoveringPlantId)
      .first<{ next_check_at: number | null; paused_until: number | null }>();
    expect(recoveringAfter?.next_check_at).toBe(recoveringNextCheck);
    expect(recoveringAfter?.paused_until).toBe(pausedUntil);

    const staleFicusJobAfter = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(recoveringWaterJobId)
      .first<{ status: string }>();
    expect(staleFicusJobAfter?.status).toBe("completed");

    // 3. Logging watering on healthy Monstera (base_check_interval_days = 9) via POST /v1/actions/log:
    // advances next_check_at by 9 days AND marks pending water_check completed (keeping photo_followup pending!)
    const waterRes = await app.fetch(
      new Request("https://api.savia.test/v1/actions/log", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          plant_id: healthyPlantId,
          action_type: "water",
          amount_ml: 480,
          source: "chat_chip",
          performed_at: nowMs,
        }),
      }),
      env,
    );
    expect(waterRes.status).toBe(201);
    const waterJson = (await waterRes.json()) as {
      action: { summary_1line: string };
      audit_id: string;
    };
    expect(waterJson.action.summary_1line).toBe("Watered 16 fl oz");

    const healthyAfter = await env.DB.prepare(
      "SELECT last_watered_at, next_check_at FROM plants WHERE id = ?",
    )
      .bind(healthyPlantId)
      .first<{ last_watered_at: number | null; next_check_at: number | null }>();
    expect(healthyAfter?.last_watered_at).toBe(nowMs);
    expect(healthyAfter?.next_check_at).toBe(nowMs + 9 * 86_400_000);

    const waterJobAfter = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(healthyWaterJobId)
      .first<{ status: string }>();
    const photoJobAfter = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(healthyPhotoJobId)
      .first<{ status: string }>();
    expect(waterJobAfter?.status).toBe("completed");
    expect(photoJobAfter?.status).toBe("pending");

    // 4. Undo restores next_check_at back to NULL AND restores completed water_check job back to pending!
    const undoRes = await app.fetch(
      new Request(`https://api.savia.test/v1/tools/${waterJson.audit_id}/undo`, {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
      }),
      env,
    );
    expect(undoRes.status).toBe(200);
    const waterJobRestored = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(healthyWaterJobId)
      .first<{ status: string }>();
    expect(waterJobRestored?.status).toBe("pending");

    // 5. Offline POST /v1/sync/push watering also advances next_check_at AND completes pending water_check!
    const syncPerformedAt = nowMs + 60_000;
    const syncPushRes = await app.fetch(
      new Request("https://api.savia.test/v1/sync/push", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          care_actions: [
            {
              id: generateId("act"),
              plant_id: healthyPlantId,
              action_type: "water",
              amount_ml: 480,
              summary_1line: "Watered 16 fl oz",
              source: "notification_action",
              performed_at: syncPerformedAt,
            },
          ],
        }),
      }),
      env,
    );
    expect(syncPushRes.status).toBe(200);

    const healthyAfterSync = await env.DB.prepare(
      "SELECT last_watered_at, next_check_at FROM plants WHERE id = ?",
    )
      .bind(healthyPlantId)
      .first<{ last_watered_at: number | null; next_check_at: number | null }>();
    const waterJobAfterSync = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE id = ?",
    )
      .bind(healthyWaterJobId)
      .first<{ status: string }>();
    expect(healthyAfterSync?.last_watered_at).toBe(syncPerformedAt);
    expect(healthyAfterSync?.next_check_at).toBe(syncPerformedAt + 9 * 86_400_000);
    expect(waterJobAfterSync?.status).toBe("completed");
  });
});
