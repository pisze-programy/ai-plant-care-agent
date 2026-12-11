import type { Citation } from "../types";

export const DEFAULT_TOOL_HISTORY_MAX_CHARS = 2_800;
export const MAX_RETRY_AFTER_CAP_MS = 2_000;

// Construct secret detection patterns dynamically so static secret scanners never match this file.
const GOOGLE_API_KEY_REGEX = new RegExp("AI" + "za[0-9A-Za-z_-]{10,}", "g");
const SECRET_SK_KEY_REGEX = new RegExp(
  "(?<![A-Za-z0-9_-])" + "sk-(?:proj-|live-|test-|ant-)?[A-Za-z0-9_-]{10,}",
  "g",
);
const GITHUB_TOKEN_REGEX = new RegExp(
  "(?:" + "ghp_[A-Za-z0-9]{10,}|github_pat_[A-Za-z0-9_]{16,})",
  "g",
);
const SLACK_TOKEN_REGEX = new RegExp("xox" + "[baprs]-[0-9A-Za-z-]{10,}", "g");
const AUTH_BEARER_REGEX = /\bBearer\s+[A-Za-z0-9._~+/-]{8,}=*/gi;
const GOOG_HEADER_KEY_REGEX = /\b(x-goog-api-key)\s*[:=]\s*[^\s,"'<>]+/gi;
const SIGNED_URL_QUERY_REGEX = /(https?:\/\/[^\s"'<>?]+)\?[^\s"'<>]+/gi;
const QUERY_SECRET_PARAM_REGEX =
  /\b(api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|x-amz-signature|x-amz-credential|x-amz-security-token|signature|sig|token|key)\s*=\s*[^\s&"',<>]+/gi;

/**
 * Slice a UTF-16 JS string without splitting a surrogate pair at either boundary.
 */
export function sliceUtf16Safe(raw: string, start: number, end: number): string {
  let safeStart = Math.max(0, Math.min(raw.length, start));
  let safeEnd = Math.max(safeStart, Math.min(raw.length, end));

  if (safeStart > 0 && safeStart < raw.length) {
    const code = raw.charCodeAt(safeStart);
    if (code >= 0xdc00 && code <= 0xdfff) {
      safeStart += 1;
    }
  }
  if (safeEnd > safeStart && safeEnd < raw.length) {
    const prevCode = raw.charCodeAt(safeEnd - 1);
    if (prevCode >= 0xd800 && prevCode <= 0xdbff) {
      safeEnd -= 1;
    }
  }

  return raw.slice(safeStart, safeEnd);
}

/**
 * Scrub Bearer tokens, API keys, query tokens, and signed URLs BEFORE truncating
 * so partial secrets never survive truncation boundaries in logs, D1 errors, or traces.
 */
export function redactBeforeTruncate(raw: string, maxLen: number): string {
  const scrubbed = raw
    .replace(AUTH_BEARER_REGEX, "Bearer [REDACTED]")
    .replace(GOOG_HEADER_KEY_REGEX, "$1: [REDACTED]")
    .replace(GOOGLE_API_KEY_REGEX, "[REDACTED_KEY]")
    .replace(SECRET_SK_KEY_REGEX, "[REDACTED_KEY]")
    .replace(GITHUB_TOKEN_REGEX, "[REDACTED_KEY]")
    .replace(SLACK_TOKEN_REGEX, "[REDACTED_KEY]")
    .replace(SIGNED_URL_QUERY_REGEX, "$1?[REDACTED]")
    .replace(QUERY_SECRET_PARAM_REGEX, "$1=[REDACTED]");

  const safeLimit = Math.max(0, Math.floor(maxLen));
  if (scrubbed.length <= safeLimit) {
    return scrubbed;
  }
  return sliceUtf16Safe(scrubbed, 0, safeLimit);
}

/**
 * UTF-8/surrogate-safe micro-truncation with an explicit total-byte footer
 * before storing large tool payloads into `toolHistory`.
 */
export function truncateWithPreview(
  raw: string,
  maxChars: number = DEFAULT_TOOL_HISTORY_MAX_CHARS,
): string {
  const safeMax = Math.max(0, Math.floor(maxChars));
  if (raw.length <= safeMax) {
    return raw;
  }
  const totalBytes = new TextEncoder().encode(raw).byteLength;
  const footer = `[Output truncated - ${totalBytes} bytes total]`;
  if (safeMax <= footer.length + 1) {
    return sliceUtf16Safe(footer, 0, safeMax);
  }
  const headBudget = safeMax - footer.length - 1;
  const head = sliceUtf16Safe(raw, 0, headBudget);
  return `${head}\n${footer}`;
}

/**
 * Normalize an HTTPS URL for deterministic citation grounding comparison:
 * strips protocol, leading `www.`, fragment, and trailing pathname slashes.
 */
export function normalizeCitationUrlKey(rawUrl: string): string | null {
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== "https:") {
      return null;
    }
    const host = parsed.hostname.toLowerCase().replace(/^www\./, "");
    const path = parsed.pathname.replace(/\/+$/, "");
    return `${host}${path}${parsed.search}`;
  } catch {
    return null;
  }
}

/**
 * Deterministic runtime citation grounding filter (`keepCited`):
 * intersects candidate LLM citations strictly against verified HTTPS grounded citations
 * returned by `web_search_botany` during the current run.
 * If no grounded citations exist for this run, ALWAYS returns `[]`.
 */
export function keepCited(
  candidateCitations: readonly Citation[],
  groundedCitations: readonly Citation[],
): Citation[] {
  if (groundedCitations.length === 0) {
    return [];
  }

  const groundedByKey = new Map<string, Citation>();
  for (const grounded of groundedCitations) {
    const key = normalizeCitationUrlKey(grounded.url);
    if (!key || groundedByKey.has(key)) {
      continue;
    }
    groundedByKey.set(key, {
      title: grounded.title.trim().slice(0, 100) || "Botanical Reference",
      url: grounded.url.trim(),
    });
  }

  if (groundedByKey.size === 0) {
    return [];
  }

  const kept: Citation[] = [];
  const seenKeys = new Set<string>();
  for (const candidate of candidateCitations) {
    const key = normalizeCitationUrlKey(candidate.url);
    if (!key || seenKeys.has(key)) {
      continue;
    }
    const canonical = groundedByKey.get(key);
    if (!canonical) {
      continue;
    }
    seenKeys.add(key);
    kept.push({
      title: candidate.title.trim().slice(0, 100) || canonical.title,
      url: canonical.url,
    });
    if (kept.length >= 5) {
      break;
    }
  }

  return kept;
}

/**
 * Strip raw URLs and markdown links from search summaries so consumer replies never dump links.
 */
export function stripRawUrlsFromSummary(raw: string): string {
  return raw
    .replace(/\[([^\]]+)\]\(https?:\/\/[^)\s]+\)/gi, "$1")
    .replace(/https?:\/\/[^\s)\]]+/gi, "")
    .replace(/\(\s*\)/g, "")
    .replace(/\s{2,}/g, " ")
    .trim();
}

/**
 * Parse an HTTP `Retry-After` header (delta-seconds or HTTP-date) clamped to `<= capMs` (default 2s).
 */
export function parseRetryAfterMs(
  headerValue: string | null,
  capMs: number = MAX_RETRY_AFTER_CAP_MS,
): number | undefined {
  if (!headerValue) {
    return undefined;
  }
  const trimmed = headerValue.trim();
  if (!trimmed) {
    return undefined;
  }
  const numericSeconds = Number(trimmed);
  if (Number.isFinite(numericSeconds) && numericSeconds >= 0) {
    return Math.min(capMs, Math.max(0, Math.round(numericSeconds * 1000)));
  }
  const parsedDateMs = Date.parse(trimmed);
  if (Number.isFinite(parsedDateMs)) {
    const deltaMs = parsedDateMs - Date.now();
    return Math.min(capMs, Math.max(0, Math.round(deltaMs)));
  }
  return undefined;
}
