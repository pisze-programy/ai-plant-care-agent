import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import OSLog
import SaviaMedia
import Sharing

@Reducer
public struct RoomsFeedFeature: Sendable {
    private static let logger = Logger(subsystem: "com.piszeprogramy.savia", category: "RoomsFeed")

    @ObservableState
    public struct State: Equatable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var rooms: [RoomRecord] = []
        public var plants: [PlantRecord] = []
        public var thumbnailsByPhotoId: [String: Data] = [:]
        public var pendingOfflineCount: Int = 0
        public var isLoading: Bool = false
        public var wateringPlantIds: Set<String> = []
        public var calmNotice: String?
        public var currentDate: Date = Date(timeIntervalSince1970: 1_765_441_800)

        public init(
            rooms: [RoomRecord] = [],
            plants: [PlantRecord] = [],
            pendingOfflineCount: Int = 0,
            isLoading: Bool = false,
            currentDate: Date = Date(timeIntervalSince1970: 1_765_441_800)
        ) {
            self.rooms = rooms
            self.plants = plants
            self.pendingOfflineCount = pendingOfflineCount
            self.isLoading = isLoading
            self.currentDate = currentDate
        }

        public var isEmpty: Bool {
            plants.isEmpty && !isLoading
        }

        /// Plants genuinely needing attention today (water due, soil check, or recovering/watch).
        public var duePlants: [PlantRecord] {
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return plants
                .filter { plant in
                    if let pausedUntil = plant.pausedUntil, pausedUntil > nowMs {
                        return false
                    }
                    if plant.healthStatus != .healthy {
                        return true
                    }
                    if let nextCheck = plant.nextCheckAt, nextCheck <= nowMs {
                        return true
                    }
                    return false
                }
                .sorted { lhs, rhs in
                    statusSortRank(lhs.healthStatus) < statusSortRank(rhs.healthStatus)
                }
        }

        /// Safe-to-water due plants shown in the primary "needs water today" card.
        public var waterDuePlants: [PlantRecord] {
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return duePlants.filter { $0.canQuickWater(nowMs: nowMs) }
        }

        /// Recovering or watched plants shown in the separate calm "Keeping an eye on" section.
        public var watchingDuePlants: [PlantRecord] {
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return duePlants.filter { !$0.canQuickWater(nowMs: nowMs) }
        }

        public var duePlantIds: Set<String> {
            Set(duePlants.map(\.id))
        }

        public func plants(inRoomId roomId: String) -> [PlantRecord] {
            plants.filter { $0.roomId == roomId && $0.deletedAt == nil }
        }

        /// Plants in the room that are NOT already shown in Today or Keeping an eye on.
        public func nonDuePlants(inRoomId roomId: String) -> [PlantRecord] {
            let dueIds = duePlantIds
            return plants(inRoomId: roomId).filter { !dueIds.contains($0.id) }
        }

        /// Plants in the room currently surfaced above in Today / Keeping an eye on.
        public func duePlants(inRoomId roomId: String) -> [PlantRecord] {
            let dueIds = duePlantIds
            return plants(inRoomId: roomId).filter { dueIds.contains($0.id) }
        }

        public func roomName(for roomId: String?) -> String {
            let strings = SaviaStrings(language)
            guard let roomId,
                  let room = rooms.first(where: { $0.id == roomId }) else {
                return strings.homeTitle
            }
            return strings.localizedRoomName(room.name)
        }

        private func statusSortRank(_ status: PlantHealthStatus) -> Int {
            switch status {
            case .actionNeeded: return 0
            case .urgent: return 1
            case .watch: return 2
            case .healthy: return 3
            }
        }
    }

    public enum Action: Equatable, Sendable {
        case onAppear
        case refresh
        case feedLoaded(
            rooms: [RoomRecord],
            plants: [PlantRecord],
            pendingOfflineCount: Int,
            now: Date,
            thumbnails: [String: Data]
        )
        case loadDemoCollectionTapped
        case demoCollectionSeeded(errorMessage: String?)
        case waterPlantTapped(PlantRecord)
        case waterPlantCompleted(
            plantId: String,
            updatedPlant: PlantRecord?,
            queuedOffline: Bool,
            persistenceError: String?
        )
        case dismissNotice
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case openCamera
            case openChat
            case openPlantDetail(PlantRecord)
            case openPlantChat(PlantRecord)
            case openRoomJournal(RoomRecord)
        }
    }

    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.mediaClient) var mediaClient
    @Dependency(\.widgetClient) var widgetClient
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.isLoading = true
                return loadFeedEffect(shouldSyncCloud: false)

            case .refresh:
                state.isLoading = true
                return loadFeedEffect(shouldSyncCloud: true)

            case let .feedLoaded(rooms, plants, offlineCount, loadedAt, thumbnails):
                state.isLoading = false
                state.rooms = rooms
                state.plants = plants
                state.pendingOfflineCount = offlineCount
                state.currentDate = loadedAt
                state.thumbnailsByPhotoId = thumbnails
                let snapshot = makeWidgetSnapshot(state: state)
                return .run { _ in
                    await widgetClient.updateSnapshot(snapshot)
                }

            case .loadDemoCollectionTapped:
                state.isLoading = true
                let nowMs = Int64(now.timeIntervalSince1970 * 1000)
                let language = state.language
                let unit = state.unit
                let errorFallback = SaviaStrings(language).persistenceSaveError
                return .run { send in
                    do {
                        let user = MockBotanicalSeed.makeDefaultUser(nowMs: nowMs, language: language, unit: unit)
                        try await databaseClient.upsertUser(user)
                        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs, language: language) {
                            try await databaseClient.upsertRoom(room)
                        }
                        for plant in MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs, language: language, unit: unit) {
                            try await databaseClient.upsertPlant(plant)
                        }
                        for action in MockBotanicalSeed.makeDefaultCareActions(nowMs: nowMs, language: language, unit: unit) {
                            try await databaseClient.upsertCareAction(action)
                        }
                        for job in MockBotanicalSeed.makeDefaultProactiveJobs(nowMs: nowMs, language: language) {
                            try await databaseClient.upsertProactiveJob(job)
                        }
                        await send(.demoCollectionSeeded(errorMessage: nil))
                    } catch {
                        Self.logger.error("Demo seed persistence failed: \(error.localizedDescription)")
                        await send(.demoCollectionSeeded(errorMessage: errorFallback))
                    }
                }

            case let .demoCollectionSeeded(errorMessage):
                if let errorMessage {
                    state.isLoading = false
                    state.calmNotice = errorMessage
                    return .none
                }
                return loadFeedEffect(shouldSyncCloud: false)

            case let .waterPlantTapped(plant):
                let currentNow = now
                let nowMs = Int64(currentNow.timeIntervalSince1970 * 1000)
                guard plant.canQuickWater(nowMs: nowMs), let amountMl = plant.careProfile?.waterVolumeMl else {
                    return .send(.delegate(.openPlantChat(plant)))
                }
                guard !state.wateringPlantIds.contains(plant.id) else { return .none }
                state.wateringPlantIds.insert(plant.id)
                return waterPlantEffect(plant: plant, amountMl: amountMl, nowMs: nowMs, state: state)

            case let .waterPlantCompleted(plantId, updatedPlant, queuedOffline, persistenceError):
                state.wateringPlantIds.remove(plantId)
                if let updatedPlant,
                   let idx = state.plants.firstIndex(where: { $0.id == plantId }) {
                    state.plants[idx] = updatedPlant
                }
                if let persistenceError {
                    state.calmNotice = persistenceError
                } else if queuedOffline {
                    state.pendingOfflineCount += 1
                    state.calmNotice = SaviaStrings(state.language).offlineBannerCaption
                }
                let snapshot = makeWidgetSnapshot(state: state)
                return .run { _ in
                    await widgetClient.updateSnapshot(snapshot)
                }

            case .dismissNotice:
                state.calmNotice = nil
                return .none

            case .delegate:
                return .none
            }
        }
    }

    private func waterPlantEffect(
        plant: PlantRecord,
        amountMl: Int,
        nowMs: Int64,
        state: State
    ) -> Effect<Action> {
        let idempotencyKey = "water-\(plant.id)-\(uuid().uuidString)"
        let strings = SaviaStrings(state.language)
        let formatted = state.unit.formatVolume(ml: amountMl, language: state.language)
        let summary = strings.wateredVolume(formatted)
        let errorFallback = strings.persistenceSaveError
        let request = CareActionLogRequest(
            plantId: plant.id,
            roomId: plant.roomId,
            actionType: .water,
            amountMl: amountMl,
            summary1Line: summary,
            source: .chatChip,
            performedAt: nowMs,
            idempotencyKey: idempotencyKey
        )
        return .run { send in
            do {
                let response = try await apiClient.logCareAction(request)
                let nextPlant = response.updatedPlant ?? Self.optimisticallyWatered(plant, nowMs: nowMs)
                do {
                    try await databaseClient.upsertCareAction(response.careAction)
                    try await databaseClient.completePendingWaterChecks(plant.id)
                    try await databaseClient.upsertPlant(nextPlant)
                    await send(
                        .waterPlantCompleted(
                            plantId: plant.id,
                            updatedPlant: nextPlant,
                            queuedOffline: false,
                            persistenceError: nil
                        )
                    )
                } catch {
                    Self.logger.error("Failed persisting watering action: \(error.localizedDescription)")
                    await send(
                        .waterPlantCompleted(
                            plantId: plant.id,
                            updatedPlant: nextPlant,
                            queuedOffline: false,
                            persistenceError: errorFallback
                        )
                    )
                }
            } catch {
                let localUpdated = Self.optimisticallyWatered(plant, nowMs: nowMs)
                let localAction = CareActionRecord(
                    id: "care-\(uuid().uuidString.lowercased())",
                    userId: plant.userId,
                    plantId: plant.id,
                    roomId: plant.roomId,
                    actionType: .water,
                    amountMl: amountMl,
                    summary1Line: summary,
                    source: .chatChip,
                    performedAt: nowMs,
                    updatedAt: nowMs
                )
                do {
                    try await databaseClient.upsertPlant(localUpdated)
                    try await databaseClient.upsertCareAction(localAction)
                    try await databaseClient.completePendingWaterChecks(plant.id)
                    if let encoded = try? JSONEncoder().encode(request),
                       let json = String(data: encoded, encoding: .utf8) {
                        let item = OfflineQueueItem(
                            id: "offline-\(uuid().uuidString.lowercased())",
                            kind: .careAction,
                            payloadJson: json,
                            idempotencyKey: idempotencyKey,
                            createdAt: nowMs
                        )
                        try await databaseClient.enqueueOfflineItem(item)
                    }
                    await send(
                        .waterPlantCompleted(
                            plantId: plant.id,
                            updatedPlant: localUpdated,
                            queuedOffline: true,
                            persistenceError: nil
                        )
                    )
                } catch {
                    Self.logger.error("Failed offline watering save: \(error.localizedDescription)")
                    await send(
                        .waterPlantCompleted(
                            plantId: plant.id,
                            updatedPlant: nil,
                            queuedOffline: false,
                            persistenceError: errorFallback
                        )
                    )
                }
            }
        }
    }

    private func loadFeedEffect(shouldSyncCloud: Bool) -> Effect<Action> {
        let loadedAt = now
        return .run { send in
            if shouldSyncCloud {
                let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: databaseClient)
                _ = try? await coordinator.flushOfflineQueue()
                let pendingAfterFlush = (try? await databaseClient.fetchPendingOfflineItems()) ?? []
                if pendingAfterFlush.isEmpty, AppEnvironment.load().apiMode == .live {
                    _ = try? await coordinator.pullDeltas(since: 0)
                }
            }
            let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
            let plants = (try? await databaseClient.fetchActivePlants(nil)) ?? []
            let offline = (try? await databaseClient.fetchPendingOfflineItems()) ?? []
            var thumbs: [String: Data] = [:]
            for plant in plants {
                if let photoId = plant.primaryPhotoId,
                   let data = await mediaClient.loadThumbnail(photoId) {
                    thumbs[photoId] = data
                }
            }
            await send(
                .feedLoaded(
                    rooms: rooms,
                    plants: plants,
                    pendingOfflineCount: offline.count,
                    now: loadedAt,
                    thumbnails: thumbs
                )
            )
        }
    }

    private func makeWidgetSnapshot(state: State) -> SaviaWidgetSnapshot {
        let nowMs = Int64(state.currentDate.timeIntervalSince1970 * 1000)
        let items = state.duePlants.prefix(4).map { plant in
            let safeToWater = plant.canQuickWater(nowMs: nowMs)
            return WidgetDuePlantItem(
                id: plant.id,
                nickname: plant.nickname,
                roomName: state.roomName(for: plant.roomId),
                waterVolumeMl: safeToWater ? plant.careProfile?.waterVolumeMl : nil,
                healthStatus: plant.healthStatus,
                canQuickWater: safeToWater
            )
        }
        return SaviaWidgetSnapshot(
            updatedAtMs: nowMs,
            language: state.language,
            unit: state.unit,
            totalPlantCount: state.plants.count,
            duePlants: Array(items)
        )
    }

    /// Returns `true` only when 1-tap watering is botanically safe.
    public static func isSafeToQuickWater(_ plant: PlantRecord, nowMs: Int64? = nil) -> Bool {
        if let nowMs {
            return plant.canQuickWater(nowMs: nowMs)
        }
        return plant.canQuickWater
    }

    private static func optimisticallyWatered(_ plant: PlantRecord, nowMs: Int64) -> PlantRecord {
        var copy = plant
        let days = Int64(plant.careProfile?.baseCheckIntervalDays ?? 9)
        copy.lastWateredAt = nowMs
        copy.nextCheckAt = nowMs + days * 86_400_000
        copy.healthStatus = .healthy
        copy.updatedAt = nowMs
        return copy
    }
}
