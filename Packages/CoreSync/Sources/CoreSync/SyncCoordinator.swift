import CoreDomain
import CorePersistence
import Foundation

/// Replays queued offline mutations via `POST /v1/sync/push` and merges remote deltas via `GET /v1/sync/pull`.
public struct SyncCoordinator: Sendable {
    private let apiClient: APIClient
    private let databaseClient: DatabaseClient

    public init(apiClient: APIClient, databaseClient: DatabaseClient) {
        self.apiClient = apiClient
        self.databaseClient = databaseClient
    }

    /// Flushes all pending offline queue items and removes those accepted by the server.
    @discardableResult
    public func flushOfflineQueue() async throws -> Int {
        let pending = try await databaseClient.fetchPendingOfflineItems()
        guard !pending.isEmpty else { return 0 }

        do {
            let response = try await apiClient.pushSync(SyncPushRequest(items: pending))
            try await databaseClient.removeOfflineItems(response.acceptedIds)
            return response.acceptedIds.count
        } catch {
            for item in pending {
                try? await databaseClient.recordOfflineItemFailure(
                    item.id,
                    String(describing: error)
                )
            }
            throw error
        }
    }

    /// Pulls server updates since `cursor` and persists them into the local SQLite mirror.
    @discardableResult
    public func pullDeltas(since cursor: Int64) async throws -> Int64 {
        let delta = try await apiClient.pullSync(cursor)
        for room in delta.rooms {
            try await databaseClient.upsertRoom(room)
        }
        for plant in delta.plants {
            try await databaseClient.upsertPlant(plant)
        }
        for action in delta.careActions {
            try await databaseClient.upsertCareAction(action)
        }
        for job in delta.proactiveJobs {
            try await databaseClient.upsertProactiveJob(job)
        }
        return delta.cursor
    }
}
