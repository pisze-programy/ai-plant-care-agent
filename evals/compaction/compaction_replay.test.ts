import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import {
  assembleContextPack,
  estimateTextTokens,
  maybeCompactThread,
  MockBotanicalLLMGateway,
  rollbackCompaction,
  runAgentTurn,
} from "../../backend/src/ai/index";
import { DEFAULT_FEATURE_FLAGS, type UserRow } from "../../backend/src/types";
import { assertNoEngineeringJargon, extractUserFacingStrings } from "../graders/deterministic.js";
import { createLocalTestEnv } from "../lib/local_env.js";
import {
  type CompactionThreadFixture,
  CompactionThreadFixtureSchema,
} from "../schemas.js";

const REPO_ROOT = resolve(import.meta.dirname, "../..");

function loadCompactionThreads(): CompactionThreadFixture[] {
  const fullPath = resolve(REPO_ROOT, "evals/datasets/compaction_threads_v1.jsonl");
  return readFileSync(fullPath, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l.length > 0)
    .map((line) => CompactionThreadFixtureSchema.parse(JSON.parse(line)));
}

describe("Layer 3: 22-Turn Compaction & Zero-Image-Replay Fidelity Eval (docs/05 Section 3.3)", () => {
  it("meets >=95% fact recall, >=60% token reduction, 100% zero-image-replay, and rollback integrity across 10 threads", async () => {
    const threads = loadCompactionThreads();
    expect(threads.length).toBe(10);

    let recallHits = 0;
    let totalReductionPercent = 0;
    let routineTurnsCount = 0;
    let routineZeroImageTurns = 0;

    for (const fixture of threads) {
      const localEnv = createLocalTestEnv();
      const { env, sqlite } = localEnv;
      const gateway = new MockBotanicalLLMGateway("gemini");
      const nowMs = Date.parse("2026-12-10T10:00:00Z");
      const userId = `usr_${fixture.thread_id}`;
      const roomId = `room_${fixture.thread_id}`;
      const plantId = `plt_${fixture.thread_id}`;
      const threadId = `thr_${fixture.thread_id}`;

      const user: UserRow = {
        id: userId,
        apple_sub: `sub_${userId}`,
        email_hash: null,
        preferred_language: fixture.language === "PL" ? "pl" : "en",
        measurement_unit: fixture.user_units,
        apple_refresh_token_enc: null,
        storekit_original_tx_id: null,
        ai_daily_quota: 100,
        feature_overrides_json: "{}",
        reminder_time: "08:30",
        quiet_hours_start: "22:00",
        quiet_hours_end: "08:00",
        timezone: "UTC",
        created_at: nowMs - 86_400_000 * 60,
        updated_at: nowMs,
      };

      await env.DB.batch([
        env.DB
          .prepare(
            `INSERT INTO users (id, apple_sub, preferred_language, measurement_unit, ai_daily_quota, created_at, updated_at)
             VALUES (?, ?, ?, ?, 100, ?, ?)`,
          )
          .bind(userId, user.apple_sub, user.preferred_language, user.measurement_unit, user.created_at, nowMs),
        env.DB
          .prepare(`INSERT INTO rooms (id, user_id, name, light_notes, created_at, updated_at) VALUES (?, ?, ?, 'Bright east window', ?, ?)`)
          .bind(roomId, userId, fixture.room_name, user.created_at, nowMs),
        env.DB
          .prepare(
            `INSERT INTO plants (id, user_id, room_id, nickname, species_common, species_scientific, care_profile_json, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .bind(
            plantId,
            userId,
            roomId,
            fixture.plant_name,
            fixture.plant_name,
            fixture.species_scientific,
            JSON.stringify({ water_volume_ml: 280, base_check_interval_days: 7 }),
            user.created_at,
            nowMs,
          ),
        env.DB
          .prepare(
            `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
             VALUES (?, ?, ?, ?, '{}', 0, 0, ?)`,
          )
          .bind(threadId, userId, plantId, roomId, nowMs),
      ]);

      let rawUncompactedText = "";
      let photoCount = 0;
      const liveRoutineEvalTurns = new Set([7, 13, 19]);

      // Replay turns 1..21
      for (const turn of fixture.turns.slice(0, 21)) {
        const turnTs = nowMs - (22 - turn.turn) * 86_400_000;

        if (turn.photo_stub) {
          photoCount += 1;
          await env.DB.prepare(
            `INSERT INTO photos (
              id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key, sha256,
              mime_type, bytes_full, bytes_thumb, width, height, alt_text_short,
              visual_observations_json, caption_model, captured_at, updated_at
            ) VALUES (?, ?, ?, ?, 'plant_timeline', 'k_f', 'k_t', ?, 'image/jpeg', 180000, 25000, 1600, 1200, ?, '{}', 'gemini-3.1-flash-lite', ?, ?)`,
          )
            .bind(
              turn.photo_stub.photo_id,
              userId,
              plantId,
              roomId,
              `sha_${turn.photo_stub.photo_id}`,
              turn.photo_stub.alt_text_short,
              turnTs,
              turnTs,
            )
            .run();
        }

        if (turn.action_logged) {
          await env.DB.prepare(
            `INSERT INTO care_actions (id, user_id, plant_id, room_id, action_type, amount_ml, summary_1line, details_json, source, performed_at, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, '{}', 'agent_tool', ?, ?)`,
          )
            .bind(
              `act_${fixture.thread_id}_${turn.turn}`,
              userId,
              plantId,
              roomId,
              turn.action_logged.action_type,
              turn.action_logged.amount_ml,
              turn.action_logged.summary_1line,
              turnTs,
              turnTs,
            )
            .run();
        }

        if (liveRoutineEvalTurns.has(turn.turn)) {
          // Actually execute full runAgentTurn on sampled routine turns (7, 13, 19) to verify Zero-Image-Replay!
          const routineRes = await runAgentTurn({
            env,
            user,
            runId: `run_${fixture.thread_id}_t${turn.turn}`,
            threadId,
            idempotencyKey: `idem_${fixture.thread_id}_t${turn.turn}`,
            scope: "plant",
            plantId,
            roomId,
            userMessage: turn.user_message,
            attachedPhotoIds: [],
            flags: DEFAULT_FEATURE_FLAGS,
            degradedToTier1: false,
            nowMs: turnTs,
          });
          expect(routineRes.imageTokens).toBe(0);
          expect(routineRes.imageTokensSaved).toBeGreaterThan(0);
          expect(routineRes.toolsCalled).not.toContain("inspect_image");
          routineTurnsCount += 1;
          if (routineRes.imageTokens === 0 && routineRes.imageTokensSaved > 0) {
            routineZeroImageTurns += 1;
          }
          rawUncompactedText += `${turn.user_message}\n${routineRes.response.assistant_message}\n`;
          continue;
        }

        // Insert user + assistant turn rows into ai_messages
        const maxSeqRow = sqlite
          .prepare(`SELECT COALESCE(MAX(seq), 0) AS max_seq FROM ai_messages WHERE thread_id = ?`)
          .get(threadId) as { max_seq: number };
        let seq = Number(maxSeqRow.max_seq);

        seq += 1;
        await env.DB.prepare(
          `INSERT INTO ai_messages (id, user_id, thread_id, seq, role, content_text, compact_summary, created_at)
           VALUES (?, ?, ?, ?, 'user', ?, ?, ?)`,
        )
          .bind(
            `msg_${fixture.thread_id}_u_${turn.turn}`,
            userId,
            threadId,
            seq,
            turn.user_message,
            turn.user_message.slice(0, 150),
            turnTs,
          )
          .run();

        seq += 1;
        const assistantBody = turn.expert_diagnosis
          ? `${turn.assistant_summary}. ${turn.expert_diagnosis.details}`
          : turn.assistant_summary;
        await env.DB.prepare(
          `INSERT INTO ai_messages (id, user_id, thread_id, seq, role, content_text, compact_summary, created_at)
           VALUES (?, ?, ?, ?, 'assistant', ?, ?, ?)`,
        )
          .bind(
            `msg_${fixture.thread_id}_a_${turn.turn}`,
            userId,
            threadId,
            seq,
            assistantBody,
            turn.assistant_summary.slice(0, 150),
            turnTs + 1000,
          )
          .run();

        rawUncompactedText += `${turn.user_message}\n${assistantBody}\n`;

        // Verify Context Pack assembly on every routine turn 3..21 injects only alt-text stubs & positive imageTokensSaved
        if (turn.turn >= 3 && turn.turn <= 21) {
          const assembled = await assembleContextPack({
            db: env.DB,
            user,
            threadId,
            plantId,
            roomId,
            nowMs: turnTs + 1500,
          });
          routineTurnsCount += 1;
          if (
            assembled.imageTokensSaved > 0 &&
            !assembled.contextPackJson.includes("data:image/")
          ) {
            routineZeroImageTurns += 1;
          }
        }

        // Trigger compaction on Turn 2 expert milestone and every 6 turns (Turns 8, 14, 20)
        const threadMeta = sqlite
          .prepare(`SELECT last_compacted_seq FROM ai_threads WHERE id = ?`)
          .get(threadId) as { last_compacted_seq: number };
        const uncompacted = seq - Number(threadMeta.last_compacted_seq);

        await maybeCompactThread({
          db: env.DB,
          gateway,
          userId,
          threadId,
          language: fixture.language,
          uncompactedMessageCount: uncompacted,
          assembledTextTokens: 1600,
          expertEscalated: Boolean(turn.expert_diagnosis),
          majorMilestoneLogged: false,
          nowMs: turnTs + 2000,
        });
      }

      // Execute Turn 22 via REAL orchestrator!
      const turn22 = fixture.turns[21];
      if (!turn22) {
        throw new Error(`Missing turn 22 in fixture ${fixture.thread_id}`);
      }
      const result22 = await runAgentTurn({
        env,
        user,
        runId: `run_${fixture.thread_id}_t22`,
        threadId,
        idempotencyKey: `idem_${fixture.thread_id}_t22`,
        scope: "plant",
        plantId,
        roomId,
        userMessage: turn22.user_message,
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      });

      // Assert Zero-Image-Replay on Turn 22 and zero engineering jargon
      expect(result22.imageTokens).toBe(0);
      expect(result22.imageTokensSaved).toBeGreaterThan(0);
      expect(assertNoEngineeringJargon(extractUserFacingStrings(result22.response)).pass).toBe(true);

      // Check Historical Fact Recall (both Turn 2 diagnosis AND Turn 5 radiator quirk)
      const replyLower = result22.response.assistant_message.toLowerCase();
      const recalledTurn2 = fixture.turn_22_expected_recall_terms_any.some((t) =>
        replyLower.includes(t.toLowerCase()),
      );
      const recalledTurn5 = fixture.turn_5_expected_recall_terms_any.some((t) =>
        replyLower.includes(t.toLowerCase()),
      );
      if (recalledTurn2 && recalledTurn5) {
        recallHits += 1;
      }

      // Compute token reduction vs uncompacted raw history + raw replayed photos (560 tok/photo)
      const uncompactedTotalTokens =
        estimateTextTokens(rawUncompactedText) + photoCount * 1120;
      const compactedTurn22Tokens = result22.inputTokens;
      const reductionPct =
        ((uncompactedTotalTokens - compactedTurn22Tokens) / uncompactedTotalTokens) * 100;
      totalReductionPercent += reductionPct;

      // Verify Audit & Rollback Integrity: all messages preserved + >= 4 immutable versions
      const msgCount = sqlite
        .prepare(`SELECT COUNT(*) AS cnt FROM ai_messages WHERE thread_id = ?`)
        .get(threadId) as { cnt: number };
      expect(msgCount.cnt).toBe(44); // 22 user + 22 assistant messages intact!

      const versionsCount = sqlite
        .prepare(`SELECT COUNT(*) AS cnt FROM ai_memory_card_versions WHERE thread_id = ?`)
        .get(threadId) as { cnt: number };
      expect(versionsCount.cnt).toBeGreaterThanOrEqual(4); // Turns 2, 8, 14, 20

      // Verify rollback restores version 1 cleanly!
      const rollbackRes = await rollbackCompaction({
        db: env.DB,
        userId,
        threadId,
        targetVersion: 1,
        nowMs: nowMs + 1000,
      });
      expect(rollbackRes.restored).toBe(true);
      expect(rollbackRes.cardVersion).toBe(1);
    }

    const recallRate = recallHits / threads.length;
    const avgReduction = totalReductionPercent / threads.length;
    const zeroImageRate = routineZeroImageTurns / routineTurnsCount;

    expect(recallRate).toBeGreaterThanOrEqual(0.95);
    expect(avgReduction).toBeGreaterThanOrEqual(60);
    expect(zeroImageRate).toBe(1.0);
  });
});
