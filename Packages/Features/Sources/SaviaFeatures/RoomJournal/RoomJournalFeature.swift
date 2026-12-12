import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import SaviaMedia
import Sharing

@Reducer
public struct RoomJournalFeature: Sendable {
    @ObservableState
    public struct State: Equatable, Sendable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var room: RoomRecord
        public var plants: [PlantRecord] = []
        public var roomMemories: [String] = []
        public var recentCare: [CareActionRecord] = []
        public var upcomingChecks: [ProactiveJobRecord] = []
        public var expandedCareActionIds: Set<String> = []
        public var thumbnailsByPhotoId: [String: Data] = [:]
        public var isLoading: Bool = false

        public init(
            room: RoomRecord,
            plants: [PlantRecord] = [],
            roomMemories: [String] = [],
            recentCare: [CareActionRecord] = [],
            upcomingChecks: [ProactiveJobRecord] = []
        ) {
            self.room = room
            self.plants = plants
            self.roomMemories = roomMemories
            self.recentCare = recentCare
            self.upcomingChecks = upcomingChecks
        }

        public func plantName(for plantId: String) -> String {
            plants.first(where: { $0.id == plantId })?.nickname ?? ""
        }

        public func plant(for plantId: String) -> PlantRecord? {
            plants.first(where: { $0.id == plantId })
        }
    }

    public enum Action: Equatable, Sendable {
        case onAppear
        case journalLoaded(
            plants: [PlantRecord],
            memories: [String],
            recentCare: [CareActionRecord],
            upcomingChecks: [ProactiveJobRecord],
            thumbnails: [String: Data]
        )
        case toggleCareActionExpanded(String)
        case plantTileTapped(PlantRecord)
        case askSaviaTapped
        case backTapped
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case openPlantDetail(PlantRecord)
            case openPlantChat(PlantRecord)
            case openRoomChat(RoomRecord)
            case dismiss
        }
    }

    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.mediaClient) var mediaClient

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.isLoading = true
                let roomId = state.room.id
                let lang = state.language
                return .run { send in
                    let localPlants = (try? await databaseClient.fetchActivePlants(roomId)) ?? []
                    let localCare = (try? await databaseClient.fetchCareActions(nil, roomId, 20)) ?? []
                    let localJobs = (try? await databaseClient.fetchUpcomingProactiveJobs(roomId)) ?? []

                    var memories: [String] = []
                    var resolvedPlants = localPlants
                    var resolvedCare = localCare
                    var resolvedJobs = localJobs

                    if let remote = try? await apiClient.fetchRoomJournal(roomId) {
                        memories = remote.roomMemories
                        if resolvedPlants.isEmpty { resolvedPlants = remote.plants }
                        if resolvedCare.isEmpty { resolvedCare = remote.recentCare }
                        if resolvedJobs.isEmpty { resolvedJobs = remote.upcomingChecks }
                    }
                    if memories.isEmpty {
                        memories = [SaviaStrings(lang).journalDefaultMemory]
                    }

                    var thumbs: [String: Data] = [:]
                    for plant in resolvedPlants {
                        if let photoId = plant.primaryPhotoId,
                           let data = await mediaClient.loadThumbnail(photoId) {
                            thumbs[photoId] = data
                        }
                    }

                    await send(
                        .journalLoaded(
                            plants: resolvedPlants,
                            memories: memories,
                            recentCare: resolvedCare,
                            upcomingChecks: resolvedJobs,
                            thumbnails: thumbs
                        )
                    )
                }

            case let .journalLoaded(plants, memories, recentCare, upcomingChecks, thumbnails):
                state.isLoading = false
                state.plants = plants
                state.roomMemories = memories
                state.recentCare = recentCare
                state.upcomingChecks = upcomingChecks
                state.thumbnailsByPhotoId = thumbnails
                return .none

            case let .toggleCareActionExpanded(id):
                if state.expandedCareActionIds.contains(id) {
                    state.expandedCareActionIds.remove(id)
                } else {
                    state.expandedCareActionIds.insert(id)
                }
                return .none

            case let .plantTileTapped(plant):
                return .send(.delegate(.openPlantDetail(plant)))

            case .askSaviaTapped:
                return .send(.delegate(.openRoomChat(state.room)))

            case .backTapped:
                return .send(.delegate(.dismiss))

            case .delegate:
                return .none
            }
        }
    }
}
