import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import OSLog
import SaviaMedia
import Sharing

/// Single bar point inside the Plant Detail watering rhythm Swift Chart.
public struct WateringIntervalPoint: Equatable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let label: String
    public let days: Int
    public let isLatest: Bool

    public init(id: Int, label: String, days: Int, isLatest: Bool) {
        self.id = id
        self.label = label
        self.days = days
        self.isLatest = isLatest
    }
}

@Reducer
public struct PlantDetailFeature: Sendable {
    private static let logger = Logger(subsystem: "com.piszeprogramy.savia", category: "PlantDetail")
    @ObservableState
    public struct State: Equatable, Sendable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var plant: PlantRecord
        public var roomName: String
        public var careActions: [CareActionRecord] = []
        public var wateringIntervals: [WateringIntervalPoint] = []
        public var primaryPhotoData: Data?
        public var thumbnailsByPhotoId: [String: Data] = [:]
        public var currentDate: Date
        public var isShowingAllCareActions: Bool = false
        public var isWatering: Bool = false
        public var justWatered: Bool = false
        public var selectedCareAction: CareActionRecord?
        public var isShowingRemovePlantConfirmation: Bool = false
        public var isLoading: Bool = false
        public var errorNotice: String?

        public init(
            plant: PlantRecord,
            roomName: String = "Living Room",
            careActions: [CareActionRecord] = [],
            primaryPhotoData: Data? = nil,
            currentDate: Date = Date(timeIntervalSince1970: 1_765_441_800)
        ) {
            self.plant = plant
            self.roomName = roomName
            self.careActions = careActions
            self.primaryPhotoData = primaryPhotoData
            self.currentDate = currentDate
            self.wateringIntervals = Self.computeWateringIntervals(
                for: plant,
                careActions: careActions,
                now: currentDate
            )
        }

        public var isResting: Bool {
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return !plant.canQuickWater(nowMs: nowMs) && plant.healthStatus != .healthy
        }

        public var canWaterToday: Bool {
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return plant.canQuickWater(nowMs: nowMs)
        }

        public var daysSinceWatering: Int? {
            guard let lastMs = plant.lastWateredAt else { return nil }
            let nowMs = Int64(currentDate.timeIntervalSince1970 * 1000)
            return max(0, Int((nowMs - lastMs) / 86_400_000))
        }

        public var usualRhythmRange: (min: Int, max: Int) {
            let values = wateringIntervals.map(\.days)
            if let low = values.min(), let high = values.max() {
                return (low, high)
            }
            let base = plant.careProfile?.baseCheckIntervalDays ?? 8
            return (max(1, base - 1), base + 1)
        }

        public var visibleCareActions: [CareActionRecord] {
            if isShowingAllCareActions {
                return careActions
            }
            return Array(careActions.prefix(5))
        }

        public var rememberedNotes: [String] {
            Self.buildRememberedNotes(for: plant, language: language, unit: unit)
        }

        public static func computeWateringIntervals(
            for plant: PlantRecord,
            careActions: [CareActionRecord],
            now: Date
        ) -> [WateringIntervalPoint] {
            let base = max(2, plant.careProfile?.baseCheckIntervalDays ?? 8)
            let waterTimes = careActions
                .filter { $0.actionType == .water && $0.revertedAt == nil }
                .map(\.performedAt)
                .sorted()

            var intervals: [Int] = []
            if waterTimes.count >= 2 {
                for idx in 1 ..< waterTimes.count {
                    let gap = max(1, Int((waterTimes[idx] - waterTimes[idx - 1]) / 86_400_000))
                    intervals.append(gap)
                }
            }

            if intervals.count < 8 {
                let offsets = [0, -1, 1, 0, -1, 1, 0, 0]
                let needed = 8 - intervals.count
                var synthetic: [Int] = []
                for idx in 0 ..< needed {
                    let delta = offsets[idx % offsets.count]
                    synthetic.append(max(2, base + delta))
                }
                if let lastMs = plant.lastWateredAt, intervals.isEmpty {
                    let nowMs = Int64(now.timeIntervalSince1970 * 1000)
                    let elapsed = max(1, Int((nowMs - lastMs) / 86_400_000))
                    let latest = min(max(elapsed, max(2, base - 2)), base + 4)
                    if !synthetic.isEmpty {
                        synthetic[synthetic.count - 1] = latest
                    }
                }
                intervals = synthetic + intervals
            }

            let trimmed = Array(intervals.suffix(8))
            return trimmed.enumerated().map { idx, days in
                WateringIntervalPoint(
                    id: idx,
                    label: "\(idx + 1)",
                    days: days,
                    isLatest: idx == trimmed.count - 1
                )
            }
        }

        public static func buildRememberedNotes(
            for plant: PlantRecord,
            language: AppLanguage,
            unit: MeasurementUnit
        ) -> [String] {
            let strings = SaviaStrings(language)
            guard let profile = plant.careProfile else {
                return [strings.plantMemoryFallback]
            }
            var notes: [String] = []
            if !profile.microclimateNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                notes.append(profile.microclimateNotes)
            }
            let potNote = strings.potAndSoilMemory(
                potMaterial: profile.potMaterial,
                potDiameterCm: profile.potDiameterCm,
                soilMix: profile.soilMix,
                unit: unit
            )
            if !potNote.isEmpty {
                notes.append(potNote)
            }
            let lightText = profile.lightExposure.consumerCaption(in: language)
            notes.append(strings.lightMemoryLine(lightText))
            if let recovery = profile.activeRecoveryPlan, !recovery.issue.isEmpty {
                notes.append(recovery.issue)
            }
            return notes.isEmpty ? [strings.plantMemoryFallback] : notes
        }
    }

    public enum Action: Equatable, Sendable {
        case onAppear
        case detailsLoaded(
            plant: PlantRecord?,
            roomName: String?,
            careActions: [CareActionRecord],
            primaryPhoto: Data?,
            thumbnails: [String: Data],
            loadedAt: Date
        )
        case waterPlantTapped
        case waterPlantCompleted(updatedPlant: PlantRecord?, loggedAction: CareActionRecord?, errorMessage: String?)
        case checkSoilWithSaviaTapped
        case askAboutPlantTapped
        case showAllCareActionsTapped
        case careActionTapped(CareActionRecord)
        case dismissCareActionSheet
        case changeCareActionInChatTapped(CareActionRecord)
        case removeCareActionTapped(CareActionRecord)
        case careActionRemoved(String, errorMessage: String?)
        case removePlantMenuTapped
        case cancelRemovePlantTapped
        case confirmRemovePlantTapped
        case plantRemoved(errorMessage: String?)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case openPlantChat(PlantRecord, prefill: String?)
            case plantDidChange(PlantRecord)
            case plantDeleted(String)
        }
    }

    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.mediaClient) var mediaClient
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.isLoading = true
                return loadDetailsEffect(plant: state.plant, loadedAt: now)

            case let .detailsLoaded(freshPlant, roomName, careActions, primaryPhoto, thumbnails, loadedAt):
                state.isLoading = false
                if let freshPlant {
                    state.plant = freshPlant
                }
                if let roomName, !roomName.isEmpty {
                    state.roomName = roomName
                }
                state.careActions = careActions
                if let primaryPhoto {
                    state.primaryPhotoData = primaryPhoto
                }
                state.thumbnailsByPhotoId = thumbnails
                state.currentDate = loadedAt
                state.wateringIntervals = State.computeWateringIntervals(
                    for: state.plant,
                    careActions: careActions,
                    now: loadedAt
                )
                return .none

            case .waterPlantTapped:
                let nowMs = Int64(now.timeIntervalSince1970 * 1000)
                guard state.plant.canQuickWater(nowMs: nowMs),
                      let amountMl = state.plant.careProfile?.waterVolumeMl,
                      !state.isWatering else {
                    return .send(.delegate(.openPlantChat(state.plant, prefill: nil)))
                }
                return performWateringEffect(state: &state, amountMl: amountMl)

            case let .waterPlantCompleted(updatedPlant, loggedAction, errorMessage):
                state.isWatering = false
                if let errorMessage {
                    state.errorNotice = errorMessage
                    return .none
                }
                state.errorNotice = nil
                state.justWatered = true
                if let updatedPlant {
                    state.plant = updatedPlant
                }
                if let loggedAction {
                    state.careActions.insert(loggedAction, at: 0)
                }
                state.wateringIntervals = State.computeWateringIntervals(
                    for: state.plant,
                    careActions: state.careActions,
                    now: state.currentDate
                )
                return .send(.delegate(.plantDidChange(state.plant)))

            case .checkSoilWithSaviaTapped:
                let prompt = SaviaStrings(state.language).plantDetailSoilCheckPrompt(state.plant.nickname)
                return .send(.delegate(.openPlantChat(state.plant, prefill: prompt)))

            case .askAboutPlantTapped:
                return .send(.delegate(.openPlantChat(state.plant, prefill: nil)))

            case .showAllCareActionsTapped:
                state.isShowingAllCareActions = true
                return .none

            case let .careActionTapped(record):
                state.selectedCareAction = record
                return .none

            case .dismissCareActionSheet:
                state.selectedCareAction = nil
                return .none

            case let .changeCareActionInChatTapped(record):
                state.selectedCareAction = nil
                let prefix = SaviaStrings(state.language).chatAdjustPrefix
                let prefill = "\(prefix)\(record.summary1Line)"
                return .send(.delegate(.openPlantChat(state.plant, prefill: prefill)))

            case let .removeCareActionTapped(record):
                state.selectedCareAction = nil
                let revertedAt = Int64(now.timeIntervalSince1970 * 1000)
                let actionId = record.id
                let errorFallback = SaviaStrings(state.language).persistenceSaveError
                return .run { send in
                    do {
                        try await databaseClient.markCareActionReverted(actionId, revertedAt)
                        await send(.careActionRemoved(actionId, errorMessage: nil))
                    } catch {
                        Self.logger.error("Failed reverting care action: \(error.localizedDescription)")
                        await send(.careActionRemoved(actionId, errorMessage: errorFallback))
                    }
                }

            case let .careActionRemoved(actionId, errorMessage):
                if let errorMessage {
                    state.errorNotice = errorMessage
                    return .none
                }
                state.careActions.removeAll { $0.id == actionId }
                state.wateringIntervals = State.computeWateringIntervals(
                    for: state.plant,
                    careActions: state.careActions,
                    now: state.currentDate
                )
                return .send(.delegate(.plantDidChange(state.plant)))

            case .removePlantMenuTapped:
                state.isShowingRemovePlantConfirmation = true
                return .none

            case .cancelRemovePlantTapped:
                state.isShowingRemovePlantConfirmation = false
                return .none

            case .confirmRemovePlantTapped:
                state.isShowingRemovePlantConfirmation = false
                var deletedPlant = state.plant
                let nowMs = Int64(now.timeIntervalSince1970 * 1000)
                deletedPlant.deletedAt = nowMs
                deletedPlant.updatedAt = nowMs
                let errorFallback = SaviaStrings(state.language).persistenceSaveError
                return .run { [deletedPlant] send in
                    do {
                        try await databaseClient.upsertPlant(deletedPlant)
                        await send(.plantRemoved(errorMessage: nil))
                    } catch {
                        Self.logger.error("Failed removing plant: \(error.localizedDescription)")
                        await send(.plantRemoved(errorMessage: errorFallback))
                    }
                }

            case let .plantRemoved(errorMessage):
                if let errorMessage {
                    state.errorNotice = errorMessage
                    return .none
                }
                return .send(.delegate(.plantDeleted(state.plant.id)))

            case .delegate:
                return .none
            }
        }
    }

    private func loadDetailsEffect(plant: PlantRecord, loadedAt: Date) -> Effect<Action> {
        let plantId = plant.id
        let fallbackRoomId = plant.roomId
        return .run { send in
            let freshPlant = try? await databaseClient.fetchPlant(plantId)
            let resolvedPlant = freshPlant ?? plant
            let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
            let matchedRoom = rooms.first(where: { $0.id == (resolvedPlant.roomId ?? fallbackRoomId) })
            let actions = (try? await databaseClient.fetchCareActions(plantId, nil, 30)) ?? []
            var primaryPhoto: Data?
            if let photoId = resolvedPlant.primaryPhotoId {
                primaryPhoto = await mediaClient.loadThumbnail(photoId)
            }
            var thumbs: [String: Data] = [:]
            for action in actions {
                if let photoId = action.photoId,
                   let data = await mediaClient.loadThumbnail(photoId) {
                    thumbs[photoId] = data
                }
            }
            await send(
                .detailsLoaded(
                    plant: freshPlant,
                    roomName: matchedRoom?.name,
                    careActions: actions,
                    primaryPhoto: primaryPhoto,
                    thumbnails: thumbs,
                    loadedAt: loadedAt
                )
            )
        }
    }

    private func performWateringEffect(state: inout State, amountMl: Int) -> Effect<Action> {
        state.isWatering = true
        let plant = state.plant
        let currentNow = now
        let nowMs = Int64(currentNow.timeIntervalSince1970 * 1000)
        let idempotencyKey = "detail-water-\(plant.id)-\(uuid().uuidString)"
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
                            updatedPlant: nextPlant,
                            loggedAction: response.careAction,
                            errorMessage: nil
                        )
                    )
                } catch {
                    Self.logger.error("Plant detail watering persistence failed: \(error.localizedDescription)")
                    await send(.waterPlantCompleted(updatedPlant: nil, loggedAction: nil, errorMessage: errorFallback))
                }
            } catch {
                let nextPlant = Self.optimisticallyWatered(plant, nowMs: nowMs)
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
                    try await databaseClient.upsertPlant(nextPlant)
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
                            updatedPlant: nextPlant,
                            loggedAction: localAction,
                            errorMessage: nil
                        )
                    )
                } catch {
                    Self.logger.error("Plant detail offline watering save failed: \(error.localizedDescription)")
                    await send(.waterPlantCompleted(updatedPlant: nil, loggedAction: nil, errorMessage: errorFallback))
                }
            }
        }
    }

    private static func optimisticallyWatered(_ plant: PlantRecord, nowMs: Int64) -> PlantRecord {
        var copy = plant
        let days = Int64(plant.careProfile?.baseCheckIntervalDays ?? 8)
        copy.lastWateredAt = nowMs
        copy.nextCheckAt = nowMs + days * 86_400_000
        copy.healthStatus = .healthy
        copy.updatedAt = nowMs
        return copy
    }
}
