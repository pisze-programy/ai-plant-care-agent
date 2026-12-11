import {
  MAX_R2_DELETE_SUBREQUESTS_PER_HTTP,
  purgeR2PrefixBatched,
} from "../db/repository";
import type { Env } from "../env";
import type { DeletionJobRow } from "../types";

export const AI_TRACES_RETENTION_MS = 30 * 24 * 60 * 60 * 1000; // 30 days (docs/05 Section 5.1)

export interface DeletionSweepSummary {
  jobsProcessed: number;
  jobsCompletedAndRemoved: number;
  r2ObjectsDeleted: number;
  tracesPruned: number;
}

/**
 * Hourly Deletion Cleanup & Trace Pruning Sweep (`0 * * * *`).
 *
 * 1. Drains pending `deletion_jobs` R2 prefixes within the Cloudflare Free Tier subrequest budget.
 * 2. Deletes each completed `deletion_jobs` row from D1 so zero `users/{user_id}/` prefixes remain.
 * 3. Prunes anonymized `ai_traces` older than 30 days using `idx_ai_traces_created_at`.
 */
export async function runDeletionSweep(
  env: Env,
  options?: { nowMs?: number; maxSubrequests?: number },
): Promise<DeletionSweepSummary> {
  const nowMs = options?.nowMs ?? Date.now();
  let remainingSubrequests =
    options?.maxSubrequests ?? MAX_R2_DELETE_SUBREQUESTS_PER_HTTP;

  const summary: DeletionSweepSummary = {
    jobsProcessed: 0,
    jobsCompletedAndRemoved: 0,
    r2ObjectsDeleted: 0,
    tracesPruned: 0,
  };

  const pendingRes = await env.DB.prepare(
    "SELECT * FROM deletion_jobs WHERE status = 'pending' ORDER BY created_at ASC LIMIT 20",
  ).all<DeletionJobRow>();

  const pendingJobs = pendingRes.results ?? [];

  for (const job of pendingJobs) {
    if (remainingSubrequests < 2) {
      break;
    }

    summary.jobsProcessed += 1;
    const purgeResult = await purgeR2PrefixBatched(
      env.PHOTOS_BUCKET,
      job.r2_prefix,
      remainingSubrequests,
    );

    remainingSubrequests -= purgeResult.subrequestsUsed;
    summary.r2ObjectsDeleted += purgeResult.deletedCount;

    if (!purgeResult.hasMore) {
      // Remove completed row completely so zero user prefix traces linger in D1
      await env.DB.prepare("DELETE FROM deletion_jobs WHERE id = ?")
        .bind(job.id)
        .run();
      summary.jobsCompletedAndRemoved += 1;
    }
  }

  // Prune anonymized observability traces older than 30 days
  const traceCutoffMs = nowMs - AI_TRACES_RETENTION_MS;
  const pruneRes = await env.DB.prepare(
    "DELETE FROM ai_traces WHERE created_at < ?",
  )
    .bind(traceCutoffMs)
    .run();
  summary.tracesPruned = pruneRes.meta.changes ?? 0;

  return summary;
}
