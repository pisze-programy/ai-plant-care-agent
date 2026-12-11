import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import {
  calculateBotanicalCareGuidance,
  captionUploadedPhoto,
  formatPolishRoomDestination,
  formatPolishRoomLocation,
  formatVolumeForUser,
  mlToFluidOz,
  MockBotanicalLLMGateway,
  runAgentTurn,
  triageProactiveRoom,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
} from "../../backend/src/ai/index";
import { DEFAULT_FEATURE_FLAGS, type PlantRow, type ProactiveJobRow, type UserRow } from "../../backend/src/types";
import { createLocalTestEnv } from "../lib/local_env.js";
import { assertNoEngineeringJargon, extractUserFacingStrings } from "./deterministic.js";

const REPO_ROOT = resolve(import.meta.dirname, "../..");

async function seedMultiPlantHome(opts: {
  lang?: "en" | "pl";
  units?: "metric" | "imperial";
  ficusDrained?: boolean | null;
  ficusPaused?: boolean;
  withPhotos?: boolean;
}) {
  const localEnv = createLocalTestEnv();
  const nowMs = Date.parse("2026-12-10T10:00:00Z");
  const lang = opts.lang ?? "en";
  const units = opts.units ?? "metric";

  const user: UserRow = {
    id: "usr_persona",
    apple_sub: "sub_persona",
    email_hash: null,
    preferred_language: lang,
    measurement_unit: units,
    apple_refresh_token_enc: null,
    storekit_original_tx_id: null,
    ai_daily_quota: 50,
    feature_overrides_json: "{}",
    reminder_time: "08:30",
    quiet_hours_start: "22:00",
    quiet_hours_end: "08:00",
    timezone: "UTC",
    created_at: nowMs - 86_400_000 * 30,
    updated_at: nowMs,
  };

  const ficusProfile = {
    canopy_size: "large",
    plant_height_cm: 110,
    pot_diameter_cm: 20,
    pot_material: "ceramic_glazed",
    has_drainage_hole: opts.ficusDrained === undefined ? null : opts.ficusDrained,
    soil_mix: "peat_universal",
    growth_stage: opts.ficusPaused ? "recovering" : "mature",
    light_exposure: "bright_indirect",
    microclimate_notes: "",
    water_volume_ml: opts.ficusPaused ? null : 350,
    base_check_interval_days: opts.ficusPaused ? 6 : 9,
    active_recovery_plan: opts.ficusPaused
      ? {
          issue: "Root stress",
          steps: ["Pause watering"],
          next_review_at_utc: new Date(nowMs + 5 * 86_400_000).toISOString(),
          photo_check_reason: "Check lower leaves",
        }
      : null,
  };

  await localEnv.env.DB.batch([
    localEnv.env.DB.prepare(
      `INSERT INTO users (id, apple_sub, preferred_language, measurement_unit, ai_daily_quota, created_at, updated_at)
       VALUES ('usr_persona', 'sub_persona', ?, ?, 50, ?, ?)`,
    ).bind(lang, units, user.created_at, nowMs),
    localEnv.env.DB.prepare(
      `INSERT INTO rooms (id, user_id, name, light_notes, created_at, updated_at)
       VALUES ('room_living', 'usr_persona', ?, 'Bright east window', ?, ?),
              ('room_bedroom', 'usr_persona', ?, 'Gentle morning light', ?, ?)`,
    ).bind(
      lang === "pl" ? "Salon" : "Living Room",
      nowMs,
      nowMs,
      lang === "pl" ? "Sypialnia" : "Bedroom",
      nowMs,
      nowMs,
    ),
    localEnv.env.DB.prepare(
      `INSERT INTO plants (id, user_id, room_id, nickname, species_common, species_scientific, pot_type, pot_size_cm, soil_type, care_profile_json, health_status, created_at, updated_at)
       VALUES
         ('plt_ficus', 'usr_persona', 'room_living', ?, ?, 'Ficus lyrata', 'ceramic_glazed', 20, 'peat_universal', ?, ?, ?, ?),
         ('plt_monstera', 'usr_persona', 'room_living', 'Monstera', 'Monstera', 'Monstera deliciosa', 'terracotta', 22, 'chunky_aroid', ?, 'healthy', ?, ?),
         ('plt_pothos', 'usr_persona', 'room_living', ?, ?, 'Epipremnum aureum', 'plastic', 15, 'chunky_aroid', ?, 'healthy', ?, ?)`,
    ).bind(
      lang === "pl" ? "Fikus" : "Fiddle Leaf Fig",
      lang === "pl" ? "Fikus lirolistny" : "Fiddle Leaf Fig",
      JSON.stringify(ficusProfile),
      opts.ficusPaused ? "watch" : "healthy",
      nowMs,
      nowMs,
      JSON.stringify({
        canopy_size: "large",
        plant_height_cm: 120,
        pot_diameter_cm: 22,
        pot_material: "terracotta",
        has_drainage_hole: true,
        soil_mix: "chunky_aroid",
        growth_stage: "mature",
        light_exposure: "bright_indirect",
        microclimate_notes: "Near east window",
        water_volume_ml: 480,
        base_check_interval_days: 9,
        active_recovery_plan: null,
      }),
      nowMs,
      nowMs,
      lang === "pl" ? "Epipremnum" : "Golden Pothos",
      lang === "pl" ? "Epipremnum złociste" : "Golden Pothos",
      JSON.stringify({
        canopy_size: "trailing",
        plant_height_cm: 55,
        pot_diameter_cm: 15,
        pot_material: "plastic",
        has_drainage_hole: true,
        soil_mix: "chunky_aroid",
        growth_stage: "mature",
        light_exposure: "medium",
        microclimate_notes: "Living Room shelf",
        water_volume_ml: 220,
        base_check_interval_days: 8,
        active_recovery_plan: null,
      }),
      nowMs,
      nowMs,
    ),
    localEnv.env.DB.prepare(
      `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
       VALUES ('thr_ficus', 'usr_persona', 'plt_ficus', 'room_living', '{}', 0, 0, ?)`,
    ).bind(nowMs),
  ]);

  if (opts.withPhotos) {
    const bytes = new Uint8Array(readFileSync(resolve(REPO_ROOT, "evals/fixtures/images/ficus_yellowing.jpg")));
    localEnv.r2Store.set("k_f1", bytes);
    localEnv.r2Store.set("k_f2", bytes);
    await localEnv.env.DB.prepare(
      `INSERT INTO photos (
        id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key, sha256,
        mime_type, bytes_full, bytes_thumb, width, height, alt_text_short,
        visual_observations_json, caption_model, captured_at, updated_at
      ) VALUES
        ('img_f1', 'usr_persona', 'plt_ficus', 'room_living', 'plant_timeline', 'k_f1', 'k_f1', 's1', 'image/jpeg', ?, ?, 1600, 1200, 'Ficus photo 1', '{}', 'gemini-3.1-flash-lite', ?, ?),
        ('img_f2', 'usr_persona', 'plt_ficus', 'room_living', 'plant_timeline', 'k_f2', 'k_f2', 's2', 'image/jpeg', ?, ?, 1600, 1200, 'Ficus photo 2', '{}', 'gemini-3.1-flash-lite', ?, ?)`,
    )
      .bind(bytes.byteLength, bytes.byteLength, nowMs - 86_400_000 * 7, nowMs, bytes.byteLength, bytes.byteLength, nowMs, nowMs)
      .run();
  }

  return { localEnv, user, nowMs };
}

describe("User-Persona Review Fix Wave Regressions (#108)", () => {
  it("1. Cold onboarding of tiny 9 cm plastic Echeveria with empty care_profile_json schedules 19-23d (NEVER 7d)", async () => {
    const localEnv = createLocalTestEnv();
    const nowMs = Date.parse("2026-12-10T10:00:00Z");
    const user: UserRow = {
      id: "usr_cold",
      apple_sub: "sub_cold",
      email_hash: null,
      preferred_language: "pl",
      measurement_unit: "metric",
      apple_refresh_token_enc: null,
      storekit_original_tx_id: null,
      ai_daily_quota: 50,
      feature_overrides_json: "{}",
      reminder_time: "08:30",
      quiet_hours_start: "22:00",
      quiet_hours_end: "08:00",
      timezone: "UTC",
      created_at: nowMs,
      updated_at: nowMs,
    };

    await localEnv.env.DB.batch([
      localEnv.env.DB.prepare(
        `INSERT INTO users (id, apple_sub, preferred_language, measurement_unit, ai_daily_quota, created_at, updated_at)
         VALUES ('usr_cold', 'sub_cold', 'pl', 'metric', 50, ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO rooms (id, user_id, name, created_at, updated_at) VALUES ('room_salon', 'usr_cold', 'Salon', ?, ?)`,
      ).bind(nowMs, nowMs),
      // Empty care_profile_json '{}' — cold onboarding!
      localEnv.env.DB.prepare(
        `INSERT INTO plants (id, user_id, room_id, nickname, species_common, species_scientific, pot_type, pot_size_cm, soil_type, care_profile_json, created_at, updated_at)
         VALUES ('plt_ech_cold', 'usr_cold', 'room_salon', 'Eszeweria', 'Eszeweria', 'Echeveria elegans', 'plastic', 9, 'cactus_succulent', '{}', ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
         VALUES ('thr_ech_cold', 'usr_cold', 'plt_ech_cold', 'room_salon', '{}', 0, 0, ?)`,
      ).bind(nowMs),
    ]);

    const res = await runAgentTurn({
      env: localEnv.env,
      user,
      runId: "run_cold_ech",
      threadId: "thr_ech_cold",
      idempotencyKey: "idem_cold_ech",
      scope: "plant",
      plantId: "plt_ech_cold",
      roomId: "room_salon",
      userMessage: "Dodaj tę małą Eszewerię do Salonu.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });

    const created = localEnv.sqlite
      .prepare(`SELECT care_profile_json FROM plants WHERE id != 'plt_ech_cold' AND user_id = 'usr_cold' LIMIT 1`)
      .get() as { care_profile_json: string };
    const profile = JSON.parse(created.care_profile_json) as {
      water_volume_ml: number;
      base_check_interval_days: number;
    };
    expect(profile.water_volume_ml).toBeGreaterThanOrEqual(55);
    expect(profile.water_volume_ml).toBeLessThanOrEqual(95);
    expect(profile.base_check_interval_days).toBeGreaterThanOrEqual(18);
    expect(res.response.assistant_message).not.toContain("co 7 dni");
    expect(res.response.assistant_message).toContain("w Salonie");
    expect(res.response.assistant_message).not.toContain("do pokoju Salon");
  });

  it("2. Blurry chat photo returns retake_guidance for ALL uploads, asks to retake in chat, and orchestrator loads current-turn JPEG bytes into onDemandImages", async () => {
    const { localEnv, user, nowMs } = await seedMultiPlantHome({ lang: "en", units: "metric" });
    const blurryBytes = new Uint8Array(readFileSync(resolve(REPO_ROOT, "evals/fixtures/images/blurry_dark.jpg")));

    // 2a. captionUploadedPhoto populates photoQuality & retakeGuidance even when triggerOnboarding === false
    const cap = await captionUploadedPhoto({
      env: localEnv.env,
      user,
      photoId: "img_blur_chat",
      kind: "chat_attachment",
      plantId: "plt_ficus",
      roomId: "room_living",
      imageBytes: blurryBytes,
      mimeType: "image/jpeg",
      width: 100,
      height: 80,
      triggerOnboarding: false,
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });
    expect(cap.photoQuality).toBe("blurry");
    expect(cap.retakeGuidance).toBeTruthy();

    // Seed blurry photo in D1 + R2 and attach to chat turn!
    localEnv.r2Store.set("users/usr_persona/photos/img_blur_chat/full.jpg", blurryBytes);
    await localEnv.env.DB.prepare(
      `INSERT INTO photos (
        id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key, sha256,
        mime_type, bytes_full, bytes_thumb, width, height, alt_text_short,
        visual_observations_json, caption_model, captured_at, updated_at
      ) VALUES ('img_blur_chat', 'usr_persona', 'plt_ficus', 'room_living', 'chat_attachment',
        'users/usr_persona/photos/img_blur_chat/full.jpg', 'thumb', 'sha_b', 'image/jpeg', ?, ?, 100, 80,
        ?, ?, 'gemini-3.1-flash-lite', ?, ?)`,
    )
      .bind(
        blurryBytes.byteLength,
        blurryBytes.byteLength,
        cap.altTextShort,
        JSON.stringify(cap.visualObservations),
        nowMs,
        nowMs,
      )
      .run();

    // Spy gateway verifies orchestrator actually loads current-turn JPEG bytes into onDemandImages!
    const capturedImages: LlmGatewayRequest["onDemandImages"][] = [];
    class SpyImageGateway extends MockBotanicalLLMGateway {
      public override async generateTurnStep(req: LlmGatewayRequest): Promise<LlmGatewayResponse> {
        capturedImages.push(req.onDemandImages);
        return super.generateTurnStep(req);
      }
    }

    const res = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_blur_panic",
        threadId: "thr_ficus",
        idempotencyKey: "idem_blur_panic",
        scope: "plant",
        plantId: "plt_ficus",
        roomId: "room_living",
        userMessage: "Help, look at these leaves!",
        attachedPhotoIds: ["img_blur_chat"],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: new SpyImageGateway("gemini"), fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(capturedImages[0]?.length).toBe(1);
    expect(capturedImages[0]?.[0]?.photoId).toBe("img_blur_chat");
    expect(capturedImages[0]?.[0]?.bytesBase64.length).toBeGreaterThan(10);
    expect(res.response.mode).toBe("ask_clarification");
    expect(res.response.assistant_message.toLowerCase()).toContain("blurry");
    expect(res.response.assistant_message).not.toContain("350 ml");
  });

  it("3. Missing-context yellowing leaves asks clarifying questions without hallucinating photos; drained Ficus never overwritten as no-drainage", async () => {
    // 3a. 0 photos, has_drainage_hole: null, no soil state mentioned
    const { localEnv, user, nowMs } = await seedMultiPlantHome({
      lang: "en",
      units: "metric",
      ficusDrained: null,
      withPhotos: false,
    });
    const clarify = await runAgentTurn({
      env: localEnv.env,
      user,
      runId: "run_clarify_1b",
      threadId: "thr_ficus",
      idempotencyKey: "idem_clarify_1b",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "Help! A couple of lower leaves on my Fiddle Leaf Fig are turning yellow. What should I do?",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });
    expect(clarify.response.mode).toBe("ask_clarification");
    expect(clarify.response.clarification_chips.length).toBeGreaterThanOrEqual(2);
    expect(clarify.response.assistant_message.toLowerCase()).not.toContain("comparing both photos");
    expect(clarify.response.assistant_message.toLowerCase()).toContain("drainage");

    // 3b. Drained Ficus comparing 2 brown-spot photos MUST NOT overwrite profile as "pot without drainage"
    const drained = await seedMultiPlantHome({
      lang: "en",
      units: "metric",
      ficusDrained: true,
      withPhotos: true,
    });
    const spotRes = await runAgentTurn({
      env: drained.localEnv.env,
      user: drained.user,
      runId: "run_drained_1h",
      threadId: "thr_ficus",
      idempotencyKey: "idem_drained_1h",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "Compare my last two photos of the brown spot on my Fiddle Leaf Fig.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: drained.nowMs,
    });
    expect(spotRes.toolsCalled).toContain("inspect_image");
    expect(spotRes.toolsCalled).not.toContain("update_plant");
    const ficusRow = drained.localEnv.sqlite
      .prepare(`SELECT care_profile_json FROM plants WHERE id = 'plt_ficus'`)
      .get() as { care_profile_json: string };
    expect(ficusRow.care_profile_json).not.toContain("without drainage");

    // 3c. Undrained Ficus with Imperial units uses 'in' (NOT '4 cm') and does NOT re-ask about drainage!
    const undrainedImp = await seedMultiPlantHome({
      lang: "en",
      units: "imperial",
      ficusDrained: false,
      withPhotos: false,
    });
    const impFicusRes = await runAgentTurn({
      env: undrainedImp.localEnv.env,
      user: undrainedImp.user,
      runId: "run_undrained_imp",
      threadId: "thr_ficus",
      idempotencyKey: "idem_undrained_imp",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "My Fiddle Leaf Fig lower leaves are yellowing and soil is wet in this pot without a drainage hole.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: undrainedImp.nowMs,
    });
    expect(impFicusRes.toolsCalled).toContain("list_room_plants");
    expect(impFicusRes.response.assistant_message).not.toContain("4 cm");
    expect(impFicusRes.response.assistant_message).toContain("0 fl oz");
    expect(impFicusRes.response.assistant_message.toLowerCase()).not.toContain("confirm whether");
    expect(impFicusRes.response.assistant_message.toLowerCase()).not.toContain("comparing both photos");
    const savedImpRow = undrainedImp.localEnv.sqlite
      .prepare(`SELECT care_profile_json FROM plants WHERE id = 'plt_ficus'`)
      .get() as { care_profile_json: string };
    expect(savedImpRow.care_profile_json).not.toContain("4 cm");
  });

  it("4. Mixed-outcome room updates log water for watered plants, soil_check for damp Ficus, and skip paused recovering plants", async () => {
    const { localEnv, user, nowMs } = await seedMultiPlantHome({
      lang: "en",
      units: "metric",
      ficusPaused: false,
    });

    const mixedRes = await runAgentTurn({
      env: localEnv.env,
      user,
      runId: "run_mixed_room",
      threadId: "thr_ficus",
      idempotencyKey: "idem_mixed_room",
      scope: "room",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "I watered Monstera and Pothos in the Living Room, but Ficus soil was still damp.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });

    expect(mixedRes.toolsCalled).toContain("list_room_plants");
    const actions = localEnv.sqlite
      .prepare(`SELECT plant_id, action_type, amount_ml FROM care_actions ORDER BY plant_id ASC`)
      .all() as Array<{ plant_id: string; action_type: string; amount_ml: number | null }>;
    expect(actions).toEqual([
      { plant_id: "plt_ficus", action_type: "soil_check", amount_ml: null },
      { plant_id: "plt_monstera", action_type: "water", amount_ml: 480 },
      { plant_id: "plt_pothos", action_type: "water", amount_ml: 220 },
    ]);

    // Paused Ficus MUST be skipped (NEVER given 250 ml!) when user says "I watered everything"
    const pausedHome = await seedMultiPlantHome({
      lang: "en",
      units: "metric",
      ficusPaused: true,
    });
    const allRes = await runAgentTurn({
      env: pausedHome.localEnv.env,
      user: pausedHome.user,
      runId: "run_paused_skip",
      threadId: "thr_ficus",
      idempotencyKey: "idem_paused_skip",
      scope: "room",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "I watered everything in the Living Room.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: pausedHome.nowMs,
    });
    const pausedActions = pausedHome.localEnv.sqlite
      .prepare(`SELECT plant_id, action_type, amount_ml FROM care_actions WHERE plant_id = 'plt_ficus'`)
      .all();
    expect(pausedActions.length).toBe(0);
    expect(allRes.response.assistant_message.toLowerCase()).toContain("skipped");
  });

  it("5. Natural English 'tiny black flies' triggers fungus gnat recovery (pauses watering, watch status, neighbor list, 5d check)", async () => {
    const { localEnv, user, nowMs } = await seedMultiPlantHome({ lang: "en", units: "metric" });
    const gnatRes = await runAgentTurn({
      env: localEnv.env,
      user,
      runId: "run_gnats_en",
      threadId: "thr_ficus",
      idempotencyKey: "idem_gnats_en",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "I noticed tiny black flies hovering around the damp soil of my Fiddle Leaf Fig!",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });

    expect(gnatRes.toolsCalled).toContain("list_room_plants");
    expect(gnatRes.toolsCalled).toContain("update_plant");
    expect(gnatRes.toolsCalled).toContain("schedule_proactive_check");
    const plant = localEnv.sqlite
      .prepare(`SELECT health_status, care_profile_json FROM plants WHERE id = 'plt_ficus'`)
      .get() as { health_status: string; care_profile_json: string };
    expect(plant.health_status).toBe("watch");
    const profile = JSON.parse(plant.care_profile_json) as { water_volume_ml: number | null; active_recovery_plan: unknown };
    expect(profile.water_volume_ml).toBeNull();
    expect(profile.active_recovery_plan).not.toBeNull();
  });

  it("6. captionPhoto genuinely differentiates Monstera, Echeveria, Calathea, Ficus, and Blurry fixtures", async () => {
    const gw = new MockBotanicalLLMGateway("gemini");
    const loadB64 = (file: string) =>
      readFileSync(resolve(REPO_ROOT, "evals/fixtures/images", file)).toString("base64");

    const mon = await gw.captionPhoto({
      photoId: "img_opaque_1",
      language: "EN",
      imageBase64: loadB64("monstera_clear.jpg"),
      mimeType: "image/jpeg",
      width: 1600,
      height: 1200,
      triggerOnboarding: true,
      degradedToTier1: false,
      timeoutMs: 5000,
    });
    const ech = await gw.captionPhoto({
      photoId: "img_opaque_2",
      language: "EN",
      imageBase64: loadB64("echeveria_small.jpg"),
      mimeType: "image/jpeg",
      width: 1600,
      height: 1200,
      triggerOnboarding: true,
      degradedToTier1: false,
      timeoutMs: 5000,
    });
    const cal = await gw.captionPhoto({
      photoId: "img_opaque_3",
      language: "EN",
      imageBase64: loadB64("calathea_crispy.jpg"),
      mimeType: "image/jpeg",
      width: 1600,
      height: 1200,
      triggerOnboarding: true,
      degradedToTier1: false,
      timeoutMs: 5000,
    });
    const blur = await gw.captionPhoto({
      photoId: "img_opaque_4",
      language: "PL",
      imageBase64: loadB64("blurry_dark.jpg"),
      mimeType: "image/jpeg",
      width: 1600,
      height: 1200,
      triggerOnboarding: false,
      degradedToTier1: false,
      timeoutMs: 5000,
    });

    expect(mon.visualObservations.species_scientific).toBe("Monstera deliciosa");
    expect(ech.visualObservations.species_scientific).toBe("Echeveria elegans");
    expect(cal.visualObservations.species_scientific).toBe("Goeppertia orbifolia");
    expect(ech.suggestedCareProfile?.water_volume_ml).toBeLessThan(100);
    expect(ech.suggestedCareProfile?.base_check_interval_days).toBeGreaterThanOrEqual(18);
    expect(mon.suggestedCareProfile?.water_volume_ml).toBeGreaterThanOrEqual(450);
    expect(blur.photoQuality).toBe("blurry");
    expect(blur.retakeGuidance).toContain("rozmazane");
  });

  it("7. Imperial 0 fl oz, 8.5 fl oz named-plant correction, Smart Silence after watering, no duplicate Change suffix, and Polish declension", async () => {
    // 7a. 0 ml -> 0 fl oz (NEVER 1 fl oz!)
    expect(mlToFluidOz(0)).toBe(0);
    expect(formatVolumeForUser(0, "imperial")).toBe("0 fl oz");

    // 7b. Medium light vs bright_indirect & newly repotted acclimation
    const bright = calculateBotanicalCareGuidance("Monstera deliciosa", {
      pot_diameter_cm: 22,
      pot_material: "terracotta",
      light_exposure: "bright_indirect",
    });
    const medium = calculateBotanicalCareGuidance("Monstera deliciosa", {
      pot_diameter_cm: 22,
      pot_material: "terracotta",
      light_exposure: "medium",
    });
    expect(medium.checkIntervalDays).toBeGreaterThan(bright.checkIntervalDays);

    // 7c. Polish room declension
    expect(formatPolishRoomLocation("Salon")).toBe("w Salonie");
    expect(formatPolishRoomDestination("Sypialnia")).toBe("do Sypialni");

    // 7d. Imperial named-plant correction ("Actually I only gave Monstera 8.5 fl oz") targets Monstera & replaces prior water row
    const { localEnv, user, nowMs } = await seedMultiPlantHome({ lang: "en", units: "imperial" });
    await localEnv.env.DB.batch([
      localEnv.env.DB.prepare(
        `INSERT INTO care_actions (id, user_id, plant_id, room_id, action_type, amount_ml, summary_1line, details_json, source, performed_at, updated_at)
         VALUES ('act_prior_mon', 'usr_persona', 'plt_monstera', 'room_living', 'water', 480, 'Watered 16 fl oz', '{}', 'chat_chip', ?, ?)`,
      ).bind(nowMs - 600_000, nowMs - 600_000),
      localEnv.env.DB.prepare(
        `INSERT INTO proactive_jobs (id, user_id, room_id, plant_id, job_type, due_at, suggested_action_json, prompt_goal, status, retry_count, created_at, updated_at)
         VALUES ('job_mon_due', 'usr_persona', 'room_living', 'plt_monstera', 'water_check', ?, '{}', 'Check Monstera', 'pending', 0, ?, ?)`,
      ).bind(nowMs - 3_600_000, nowMs - 86_400_000, nowMs - 86_400_000),
    ]);

    const corrRes = await runAgentTurn({
      env: localEnv.env,
      user,
      runId: "run_imp_named_corr",
      threadId: "thr_ficus", // Active thread is Ficus, NOT Monstera!
      idempotencyKey: "idem_imp_named_corr",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "Actually I only gave Monstera 8.5 fl oz.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
    });

    // Must target plt_monstera, revert act_prior_mon, complete pending water_check, and strip trailing "· Change"
    const priorAction = localEnv.sqlite
      .prepare(`SELECT reverted_at FROM care_actions WHERE id = 'act_prior_mon'`)
      .get() as { reverted_at: number | null };
    expect(priorAction.reverted_at).not.toBeNull();

    const newMonAction = localEnv.sqlite
      .prepare(`SELECT plant_id, amount_ml FROM care_actions WHERE id != 'act_prior_mon' AND reverted_at IS NULL`)
      .get() as { plant_id: string; amount_ml: number };
    expect(newMonAction.plant_id).toBe("plt_monstera");
    expect(newMonAction.amount_ml).toBe(251); // 8.5 fl oz

    const jobAfterWater = localEnv.sqlite
      .prepare(`SELECT status FROM proactive_jobs WHERE id = 'job_mon_due'`)
      .get() as { status: string };
    expect(jobAfterWater.status).toBe("completed");

    // No duplicate "· Change" baked into tool_receipts.summary_1line!
    for (const r of corrRes.response.tool_receipts) {
      expect(r.summary_1line).not.toContain("· Change");
      expect(r.summary_1line).not.toContain("· Zmień");
    }

    // 7e. Smart Silence: triageProactiveRoom MUST stay silent when healthy Monstera was just watered!
    const monPlant = localEnv.sqlite
      .prepare(`SELECT * FROM plants WHERE id = 'plt_monstera'`)
      .get() as unknown as PlantRow;
    const staleJob: ProactiveJobRow = {
      id: "job_stale",
      user_id: user.id,
      room_id: "room_living",
      plant_id: "plt_monstera",
      job_type: "water_check",
      due_at: nowMs - 1000,
      suggested_action_json: "{}",
      prompt_goal: "Water Monstera",
      status: "pending",
      retry_count: 0,
      locked_at: null,
      last_error: null,
      created_at: nowMs - 86_400_000,
      updated_at: nowMs - 86_400_000,
    };
    const triage = await triageProactiveRoom({
      env: localEnv.env,
      user,
      room: null,
      plants: [monPlant],
      dueJobs: [staleJob],
      flags: DEFAULT_FEATURE_FLAGS,
      nowMs: nowMs + 3_600_000, // 1 hour after watering!
    });
    expect(triage.smartSilence).toBe(true);
    expect(assertNoEngineeringJargon(extractUserFacingStrings(corrRes.response)).pass).toBe(true);
  });

  it("8. Non-hallucinating Calathea radiator care, Imperial inch repot, and Polish masculine verbs", async () => {
    // 8a. Calathea near radiator WITHOUT mentioning crispy/brown edges MUST NOT hallucinate crispy edges!
    const calEnv = await seedMultiPlantHome({ lang: "pl", units: "metric" });
    await calEnv.localEnv.env.DB.prepare(
      `UPDATE plants SET nickname = 'Kalatea', species_common = 'Kalatea', species_scientific = 'Goeppertia orbifolia',
        pot_size_cm = 18, care_profile_json = ? WHERE id = 'plt_ficus'`,
    )
      .bind(
        JSON.stringify({
          canopy_size: "medium",
          plant_height_cm: 45,
          pot_diameter_cm: 18,
          pot_material: "ceramic_glazed",
          has_drainage_hole: true,
          soil_mix: "peat_universal",
          growth_stage: "mature",
          light_exposure: "bright_indirect",
          microclimate_notes: "Stoi blisko kaloryfera",
          water_volume_ml: 240,
          base_check_interval_days: 6,
          active_recovery_plan: null,
        }),
      )
      .run();

    const calRes = await runAgentTurn({
      env: calEnv.localEnv.env,
      user: calEnv.user,
      runId: "run_cal_no_halluc",
      threadId: "thr_ficus",
      idempotencyKey: "idem_cal_no_halluc",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "Jak dbać o moją Kalateę, skoro stoi blisko zimowego kaloryfera?",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: calEnv.nowMs,
    });
    expect(calRes.response.assistant_message).not.toContain("Suche, brązowe brzegi");
    expect(calRes.response.assistant_message).not.toContain("160 ml"); // 18 cm pot computes larger tailored volume!
    expect(calRes.response.assistant_message.toLowerCase()).toContain("wilgot");

    // 8b. Imperial repot in inches ("10 inch terracotta pot") converts to ~25 cm & replies strictly in 'in'
    const impHome = await seedMultiPlantHome({ lang: "en", units: "imperial" });
    const repotRes = await runAgentTurn({
      env: impHome.localEnv.env,
      user: impHome.user,
      runId: "run_repot_inch",
      threadId: "thr_ficus",
      idempotencyKey: "idem_repot_inch",
      scope: "plant",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "I just repotted my Fiddle Leaf Fig into a 10 inch terracotta pot with drainage.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: impHome.nowMs,
    });
    const updatedPot = impHome.localEnv.sqlite
      .prepare(`SELECT pot_size_cm FROM plants WHERE id = 'plt_ficus'`)
      .get() as { pot_size_cm: number };
    expect(updatedPot.pot_size_cm).toBe(25);
    expect(repotRes.response.assistant_message).not.toMatch(/\b\d+\s*cm\b/i);
    expect(repotRes.response.assistant_message).toMatch(/\bin\b/i);

    // 8c. Polish masculine verb mixed-outcome room update ("Podlałem ... ale Fikus ...")
    const plHome = await seedMultiPlantHome({ lang: "pl", units: "metric" });
    const plMasc = await runAgentTurn({
      env: plHome.localEnv.env,
      user: plHome.user,
      runId: "run_pl_masc",
      threadId: "thr_ficus",
      idempotencyKey: "idem_pl_masc",
      scope: "room",
      plantId: "plt_ficus",
      roomId: "room_living",
      userMessage: "Podlałem Monsterę i Epipremnum w Salonie, ale Fikus miał jeszcze wilgotną ziemię.",
      attachedPhotoIds: [],
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs: plHome.nowMs,
    });
    expect(plMasc.toolsCalled).toContain("list_room_plants");
    const plActions = plHome.localEnv.sqlite
      .prepare(`SELECT plant_id, action_type FROM care_actions ORDER BY plant_id ASC`)
      .all() as Array<{ plant_id: string; action_type: string }>;
    expect(plActions).toEqual([
      { plant_id: "plt_ficus", action_type: "soil_check" },
      { plant_id: "plt_monstera", action_type: "water" },
      { plant_id: "plt_pothos", action_type: "water" },
    ]);
    expect(plMasc.response.assistant_message).toContain("w Salonie");
    expect(plMasc.response.assistant_message).not.toContain("w pokoju Salon");
  });
});
