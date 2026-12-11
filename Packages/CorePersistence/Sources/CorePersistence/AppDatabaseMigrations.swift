import CoreDomain
import Foundation
import GRDB

/// Versioned GRDB 7 migrations mirroring all 12 canonical D1 tables plus `offline_sync_queue`.
public enum AppDatabaseMigrations {
    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = false
        #endif

        migrator.registerMigration("v1_canonical_12_tables") { db in
            try createUsersAndRoomsTables(in: db)
            try createPlantsPhotosAndCareTables(in: db)
            try createAIAndJobTables(in: db)
            try createAuditPushAndDeletionTables(in: db)
            try createCanonicalIndexes(in: db)
        }

        migrator.registerMigration("v2_offline_sync_queue") { db in
            try db.execute(sql: """
                CREATE TABLE offline_sync_queue (
                    id TEXT PRIMARY KEY,
                    kind TEXT NOT NULL CHECK (
                        kind IN ('care_action', 'photo_upload', 'preferences_patch', 'undo_action')
                    ),
                    payload_json TEXT NOT NULL,
                    idempotency_key TEXT NOT NULL UNIQUE,
                    created_at INTEGER NOT NULL,
                    retry_count INTEGER NOT NULL DEFAULT 0,
                    last_error TEXT
                );
                CREATE INDEX idx_offline_sync_queue_created
                    ON offline_sync_queue(created_at ASC);
                """)
        }

        migrator.registerMigration("v3_room_scoped_ai_threads", foreignKeyChecks: .deferred) { db in
            try db.execute(sql: """
                CREATE TABLE ai_threads_v3 (
                    id TEXT PRIMARY KEY,
                    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    plant_id TEXT UNIQUE REFERENCES plants(id) ON DELETE CASCADE,
                    room_id TEXT REFERENCES rooms(id) ON DELETE CASCADE,
                    clinical_memory_json TEXT NOT NULL DEFAULT '{}',
                    active_card_version INTEGER NOT NULL DEFAULT 0,
                    last_compacted_seq INTEGER NOT NULL DEFAULT 0,
                    updated_at INTEGER NOT NULL
                );
                INSERT INTO ai_threads_v3 (
                    id, user_id, plant_id, room_id, clinical_memory_json,
                    active_card_version, last_compacted_seq, updated_at
                )
                SELECT
                    id, user_id, plant_id, NULL, clinical_memory_json,
                    active_card_version, last_compacted_seq, updated_at
                FROM ai_threads;
                DROP TABLE ai_threads;
                ALTER TABLE ai_threads_v3 RENAME TO ai_threads;
                CREATE UNIQUE INDEX idx_ai_threads_room_scope
                    ON ai_threads(user_id, room_id)
                    WHERE plant_id IS NULL AND room_id IS NOT NULL;
                """)
        }

        return migrator
    }

    private static func createUsersAndRoomsTables(in db: Database) throws {
        try db.execute(sql: """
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
            """)
    }

    private static func createPlantsPhotosAndCareTables(in db: Database) throws {
        try db.execute(sql: """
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
                health_status TEXT NOT NULL DEFAULT 'healthy' CHECK (
                    health_status IN ('healthy', 'watch', 'action_needed', 'urgent')
                ),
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
                kind TEXT NOT NULL CHECK (
                    kind IN ('plant_timeline', 'room_placement', 'onboarding', 'chat_attachment')
                ),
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
                action_type TEXT NOT NULL CHECK (
                    action_type IN (
                        'water', 'soil_check', 'mist', 'fertilize',
                        'repot', 'prune', 'move', 'observe', 'custom'
                    )
                ),
                amount_ml INTEGER,
                summary_1line TEXT NOT NULL,
                details_json TEXT NOT NULL DEFAULT '{}',
                photo_id TEXT REFERENCES photos(id) ON DELETE SET NULL,
                source TEXT NOT NULL CHECK (
                    source IN ('chat_chip', 'agent_tool', 'notification_action')
                ),
                performed_at INTEGER NOT NULL,
                reverted_at INTEGER,
                updated_at INTEGER NOT NULL
            );
            """)
    }

    private static func createAIAndJobTables(in db: Database) throws {
        try db.execute(sql: """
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
                state TEXT NOT NULL CHECK (
                    state IN (
                        'queued', 'context_loaded', 'executing_tools',
                        'escalated_expert', 'completed', 'failed'
                    )
                ),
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
                job_type TEXT NOT NULL CHECK (
                    job_type IN ('water_check', 'soil_followup', 'photo_followup', 'care_reminder')
                ),
                due_at INTEGER NOT NULL,
                suggested_action_json TEXT NOT NULL DEFAULT '{}',
                prompt_goal TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending' CHECK (
                    status IN (
                        'pending', 'processing', 'sent', 'completed',
                        'snoozed', 'cancelled', 'dead_letter'
                    )
                ),
                retry_count INTEGER NOT NULL DEFAULT 0,
                locked_at INTEGER,
                last_error TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            );
            """)
    }

    private static func createAuditPushAndDeletionTables(in db: Database) throws {
        try db.execute(sql: """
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
                apns_env TEXT NOT NULL DEFAULT 'production' CHECK (
                    apns_env IN ('production', 'sandbox')
                ),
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
            """)
    }

    private static func createCanonicalIndexes(in db: Database) throws {
        try db.execute(sql: """
            CREATE INDEX idx_plants_user_room ON plants(user_id, room_id, updated_at);
            CREATE INDEX idx_photos_user_plant ON photos(user_id, plant_id, captured_at DESC);
            CREATE INDEX idx_care_actions_plant_time ON care_actions(plant_id, performed_at DESC);
            CREATE INDEX idx_ai_messages_thread_seq ON ai_messages(thread_id, seq DESC);
            CREATE INDEX idx_ai_runs_user_day ON ai_runs(user_id, created_at DESC);
            CREATE INDEX idx_ai_runs_created_at ON ai_runs(created_at DESC);
            CREATE INDEX idx_proactive_jobs_due ON proactive_jobs(status, due_at);
            CREATE INDEX idx_tool_audit_user ON tool_audit_log(user_id, created_at DESC);
            """)
    }
}
