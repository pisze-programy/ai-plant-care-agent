import type { AIMemoryCardVersionRow, AIMessageRow, AIThreadRow, ContextLanguage } from "../types";
import type { LLMGateway } from "./gateway";

export const COMPACTION_MESSAGE_THRESHOLD = 12; // 6 full turns
export const COMPACTION_DELTA_TOKEN_THRESHOLD = 1800; // Uncompacted delta messages only
export const COMPACTION_TOKEN_THRESHOLD = 2500; // Legacy export kept for backwards compatibility

const CLINICAL_FACT_ARRAY_KEYS = [
  "past_diagnoses",
  "drying_patterns",
  "open_watch_items",
  "sensitivities",
  "light_quirks",
];

const METADATA_ONLY_KEYS = new Set([
  "card_version",
  "compacted_through_seq",
  "total_compacted_turns",
  "updated_at",
]);

export interface CompactionTriggerParams {
  uncompactedMessageCount: number;
  /** Preferred delta-only estimated tokens of messages since `last_compacted_seq` */
  uncompactedDeltaTokens?: number;
  /** Legacy total Context Pack tokens (ignored when `uncompactedDeltaTokens` is supplied) */
  assembledTextTokens?: number;
  expertEscalated: boolean;
  majorMilestoneLogged: boolean;
}

export function shouldTriggerCompaction(params: CompactionTriggerParams): boolean {
  if (params.uncompactedMessageCount <= 0) {
    return false;
  }
  const deltaTokensExceeded =
    params.uncompactedDeltaTokens !== undefined
      ? params.uncompactedDeltaTokens > COMPACTION_DELTA_TOKEN_THRESHOLD
      : params.uncompactedMessageCount >= 4 &&
        (params.assembledTextTokens ?? 0) > COMPACTION_TOKEN_THRESHOLD;

  return (
    params.uncompactedMessageCount >= COMPACTION_MESSAGE_THRESHOLD ||
    deltaTokensExceeded ||
    params.expertEscalated ||
    params.majorMilestoneLogged
  );
}

function countMeaningfulValues(value: unknown): number {
  if (value === null || value === undefined) {
    return 0;
  }
  if (typeof value === "string") {
    return value.trim().length > 0 ? 1 : 0;
  }
  if (typeof value === "number") {
    return Number.isFinite(value) && value > 0 ? 1 : 0;
  }
  if (typeof value === "boolean") {
    return 1;
  }
  if (Array.isArray(value)) {
    let total = 0;
    for (const item of value) {
      total += countMeaningfulValues(item);
    }
    return total;
  }
  if (typeof value === "object") {
    let total = 0;
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (METADATA_ONLY_KEYS.has(k)) continue;
      total += countMeaningfulValues(v);
    }
    return total;
  }
  return 0;
}

function countClinicalArrayEntries(card: Record<string, unknown> | null): number {
  if (!card) return 0;
  let total = 0;
  for (const key of CLINICAL_FACT_ARRAY_KEYS) {
    const val = card[key];
    if (Array.isArray(val)) {
      total += val.filter((item) => typeof item === "string" && item.trim().length > 0).length;
    }
  }
  return total;
}

/**
 * Guard against degenerate LLM compaction merges (`{}`, all-empty fields, wiped prior clinical
 * facts, or raw base64/data-URI image contamination) before overwriting `clinical_memory_json`.
 */
export function isDegenerateMemoryMerge(
  priorCard: Record<string, unknown> | null,
  candidateCard: Record<string, unknown> | null,
): boolean {
  if (!candidateCard || typeof candidateCard !== "object" || Array.isArray(candidateCard)) {
    return true;
  }

  const nonMetaKeys = Object.keys(candidateCard).filter((k) => !METADATA_ONLY_KEYS.has(k));
  if (nonMetaKeys.length === 0) {
    return true;
  }

  const candidateFacts = countMeaningfulValues(candidateCard);
  const priorFacts = priorCard ? countMeaningfulValues(priorCard) : 0;
  const candidateTurns =
    typeof candidateCard["total_compacted_turns"] === "number"
      ? candidateCard["total_compacted_turns"]
      : 0;

  // Reject all-empty objects unless this is a brand-new thread with no clinical facts yet and valid turn counter
  if (candidateFacts === 0 && (priorFacts > 0 || candidateTurns <= 0)) {
    return true;
  }

  // Reject if prior card had concrete clinical list facts and candidate wiped all of them
  const priorClinicalCount = countClinicalArrayEntries(priorCard);
  const candidateClinicalCount = countClinicalArrayEntries(candidateCard);
  if (priorClinicalCount > 0 && candidateClinicalCount === 0 && candidateFacts < priorFacts) {
    return true;
  }

  // Zero-Image-Replay safety: never allow raw data URIs or large base64 payloads inside clinical memory
  const serialized = JSON.stringify(candidateCard);
  if (serialized.includes("data:image/") || /[A-Za-z0-9+/]{1000,}={0,2}/.test(serialized)) {
    return true;
  }

  return false;
}

export interface CompactionResult {
  triggered: boolean;
  newCardVersion: number;
  compactedThroughSeq: number;
  mergedCard: Record<string, unknown> | null;
  estimatedCostUsd: number;
  skippedReason?: "degenerate_merge" | "error";
}

/**
 * 3-Tier Context Compaction Pipeline (docs/04-ai-harness.md Section 7):
 * - Triggers on uncompacted delta messages / delta tokens (never static Context Pack size)
 * - Keeps zero raw image bytes (only compact alt-text references)
 * - Merges prior clinical_memory_json with newly evicted turns via Tier 1 LLM
 * - Guards against empty / degenerate overwrites before persisting
 * - Saves immutable snapshot into `ai_memory_card_versions` for instant rollback
 */
export async function maybeCompactThread(params: {
  db: D1Database;
  gateway: LLMGateway;
  userId: string;
  threadId: string;
  language: ContextLanguage;
  uncompactedMessageCount: number;
  uncompactedDeltaTokens?: number;
  assembledTextTokens?: number;
  expertEscalated: boolean;
  majorMilestoneLogged: boolean;
  nowMs: number;
}): Promise<CompactionResult> {
  const shouldRun = shouldTriggerCompaction({
    uncompactedMessageCount: params.uncompactedMessageCount,
    uncompactedDeltaTokens: params.uncompactedDeltaTokens,
    assembledTextTokens: params.assembledTextTokens,
    expertEscalated: params.expertEscalated,
    majorMilestoneLogged: params.majorMilestoneLogged,
  });

  if (!shouldRun) {
    return {
      triggered: false,
      newCardVersion: 0,
      compactedThroughSeq: 0,
      mergedCard: null,
      estimatedCostUsd: 0,
    };
  }

  const thread = await params.db
    .prepare(`SELECT * FROM ai_threads WHERE id = ? AND user_id = ?`)
    .bind(params.threadId, params.userId)
    .first<AIThreadRow>();

  if (!thread) {
    return {
      triggered: false,
      newCardVersion: 0,
      compactedThroughSeq: 0,
      mergedCard: null,
      estimatedCostUsd: 0,
    };
  }

  const rowsRes = await params.db
    .prepare(
      `SELECT seq, role, content_text, compact_summary
       FROM ai_messages
       WHERE thread_id = ? AND user_id = ? AND seq > ?
       ORDER BY seq ASC LIMIT 40`,
    )
    .bind(params.threadId, params.userId, thread.last_compacted_seq)
    .all<Pick<AIMessageRow, "seq" | "role" | "content_text" | "compact_summary">>();

  const rows = rowsRes.results ?? [];
  if (rows.length === 0) {
    return {
      triggered: false,
      newCardVersion: thread.active_card_version,
      compactedThroughSeq: thread.last_compacted_seq,
      mergedCard: null,
      estimatedCostUsd: 0,
    };
  }

  // Keep raw text summaries only (zero base64 or image bytes)
  const evictedSummaries = rows.map(
    (r) => `[seq ${r.seq} | ${r.role}] ${(r.compact_summary ?? r.content_text).slice(0, 260)}`,
  );
  const compactedThroughSeq = rows[rows.length - 1]?.seq ?? thread.last_compacted_seq;

  const priorCard = parseMemoryObject(thread.clinical_memory_json);
  const mergeRes = await params.gateway.mergeClinicalMemory({
    priorMemoryCard: priorCard,
    evictedSummaries,
    language: params.language,
    timeoutMs: 6_000,
  });

  if (isDegenerateMemoryMerge(priorCard, mergeRes.mergedCard)) {
    return {
      triggered: false,
      newCardVersion: thread.active_card_version,
      compactedThroughSeq: thread.last_compacted_seq,
      mergedCard: priorCard,
      estimatedCostUsd: mergeRes.usage.estimatedCostUsd,
      skippedReason: "degenerate_merge",
    };
  }

  const nextVersion = thread.active_card_version + 1;
  const mergedCard: Record<string, unknown> = {
    ...mergeRes.mergedCard,
    card_version: nextVersion,
    compacted_through_seq: compactedThroughSeq,
  };
  const cardJson = JSON.stringify(mergedCard);
  const versionId = `mcv_${crypto.randomUUID().replaceAll("-", "").slice(0, 12)}`;

  await params.db.batch([
    params.db
      .prepare(
        `INSERT INTO ai_memory_card_versions (id, thread_id, card_version, compacted_through_seq, card_json, created_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .bind(versionId, params.threadId, nextVersion, compactedThroughSeq, cardJson, params.nowMs),
    params.db
      .prepare(
        `UPDATE ai_threads
         SET clinical_memory_json = ?, active_card_version = ?, last_compacted_seq = ?, updated_at = ?
         WHERE id = ? AND user_id = ?`,
      )
      .bind(cardJson, nextVersion, compactedThroughSeq, params.nowMs, params.threadId, params.userId),
  ]);

  return {
    triggered: true,
    newCardVersion: nextVersion,
    compactedThroughSeq,
    mergedCard,
    estimatedCostUsd: mergeRes.usage.estimatedCostUsd,
  };
}

/**
 * Roll back a thread's clinical memory card to an earlier immutable version in `ai_memory_card_versions`.
 */
export async function rollbackCompaction(params: {
  db: D1Database;
  userId: string;
  threadId: string;
  targetVersion: number;
  nowMs: number;
}): Promise<{ restored: boolean; cardVersion: number; compactedThroughSeq: number }> {
  const versionRow = await params.db
    .prepare(
      `SELECT v.* FROM ai_memory_card_versions v
       INNER JOIN ai_threads t ON t.id = v.thread_id
       WHERE v.thread_id = ? AND t.user_id = ? AND v.card_version = ?`,
    )
    .bind(params.threadId, params.userId, params.targetVersion)
    .first<AIMemoryCardVersionRow>();

  if (!versionRow) {
    return { restored: false, cardVersion: 0, compactedThroughSeq: 0 };
  }

  await params.db
    .prepare(
      `UPDATE ai_threads
       SET clinical_memory_json = ?, active_card_version = ?, last_compacted_seq = ?, updated_at = ?
       WHERE id = ? AND user_id = ?`,
    )
    .bind(
      versionRow.card_json,
      versionRow.card_version,
      versionRow.compacted_through_seq,
      params.nowMs,
      params.threadId,
      params.userId,
    )
    .run();

  return {
    restored: true,
    cardVersion: versionRow.card_version,
    compactedThroughSeq: versionRow.compacted_through_seq,
  };
}

function parseMemoryObject(raw: string): Record<string, unknown> | null {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      const obj = parsed as Record<string, unknown>;
      return Object.keys(obj).length > 0 ? obj : null;
    }
    return null;
  } catch {
    return null;
  }
}
