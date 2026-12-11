import CoreDomain
import Foundation
import GRDB

extension UserRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "users"
}

extension RoomRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "rooms"
}

extension PlantRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "plants"
}

extension PhotoRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "photos"
}

extension CareActionRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "care_actions"
}

extension AIThreadRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "ai_threads"
}

extension AIMessageRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "ai_messages"
}

extension AIRunRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "ai_runs"
}

extension ProactiveJobRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "proactive_jobs"
}

extension ToolAuditRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "tool_audit_log"
}

extension DevicePushTokenRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "device_push_tokens"
}

extension DeletionJobRecord: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "deletion_jobs"
}

extension OfflineQueueItem: TableRecord, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "offline_sync_queue"
}
