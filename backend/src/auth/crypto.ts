import { SignJWT, jwtVerify } from "jose";
import { parseAdapterMode, type Env } from "../env";
import { AppError, type AuthSession } from "../types";

export const ACCESS_TOKEN_TTL_SECONDS = 15 * 60; // 15 minutes
export const REFRESH_TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days

// Local-only deterministic key used ONLY when AUTH_VERIFIER_MODE === "mock" and JWT_SIGNING_KEY is unset.
const MOCK_DEV_JWT_KEY_UTF8 = "savia-local-mock-jwt-signing-key-32b";
const MOCK_DEV_AES_KEY_BASE64 = "c2F2aWEtbG9jYWwtbW9jay1hZXMta2V5LTMyYnl0ZXM="; // 32 bytes

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

export function bytesToHex(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 1) {
    const byte = bytes[i];
    if (byte !== undefined) {
      out += byte.toString(16).padStart(2, "0");
    }
  }
  return out;
}

export function bytesToBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 1) {
    const byte = bytes[i];
    if (byte !== undefined) {
      binary += String.fromCharCode(byte);
    }
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export function base64ToBytes(input: string): Uint8Array {
  const normalized = input.replace(/-/g, "+").replace(/_/g, "/").replace(/\s+/g, "");
  const padLen = normalized.length % 4 === 0 ? 0 : 4 - (normalized.length % 4);
  const padded = normalized + "=".repeat(padLen);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy.buffer;
}

export async function sha256Hex(input: string | Uint8Array): Promise<string> {
  const data = typeof input === "string" ? textEncoder.encode(input) : input;
  const digest = await crypto.subtle.digest("SHA-256", toArrayBuffer(data));
  return bytesToHex(new Uint8Array(digest));
}

export async function computeTraceHash(value: string, salt: string): Promise<string> {
  const full = await sha256Hex(`${salt}:${value}`);
  return full.slice(0, 32);
}

export function generateOpaqueToken(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return bytesToBase64Url(bytes);
}

export function generateId(prefix: string): string {
  return `${prefix}_${crypto.randomUUID().replace(/-/g, "")}`;
}

function resolveJwtSecretBytes(env: Env): Uint8Array {
  const configured = env.JWT_SIGNING_KEY?.trim();
  if (configured) {
    // Support either base64-encoded 32+ byte keys or raw UTF-8 secret strings.
    try {
      const decoded = base64ToBytes(configured);
      if (decoded.byteLength >= 32) {
        return decoded;
      }
    } catch {
      // Fallback to raw UTF-8 bytes below.
    }
    const raw = textEncoder.encode(configured);
    if (raw.byteLength < 32) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: "Unable to sign in right now. Please try again shortly.",
        internalMessage: "JWT_SIGNING_KEY must be at least 32 bytes.",
      });
    }
    return raw;
  }

  if (parseAdapterMode(env.AUTH_VERIFIER_MODE) === "live") {
    throw new AppError({
      status: 500,
      code: "INTERNAL_ERROR",
      userMessage: "Unable to sign in right now. Please try again shortly.",
      internalMessage: "JWT_SIGNING_KEY secret is required in live auth mode.",
    });
  }

  return textEncoder.encode(MOCK_DEV_JWT_KEY_UTF8);
}

async function resolveAesKey(env: Env): Promise<CryptoKey> {
  const configured = env.TOKEN_ENC_KEY?.trim();
  let keyBytes: Uint8Array;

  if (configured) {
    keyBytes = base64ToBytes(configured);
    if (keyBytes.byteLength !== 32) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: "Unable to complete sign-in right now.",
        internalMessage: "TOKEN_ENC_KEY must decode to exactly 32 bytes for AES-256-GCM.",
      });
    }
  } else if (parseAdapterMode(env.AUTH_VERIFIER_MODE) === "live") {
    throw new AppError({
      status: 500,
      code: "INTERNAL_ERROR",
      userMessage: "Unable to complete sign-in right now.",
      internalMessage: "TOKEN_ENC_KEY secret is required in live auth mode.",
    });
  } else {
    keyBytes = base64ToBytes(MOCK_DEV_AES_KEY_BASE64);
  }

  return crypto.subtle.importKey(
    "raw",
    toArrayBuffer(keyBytes),
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt", "decrypt"],
  );
}

export async function encryptRefreshToken(
  plaintext: string,
  env: Env,
): Promise<string> {
  const key = await resolveAesKey(env);
  const iv = new Uint8Array(12);
  crypto.getRandomValues(iv);
  const plaintextBytes = textEncoder.encode(plaintext);

  const encrypted = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv: toArrayBuffer(iv) },
    key,
    toArrayBuffer(plaintextBytes),
  );

  return `v1:${bytesToBase64Url(iv)}:${bytesToBase64Url(new Uint8Array(encrypted))}`;
}

export async function decryptRefreshToken(
  ciphertext: string,
  env: Env,
): Promise<string> {
  const parts = ciphertext.split(":");
  if (parts.length !== 3 || parts[0] !== "v1" || !parts[1] || !parts[2]) {
    throw new AppError({
      status: 500,
      code: "INTERNAL_ERROR",
      userMessage: "Unable to verify your session right now.",
      internalMessage: "Malformed encrypted refresh token envelope.",
    });
  }

  const key = await resolveAesKey(env);
  const iv = base64ToBytes(parts[1]);
  const data = base64ToBytes(parts[2]);

  const decrypted = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: toArrayBuffer(iv) },
    key,
    toArrayBuffer(data),
  );
  return textDecoder.decode(decrypted);
}

export async function createSessionJwt(
  session: AuthSession,
  env: Env,
  nowMs = Date.now(),
): Promise<{ accessToken: string; expiresInSeconds: number }> {
  const secret = resolveJwtSecretBytes(env);
  const issuedAtSec = Math.floor(nowMs / 1000);
  const expiresAtSec = issuedAtSec + ACCESS_TOKEN_TTL_SECONDS;

  const accessToken = await new SignJWT({
    did: session.deviceId,
    asub: session.appleSub,
  })
    .setProtectedHeader({ alg: "HS256", typ: "JWT" })
    .setIssuer("savia-backend")
    .setAudience("savia-ios")
    .setSubject(session.userId)
    .setIssuedAt(issuedAtSec)
    .setExpirationTime(expiresAtSec)
    .sign(secret);

  return {
    accessToken,
    expiresInSeconds: ACCESS_TOKEN_TTL_SECONDS,
  };
}

export async function verifySessionJwt(
  token: string,
  env: Env,
): Promise<AuthSession> {
  const secret = resolveJwtSecretBytes(env);
  try {
    const { payload } = await jwtVerify(token, secret, {
      algorithms: ["HS256"],
      issuer: "savia-backend",
      audience: "savia-ios",
    });

    const userId = typeof payload.sub === "string" ? payload.sub : "";
    const deviceId = typeof payload["did"] === "string" ? payload["did"] : "";
    const appleSub = typeof payload["asub"] === "string" ? payload["asub"] : "";

    if (!userId || !deviceId || !appleSub) {
      throw new Error("Missing required JWT session claims.");
    }

    return { userId, deviceId, appleSub };
  } catch (err: unknown) {
    throw new AppError({
      status: 401,
      code: "UNAUTHORIZED",
      userMessage: "Please sign in again to continue.",
      internalMessage: err instanceof Error ? err.message : "JWT verification failed.",
    });
  }
}
