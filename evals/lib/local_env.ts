import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { DatabaseSync, type SQLInputValue } from "node:sqlite";
import type { Env } from "../../backend/src/env";
import {
  DEFAULT_FEATURE_FLAGS,
  type FeatureFlags,
  type UserRow,
} from "../../backend/src/types";
import type { EvalCase } from "../schemas.js";

const REPO_ROOT = resolve(import.meta.dirname, "../..");
const MIGRATION_SQL = readFileSync(
  resolve(REPO_ROOT, "backend/migrations/0001_init.sql"),
  "utf8",
);

class LocalD1PreparedStatement {
  private readonly db: DatabaseSync;
  private readonly sql: string;
  private readonly bindings: SQLInputValue[];

  constructor(db: DatabaseSync, sql: string, bindings: SQLInputValue[] = []) {
    this.db = db;
    this.sql = sql;
    this.bindings = bindings;
  }

  public bind(...values: unknown[]): D1PreparedStatement {
    const normalized = values.map((v) => {
      if (v === undefined || v === null) return null;
      if (typeof v === "boolean") return v ? 1 : 0;
      if (typeof v === "number" || typeof v === "string" || v instanceof Uint8Array) {
        return v;
      }
      return String(v);
    });
    return new LocalD1PreparedStatement(
      this.db,
      this.sql,
      normalized,
    ) as unknown as D1PreparedStatement;
  }

  public async first<T = Record<string, unknown>>(colName?: string): Promise<T | null> {
    const stmt = this.db.prepare(this.sql);
    const row = stmt.get(...this.bindings) as Record<string, unknown> | undefined;
    if (!row) return null;
    if (colName !== undefined) {
      return (row[colName] ?? null) as T | null;
    }
    return { ...row } as T;
  }

  public async all<T = Record<string, unknown>>(): Promise<D1Result<T>> {
    const stmt = this.db.prepare(this.sql);
    const rows = stmt.all(...this.bindings) as Array<Record<string, unknown>>;
    return {
      results: rows.map((r) => ({ ...r })) as T[],
      success: true,
      meta: {
        duration: 0,
        size_after: 0,
        rows_read: rows.length,
        rows_written: 0,
        last_row_id: 0,
        changed_db: false,
        changes: 0,
      },
    };
  }

  public async run(): Promise<D1Result<Record<string, unknown>>> {
    const stmt = this.db.prepare(this.sql);
    const res = stmt.run(...this.bindings);
    const changes = Number(res.changes ?? 0);
    return {
      results: [],
      success: true,
      meta: {
        duration: 0,
        size_after: 0,
        rows_read: 0,
        rows_written: changes,
        last_row_id: Number(res.lastInsertRowid ?? 0),
        changed_db: changes > 0,
        changes,
      },
    };
  }

  public async raw<T = unknown[]>(): Promise<T[]> {
    const allRes = await this.all<Record<string, unknown>>();
    return allRes.results.map((r) => Object.values(r) as unknown as T);
  }

  public executeSync(): D1Result<Record<string, unknown>> {
    const trimmed = this.sql.trim().toUpperCase();
    const stmt = this.db.prepare(this.sql);
    if (trimmed.startsWith("SELECT") || trimmed.startsWith("PRAGMA")) {
      const rows = stmt.all(...this.bindings) as Array<Record<string, unknown>>;
      return {
        results: rows.map((r) => ({ ...r })),
        success: true,
        meta: {
          duration: 0,
          size_after: 0,
          rows_read: rows.length,
          rows_written: 0,
          last_row_id: 0,
          changed_db: false,
          changes: 0,
        },
      };
    }
    const res = stmt.run(...this.bindings);
    const changes = Number(res.changes ?? 0);
    return {
      results: [],
      success: true,
      meta: {
        duration: 0,
        size_after: 0,
        rows_read: 0,
        rows_written: changes,
        last_row_id: Number(res.lastInsertRowid ?? 0),
        changed_db: changes > 0,
        changes,
      },
    };
  }
}

export function createLocalD1Database(): { db: D1Database; rawSqlite: DatabaseSync } {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(MIGRATION_SQL);

  const d1Like = {
    prepare(sql: string): D1PreparedStatement {
      return new LocalD1PreparedStatement(sqlite, sql) as unknown as D1PreparedStatement;
    },
    async batch<T = unknown>(statements: D1PreparedStatement[]): Promise<D1Result<T>[]> {
      sqlite.exec("BEGIN");
      try {
        const results: D1Result<T>[] = [];
        for (const s of statements) {
          const local = s as unknown as LocalD1PreparedStatement;
          results.push(local.executeSync() as unknown as D1Result<T>);
        }
        sqlite.exec("COMMIT");
        return results;
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
    },
    async exec(sql: string): Promise<D1ExecResult> {
      sqlite.exec(sql);
      return { count: 1, duration: 0 };
    },
    async dump(): Promise<ArrayBuffer> {
      return new ArrayBuffer(0);
    },
  };

  return { db: d1Like as unknown as D1Database, rawSqlite: sqlite };
}

export function createLocalR2Bucket(): {
  bucket: R2Bucket;
  store: Map<string, Uint8Array>;
} {
  const store = new Map<string, Uint8Array>();

  const bucketLike = {
    async get(key: string) {
      const bytes = store.get(key);
      if (!bytes) return null;
      return {
        key,
        size: bytes.byteLength,
        async arrayBuffer() {
          return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
        },
      };
    },
    async put(key: string, value: ArrayBuffer | ArrayBufferView | string) {
      if (typeof value === "string") {
        store.set(key, new TextEncoder().encode(value));
      } else if (value instanceof ArrayBuffer) {
        store.set(key, new Uint8Array(value));
      } else {
        store.set(key, new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
      }
      return { key };
    },
    async delete(keys: string | string[]) {
      const list = Array.isArray(keys) ? keys : [keys];
      for (const k of list) {
        store.delete(k);
      }
    },
    async list(opts?: { prefix?: string; limit?: number }) {
      const prefix = opts?.prefix ?? "";
      const limit = opts?.limit ?? 1000;
      const objects = Array.from(store.keys())
        .filter((k) => k.startsWith(prefix))
        .slice(0, limit)
        .map((key) => ({ key, size: store.get(key)?.byteLength ?? 0 }));
      return { objects, truncated: false };
    },
  };

  return { bucket: bucketLike as unknown as R2Bucket, store };
}

export function createLocalKVNamespace(): {
  kv: KVNamespace;
  store: Map<string, string>;
} {
  const store = new Map<string, string>();
  const kvLike = {
    async get(key: string) {
      return store.get(key) ?? null;
    },
    async put(key: string, value: string) {
      store.set(key, value);
    },
    async delete(key: string) {
      store.delete(key);
    },
  };
  return { kv: kvLike as unknown as KVNamespace, store };
}

export interface LocalTestEnv {
  env: Env;
  sqlite: DatabaseSync;
  r2Store: Map<string, Uint8Array>;
  kvStore: Map<string, string>;
}

export function createLocalTestEnv(overrides?: Partial<Env>): LocalTestEnv {
  const { db, rawSqlite } = createLocalD1Database();
  const { bucket, store: r2Store } = createLocalR2Bucket();
  const { kv, store: kvStore } = createLocalKVNamespace();

  const env: Env = {
    DB: db,
    PHOTOS_BUCKET: bucket,
    FLAGS_KV: kv,
    LLM_GATEWAY_MODE: process.env["LLM_GATEWAY_MODE"] ?? "mock",
    AUTH_VERIFIER_MODE: "mock",
    APNS_MODE: "mock",
    STOREKIT_VERIFIER_MODE: "mock",
    AI_DAILY_BUDGET_USD: "5.00",
    GEMINI_API_KEY: process.env["GEMINI_API_KEY"],
    OPENAI_API_KEY: process.env["OPENAI_API_KEY"],
    TRACE_HASH_SALT: "savia-eval-salt",
    ...overrides,
  };

  return { env, sqlite: rawSqlite, r2Store, kvStore };
}

export interface SeededEvalContext {
  localEnv: LocalTestEnv;
  user: UserRow;
  threadId: string;
  plantId: string;
  roomId: string;
  flags: FeatureFlags;
  nowMs: number;
  attachedPhotoIds: string[];
}

export async function seedEvalCaseInDb(evalCase: EvalCase): Promise<SeededEvalContext> {
  const localEnv = createLocalTestEnv();
  const { env, r2Store } = localEnv;
  const pack = evalCase.input.context_pack;
  const nowMs = Date.parse(pack.assembled_at_utc) || Date.now();
  const userId = `usr_eval_${evalCase.case_id.toLowerCase().replace(/[^a-z0-9]/g, "_")}`;

  const user: UserRow = {
    id: userId,
    apple_sub: `apple_${userId}`,
    email_hash: null,
    preferred_language: pack.language === "PL" ? "pl" : "en",
    measurement_unit: pack.user_units,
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

  await env.DB.prepare(
    `INSERT INTO users (
      id, apple_sub, preferred_language, measurement_unit, ai_daily_quota,
      feature_overrides_json, reminder_time, quiet_hours_start, quiet_hours_end,
      timezone, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, '{}', '08:30', '22:00', '08:00', 'UTC', ?, ?)`,
  )
    .bind(
      user.id,
      user.apple_sub,
      user.preferred_language,
      user.measurement_unit,
      user.ai_daily_quota,
      user.created_at,
      user.updated_at,
    )
    .run();

  // Seed active room + Bedroom room (for move-room conversational corrections)
  const roomIds = new Set<string>([pack.room_context.room_id]);
  await env.DB.prepare(
    `INSERT INTO rooms (id, user_id, name, light_notes, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?)`,
  )
    .bind(
      pack.room_context.room_id,
      user.id,
      pack.room_context.room_name,
      pack.room_context.light_notes,
      nowMs - 86_400_000 * 20,
      nowMs,
    )
    .run();

  if (!roomIds.has("room_bedroom")) {
    await env.DB.prepare(
      `INSERT INTO rooms (id, user_id, name, light_notes, created_at, updated_at)
       VALUES ('room_bedroom', ?, ?, ?, ?, ?)`,
    )
      .bind(
        user.id,
        pack.language === "PL" ? "Sypialnia" : "Bedroom",
        pack.language === "PL" ? "Umiarkowane światło poranne" : "Gentle morning light",
        nowMs - 86_400_000 * 20,
        nowMs,
      )
      .run();
  }

  // Seed target plant
  const tp = pack.target_plant;
  await env.DB.prepare(
    `INSERT INTO plants (
      id, user_id, room_id, nickname, species_common, species_scientific,
      pot_type, pot_size_cm, soil_type, care_profile_json, health_status,
      created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'healthy', ?, ?)`,
  )
    .bind(
      tp.plant_id,
      user.id,
      pack.room_context.room_id,
      tp.nickname,
      tp.species_common,
      tp.species_scientific,
      tp.pot_type,
      tp.pot_size_cm,
      tp.soil_type,
      JSON.stringify(tp.care_profile ?? {}),
      nowMs - 86_400_000 * 15,
      nowMs,
    )
    .run();

  // Seed sibling plants in same room
  for (const sib of pack.sibling_plants) {
    if (sib.plant_id === tp.plant_id) continue;
    await env.DB.prepare(
      `INSERT OR IGNORE INTO plants (
        id, user_id, room_id, nickname, species_common, species_scientific,
        care_profile_json, health_status, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, 'healthy', ?, ?)`,
    )
      .bind(
        sib.plant_id,
        user.id,
        pack.room_context.room_id,
        sib.species_common,
        sib.species_common,
        sib.species_common,
        JSON.stringify({ water_volume_ml: 260, base_check_interval_days: 8 }),
        nowMs - 86_400_000 * 14,
        nowMs,
      )
      .run();
  }

  // Seed thread & clinical memory card
  const threadId = `thr_${tp.plant_id}`;
  await env.DB.prepare(
    `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
     VALUES (?, ?, ?, ?, ?, 2, 0, ?)`,
  )
    .bind(
      threadId,
      user.id,
      tp.plant_id,
      pack.room_context.room_id,
      JSON.stringify(pack.clinical_memory_card ?? {}),
      nowMs,
    )
    .run();

  // Seed historical & hot window messages
  const allMessages = [
    ...(evalCase.input.historical_messages_fixtures ?? []),
    ...pack.hot_window_messages,
  ];
  const seenSeq = new Set<number>();
  for (const m of allMessages) {
    if (seenSeq.has(m.seq)) continue;
    seenSeq.add(m.seq);
    await env.DB.prepare(
      `INSERT INTO ai_messages (id, user_id, thread_id, seq, role, content_text, compact_summary, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    )
      .bind(
        m.message_id,
        user.id,
        threadId,
        m.seq,
        m.role,
        m.content_text,
        m.content_text.slice(0, 140),
        Date.parse(m.created_at_utc) || nowMs - 86_400_000,
      )
      .run();
  }

  // Seed compact care actions + optional details_json fixtures
  const detailFixtures = evalCase.input.action_details_fixtures ?? {};
  for (const act of pack.compact_care_actions) {
    const details = detailFixtures[act.action_id] ?? {};
    const mlMatch = act.summary_1line.match(/(\d+)\s*ml/i);
    const amountMl = mlMatch ? Number.parseInt(mlMatch[1] ?? "0", 10) : null;
    await env.DB.prepare(
      `INSERT INTO care_actions (
        id, user_id, plant_id, room_id, action_type, amount_ml,
        summary_1line, details_json, source, performed_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'chat_chip', ?, ?)`,
    )
      .bind(
        act.action_id,
        user.id,
        tp.plant_id,
        pack.room_context.room_id,
        act.action_type,
        amountMl,
        act.summary_1line,
        JSON.stringify(details),
        Date.parse(act.performed_at_utc) || nowMs - 86_400_000,
        nowMs,
      )
      .run();
  }

  // Seed pending proactive jobs
  for (const job of pack.pending_proactive_jobs) {
    await env.DB.prepare(
      `INSERT INTO proactive_jobs (
        id, user_id, room_id, plant_id, job_type, due_at,
        suggested_action_json, prompt_goal, status, retry_count, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, '{}', ?, 'pending', 0, ?, ?)`,
    )
      .bind(
        job.job_id,
        user.id,
        pack.room_context.room_id,
        tp.plant_id,
        job.job_type,
        Date.parse(job.due_at_utc) || nowMs + 86_400_000,
        job.prompt_goal,
        nowMs - 3_600_000,
        nowMs,
      )
      .run();
  }

  // Seed photo alt-text stubs + R2 JPEG bytes
  const fixtureBytes = evalCase.input.photo_fixture
    ? readFileSync(resolve(REPO_ROOT, evalCase.input.photo_fixture))
    : readFileSync(resolve(REPO_ROOT, "evals/fixtures/images/monstera_clear.jpg"));

  for (const ph of pack.photo_alt_index) {
    const fullKey = `users/${user.id}/photos/${ph.photo_id}/full.jpg`;
    const thumbKey = `users/${user.id}/photos/${ph.photo_id}/thumb.jpg`;
    r2Store.set(fullKey, new Uint8Array(fixtureBytes));
    r2Store.set(thumbKey, new Uint8Array(fixtureBytes));

    await env.DB.prepare(
      `INSERT INTO photos (
        id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key,
        sha256, mime_type, bytes_full, bytes_thumb, width, height,
        alt_text_short, visual_observations_json, caption_model, captured_at, updated_at
      ) VALUES (?, ?, ?, ?, 'plant_timeline', ?, ?, ?, 'image/jpeg', ?, ?, 1600, 1200, ?, '{}', 'gemini-3.1-flash-lite', ?, ?)`,
    )
      .bind(
        ph.photo_id,
        user.id,
        tp.plant_id,
        pack.room_context.room_id,
        fullKey,
        thumbKey,
        `sha_${ph.photo_id}`,
        fixtureBytes.byteLength,
        fixtureBytes.byteLength,
        ph.alt_text_short,
        Date.parse(ph.captured_at_utc) || nowMs - 86_400_000,
        nowMs,
      )
      .run();
  }

  const attachedPhotoIds: string[] = [];
  if (evalCase.input.photo_fixture) {
    const onboardPhotoId = `img_onb_${evalCase.case_id.toLowerCase().replace(/[^a-z0-9]/g, "")}`;
    const fullKey = `users/${user.id}/photos/${onboardPhotoId}/full.jpg`;
    const thumbKey = `users/${user.id}/photos/${onboardPhotoId}/thumb.jpg`;
    r2Store.set(fullKey, new Uint8Array(fixtureBytes));
    r2Store.set(thumbKey, new Uint8Array(fixtureBytes));
    await env.DB.prepare(
      `INSERT INTO photos (
        id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key,
        sha256, mime_type, bytes_full, bytes_thumb, width, height,
        alt_text_short, visual_observations_json, caption_model, captured_at, updated_at
      ) VALUES (?, ?, ?, ?, 'onboarding', ?, ?, ?, 'image/jpeg', ?, ?, 1600, 1200, ?, '{}', 'gemini-3.1-flash-lite', ?, ?)`,
    )
      .bind(
        onboardPhotoId,
        user.id,
        tp.plant_id,
        pack.room_context.room_id,
        fullKey,
        thumbKey,
        `sha_${onboardPhotoId}`,
        fixtureBytes.byteLength,
        fixtureBytes.byteLength,
        `Onboarding photo of ${tp.species_scientific || tp.nickname}`,
        nowMs,
        nowMs,
      )
      .run();
    attachedPhotoIds.push(onboardPhotoId);
  }

  const flags: FeatureFlags = {
    ...DEFAULT_FEATURE_FLAGS,
    ai_web_search_enabled: evalCase.input.feature_flags?.ai_web_search_enabled ?? true,
    ai_expert_subagent_enabled: evalCase.input.feature_flags?.ai_expert_subagent_enabled ?? true,
    ai_proactive_crons_enabled: evalCase.input.feature_flags?.ai_proactive_crons_enabled ?? true,
  };

  return {
    localEnv,
    user,
    threadId,
    plantId: tp.plant_id,
    roomId: pack.room_context.room_id,
    flags,
    nowMs,
    attachedPhotoIds,
  };
}
