import { Hono } from "hono";
import { z } from "zod";
import type { SaviaAIService } from "../ai/contracts";
import {
  base64ToBytes,
  computeTraceHash,
  generateId,
  sha256Hex,
} from "../auth/crypto";
import {
  getAuthenticatedUser,
  requireAuth,
  type AppVariables,
} from "../auth/middleware";
import {
  buildLocalizedRetakeGuidance,
  derivePhotoQualityFromObservations,
} from "../db/repository";
import type { Env } from "../env";
import { resolveFeatureFlags } from "../flags/kv-flags";
import {
  checkPhotoIngestGuardrails,
  getTraceSalt,
} from "../guardrails/circuit-breaker";
import {
  MAX_FULL_JPEG_BYTES,
  MAX_PHOTO_INGEST_BYTES,
  MAX_THUMB_JPEG_BYTES,
  isValidJpegMagicBytes,
  readBoundedBodyBytes,
} from "../guardrails/payload";
import {
  AppError,
  PhotoKindSchema,
  consumerMessage,
  toContextLanguage,
  type PhotoKind,
  type PhotoRow,
  type PreferredLanguage,
} from "../types";

const JsonPhotoIngestSchema = z
  .object({
    full_base64: z.string().min(4),
    thumb_base64: z.string().min(4),
    kind: PhotoKindSchema.default("onboarding"),
    plant_id: z.string().min(1).max(64).nullable().optional(),
    room_id: z.string().min(1).max(64).nullable().optional(),
    width: z.number().int().min(1).max(8000).default(1600),
    height: z.number().int().min(1).max(8000).default(1200),
    captured_at: z.number().int().positive().optional(),
    trigger_onboarding: z.boolean().default(false),
  })
  .strict();

interface ParsedPhotoUpload {
  fullBytes: Uint8Array;
  thumbBytes: Uint8Array;
  kind: PhotoKind;
  plantId: string | null;
  roomId: string | null;
  width: number;
  height: number;
  capturedAt: number;
  triggerOnboarding: boolean;
}

function validateJpegPart(
  bytes: Uint8Array,
  maxBytes: number,
  partName: "full" | "thumb",
  mimeType: string | null,
  lang: PreferredLanguage,
): void {
  if (mimeType && mimeType.toLowerCase() !== "image/jpeg") {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "Please share a standard photo so Savia can take a clear look.",
        pl: "Prześlij zwykłe zdjęcie, aby Savia mogła dokładnie je obejrzeć.",
      }),
      internalMessage: `Rejected ${partName} photo with unsupported MIME type: ${mimeType}`,
    });
  }

  if (bytes.byteLength === 0) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "That photo looks empty. Please try taking another one.",
        pl: "To zdjęcie jest puste. Spróbuj zrobić kolejne.",
      }),
      internalMessage: `Empty ${partName} photo payload.`,
    });
  }

  if (bytes.byteLength > maxBytes) {
    throw new AppError({
      status: 413,
      code: "PAYLOAD_TOO_LARGE",
      userMessage: consumerMessage(lang, {
        en: "That photo is too large to send. Please try taking a fresh shot.",
        pl: "To zdjęcie jest zbyt duże. Spróbuj zrobić nowe ujęcie.",
      }),
      internalMessage: `${partName} JPEG (${bytes.byteLength} bytes) exceeds limit (${maxBytes} bytes).`,
    });
  }

  if (!isValidJpegMagicBytes(bytes)) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "We couldn't open that photo. Please try taking another shot.",
        pl: "Nie udało się otworzyć tego zdjęcia. Spróbuj zrobić nowe ujęcie.",
      }),
      internalMessage: `Invalid JPEG magic bytes on ${partName} image.`,
    });
  }
}

async function parsePhotoUpload(
  req: Request,
  lang: PreferredLanguage,
  nowMs: number,
): Promise<ParsedPhotoUpload> {
  const contentType = req.headers.get("content-type")?.toLowerCase() ?? "";

  if (contentType.includes("multipart/form-data")) {
    const rawBody = await readBoundedBodyBytes(
      req,
      MAX_PHOTO_INGEST_BYTES,
      lang,
    );
    const replayReq = new Request(req.url, {
      method: "POST",
      headers: { "content-type": req.headers.get("content-type") ?? "" },
      body: rawBody,
    });

    let form: FormData;
    try {
      form = await replayReq.formData();
    } catch {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(lang, {
          en: "We couldn't read that photo upload. Please try again.",
          pl: "Nie udało się odczytać przesłanego zdjęcia. Spróbuj ponownie.",
        }),
        internalMessage: "Malformed multipart/form-data body.",
      });
    }

    const fullEntry = form.get("full");
    const thumbEntry = form.get("thumb");
    if (!(fullEntry instanceof Blob) || !(thumbEntry instanceof Blob)) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(lang, {
          en: "Please include a photo before sending.",
          pl: "Dodaj zdjęcie przed wysłaniem.",
        }),
        internalMessage: "Multipart photo upload missing 'full' or 'thumb' file fields.",
      });
    }

    const fullBytes = new Uint8Array(await fullEntry.arrayBuffer());
    const thumbBytes = new Uint8Array(await thumbEntry.arrayBuffer());
    validateJpegPart(
      fullBytes,
      MAX_FULL_JPEG_BYTES,
      "full",
      fullEntry.type || null,
      lang,
    );
    validateJpegPart(
      thumbBytes,
      MAX_THUMB_JPEG_BYTES,
      "thumb",
      thumbEntry.type || null,
      lang,
    );

    const kindRaw = form.get("kind");
    const kindParsed = PhotoKindSchema.safeParse(
      typeof kindRaw === "string" && kindRaw.length > 0 ? kindRaw : "onboarding",
    );
    if (!kindParsed.success) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(lang, {
          en: "We couldn't understand how to save this photo.",
          pl: "Nie udało się rozpoznać sposobu zapisania zdjęcia.",
        }),
        internalMessage: "Invalid photo kind.",
      });
    }

    const plantIdRaw = form.get("plant_id");
    const roomIdRaw = form.get("room_id");
    const widthRaw = form.get("width");
    const heightRaw = form.get("height");
    const capturedAtRaw = form.get("captured_at");
    const triggerRaw = form.get("trigger_onboarding");

    const width =
      typeof widthRaw === "string" && Number.isFinite(Number(widthRaw))
        ? Math.max(1, Math.min(8000, Math.trunc(Number(widthRaw))))
        : 1600;
    const height =
      typeof heightRaw === "string" && Number.isFinite(Number(heightRaw))
        ? Math.max(1, Math.min(8000, Math.trunc(Number(heightRaw))))
        : 1200;
    const capturedAt =
      typeof capturedAtRaw === "string" && Number.isFinite(Number(capturedAtRaw))
        ? Math.trunc(Number(capturedAtRaw))
        : nowMs;

    return {
      fullBytes,
      thumbBytes,
      kind: kindParsed.data,
      plantId:
        typeof plantIdRaw === "string" && plantIdRaw.trim().length > 0
          ? plantIdRaw.trim()
          : null,
      roomId:
        typeof roomIdRaw === "string" && roomIdRaw.trim().length > 0
          ? roomIdRaw.trim()
          : null,
      width,
      height,
      capturedAt,
      triggerOnboarding:
        typeof triggerRaw === "string" && triggerRaw.toLowerCase() === "true",
    };
  }

  // JSON base64 fallback (allow base64 4/3 expansion envelope while enforcing raw JPEG caps)
  const maxJsonEnvelope = Math.ceil(MAX_PHOTO_INGEST_BYTES * 1.45);
  const rawBytes = await readBoundedBodyBytes(req, maxJsonEnvelope, lang);
  let jsonBody: unknown;
  try {
    jsonBody = JSON.parse(
      new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(rawBytes),
    );
  } catch {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "We couldn't read that photo upload. Please try again.",
        pl: "Nie udało się odczytać przesłanego zdjęcia. Spróbuj ponownie.",
      }),
      internalMessage: "Invalid JSON body on /v1/photos/ingest.",
    });
  }

  const parsed = JsonPhotoIngestSchema.safeParse(jsonBody);
  if (!parsed.success) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "Some photo details are missing. Please try again.",
        pl: "Brakuje części danych zdjęcia. Spróbuj ponownie.",
      }),
      internalMessage: parsed.error.issues.map((i) => i.message).join("; "),
    });
  }

  let fullBytes: Uint8Array;
  let thumbBytes: Uint8Array;
  try {
    fullBytes = base64ToBytes(parsed.data.full_base64);
    thumbBytes = base64ToBytes(parsed.data.thumb_base64);
  } catch {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "We couldn't open that photo. Please try taking another shot.",
        pl: "Nie udało się otworzyć tego zdjęcia. Spróbuj zrobić nowe ujęcie.",
      }),
      internalMessage: "Invalid base64 image data.",
    });
  }

  if (fullBytes.byteLength + thumbBytes.byteLength > MAX_PHOTO_INGEST_BYTES) {
    throw new AppError({
      status: 413,
      code: "PAYLOAD_TOO_LARGE",
      userMessage: consumerMessage(lang, {
        en: "That photo is too large to send. Please try taking a fresh shot.",
        pl: "To zdjęcie jest zbyt duże. Spróbuj zrobić nowe ujęcie.",
      }),
      internalMessage: "Combined full + thumb bytes exceeded 420 KB limit.",
    });
  }

  validateJpegPart(fullBytes, MAX_FULL_JPEG_BYTES, "full", null, lang);
  validateJpegPart(thumbBytes, MAX_THUMB_JPEG_BYTES, "thumb", null, lang);

  return {
    fullBytes,
    thumbBytes,
    kind: parsed.data.kind,
    plantId: parsed.data.plant_id ?? null,
    roomId: parsed.data.room_id ?? null,
    width: parsed.data.width,
    height: parsed.data.height,
    capturedAt: parsed.data.captured_at ?? nowMs,
    triggerOnboarding: parsed.data.trigger_onboarding,
  };
}

export function createPhotosRoutes(
  aiService: SaviaAIService,
): Hono<{ Bindings: Env; Variables: AppVariables }> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  // POST /v1/photos/ingest — Validate JPEG limits, store R2, silently caption, optional onboarding
  app.post("/ingest", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const lang = user.preferred_language;
    const nowMs = Date.now();

    const upload = await parsePhotoUpload(c.req.raw, lang, nowMs);

    // Ownership checks for optional plant_id and room_id
    if (upload.plantId) {
      const plant = await c.env.DB.prepare(
        "SELECT id FROM plants WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(upload.plantId, user.id)
        .first<{ id: string }>();
      if (!plant) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find that plant in your home.",
            pl: "Nie znaleziono tej rośliny w Twoim domu.",
          }),
        });
      }
    }

    if (upload.roomId) {
      const room = await c.env.DB.prepare(
        "SELECT id FROM rooms WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
      )
        .bind(upload.roomId, user.id)
        .first<{ id: string }>();
      if (!room) {
        throw new AppError({
          status: 404,
          code: "NOT_FOUND",
          userMessage: consumerMessage(lang, {
            en: "We couldn't find that room.",
            pl: "Nie znaleziono tego pokoju.",
          }),
        });
      }
    }

    const sha256 = await sha256Hex(upload.fullBytes);

    // Deduplicate identical uploads per user using photos.sha256.
    // Retrying with trigger_onboarding=true after a plant is already linked must NOT create duplicates.
    const existing = await c.env.DB.prepare(
      "SELECT * FROM photos WHERE user_id = ? AND sha256 = ? AND deleted_at IS NULL LIMIT 1",
    )
      .bind(user.id, sha256)
      .first<PhotoRow>();

    if (existing && (!upload.triggerOnboarding || existing.plant_id !== null)) {
      let existingObs: Record<string, unknown> | null = null;
      try {
        const parsed: unknown = JSON.parse(existing.visual_observations_json);
        if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
          existingObs = parsed as Record<string, unknown>;
        }
      } catch {
        existingObs = null;
      }
      const existingQuality = derivePhotoQualityFromObservations(
        existingObs,
        existing.alt_text_short,
      );
      return c.json({
        photo_id: existing.id,
        kind: existing.kind,
        width: existing.width,
        height: existing.height,
        captured_at: existing.captured_at,
        plant_id: existing.plant_id,
        room_id: existing.room_id,
        deduplicated: true,
        photo_quality: existingQuality,
        retake_guidance: buildLocalizedRetakeGuidance(lang, existingQuality),
        onboarding: null,
      });
    }

    // Enforce per-user photo ingest burst/daily caps + unified global daily USD budget breaker
    const ingestGuardrail = await checkPhotoIngestGuardrails(
      c.env.DB,
      c.env,
      user,
      nowMs,
    );
    const degradedToTier1 = ingestGuardrail.degradedToTier1;

    const { flags } = await resolveFeatureFlags(c.env, user, { nowMs });
    const photoId = existing?.id ?? generateId("img");
    const r2FullKey =
      existing?.r2_full_key ?? `users/${user.id}/photos/${photoId}/full.jpg`;
    const r2ThumbKey =
      existing?.r2_thumb_key ?? `users/${user.id}/photos/${photoId}/thumb.jpg`;

    if (!existing) {
      await Promise.all([
        c.env.PHOTOS_BUCKET.put(r2FullKey, upload.fullBytes, {
          httpMetadata: { contentType: "image/jpeg" },
        }),
        c.env.PHOTOS_BUCKET.put(r2ThumbKey, upload.thumbBytes, {
          httpMetadata: { contentType: "image/jpeg" },
        }),
      ]);
    }

    const captionStartedMs = Date.now();
    const captionResult = await aiService.captionUploadedPhoto({
      env: c.env,
      user,
      photoId,
      kind: upload.kind,
      plantId: upload.plantId,
      roomId: upload.roomId,
      imageBytes: upload.fullBytes,
      mimeType: "image/jpeg",
      width: upload.width,
      height: upload.height,
      triggerOnboarding:
        upload.triggerOnboarding && flags.ai_photo_onboarding_enabled,
      flags,
      degradedToTier1,
      nowMs,
    });
    const captionLatencyMs = Math.max(0, Date.now() - captionStartedMs);

    const linkedPlantId =
      upload.plantId ?? captionResult.onboarding?.plantId ?? existing?.plant_id ?? null;

    const traceSalt = getTraceSalt(c.env);
    const [userHash, plantHash] = await Promise.all([
      computeTraceHash(user.id, traceSalt),
      computeTraceHash(linkedPlantId ?? photoId, traceSalt),
    ]);

    const persistStatements: D1PreparedStatement[] = [];
    if (!existing) {
      persistStatements.push(
        c.env.DB.prepare(
          `INSERT INTO photos (
            id, user_id, plant_id, room_id, kind,
            r2_full_key, r2_thumb_key, sha256, mime_type,
            bytes_full, bytes_thumb, width, height,
            alt_text_short, visual_observations_json, caption_model,
            captured_at, updated_at, deleted_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'image/jpeg', ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)`,
        ).bind(
          photoId,
          user.id,
          linkedPlantId,
          upload.roomId,
          upload.kind,
          r2FullKey,
          r2ThumbKey,
          sha256,
          upload.fullBytes.byteLength,
          upload.thumbBytes.byteLength,
          upload.width,
          upload.height,
          captionResult.altTextShort.slice(0, 160),
          JSON.stringify(captionResult.visualObservations),
          captionResult.captionModel,
          upload.capturedAt,
          nowMs,
        ),
      );
    } else if (linkedPlantId && linkedPlantId !== existing.plant_id) {
      persistStatements.push(
        c.env.DB.prepare(
          "UPDATE photos SET plant_id = ?, updated_at = ? WHERE id = ? AND user_id = ?",
        ).bind(linkedPlantId, nowMs, photoId, user.id),
      );
    }

    // Record anonymized ingestion trace & USD spend so ingestion counts toward the daily USD breaker
    persistStatements.push(
      c.env.DB.prepare(
        `INSERT INTO ai_traces (
          trace_id, run_id, user_hash, plant_hash, locale, provider, model_id,
          model_tier, input_tokens, cached_input_tokens, output_tokens,
          image_tokens, image_tokens_saved, expert_escalated, web_search_used,
          tools_called_json, estimated_cost_usd, latency_ms, compaction_triggered,
          retry_count, failover_used, schema_valid, error_code, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, 'ingestion', ?, 0, ?, ?, 0, 0, 0, '[]', ?, ?, 0, 0, 0, 1, NULL, ?)`,
      ).bind(
        generateId("trc"),
        `ingest_${photoId}`,
        userHash,
        plantHash,
        toContextLanguage(user.preferred_language),
        captionResult.provider,
        captionResult.captionModel,
        captionResult.inputTokens,
        captionResult.outputTokens,
        captionResult.imageTokens,
        captionResult.estimatedCostUsd,
        captionLatencyMs,
        nowMs,
      ),
    );

    await c.env.DB.batch(persistStatements);

    const photoQuality = derivePhotoQualityFromObservations(
      captionResult.visualObservations,
      captionResult.altTextShort,
      captionResult.photoQuality,
    );
    const retakeGuidance =
      captionResult.retakeGuidance !== undefined
        ? captionResult.retakeGuidance
        : buildLocalizedRetakeGuidance(lang, photoQuality);

    // Never expose internal alt_text_short, byte sizes, EXIF, or model names in consumer response.
    return c.json(
      {
        photo_id: photoId,
        kind: upload.kind,
        width: upload.width,
        height: upload.height,
        captured_at: upload.capturedAt,
        plant_id: linkedPlantId,
        room_id: upload.roomId,
        deduplicated: Boolean(existing),
        photo_quality: photoQuality,
        retake_guidance: retakeGuidance,
        onboarding: captionResult.onboarding ?? null,
      },
      existing ? 200 : 201,
    );
  });

  // GET /v1/photos/:id/:variant — Verify ownership and stream R2 JPEG with immutable cache headers
  app.get("/:id/:variant", requireAuth, async (c) => {
    const { user } = getAuthenticatedUser(c);
    const photoId = c.req.param("id");
    const variant = c.req.param("variant");

    if (variant !== "full" && variant !== "thumb") {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't find that photo size.",
          pl: "Nie znaleziono tego rozmiaru zdjęcia.",
        }),
        internalMessage: `Invalid photo variant: ${variant}`,
      });
    }

    const photo = await c.env.DB.prepare(
      "SELECT * FROM photos WHERE id = ? AND user_id = ? AND deleted_at IS NULL LIMIT 1",
    )
      .bind(photoId, user.id)
      .first<PhotoRow>();

    if (!photo) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't find that photo.",
          pl: "Nie znaleziono tego zdjęcia.",
        }),
      });
    }

    const etag = `"${photo.sha256}"`;
    const ifNoneMatch = c.req.header("if-none-match");
    if (ifNoneMatch && ifNoneMatch.trim() === etag) {
      return new Response(null, {
        status: 304,
        headers: {
          "Cache-Control": "private, max-age=31536000, immutable",
          ETag: etag,
        },
      });
    }

    const key = variant === "full" ? photo.r2_full_key : photo.r2_thumb_key;
    const object = await c.env.PHOTOS_BUCKET.get(key);
    if (!object) {
      throw new AppError({
        status: 404,
        code: "NOT_FOUND",
        userMessage: consumerMessage(user.preferred_language, {
          en: "We couldn't load that photo.",
          pl: "Nie udało się wczytać tego zdjęcia.",
        }),
      });
    }

    const body = await object.arrayBuffer();
    return new Response(body, {
      status: 200,
      headers: {
        "Content-Type": "image/jpeg",
        "Cache-Control": "private, max-age=31536000, immutable",
        ETag: etag,
      },
    });
  });

  return app;
}
