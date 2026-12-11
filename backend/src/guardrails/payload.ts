import type { z } from "zod";
import { AppError, consumerMessage, type PreferredLanguage } from "../types";

export const MAX_JSON_BODY_BYTES = 128 * 1024; // 128 KB
export const MAX_PHOTO_INGEST_BYTES = 420 * 1024; // 420 KB combined payload
export const MAX_FULL_JPEG_BYTES = 350 * 1024; // 350 KB full JPEG
export const MAX_THUMB_JPEG_BYTES = 50 * 1024; // 50 KB thumb JPEG

const textDecoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });

/**
 * Verifies raw JPEG magic bytes (`FF D8 FF`).
 */
export function isValidJpegMagicBytes(bytes: Uint8Array): boolean {
  return (
    bytes.byteLength >= 3 &&
    bytes[0] === 0xff &&
    bytes[1] === 0xd8 &&
    bytes[2] === 0xff
  );
}

/**
 * Reads request bytes with a strict ceiling to prevent oversized memory allocation.
 */
export async function readBoundedBodyBytes(
  req: Request,
  maxBytes: number,
  lang: PreferredLanguage,
): Promise<Uint8Array> {
  const contentLengthHeader = req.headers.get("content-length");
  if (contentLengthHeader) {
    const declared = Number.parseInt(contentLengthHeader, 10);
    if (Number.isFinite(declared) && declared > maxBytes) {
      throw new AppError({
        status: 413,
        code: "PAYLOAD_TOO_LARGE",
        userMessage: consumerMessage(lang, {
          en: "That request is too large to send. Please try a smaller message or photo.",
          pl: "To zapytanie jest zbyt duże. Spróbuj wysłać krótszą wiadomość lub mniejsze zdjęcie.",
        }),
        internalMessage: `Content-Length ${declared} exceeds max ${maxBytes} bytes.`,
      });
    }
  }

  const stream = req.body;
  if (!stream) {
    return new Uint8Array(0);
  }

  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) {
        break;
      }
      if (value) {
        totalBytes += value.byteLength;
        if (totalBytes > maxBytes) {
          await reader.cancel();
          throw new AppError({
            status: 413,
            code: "PAYLOAD_TOO_LARGE",
            userMessage: consumerMessage(lang, {
              en: "That request is too large to send. Please try a smaller message or photo.",
              pl: "To zapytanie jest zbyt duże. Spróbuj wysłać krótszą wiadomość lub mniejsze zdjęcie.",
            }),
            internalMessage: `Streamed body exceeded max ${maxBytes} bytes.`,
          });
        }
        chunks.push(value);
      }
    }
  } finally {
    reader.releaseLock();
  }

  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return combined;
}

/**
 * Parses and strictly validates a bounded JSON request body using Zod v4.
 */
export async function parseBoundedJson<T>(
  req: Request,
  schema: z.ZodType<T>,
  lang: PreferredLanguage,
  maxBytes = MAX_JSON_BODY_BYTES,
): Promise<T> {
  const bytes = await readBoundedBodyBytes(req, maxBytes, lang);

  let decodedText: string;
  try {
    decodedText = textDecoder.decode(bytes);
  } catch {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "We couldn't read that request. Please try again.",
        pl: "Nie udało się odczytać tego zapytania. Spróbuj ponownie.",
      }),
      internalMessage: "Request body is not valid UTF-8.",
    });
  }

  let parsedJson: unknown;
  try {
    parsedJson = JSON.parse(decodedText);
  } catch {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "We couldn't read that request. Please try again.",
        pl: "Nie udało się odczytać tego zapytania. Spróbuj ponownie.",
      }),
      internalMessage: "Malformed JSON body.",
    });
  }

  const result = schema.safeParse(parsedJson);
  if (!result.success) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: consumerMessage(lang, {
        en: "Some details look incomplete or invalid. Please check and try again.",
        pl: "Niektóre dane są niepełne lub nieprawidłowe. Sprawdź je i spróbuj ponownie.",
      }),
      internalMessage: result.error.issues
        .map((issue) => `${issue.path.join(".")}: ${issue.message}`)
        .join("; "),
    });
  }

  return result.data;
}
