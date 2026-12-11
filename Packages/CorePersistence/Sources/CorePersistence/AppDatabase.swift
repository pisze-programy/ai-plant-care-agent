import CoreDomain
import Foundation
import GRDB

/// Export snapshot for consumer "Export Plant Journal" (JSON).
public struct PlantJournalExportPayload: Codable, Equatable, Sendable {
    public var exportedAtUTC: String
    public var rooms: [RoomRecord]
    public var plants: [PlantRecord]
    public var careActions: [CareActionRecord]
    public var upcomingChecks: [ProactiveJobRecord]

    enum CodingKeys: String, CodingKey {
        case exportedAtUTC = "exported_at_utc"
        case rooms
        case plants
        case careActions = "care_actions"
        case upcomingChecks = "upcoming_checks"
    }
}

/// GRDB 7 SQLite database engine in WAL mode with `PRAGMA foreign_keys = ON`.
public final class AppDatabase: Sendable {
    public let dbWriter: any DatabaseWriter

    public init(_ dbWriter: any DatabaseWriter) throws {
        self.dbWriter = dbWriter
        try AppDatabaseMigrations.migrator.migrate(dbWriter)
    }

    /// Deterministic in-memory SQLite database for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        return try AppDatabase(queue)
    }

    /// File-backed SQLite WAL database pool.
    public static func onDisk(path: String) throws -> AppDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON;")
            try db.execute(sql: "PRAGMA journal_mode = WAL;")
            try db.execute(sql: "PRAGMA synchronous = NORMAL;")
        }
        let parentURL = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: path, configuration: config)
        return try AppDatabase(pool)
    }

    /// Opens the shared App Group SQLite database, falling back to Application Support if unavailable.
    public static func appGroupDatabase() throws -> AppDatabase {
        let baseURL: URL
        if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName
        ) {
            baseURL = groupURL.appendingPathComponent("Database", isDirectory: true)
        } else if let supportURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            baseURL = supportURL.appendingPathComponent("Savia", isDirectory: true)
        } else {
            return try .inMemory()
        }
        let dbURL = baseURL.appendingPathComponent(AppGroupConstants.databaseFileName)
        return try onDisk(path: dbURL.path)
    }

    // MARK: - Users

    public func upsertUser(_ user: UserRecord) async throws {
        try await dbWriter.write { db in
            try user.save(db)
        }
    }

    public func fetchPrimaryUser() async throws -> UserRecord? {
        try await dbWriter.read { db in
            try UserRecord.fetchOne(db)
        }
    }

    // MARK: - Rooms

    public func upsertRoom(_ room: RoomRecord) async throws {
        try await dbWriter.write { db in
            try room.save(db)
        }
    }

    public func fetchActiveRooms() async throws -> [RoomRecord] {
        try await dbWriter.read { db in
            try RoomRecord
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
        }
    }

    public func observeActiveRooms() -> AsyncThrowingStream<[RoomRecord], Error> {
        let observation = ValueObservation.tracking { db in
            try RoomRecord
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
        }
        return makeStream(from: observation)
    }

    // MARK: - Plants

    public func upsertPlant(_ plant: PlantRecord) async throws {
        try await dbWriter.write { db in
            try plant.save(db)
        }
    }

    public func fetchActivePlants(roomId: String? = nil) async throws -> [PlantRecord] {
        try await dbWriter.read { db in
            var query = PlantRecord.filter(Column("deleted_at") == nil)
            if let roomId {
                query = query.filter(Column("room_id") == roomId)
            }
            return try query.order(Column("created_at").asc).fetchAll(db)
        }
    }

    public func fetchPlant(id: String) async throws -> PlantRecord? {
        try await dbWriter.read { db in
            try PlantRecord.fetchOne(db, key: id)
        }
    }

    public func observeActivePlants(roomId: String? = nil) -> AsyncThrowingStream<[PlantRecord], Error> {
        let observation = ValueObservation.tracking { db in
            var query = PlantRecord.filter(Column("deleted_at") == nil)
            if let roomId {
                query = query.filter(Column("room_id") == roomId)
            }
            return try query.order(Column("created_at").asc).fetchAll(db)
        }
        return makeStream(from: observation)
    }

    // MARK: - Photos

    public func upsertPhoto(_ photo: PhotoRecord) async throws {
        try await dbWriter.write { db in
            try photo.save(db)
        }
    }

    public func fetchPhotos(plantId: String) async throws -> [PhotoRecord] {
        try await dbWriter.read { db in
            try PhotoRecord
                .filter(Column("plant_id") == plantId && Column("deleted_at") == nil)
                .order(Column("captured_at").desc)
                .fetchAll(db)
        }
    }

    // MARK: - Care Actions

    public func upsertCareAction(_ action: CareActionRecord) async throws {
        try await dbWriter.write { db in
            try action.save(db)
        }
    }

    public func fetchCareActions(
        plantId: String? = nil,
        roomId: String? = nil,
        limit: Int = 50
    ) async throws -> [CareActionRecord] {
        try await dbWriter.read { db in
            var query = CareActionRecord.filter(Column("reverted_at") == nil)
            if let plantId {
                query = query.filter(Column("plant_id") == plantId)
            }
            if let roomId {
                query = query.filter(Column("room_id") == roomId)
            }
            return try query
                .order(Column("performed_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    // MARK: - AI Threads, Messages, Runs, Proactive Jobs, Audit, Push, Deletion

    public func upsertThread(_ thread: AIThreadRecord) async throws {
        try await dbWriter.write { db in
            try thread.save(db)
        }
    }

    public func fetchThread(plantId: String) async throws -> AIThreadRecord? {
        try await dbWriter.read { db in
            try AIThreadRecord.filter(Column("plant_id") == plantId).fetchOne(db)
        }
    }

    public func fetchRoomThread(roomId: String) async throws -> AIThreadRecord? {
        try await dbWriter.read { db in
            try AIThreadRecord
                .filter(Column("room_id") == roomId && Column("plant_id") == nil)
                .fetchOne(db)
        }
    }

    public func upsertMessage(_ message: AIMessageRecord) async throws {
        try await dbWriter.write { db in
            try message.save(db)
        }
    }

    public func fetchMessages(threadId: String, limit: Int = 100) async throws -> [AIMessageRecord] {
        try await dbWriter.read { db in
            try AIMessageRecord
                .filter(Column("thread_id") == threadId)
                .order(Column("seq").asc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    public func upsertRun(_ run: AIRunRecord) async throws {
        try await dbWriter.write { db in
            try run.save(db)
        }
    }

    public func upsertProactiveJob(_ job: ProactiveJobRecord) async throws {
        try await dbWriter.write { db in
            try job.save(db)
        }
    }

    public func fetchUpcomingProactiveJobs(roomId: String? = nil) async throws -> [ProactiveJobRecord] {
        try await dbWriter.read { db in
            var query = ProactiveJobRecord.filter(Column("status") == ProactiveJobStatus.pending.rawValue)
            if let roomId {
                query = query.filter(Column("room_id") == roomId)
            }
            return try query.order(Column("due_at").asc).fetchAll(db)
        }
    }

    /// Marks pending `water_check` proactive jobs for `plantId` as `completed` (Smart Silence).
    public func completePendingWaterChecks(
        plantId: String,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: """
                UPDATE proactive_jobs
                SET status = 'completed', updated_at = ?
                WHERE plant_id = ? AND job_type = 'water_check' AND status = 'pending'
                """,
                arguments: [updatedAt, plantId]
            )
        }
    }

    /// Marks a logged local `care_actions` row as reverted so Care Journal & exports reflect removal.
    public func markCareActionReverted(actionId: String, revertedAt: Int64) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: """
                UPDATE care_actions
                SET reverted_at = ?, updated_at = ?
                WHERE id = ?
                """,
                arguments: [revertedAt, revertedAt, actionId]
            )
        }
    }

    public func upsertToolAudit(_ audit: ToolAuditRecord) async throws {
        try await dbWriter.write { db in
            try audit.save(db)
        }
    }

    public func upsertDevicePushToken(_ token: DevicePushTokenRecord) async throws {
        try await dbWriter.write { db in
            try token.save(db)
        }
    }

    public func upsertDeletionJob(_ job: DeletionJobRecord) async throws {
        try await dbWriter.write { db in
            try job.save(db)
        }
    }

    // MARK: - Offline Queue

    public func enqueueOfflineItem(_ item: OfflineQueueItem) async throws {
        try await dbWriter.write { db in
            try item.insert(db, onConflict: .ignore)
        }
    }

    public func fetchPendingOfflineItems() async throws -> [OfflineQueueItem] {
        try await dbWriter.read { db in
            try OfflineQueueItem
                .order(Column("created_at").asc)
                .fetchAll(db)
        }
    }

    public func removeOfflineItems(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await dbWriter.write { db in
            _ = try OfflineQueueItem.deleteAll(db, keys: ids)
        }
    }

    public func recordOfflineItemFailure(id: String, errorMessage: String) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: """
                UPDATE offline_sync_queue
                SET retry_count = retry_count + 1, last_error = ?
                WHERE id = ?
                """,
                arguments: [errorMessage, id]
            )
        }
    }

    private func makeStream<T: Sendable>(
        from observation: ValueObservation<ValueReducers.Fetch<T>>
    ) -> AsyncThrowingStream<T, Error> {
        let writer = dbWriter
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await value in observation.values(in: writer) {
                        continuation.yield(value)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
