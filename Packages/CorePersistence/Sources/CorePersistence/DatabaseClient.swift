import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation

/// TCA / swift-dependencies interface for all local SQLite persistence operations.
@DependencyClient
public struct DatabaseClient: Sendable {
    public var upsertUser: @Sendable (UserRecord) async throws -> Void
    public var fetchPrimaryUser: @Sendable () async throws -> UserRecord?

    public var upsertRoom: @Sendable (RoomRecord) async throws -> Void
    public var fetchActiveRooms: @Sendable () async throws -> [RoomRecord]
    public var observeActiveRooms: @Sendable () -> AsyncThrowingStream<[RoomRecord], Error> = {
        AsyncThrowingStream { $0.finish() }
    }

    public var upsertPlant: @Sendable (PlantRecord) async throws -> Void
    public var fetchActivePlants: @Sendable (_ roomId: String?) async throws -> [PlantRecord]
    public var fetchPlant: @Sendable (_ id: String) async throws -> PlantRecord?
    public var observeActivePlants: @Sendable (_ roomId: String?) -> AsyncThrowingStream<[PlantRecord], Error> = { _ in
        AsyncThrowingStream { $0.finish() }
    }

    public var upsertPhoto: @Sendable (PhotoRecord) async throws -> Void
    public var fetchPhotos: @Sendable (_ plantId: String) async throws -> [PhotoRecord]

    public var upsertCareAction: @Sendable (CareActionRecord) async throws -> Void
    public var fetchCareActions: @Sendable (
        _ plantId: String?, _ roomId: String?, _ limit: Int
    ) async throws -> [CareActionRecord]

    public var upsertThread: @Sendable (AIThreadRecord) async throws -> Void
    public var fetchThread: @Sendable (_ plantId: String) async throws -> AIThreadRecord?
    public var fetchRoomThread: @Sendable (_ roomId: String) async throws -> AIThreadRecord? = { _ in nil }

    public var upsertMessage: @Sendable (AIMessageRecord) async throws -> Void
    public var fetchMessages: @Sendable (_ threadId: String, _ limit: Int) async throws -> [AIMessageRecord]

    public var upsertRun: @Sendable (AIRunRecord) async throws -> Void

    public var upsertProactiveJob: @Sendable (ProactiveJobRecord) async throws -> Void
    public var fetchUpcomingProactiveJobs: @Sendable (_ roomId: String?) async throws -> [ProactiveJobRecord]
    public var completePendingWaterChecks: @Sendable (_ plantId: String) async throws -> Void = { _ in }
    public var markCareActionReverted: @Sendable (_ actionId: String, _ revertedAt: Int64) async throws -> Void = { _, _ in }

    public var upsertToolAudit: @Sendable (ToolAuditRecord) async throws -> Void
    public var upsertDevicePushToken: @Sendable (DevicePushTokenRecord) async throws -> Void
    public var upsertDeletionJob: @Sendable (DeletionJobRecord) async throws -> Void

    public var enqueueOfflineItem: @Sendable (OfflineQueueItem) async throws -> Void
    public var fetchPendingOfflineItems: @Sendable () async throws -> [OfflineQueueItem]
    public var removeOfflineItems: @Sendable (_ ids: [String]) async throws -> Void
    public var recordOfflineItemFailure: @Sendable (_ id: String, _ errorMessage: String) async throws -> Void

    public var exportPlantJournalJSON: @Sendable () async throws -> Data
    public var exportPlantJournalCSV: @Sendable () async throws -> Data
    public var eraseAllLocalData: @Sendable () async throws -> Void
}

extension DatabaseClient {
    public static func live(database: AppDatabase) -> DatabaseClient {
        DatabaseClient(
            upsertUser: { try await database.upsertUser($0) },
            fetchPrimaryUser: { try await database.fetchPrimaryUser() },
            upsertRoom: { try await database.upsertRoom($0) },
            fetchActiveRooms: { try await database.fetchActiveRooms() },
            observeActiveRooms: { database.observeActiveRooms() },
            upsertPlant: { try await database.upsertPlant($0) },
            fetchActivePlants: { try await database.fetchActivePlants(roomId: $0) },
            fetchPlant: { try await database.fetchPlant(id: $0) },
            observeActivePlants: { database.observeActivePlants(roomId: $0) },
            upsertPhoto: { try await database.upsertPhoto($0) },
            fetchPhotos: { try await database.fetchPhotos(plantId: $0) },
            upsertCareAction: { try await database.upsertCareAction($0) },
            fetchCareActions: { try await database.fetchCareActions(plantId: $0, roomId: $1, limit: $2) },
            upsertThread: { try await database.upsertThread($0) },
            fetchThread: { try await database.fetchThread(plantId: $0) },
            fetchRoomThread: { try await database.fetchRoomThread(roomId: $0) },
            upsertMessage: { try await database.upsertMessage($0) },
            fetchMessages: { try await database.fetchMessages(threadId: $0, limit: $1) },
            upsertRun: { try await database.upsertRun($0) },
            upsertProactiveJob: { try await database.upsertProactiveJob($0) },
            fetchUpcomingProactiveJobs: { try await database.fetchUpcomingProactiveJobs(roomId: $0) },
            completePendingWaterChecks: { try await database.completePendingWaterChecks(plantId: $0) },
            markCareActionReverted: { try await database.markCareActionReverted(actionId: $0, revertedAt: $1) },
            upsertToolAudit: { try await database.upsertToolAudit($0) },
            upsertDevicePushToken: { try await database.upsertDevicePushToken($0) },
            upsertDeletionJob: { try await database.upsertDeletionJob($0) },
            enqueueOfflineItem: { try await database.enqueueOfflineItem($0) },
            fetchPendingOfflineItems: { try await database.fetchPendingOfflineItems() },
            removeOfflineItems: { try await database.removeOfflineItems(ids: $0) },
            recordOfflineItemFailure: { try await database.recordOfflineItemFailure(id: $0, errorMessage: $1) },
            exportPlantJournalJSON: { try await database.exportPlantJournalJSON() },
            exportPlantJournalCSV: { try await database.exportPlantJournalCSV() },
            eraseAllLocalData: { try await database.eraseAllLocalData() }
        )
    }

    /// Creates a fresh in-memory `DatabaseClient` for isolated tests and previews.
    public static func inMemory() throws -> DatabaseClient {
        let database = try AppDatabase.inMemory()
        return .live(database: database)
    }
}

extension DatabaseClient: DependencyKey {
    public static var liveValue: DatabaseClient {
        do {
            return .live(database: try AppDatabase.appGroupDatabase())
        } catch {
            let emptyRoomsStream: @Sendable () -> AsyncThrowingStream<[RoomRecord], Error> = {
                AsyncThrowingStream { $0.finish(throwing: SaviaError.persistenceFailure(reason: "Database unavailable")) }
            }
            let emptyPlantsStream: @Sendable (String?) -> AsyncThrowingStream<[PlantRecord], Error> = { _ in
                AsyncThrowingStream { $0.finish(throwing: SaviaError.persistenceFailure(reason: "Database unavailable")) }
            }
            return DatabaseClient(
                upsertUser: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchPrimaryUser: { throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertRoom: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchActiveRooms: { throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                observeActiveRooms: emptyRoomsStream,
                upsertPlant: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchActivePlants: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchPlant: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                observeActivePlants: emptyPlantsStream,
                upsertPhoto: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchPhotos: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertCareAction: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchCareActions: { _, _, _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertThread: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchThread: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchRoomThread: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertMessage: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchMessages: { _, _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertRun: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertProactiveJob: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchUpcomingProactiveJobs: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                completePendingWaterChecks: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                markCareActionReverted: { _, _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertToolAudit: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertDevicePushToken: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                upsertDeletionJob: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                enqueueOfflineItem: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                fetchPendingOfflineItems: { throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                removeOfflineItems: { _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                recordOfflineItemFailure: { _, _ in throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                exportPlantJournalJSON: { throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                exportPlantJournalCSV: { throw SaviaError.persistenceFailure(reason: "Database unavailable") },
                eraseAllLocalData: { throw SaviaError.persistenceFailure(reason: "Database unavailable") }
            )
        }
    }

    public static var previewValue: DatabaseClient {
        (try? .inMemory()) ?? DatabaseClient()
    }
}

extension DependencyValues {
    public var databaseClient: DatabaseClient {
        get { self[DatabaseClient.self] }
        set { self[DatabaseClient.self] = newValue }
    }
}
