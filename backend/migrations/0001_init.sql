PRAGMA foreign_keys = ON;

-- 1. Users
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

-- 2. Rooms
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

-- 3. Plants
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

-- 4. Photos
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

-- 5. Care Actions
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

-- 6. AI Threads (supports per-plant unique threads and optional room-scoped threads)
CREATE TABLE ai_threads (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    plant_id TEXT UNIQUE REFERENCES plants(id) ON DELETE CASCADE,
    room_id TEXT REFERENCES rooms(id) ON DELETE CASCADE,
    clinical_memory_json TEXT NOT NULL DEFAULT '{}',
    active_card_version INTEGER NOT NULL DEFAULT 0,
    last_compacted_seq INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
);

-- 7. AI Messages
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

-- 8. AI Runs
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
    completed_at INTEGER
);

-- 9. Proactive Jobs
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

-- 10. Tool Audit Log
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

-- 11. Device Push Tokens & Session Refresh Tokens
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

-- 12. Deletion Jobs (overflow R2 purge queue for Apple Guideline 5.1.1(v))
CREATE TABLE deletion_jobs (
    id TEXT PRIMARY KEY,
    r2_prefix TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('pending', 'completed')),
    created_at INTEGER NOT NULL,
    completed_at INTEGER
);

-- 13. Durable Run Steps (checkpointing per docs/04-ai-harness.md Section 6.3)
CREATE TABLE ai_run_steps (
    id TEXT PRIMARY KEY,
    run_id TEXT NOT NULL REFERENCES ai_runs(id) ON DELETE CASCADE,
    step_index INTEGER NOT NULL,
    step_type TEXT NOT NULL CHECK (step_type IN (
        'load_context', 'llm_call', 'tool_exec', 'expert_subagent', 'commit_message', 'compact_memory'
    )),
    status TEXT NOT NULL CHECK (status IN ('running', 'succeeded', 'failed')),
    provider TEXT,
    model_id TEXT,
    attempt_count INTEGER NOT NULL DEFAULT 1,
    payload_json TEXT,
    error_code TEXT,
    created_at INTEGER NOT NULL,
    finished_at INTEGER,
    UNIQUE (run_id, step_index)
);

-- 14. Immutable Clinical Memory Card Versions (compaction rollback per docs/04-ai-harness.md Section 6.3)
CREATE TABLE ai_memory_card_versions (
    id TEXT PRIMARY KEY,
    thread_id TEXT NOT NULL REFERENCES ai_threads(id) ON DELETE CASCADE,
    card_version INTEGER NOT NULL,
    compacted_through_seq INTEGER NOT NULL,
    card_json TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (thread_id, card_version)
);

-- 15. Anonymized AI Traces (observability per docs/05-evals-and-observability.md Section 5.2)
CREATE TABLE ai_traces (
    trace_id TEXT PRIMARY KEY,
    run_id TEXT NOT NULL,
    user_hash TEXT NOT NULL,
    plant_hash TEXT NOT NULL,
    locale TEXT NOT NULL CHECK (locale IN ('EN', 'PL')),
    provider TEXT NOT NULL CHECK (provider IN ('gemini', 'openai')),
    model_id TEXT NOT NULL,
    model_tier TEXT NOT NULL CHECK (model_tier IN ('tier1_fast', 'tier2_vision', 'tier3_expert', 'ingestion', 'cron_triage')),
    input_tokens INTEGER NOT NULL,
    cached_input_tokens INTEGER NOT NULL,
    output_tokens INTEGER NOT NULL,
    image_tokens INTEGER NOT NULL DEFAULT 0,
    image_tokens_saved INTEGER NOT NULL DEFAULT 0,
    expert_escalated INTEGER NOT NULL DEFAULT 0,
    web_search_used INTEGER NOT NULL DEFAULT 0,
    tools_called_json TEXT NOT NULL DEFAULT '[]',
    estimated_cost_usd REAL NOT NULL,
    latency_ms INTEGER NOT NULL,
    compaction_triggered INTEGER NOT NULL DEFAULT 0,
    retry_count INTEGER NOT NULL DEFAULT 0,
    failover_used INTEGER NOT NULL DEFAULT 0,
    schema_valid INTEGER NOT NULL,
    error_code TEXT,
    created_at INTEGER NOT NULL
);

-- Canonical Indexes
CREATE INDEX idx_rooms_user_updated ON rooms(user_id, updated_at);
CREATE INDEX idx_plants_user_room ON plants(user_id, room_id, updated_at);
CREATE INDEX idx_photos_user_plant ON photos(user_id, plant_id, captured_at DESC);
CREATE INDEX idx_photos_user_sha256 ON photos(user_id, sha256);
CREATE INDEX idx_care_actions_plant_time ON care_actions(plant_id, performed_at DESC);
CREATE INDEX idx_care_actions_user_updated ON care_actions(user_id, updated_at);
CREATE UNIQUE INDEX idx_ai_threads_room_scope ON ai_threads(user_id, room_id) WHERE plant_id IS NULL AND room_id IS NOT NULL;
CREATE INDEX idx_ai_messages_thread_seq ON ai_messages(thread_id, seq DESC);
CREATE UNIQUE INDEX idx_ai_runs_idempotency ON ai_runs(user_id, idempotency_key);
CREATE INDEX idx_ai_runs_user_day ON ai_runs(user_id, created_at DESC);
CREATE INDEX idx_ai_runs_created_at ON ai_runs(created_at DESC);
CREATE INDEX idx_proactive_jobs_due ON proactive_jobs(status, due_at);
CREATE INDEX idx_proactive_jobs_user_sent ON proactive_jobs(user_id, status, updated_at);
CREATE INDEX idx_tool_audit_user ON tool_audit_log(user_id, created_at DESC);
CREATE INDEX idx_device_push_tokens_user ON device_push_tokens(user_id, revoked_at);
CREATE INDEX idx_ai_traces_created_at ON ai_traces(created_at);
CREATE INDEX idx_ai_traces_user_tier_time ON ai_traces(user_hash, model_tier, created_at DESC);
