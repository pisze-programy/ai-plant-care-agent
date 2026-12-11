# Savia Cloud Backend Architecture

## 1. Backend Overview

Savia runs a serverless TypeScript backend on **Cloudflare Workers**. The stack uses **Hono v5**, **Zod v4**, **`jose` v6**, **D1** (SQLite), **R2** (zero-egress object storage), **Workers KV**, and **Cron Triggers**. The launch deployment operates inside the **Cloudflare Free Tier ($0/month)** and upgrades directly to **Workers Paid ($5/month)** at scale. All cloud infrastructure, flags, models, and audit mechanisms stay completely invisible to end users.

```mermaid
flowchart LR
    iOS["Savia iOS App (Swift 6)"] -->|"HTTPS + Bearer JWT"| Worker["Cloudflare Worker (Hono v5 + Zod v4)"]
    Cron["Workers Cron Triggers"] --> Worker
    Worker --> D1["Cloudflare D1 (12 Canonical Tables)"]
    Worker --> R2["Cloudflare R2 (JPEG Photos, $0 Egress)"]
    Worker --> KV["Workers KV (Server-Only Flags + Apple JWKS)"]
    Worker --> Apple["Apple Auth & Direct APNs"]
    Worker --> LLM["LLM Gateway (Gemini 3.1/3.8/4-Hydrogen + OpenAI)"]
```

## 2. Verified Cloudflare Free Tier vs Paid Plan Limits

Cloudflare provides free allowances across compute, database, storage, and orchestration primitives. Review the exact boundary between Free and Workers Paid ($5/month):

| Cloudflare Primitive | Free Tier ($0/mo) | Workers Paid ($5/mo Base) | Free-Tier Design Constraint |
| :--- | :--- | :--- | :--- |
| **Workers** | 100,000 req/day; **10 ms CPU/req**; 128 MB RAM; 50 subrequests | 10M req/mo; 30M CPU ms/mo; 30 seconds default CPU (configurable up to 5 minutes) | Wall-clock LLM I/O wait is free, but JS execution must stay under 10 ms CPU |
| **D1 (SQLite)** | 5M rows read/day; 100,000 rows written/day; **500 MB max/DB** (5 GB account, 10 DBs); 7d Time Travel | 25B rows read/mo; 50M rows written/mo; **10 GB max/DB**; 5 GB included (+ $0.75/GB-mo) | Upgrade before primary database reaches 400 MB |
| **R2 (Objects)** | **10 GB-mo storage**; 1M Class A ops/mo; 10M Class B ops/mo; **$0 egress** | $0.015–$0.0185/GB-mo; $4.50/M Class A; $0.36/M Class B; **$0 egress** | Standalone ongoing free tier; enforce silent on-device JPEG compression |
| **Workers KV** | 100,000 reads/day; **1,000 writes/deletes/lists/day**; 1 GB storage | 10M reads/mo; 1M writes/mo; 1 GB included | Keep KV read-only on user paths; store quota counters in D1 |
| **Queues** | 10,000 ops/day; 10,000 queues; fixed 24h retention | 1M ops/mo (+ $0.40/M); retention up to 14 days | Optional for light async fan-out |
| **Durable Objects (SQLite)** | 100,000 req/day; 13,000 GB-s/day; 5 GB total storage (SQLite backend only) | 1M req/mo; 400,000 GB-s/mo; unlimited account storage | Legacy KV-backed DO requires Paid; use SQLite-backed DO only |
| **Workflows** | Shared 100k req/day; 10 ms CPU/step; **3,000 steps/day**; 1 GB state (3d retention) | 500,000 steps/mo (+ $0.80/100k); 7d state retention; extended CPU | Free caps at 3,000 steps/day; D1 `ai_runs` state machine handles launch scale |

**Free-Tier Architecture Rules:**
- Run the launch backend exclusively on **Workers + D1 + R2 + KV + Cron Triggers** inside `$0/month`.
- Execute durable agent runs through the D1 `ai_runs` state machine on Free Tier.
- Refer to [04-ai-harness.md](./04-ai-harness.md) for the optional Cloudflare Workflows and SQLite Durable Objects upgrade adapter.
- Store all rate-limit and daily AI quota checks in D1 rather than writing KV.

## 3. Worker API Surface (Hono v5 + Zod v4 + `jose` v6)

### 3.1 Canonical API Route Map

| Method and Route | Auth | Purpose |
| :--- | :--- | :--- |
| `POST /v1/auth/apple` | Public | Verify SIWA `identityToken`, exchange `authorizationCode`, issue session tokens |
| `POST /v1/auth/refresh` | Refresh Token | Rotate device refresh token in `device_push_tokens` and mint 15-minute JWT |
| `POST /v1/auth/logout` | Bearer JWT | Revoke current device session row |
| `DELETE /v1/account` | Bearer JWT + Fresh SIWA | Revoke Apple token, cascade-delete D1 rows, purge R2 prefix (Guideline 5.1.1(v)) |
| `PATCH /v1/me/preferences` | Bearer JWT | Update `locale`, `measurement_unit`, `quiet_hours_json`, `reminder_time`, and `timezone` |
| `GET /v1/flags` | Bearer JWT (or Anon) | Return merged server-side KV flags and user entitlements for silent client gating |
| `POST /v1/devices/push-token` | Bearer JWT | Register or update APNs device token in `device_push_tokens` |
| `POST /v1/photos/ingest` | Bearer JWT | Validate JPEG limits, write R2, generate hidden alt-text, trigger optional onboarding |
| `GET /v1/photos/:id/:variant` | Bearer JWT | Verify `user_id` ownership in D1 and stream R2 JPEG with immutable cache headers |
| `POST /v1/chat/turn` | Bearer JWT | Execute idempotent plant or room-wide turn (`Idempotency-Key`) with Zod v4 tools |
| `GET /v1/runs/:id` | Bearer JWT | Poll durable `ai_runs` state and warm consumer reply payload |
| `POST /v1/actions/log` | Bearer JWT | Log quick chip, home drop, or notification action into `care_actions` |
| `POST /v1/tools/:auditId/undo` | Bearer JWT | Roll back a state-mutating tool silently via `tool_audit_log.before_json` |
| `GET /v1/rooms/:id/dossier` | Bearer JWT | Return Care Journal data: room photo, plants, recent care, memory summary, upcoming |
| `POST /v1/sync/push` | Bearer JWT | Push offline client delta updates (queued care actions and preference edits) |
| `GET /v1/sync/pull` | Bearer JWT | Pull delta updates across mirrored tables after `cursor` UTC timestamp |

### 3.2 Validation and Security Rules

- Validate every JSON body, query string, and path parameter with strict Zod v4 schemas before executing SQL.
- Scope every SQL `WHERE` clause to the verified JWT subject (`sub`).
- Never trust client-supplied `user_id` fields.
- Limit standard JSON request bodies to `128 KB`.
- Limit photo ingestion payloads to `420 KB` combined (`full <= 350 KB`, `thumb <= 50 KB`, `image/jpeg` only).
- Store all secrets (`JWT_SIGNING_KEY`, `TOKEN_ENC_KEY`, `APPLE_PRIVATE_KEY_P8`, `APNS_KEY_P8`, `GEMINI_API_KEY`, `OPENAI_API_KEY`) via `wrangler secret put`.
- Never commit API keys or private credentials to source control.

### 3.3 Room-Scoped Multi-Plant Turns (`POST /v1/chat/turn`)

Users often care for an entire room at once (for example, `"I watered everything in the living room"`).

1. Accept either a single `thread_id` (plant scope) or `room_id` (room-wide scope) on `POST /v1/chat/turn`.
2. Load `users.preferred_language` and `users.measurement_unit` into the turn context pack before calling the model.
3. Execute batched mutations (such as `log_care_action` across multiple plants) inside one atomic D1 batch transaction.
4. Write one distinct `tool_audit_log` row per modified plant so the user can revert any single plant independently.
5. Return warm, zero-jargon consumer copy plus opaque `audit_id` tokens for silent popover or chat rollback.

## 4. D1 SQLite Schema (12 Canonical Tables)

Enable foreign keys (`PRAGMA foreign_keys = ON;`) in every D1 migration. Store every timestamp column as `INTEGER` Unix epoch milliseconds in UTC. Refer to [05-evals-and-observability.md](./05-evals-and-observability.md) for the separate anonymized `ai_traces` observability table.

```sql
CREATE TABLE users (
    id TEXT PRIMARY KEY,
    apple_sub TEXT NOT NULL UNIQUE,
    email_hash TEXT,
    preferred_language TEXT NOT NULL DEFAULT 'en' CHECK (preferred_language IN ('en', 'pl')),
    measurement_unit TEXT NOT NULL DEFAULT 'metric' CHECK (measurement_unit IN ('metric', 'imperial')),
    apple_refresh_token_enc TEXT,
    storekit_original_tx_id TEXT,
    ai_daily_quota INTEGER NOT NULL DEFAULT 20,
    feature_overrides_json TEXT NOT NULL DEFAULT '{}',
    reminder_time TEXT NOT NULL DEFAULT '08:30',
    quiet_hours_start TEXT NOT NULL DEFAULT '22:00',
    quiet_hours_end TEXT NOT NULL DEFAULT '08:00',
    timezone TEXT NOT NULL DEFAULT 'UTC',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE rooms (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    light_notes TEXT,
    placement_photo_id TEXT,
    agent_notes_json TEXT NOT NULL DEFAULT '{}',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);

CREATE TABLE plants (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    room_id TEXT REFERENCES rooms(id) ON DELETE SET NULL,
    nickname TEXT NOT NULL,
    species_common TEXT,
    species_scientific TEXT,
    pot_type TEXT,
    pot_size_cm INTEGER,
    soil_type TEXT,
    care_profile_json TEXT NOT NULL DEFAULT '{}',
    health_status TEXT NOT NULL DEFAULT 'healthy' CHECK (health_status IN ('healthy', 'watch', 'action_needed', 'urgent')),
    primary_photo_id TEXT,
    last_watered_at INTEGER,
    next_check_at INTEGER,
    paused_until INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);

CREATE TABLE photos (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    plant_id TEXT REFERENCES plants(id) ON DELETE CASCADE,
    room_id TEXT REFERENCES rooms(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('plant_timeline', 'room_placement', 'onboarding', 'chat_attachment')),
    r2_full_key TEXT NOT NULL,
    r2_thumb_key TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    mime_type TEXT NOT NULL DEFAULT 'image/jpeg' CHECK (mime_type = 'image/jpeg'),
    bytes_full INTEGER NOT NULL,
    bytes_thumb INTEGER NOT NULL,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    alt_text_short TEXT NOT NULL,
    visual_observations_json TEXT NOT NULL DEFAULT '{}',
    caption_model TEXT NOT NULL,
    captured_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);

CREATE TABLE care_actions (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    plant_id TEXT NOT NULL REFERENCES plants(id) ON DELETE CASCADE,
    room_id TEXT REFERENCES rooms(id) ON DELETE SET NULL,
    action_type TEXT NOT NULL CHECK (action_type IN ('water', 'soil_check', 'mist', 'fertilize', 'repot', 'prune', 'move', 'observe', 'custom')),
    amount_ml INTEGER,
    summary_1line TEXT NOT NULL,
    details_json TEXT NOT NULL DEFAULT '{}',
    photo_id TEXT REFERENCES photos(id) ON DELETE SET NULL,
    source TEXT NOT NULL CHECK (source IN ('chat_chip', 'agent_tool', 'notification_action')),
    performed_at INTEGER NOT NULL,
    reverted_at INTEGER,
    updated_at INTEGER NOT NULL
);

CREATE TABLE ai_threads (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    plant_id TEXT NOT NULL UNIQUE REFERENCES plants(id) ON DELETE CASCADE,
    clinical_memory_json TEXT NOT NULL DEFAULT '{}',
    active_card_version INTEGER NOT NULL DEFAULT 0,
    last_compacted_seq INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
);

CREATE TABLE ai_messages (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    thread_id TEXT NOT NULL REFERENCES ai_threads(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'tool', 'proactive')),
    content_text TEXT NOT NULL,
    compact_summary TEXT,
    action_cards_json TEXT,
    tool_receipts_json TEXT,
    attached_photo_ids_json TEXT,
    model_used TEXT,
    created_at INTEGER NOT NULL,
    UNIQUE (thread_id, seq)
);

CREATE TABLE ai_runs (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    thread_id TEXT NOT NULL REFERENCES ai_threads(id) ON DELETE CASCADE,
    idempotency_key TEXT NOT NULL,
    state TEXT NOT NULL CHECK (state IN ('queued', 'context_loaded', 'executing_tools', 'escalated_expert', 'completed', 'failed')),
    checkpoint_json TEXT,
    model_tier TEXT,
    input_tokens INTEGER NOT NULL DEFAULT 0,
    output_tokens INTEGER NOT NULL DEFAULT 0,
    image_tokens INTEGER NOT NULL DEFAULT 0,
    cost_microusd INTEGER NOT NULL DEFAULT 0,
    estimated_cost_usd REAL NOT NULL DEFAULT 0,
    error_code TEXT,
    created_at INTEGER NOT NULL,
    completed_at INTEGER,
    UNIQUE (user_id, idempotency_key)
);

CREATE TABLE proactive_jobs (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    room_id TEXT REFERENCES rooms(id) ON DELETE CASCADE,
    plant_id TEXT NOT NULL REFERENCES plants(id) ON DELETE CASCADE,
    job_type TEXT NOT NULL CHECK (job_type IN ('water_check', 'soil_followup', 'photo_followup', 'care_reminder')),
    due_at INTEGER NOT NULL,
    suggested_action_json TEXT NOT NULL DEFAULT '{}',
    prompt_goal TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'processing', 'sent', 'completed', 'snoozed', 'cancelled', 'dead_letter')),
    retry_count INTEGER NOT NULL DEFAULT 0,
    locked_at INTEGER,
    last_error TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE tool_audit_log (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    run_id TEXT REFERENCES ai_runs(id) ON DELETE SET NULL,
    tool_name TEXT NOT NULL,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    before_json TEXT,
    after_json TEXT,
    undone_at INTEGER,
    created_at INTEGER NOT NULL
);

CREATE TABLE device_push_tokens (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_name TEXT,
    apns_token TEXT,
    apns_env TEXT NOT NULL DEFAULT 'production' CHECK (apns_env IN ('production', 'sandbox')),
    refresh_token_hash TEXT NOT NULL UNIQUE,
    refresh_expires_at INTEGER NOT NULL,
    revoked_at INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE deletion_jobs (
    id TEXT PRIMARY KEY,
    r2_prefix TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('pending', 'completed')),
    created_at INTEGER NOT NULL,
    completed_at INTEGER
);

CREATE INDEX idx_plants_user_room ON plants(user_id, room_id, updated_at);
CREATE INDEX idx_photos_user_plant ON photos(user_id, plant_id, captured_at DESC);
CREATE INDEX idx_care_actions_plant_time ON care_actions(plant_id, performed_at DESC);
CREATE INDEX idx_ai_messages_thread_seq ON ai_messages(thread_id, seq DESC);
CREATE INDEX idx_ai_runs_user_day ON ai_runs(user_id, created_at DESC);
CREATE INDEX idx_ai_runs_created_at ON ai_runs(created_at DESC);
CREATE INDEX idx_proactive_jobs_due ON proactive_jobs(status, due_at);
CREATE INDEX idx_tool_audit_user ON tool_audit_log(user_id, created_at DESC);
```

### 4.1 Schema Refinement Notes and `BotanicalCareProfile` JSON Contract

> **Schema Refinements:**
> - `ai_runs`: ~~Track `cost_microusd` only~~ -> Store both `cost_microusd` and `estimated_cost_usd REAL NOT NULL DEFAULT 0` for USD budget breaker queries.
> - `proactive_jobs`: ~~Use 5 statuses without lock or retry columns~~ -> Add `processing` and `dead_letter` statuses plus `retry_count INTEGER NOT NULL DEFAULT 0`, `locked_at INTEGER`, and `last_error TEXT`.

Validate `plants.care_profile_json` strictly against `BotanicalCareProfile` on every create or update write:
- `canopy_size`, `plant_height_cm`, `pot_diameter_cm`, `pot_material`, `has_drainage_hole`, `soil_mix`
- `growth_stage`, `light_exposure`, `microclimate_notes`, `water_volume_ml`, `base_check_interval_days`, `active_recovery_plan`

Refer to [04-ai-harness.md](./04-ai-harness.md) Section 2.5 for exact Zod types and allowed enum values.

## 5. R2 Photo Storage and Silent Zero-Image-Replay Ingestion

Cloudflare R2 provides zero-egress storage for unlimited compressed plant and room photos. All ingestion metadata stays strictly internal to the backend.

- Keep the R2 bucket strictly private with public access disabled.
- Store deterministic JPEG keys per photo:
  - `users/{user_id}/photos/{photo_id}/full.jpg`
  - `users/{user_id}/photos/{photo_id}/thumb.jpg`
- Handle uploads exclusively through `POST /v1/photos/ingest`.
- Reject non-JPEG payloads or files exceeding `350 KB` (full) or `50 KB` (thumb).
- Deduplicate identical uploads using `photos.sha256`.
- Caption every new photo once during ingestion with `gemini-3.1-flash-lite` into `photos.alt_text_short` and `photos.visual_observations_json`.
- Never return `alt_text_short` or raw byte counts for display in consumer photo bubbles.
- Read stored JPEGs via `GET /v1/photos/:id/:variant` after verifying `user_id` ownership in D1.
- Set `Cache-Control: private, max-age=31536000, immutable` and `ETag: "{sha256}"` on every photo download.
- Load historical R2 bytes into an LLM call only when the agent invokes `inspect_image(image_id, focus_question)`.

## 6. Workers Cron Triggers (`proactive_jobs` and `deletion_jobs`)

Configure two Cloudflare Workers Cron Triggers in `wrangler.toml`:

### 6.1 Calm Morning Check-In Sweep (`*/15 * * * *`)

> **Spec Refinement:** ~~Send a morning alert for every due job~~ -> Enforce Condition-Driven Proactive Scheduling, Smart Silence, atomic `locked_at` claims, and dead-letter retry caps.

1. Check the KV Feature Flag `ai_proactive_crons_enabled` and global daily USD spend (`< 80%`) before executing.
2. Query due rows from `proactive_jobs` (`status = 'pending' AND due_at <= now AND (locked_at IS NULL OR locked_at < stale_cutoff)`) using `idx_proactive_jobs_due`.
3. Claim each due row atomically by setting `status = 'processing'` and `locked_at = now`.
4. Skip users inside their `quiet_hours_start` to `quiet_hours_end` window or before their `reminder_time` in `users.timezone`.
5. Apply **Smart Silence**: skip notification dispatch whenever all plants in the room stay healthy with no due care.
6. Request photos (`photo_followup`) only for illness follow-up, pest checks, or periodic growth checks. Never issue daily `500 ml` or daily photo nags.
7. Group due jobs by `user_id` and `room_id` to send at most one calm morning brief per room.
8. Call `gemini-3.1-flash-lite` using `users.preferred_language` and `users.measurement_unit` to write warm, jargon-free copy.
9. Insert the morning check-in into `ai_messages` (`role = 'proactive'`) and set `proactive_jobs.status = 'sent'`.
10. On error, increment `retry_count`, record `last_error`, and move rows with `retry_count > 2` to `status = 'dead_letter'`.
11. Reject any `schedule_proactive_check` mutation with `due_at < now + 12h` (`min_next_due_at >= +12h`).
12. Dispatch a Direct APNs HTTP/2 notification to active `device_push_tokens` rows using `APNS_KEY_P8`.

### 6.2 Deletion Cleanup Sweep (`0 * * * *`)

1. Query `deletion_jobs` rows with `status = 'pending'`.
2. Delete remaining R2 objects under `r2_prefix` in batches inside the subrequest budget.
3. Delete each completed `deletion_jobs` row from D1 so zero `users/{user_id}/` prefixes remain.

## 7. Silent Audit Rollback (`POST /v1/tools/:auditId/undo`)

State-mutating tools (`create_plant`, `update_plant`, `update_room_context`, `log_care_action`, `schedule_proactive_check`, `cancel_proactive_check`, `propose_chat_actions`) write a `tool_audit_log` row automatically. This endpoint powers both the quiet `Change / Remove` popover and natural conversational corrections silently.

1. Verify `user_id` ownership of the target `tool_audit_log` row.
2. Confirm `tool_audit_log.undone_at IS NULL` before rolling back.
3. Restore the previous entity snapshot from `before_json` (or soft-delete newly inserted rows).
4. Set `tool_audit_log.undone_at = now` inside the same D1 batch transaction.
5. Record the adjustment in `ai_messages` without exposing technical receipt IDs.
6. Return the restored entity snapshot to the iOS client.

## 8. Sign in with Apple and Hard Account Deletion

### 8.1 SIWA Verification Procedure

1. Receive `identityToken` and `authorizationCode` from iOS `ASAuthorizationController`.
2. Fetch Apple public keys from `https://appleid.apple.com/auth/keys`.
3. Cache the JWKS JSON in KV (`apple:jwks`) for 6 hours.
4. Refresh the cached JWKS once when a token presents an unknown `kid`.
5. Verify the RS256 signature, `iss == "https://appleid.apple.com"`, `aud == "<Savia Bundle ID>"`, and `exp` using `jose`.
6. Generate an ES256 Apple `client_secret` JWT using `APPLE_PRIVATE_KEY_P8`.
7. Exchange `authorizationCode` at `https://appleid.apple.com/auth/token`.
8. Encrypt Apple's `refresh_token` with AES-256-GCM using `TOKEN_ENC_KEY`.
9. Store the encrypted token in `users.apple_refresh_token_enc`.
10. Upsert the user record by `apple_sub`.
11. Mint a **15-minute access JWT** (HS256 via `jose`) and a **30-day opaque refresh token**.
12. Store the SHA-256 hash of the refresh token inside `device_push_tokens`.

### 8.2 Hard Account Deletion (`DELETE /v1/account`)

To satisfy Apple App Store Guideline 5.1.1(v), execute a permanent purge:

1. Require a fresh SIWA `identityToken` issued within the last five minutes.
2. Decrypt `users.apple_refresh_token_enc` using `TOKEN_ENC_KEY`.
3. Call `POST https://appleid.apple.com/auth/revoke` with `client_id`, `client_secret`, `token`, and `token_type_hint=refresh_token`.
4. List and delete R2 objects under `users/{user_id}/` in batches (up to 40 subrequests inside the HTTP call).
5. Insert remaining R2 prefixes into `deletion_jobs` when object count exceeds the single-request subrequest budget.
6. Delete the row in `users`, cascading deletions across all user-owned child tables in D1.
7. Return HTTP 200 with a non-PII deletion confirmation timestamp.

## 9. Server-Side KV Feature Flags and D1 Quotas

Feature Flags stay strictly server-side and invisible in consumer Settings UI. Evaluate every flag in priority order (highest first):

1. **Per-user override (`users.feature_overrides_json` and `users.ai_daily_quota`):** Set `ai_daily_quota = -1` for unlimited owner and beta access.
2. **Verified StoreKit 2 entitlement:** Grant Pro subscribers expanded quota when `ai_paywall_enabled` turns on.
3. **Global remote flags (`flags:global` in Workers KV):** Cache in Worker memory for 60 seconds (~1,440 KV reads/day per isolate).
4. **Local iOS fallback defaults:** Compile fallback defaults into `CoreDomain` so offline launches work without network access.

**Canonical Server-Side KV Flag Keys:**
- `ai_agent_enabled`
- `ai_photo_onboarding_enabled`
- `ai_proactive_crons_enabled`
- `ai_expert_subagent_enabled`
- `ai_web_search_enabled`
- `ai_paywall_enabled`
- `ai_provider` (`"gemini"` | `"openai"` | `"auto_failover"`)

**Free-Tier-Safe Rate Limiting and Spend Circuit Breakers:**
- Never write Workers KV on user requests because KV Free caps writes at `1,000/day`.
- Enforce daily turn quotas via `SELECT COUNT(*) FROM ai_runs WHERE user_id = ? AND created_at >= ?` using `idx_ai_runs_user_day`.
- ~~Skip quota enforcement when `users.ai_daily_quota = -1`.~~ -> Enforce an owner safety hard cap of `250` runs/day even when `users.ai_daily_quota = -1`.
- ~~Enforce short-window burst protection (max 10 AI turns/minute/user)~~ -> Enforce per-user burst caps of `6` runs/minute and `40` runs/hour plus `UNIQUE(user_id, idempotency_key)`.
- Sum `ai_runs.estimated_cost_usd` for the current UTC day via `idx_ai_runs_created_at` against `ai_daily_budget_usd`.
- Degrade non-critical turns to Tier 1 and pause proactive Crons at `80%` daily budget. Hard-stop all LLM calls at `100%`.
- Enforce per-run anti-loop bounds (`MAX_TOOL_ITERATIONS_PER_RUN = 5`, `MAX_EXPERT_ESCALATIONS_PER_RUN = 1`, `MAX_IMAGE_INSPECTIONS_PER_RUN = 2`, duplicate tool-call abort) in the Worker harness.

## 10. Free-Tier Capacity and Scaling Math

This model assumes compressed JPEG photo pairs average **208 KB** (`180 KB` full + `28 KB` thumb). Each active user averages 12 plants, 25 photos, 180 care actions, and 25 AI messages per month.

### 10.1 Capacity Inside Cloudflare Free Tier ($0/month)

| Resource | Free Tier Ceiling | Per-User Footprint / Daily Load | Comfortable Capacity on $0 Tier |
| :--- | :--- | :--- | :--- |
| **R2 Storage** | `10 GB` (`10,240 MB`) | `25 photos × 0.203 MB = 5.08 MB/user` | **~2,000 total users** (`~50,000 photos`) |
| **R2 Class A (Writes)** | `1,000,000 ops/month` | `10 new photo pairs/user/mo = 20 ops` | **~50,000 monthly active users** |
| **R2 Class B (Reads)** | `10,000,000 ops/month` | `30 uncached reads/user/mo` | **~330,000 monthly active users** |
| **D1 Primary DB Size** | `500 MB` max per DB | `~320 KB/user` (12 tables + indexes) | **~1,500 users per DB** (`~18,000 plants`) |
| **D1 Rows Written** | `100,000 rows/day` | `~35 rows/DAU/day` (chat, actions, crons, audit) | **~2,800 DAU** |
| **D1 Rows Read** | `5,000,000 rows/day` | `~300 rows/DAU/day` (indexed queries) | **~16,000 DAU** |
| **Workers Requests** | `100,000 req/day` | `~25 API + cron calls/DAU/day` | **~3,800 DAU** (`~11,000 MAU`) |
| **Workers KV Writes** | `1,000 writes/day` | `< 10 writes/day` (JWKS + admin flag edits) | **Not a bottleneck** |

### 10.2 Upgrade Trigger Plan ($0 Free -> $5/month Paid)

Switch the Cloudflare account to **Workers Paid ($5/month)** once any metric below crosses its threshold:

| Trigger Metric | Threshold | Immediate Benefit of $5/month Upgrade |
| :--- | :--- | :--- |
| Daily Worker requests | Sustained `> 70,000 req/day` | Raises allowance to 10M req/month (~333k/day) |
| Worker CPU time per request | P95 `> 7 ms` (near 10 ms Free cap) | Raises CPU ceiling from 10 ms to 30 seconds default (configurable up to 5 minutes) |
| Primary D1 database size | `> 400 MB` | Raises max database size from 500 MB to 10 GB per database |
| D1 daily writes | Sustained `> 70,000 rows/day` | Raises allowance to 50M writes/month |
| R2 total photo storage | `> 9.5 GB` | Automatic pay-as-you-go at `$0.015–$0.0185/GB-month` (`$0` egress) |
| AI durable Workflows steps | `> 2,500 steps/day` | Raises Workflows cap from 3,000/day to 500,000/month |
