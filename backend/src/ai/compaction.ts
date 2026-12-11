import type { AIMemoryCardVersionRow, AIMessageRow, AIThreadRow, ContextLanguage } from "../types";
import type { LLMGateway } from "./gateway";

export const COMPACTION_MESSAGE_THRESHOLD = 12; // 6 full turns
export const COMPACTION_TOKEN_THRESHOLD = 2500;

export interface CompactionTriggerParams {
  uncompactedMessageCount: number;
  assembledTextTokens: number;
  expertEscalated: boolean;
  majorMilestoneLogged: boolean;
}

export function shouldTriggerCompaction(params: CompactionTriggerParams): boolean {
  return (
    params.uncompactedMessageCount >= COMPACTION_MESSAGE_THRESHOLD ||
    params.assembledTextTokens > COMPACTION_TOKEN_THRESHOLD ||
    params.expertEscalated ||
    params.majorMilestoneLogged
  );
}

export interface CompactionResult {
  triggered: boolean;
  newCardVersion: number;
  compactedThroughSeq: number;
  mergedCard: Record<string, unknown> | null;
  estimatedCostUsd: number;
}

/**
 * 3-Tier Context Compaction Pipeline (docs/04-ai-harness.md Section 7):
 * - Keeps zero raw image bytes (only compact alt-text references)
 * - Merges prior clinical_memory_json with newly evicted turns via Tier 1 LLM
 * - Preserves long-horizon pest/disease events, drying patterns, light quirks, sensitivities
 * - Saves immutable snapshot into `ai_memory_card_versions` for instant rollback
 */
export async function maybeCompactThread(params: {
  db: D1Database;
  gateway: LLMGateway;
  userId: string;
  threadId: string;
  language: ContextLanguage;
  uncompactedMessageCount: number;
  assembledTextTokens: number;
  expertEscalated: boolean;
  majorMilestoneLogged: boolean;
  nowMs: number;
}): Promise<CompactionResult> {
  const shouldRun = shouldTriggerCompaction({
    uncompactedMessageCount: params.uncompactedMessageCount,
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
