import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { createApp } from "../src/app";
import {
  TEST_FORBIDDEN_JARGON,
  createTestAIController,
  makeJpegBytes,
  resetBackendState,
  seedRoomAndPlant,
  signInTestUser,
} from "./helpers";

describe("Photo Ingestion, JPEG Magic-Byte & Size Limits, Deduplication, and R2 Streaming", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  it("validates JPEG magic bytes, writes private R2 keys, hides alt-text from consumer JSON, and streams with immutable ETag", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user1 = await signInTestUser(app, env, { appleSub: "photo_user_1" });
    const user2 = await signInTestUser(app, env, { appleSub: "photo_user_2" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user1.userId);

    const fullJpeg = makeJpegBytes(4096);
    const thumbJpeg = makeJpegBytes(1024);

    const form = new FormData();
    form.append("full", new File([fullJpeg], "full.jpg", { type: "image/jpeg" }));
    form.append("thumb", new File([thumbJpeg], "thumb.jpg", { type: "image/jpeg" }));
    form.append("kind", "plant_timeline");
    form.append("plant_id", plantId);
    form.append("room_id", roomId);
    form.append("width", "1600");
    form.append("height", "1200");

    const ingestRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user1.accessToken}` },
        body: form,
      }),
      env,
    );

    expect(ingestRes.status).toBe(201);
    const body = (await ingestRes.json()) as Record<string, unknown>;
    expect(typeof body["photo_id"]).toBe("string");
    expect(body["deduplicated"]).toBe(false);
    // Consumer response MUST NOT leak internal alt_text_short, byte sizes, or model names
    expect(body["alt_text_short"]).toBeUndefined();
    expect(body["bytes_full"]).toBeUndefined();
    expect(body["caption_model"]).toBeUndefined();

    const photoId = body["photo_id"] as string;

    // Internal D1 row DOES hold alt_text_short & visual_observations_json for Zero-Image-Replay
    const dbPhoto = await env.DB.prepare("SELECT * FROM photos WHERE id = ?")
      .bind(photoId)
      .first<{ alt_text_short: string; sha256: string; r2_full_key: string }>();
    expect(dbPhoto?.alt_text_short).toContain("Monstera");
    expect(dbPhoto?.r2_full_key).toBe(
      `users/${user1.userId}/photos/${photoId}/full.jpg`,
    );

    // Owner can stream the photo with immutable Cache-Control and ETag
    const getRes = await app.fetch(
      new Request(`https://api.savia.test/v1/photos/${photoId}/full`, {
        headers: { authorization: `Bearer ${user1.accessToken}` },
      }),
      env,
    );
    expect(getRes.status).toBe(200);
    expect(getRes.headers.get("content-type")).toBe("image/jpeg");
    expect(getRes.headers.get("cache-control")).toBe(
      "private, max-age=31536000, immutable",
    );
    const etag = getRes.headers.get("etag");
    expect(etag).toBe(`"${dbPhoto?.sha256}"`);

    // Conditional ETag match returns 304 Not Modified
    const cachedRes = await app.fetch(
      new Request(`https://api.savia.test/v1/photos/${photoId}/full`, {
        headers: {
          authorization: `Bearer ${user1.accessToken}`,
          "if-none-match": etag ?? "",
        },
      }),
      env,
    );
    expect(cachedRes.status).toBe(304);

    // Different user MUST receive 404 (strict ownership isolation)
    const crossUserRes = await app.fetch(
      new Request(`https://api.savia.test/v1/photos/${photoId}/full`, {
        headers: { authorization: `Bearer ${user2.accessToken}` },
      }),
      env,
    );
    expect(crossUserRes.status).toBe(404);

    // Re-uploading the exact same bytes deduplicates without calling captioner again
    const dupForm = new FormData();
    dupForm.append("full", new File([fullJpeg], "full.jpg", { type: "image/jpeg" }));
    dupForm.append("thumb", new File([thumbJpeg], "thumb.jpg", { type: "image/jpeg" }));
    dupForm.append("kind", "plant_timeline");

    const dupRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user1.accessToken}` },
        body: dupForm,
      }),
      env,
    );
    expect(dupRes.status).toBe(200);
    const dupJson = (await dupRes.json()) as { photo_id: string; deduplicated: boolean };
    expect(dupJson.photo_id).toBe(photoId);
    expect(dupJson.deduplicated).toBe(true);
    expect(ai.captionCalls.length).toBe(1);
  });

  it("rejects non-JPEG magic bytes (PNG/HEIC) and oversized photos (>350 KB full or >50 KB thumb)", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env);

    // 1. PNG header disguised as image/jpeg -> 400
    const fakePng = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    const badMagicForm = new FormData();
    badMagicForm.append("full", new File([fakePng], "fake.jpg", { type: "image/jpeg" }));
    badMagicForm.append("thumb", new File([makeJpegBytes(128)], "t.jpg", { type: "image/jpeg" }));

    const badMagicRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: badMagicForm,
      }),
      env,
    );
    expect(badMagicRes.status).toBe(400);

    // 2. Oversized full JPEG (360 KB > 350 KB cap) -> 413
    const oversizedFullForm = new FormData();
    oversizedFullForm.append(
      "full",
      new File([makeJpegBytes(360 * 1024)], "big.jpg", { type: "image/jpeg" }),
    );
    oversizedFullForm.append(
      "thumb",
      new File([makeJpegBytes(10 * 1024)], "thumb.jpg", { type: "image/jpeg" }),
    );

    const bigFullRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: oversizedFullForm,
      }),
      env,
    );
    expect(bigFullRes.status).toBe(413);

    // 3. Oversized thumb JPEG (55 KB > 50 KB cap) -> 413
    const oversizedThumbForm = new FormData();
    oversizedThumbForm.append(
      "full",
      new File([makeJpegBytes(100 * 1024)], "ok.jpg", { type: "image/jpeg" }),
    );
    oversizedThumbForm.append(
      "thumb",
      new File([makeJpegBytes(55 * 1024)], "bigthumb.jpg", { type: "image/jpeg" }),
    );

    const bigThumbRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: oversizedThumbForm,
      }),
      env,
    );
    expect(bigThumbRes.status).toBe(413);
    expect(ai.captionCalls.length).toBe(0);
  });

  it("deduplicates onboarding retry after plant is linked, records ingestion USD spend in budget breaker, and enforces per-user burst caps", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env, { appleSub: "photo_cost_user" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId);

    // 1. Upload with trigger_onboarding=true linked to plant -> retry with identical bytes MUST dedupe
    const jpegBytes = makeJpegBytes(2048);
    const makeOnboardingForm = (): FormData => {
      const f = new FormData();
      f.append("full", new File([jpegBytes], "full.jpg", { type: "image/jpeg" }));
      f.append("thumb", new File([makeJpegBytes(512)], "thumb.jpg", { type: "image/jpeg" }));
      f.append("kind", "onboarding");
      f.append("room_id", roomId);
      f.append("plant_id", plantId);
      f.append("trigger_onboarding", "true");
      return f;
    };

    const firstRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: makeOnboardingForm(),
      }),
      env,
    );
    expect(firstRes.status).toBe(201);
    expect(ai.captionCalls.length).toBe(1);

    // Verify anonymized ingestion trace was recorded with estimated_cost_usd
    const traceRow = await env.DB.prepare(
      "SELECT model_tier, estimated_cost_usd FROM ai_traces WHERE model_tier = 'ingestion' LIMIT 1",
    ).first<{ model_tier: string; estimated_cost_usd: number }>();
    expect(traceRow?.model_tier).toBe("ingestion");
    expect(traceRow?.estimated_cost_usd).toBeGreaterThan(0);

    // Retry with identical photo + trigger_onboarding=true -> MUST deduplicate without calling LLM again
    const retryRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: makeOnboardingForm(),
      }),
      env,
    );
    expect(retryRes.status).toBe(200);
    const retryJson = (await retryRes.json()) as { deduplicated: boolean };
    expect(retryJson.deduplicated).toBe(true);
    expect(ai.captionCalls.length).toBe(1);

    // 2. Ingestion USD spend in ai_traces counts toward the 100% daily budget hard stop on /v1/chat/turn
    await env.DB.prepare(
      "UPDATE ai_traces SET estimated_cost_usd = 5.10 WHERE model_tier = 'ingestion'",
    ).run();

    const blockedChatRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-after-ingest-spend-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "How is my plant?" }),
      }),
      { ...env, AI_DAILY_BUDGET_USD: "5.00" },
    );
    expect(blockedChatRes.status).toBe(503);

    // 3. Per-user photo ingest burst cap (15/min) returns HTTP 429 + Retry-After
    await env.DB.prepare("UPDATE ai_traces SET estimated_cost_usd = 0.0005").run();
    const { computeTraceHash } = await import("../src/auth/crypto");
    const { getTraceSalt, MAX_PHOTO_INGESTS_PER_MINUTE } = await import(
      "../src/guardrails/circuit-breaker"
    );
    const userHash = await computeTraceHash(user.userId, getTraceSalt(env));
    const nowMs = Date.now();
    const burstStmts = Array.from(
      { length: MAX_PHOTO_INGESTS_PER_MINUTE },
      (_, idx) =>
        env.DB.prepare(
          `INSERT INTO ai_traces (
            trace_id, run_id, user_hash, plant_hash, locale, provider, model_id,
            model_tier, input_tokens, cached_input_tokens, output_tokens,
            estimated_cost_usd, latency_ms, schema_valid, created_at
          ) VALUES (?, ?, ?, 'ph', 'EN', 'gemini', 'gemini-3.1-flash-lite',
            'ingestion', 500, 0, 100, 0.0005, 200, 1, ?)`,
        ).bind(`trc_burst_${idx}`, `ingest_b_${idx}`, userHash, nowMs - 5_000),
    );
    await env.DB.batch(burstStmts);

    const uniqueJpeg = makeJpegBytes(2060);
    uniqueJpeg[10] = 0xab;
    const burstForm = new FormData();
    burstForm.append("full", new File([uniqueJpeg], "full.jpg", { type: "image/jpeg" }));
    burstForm.append("thumb", new File([makeJpegBytes(512)], "thumb.jpg", { type: "image/jpeg" }));

    const burstRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: burstForm,
      }),
      env,
    );
    expect(burstRes.status).toBe(429);
    expect(Number(burstRes.headers.get("retry-after"))).toBeGreaterThan(0);
  });

  it("returns photo_quality and localized retake_guidance for blurry/dark chat uploads (trigger_onboarding=false) and passes metadata to runAgentTurn", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env, {
      appleSub: "blurry_chat_user",
      preferredLanguage: "pl",
    });
    const { plantId } = await seedRoomAndPlant(env.DB, user.userId);

    // 1. Upload blurry chat attachment with trigger_onboarding=false
    ai.nextPhotoQuality = "blurry";
    const blurryBytes = makeJpegBytes(1900);
    blurryBytes[12] = 0x42;
    const form = new FormData();
    form.append("full", new File([blurryBytes], "chat.jpg", { type: "image/jpeg" }));
    form.append("thumb", new File([makeJpegBytes(400)], "t.jpg", { type: "image/jpeg" }));
    form.append("kind", "chat_attachment");
    form.append("plant_id", plantId);
    form.append("trigger_onboarding", "false");

    const ingestRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: form,
      }),
      env,
    );
    expect(ingestRes.status).toBe(201);
    const ingestJson = (await ingestRes.json()) as {
      photo_id: string;
      photo_quality: string;
      retake_guidance: string | null;
      onboarding: unknown;
    };
    expect(ingestJson.photo_quality).toBe("blurry");
    expect(ingestJson.onboarding).toBeNull();
    expect(ingestJson.retake_guidance).toBeTruthy();
    expect(ingestJson.retake_guidance?.match(TEST_FORBIDDEN_JARGON)).toBeNull();

    // 2. Deduplicated retry of the same blurry chat photo STILL preserves photo_quality & retake_guidance
    const dupForm = new FormData();
    dupForm.append("full", new File([blurryBytes], "chat.jpg", { type: "image/jpeg" }));
    dupForm.append("thumb", new File([makeJpegBytes(400)], "t.jpg", { type: "image/jpeg" }));
    dupForm.append("kind", "chat_attachment");
    dupForm.append("trigger_onboarding", "false");
    const dupRes = await app.fetch(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${user.accessToken}` },
        body: dupForm,
      }),
      env,
    );
    expect(dupRes.status).toBe(200);
    const dupJson = (await dupRes.json()) as {
      deduplicated: boolean;
      photo_quality: string;
      retake_guidance: string | null;
    };
    expect(dupJson.deduplicated).toBe(true);
    expect(dupJson.photo_quality).toBe("blurry");
    expect(dupJson.retake_guidance).toBeTruthy();

    // 3. Attach that photo to POST /v1/chat/turn -> runAgentTurn receives attachedPhotoMetadata
    const chatRes = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `blurry-chat-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({
          plant_id: plantId,
          message: "Co się dzieje z tymi liśćmi?",
          attached_photo_ids: [ingestJson.photo_id],
        }),
      }),
      env,
    );
    expect(chatRes.status).toBe(200);
    expect(ai.turnCalls[0]?.attachedPhotoMetadata).toHaveLength(1);
    expect(ai.turnCalls[0]?.attachedPhotoMetadata?.[0]?.photoId).toBe(
      ingestJson.photo_id,
    );
    expect(ai.turnCalls[0]?.attachedPhotoMetadata?.[0]?.photoQuality).toBe(
      "blurry",
    );
  });
});
