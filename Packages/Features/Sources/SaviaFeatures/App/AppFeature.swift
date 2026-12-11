import ComposableArchitecture
import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import Sharing

@Reducer
public struct AppFeature: Sendable {
    public enum Tab: String, CaseIterable, Equatable, Hashable, Sendable {
        case plants
        case chat
        case settings
    }

    @ObservableState
    public struct State: Equatable {
        public var selectedTab: Tab = .plants
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric
        public var flags: FeatureFlagSet = .localDefaults
        public var roomsFeed = RoomsFeedFeature.State()
        public var agentChat = AgentChatFeature.State()
        public var settings = SettingsFeature.State()
        @Presents public var cameraOnboarding: CameraOnboardingFeature.State?
        @Presents public var roomJournal: RoomJournalFeature.State?

        public init(
            selectedTab: Tab = .plants,
            flags: FeatureFlagSet = .localDefaults,
            roomsFeed: RoomsFeedFeature.State = RoomsFeedFeature.State(),
            agentChat: AgentChatFeature.State = AgentChatFeature.State(),
            settings: SettingsFeature.State = SettingsFeature.State(),
            cameraOnboarding: CameraOnboardingFeature.State? = nil,
            roomJournal: RoomJournalFeature.State? = nil
        ) {
            self.selectedTab = selectedTab
            self.flags = flags
            self.roomsFeed = roomsFeed
            self.agentChat = agentChat
            self.settings = settings
            self.cameraOnboarding = cameraOnboarding
            self.roomJournal = roomJournal
        }
    }

    public enum Action: Equatable, Sendable {
        case task
        case sceneBecameActive
        case tabSelected(Tab)
        case flagsLoaded(FeatureFlagSet)
        case cameraOrbTapped
        case handleDeepLink(URL)
        case deepLinkPlantResolved(PlantRecord)
        case deepLinkRoomResolved(RoomRecord)
        case roomsFeed(RoomsFeedFeature.Action)
        case agentChat(AgentChatFeature.Action)
        case settings(SettingsFeature.Action)
        case cameraOnboarding(PresentationAction<CameraOnboardingFeature.Action>)
        case roomJournal(PresentationAction<RoomJournalFeature.Action>)
    }

    @Dependency(\.flagClient) var flagClient
    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.notificationClient) var notificationClient

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.roomsFeed, action: \.roomsFeed) {
            RoomsFeedFeature()
        }
        Scope(state: \.agentChat, action: \.agentChat) {
            AgentChatFeature()
        }
        Scope(state: \.settings, action: \.settings) {
            SettingsFeature()
        }

        Reduce { state, action in
            switch action {
            case .task:
                let currentLanguage = state.language
                return .run { send in
                    let fetchedFlags = await flagClient.fetch()
                    await send(.flagsLoaded(fetchedFlags))
                    await notificationClient.registerCategories(currentLanguage)
                    let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: databaseClient)
                    _ = try? await coordinator.flushOfflineQueue()
                    if AppEnvironment.load().apiMode == .live {
                        _ = try? await coordinator.pullDeltas(since: 0)
                    }
                }

            case .sceneBecameActive:
                return .run { send in
                    let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: databaseClient)
                    let flushed = (try? await coordinator.flushOfflineQueue()) ?? 0
                    if AppEnvironment.load().apiMode == .live {
                        _ = try? await coordinator.pullDeltas(since: 0)
                    }
                    if flushed > 0 || AppEnvironment.load().apiMode == .live {
                        await send(.roomsFeed(.onAppear))
                    }
                }

            case let .flagsLoaded(flags):
                state.flags = flags
                state.settings.flags = flags
                return .none

            case let .tabSelected(tab):
                state.selectedTab = tab
                if tab == .chat {
                    state.agentChat.isShowingBackButton = false
                    return .send(.agentChat(.onAppear))
                }
                if tab == .plants {
                    return .send(.roomsFeed(.refresh))
                }
                return .none

            case .cameraOrbTapped:
                state.cameraOnboarding = CameraOnboardingFeature.State()
                return .none

            case let .handleDeepLink(url):
                return handleDeepLink(url: url, state: &state)

            case let .deepLinkPlantResolved(plant):
                return openChat(for: .singlePlant(plant), showBack: true, state: &state)

            case let .deepLinkRoomResolved(room):
                state.roomJournal = RoomJournalFeature.State(room: room)
                return .none

            // MARK: - Child Delegates

            case let .roomsFeed(.delegate(delegate)):
                switch delegate {
                case .openCamera:
                    state.cameraOnboarding = CameraOnboardingFeature.State()
                    return .none
                case .openChat:
                    state.selectedTab = .chat
                    state.agentChat.isShowingBackButton = false
                    return .send(.agentChat(.onAppear))
                case let .openPlantChat(plant):
                    return openChat(for: .singlePlant(plant), showBack: true, state: &state)
                case let .openRoomJournal(room):
                    state.roomJournal = RoomJournalFeature.State(room: room)
                    return .none
                }

            case .roomsFeed:
                return .none

            case let .agentChat(.delegate(delegate)):
                switch delegate {
                case .dismiss:
                    state.agentChat.isShowingBackButton = false
                    state.selectedTab = .plants
                    return .send(.roomsFeed(.refresh))
                case let .openRoomJournal(room):
                    state.roomJournal = RoomJournalFeature.State(room: room)
                    return .none
                case .plantsDidChange:
                    return .send(.roomsFeed(.refresh))
                }

            case .agentChat:
                return .none

            case let .settings(.delegate(delegate)):
                switch delegate {
                case .languageChanged, .unitChanged:
                    // Refresh seeded-only greeting threads while preserving real user conversations
                    if state.agentChat.items.count <= 1 {
                        state.agentChat.items = []
                    }
                    state.agentChat.itemsByThreadId = state.agentChat.itemsByThreadId.filter { $0.value.count > 1 }
                    return .send(.roomsFeed(.refresh))
                case .accountDeleted:
                    state.roomsFeed.rooms = []
                    state.roomsFeed.plants = []
                    state.roomsFeed.pendingOfflineCount = 0
                    state.agentChat.conversationScope = nil
                    state.agentChat.items = []
                    state.agentChat.itemsByThreadId = [:]
                    state.agentChat.availableRooms = []
                    state.agentChat.availablePlants = []
                    state.selectedTab = .plants
                    return .send(.roomsFeed(.refresh))
                }

            case .settings:
                return .none

            case let .cameraOnboarding(.presented(.delegate(delegate))):
                switch delegate {
                case .plantSavedRefreshNeeded:
                    return .send(.roomsFeed(.refresh))
                case .finished:
                    state.cameraOnboarding = nil
                    return .send(.roomsFeed(.refresh))
                case let .askSaviaInChat(photoData, prompt):
                    state.cameraOnboarding = nil
                    state.selectedTab = .chat
                    state.agentChat.isShowingBackButton = false
                    if let photoData {
                        return .send(.agentChat(.photoAttachmentSubmitted(photoData, caption: prompt)))
                    }
                    return .send(.agentChat(.sendQuickPrompt(prompt)))
                }

            case .cameraOnboarding:
                return .none

            case let .roomJournal(.presented(.delegate(delegate))):
                switch delegate {
                case let .openPlantChat(plant):
                    state.roomJournal = nil
                    return openChat(for: .singlePlant(plant), showBack: true, state: &state)
                case let .openRoomChat(room):
                    state.roomJournal = nil
                    return openChat(for: .wholeRoom(room), showBack: true, state: &state)
                case .dismiss:
                    state.roomJournal = nil
                    return .none
                }

            case .roomJournal:
                return .none
            }
        }
        .ifLet(\.$cameraOnboarding, action: \.cameraOnboarding) {
            CameraOnboardingFeature()
        }
        .ifLet(\.$roomJournal, action: \.roomJournal) {
            RoomJournalFeature()
        }
    }

    private func openChat(
        for scope: ChatConversationScope,
        showBack: Bool,
        state: inout State
    ) -> Effect<Action> {
        if let previousScope = state.agentChat.conversationScope, !state.agentChat.items.isEmpty {
            state.agentChat.itemsByThreadId[previousScope.threadId] = state.agentChat.items
        }
        let didSwitchScope = state.agentChat.conversationScope != nil && state.agentChat.conversationScope != scope
        state.selectedTab = .chat
        state.agentChat.isShowingBackButton = showBack
        state.agentChat.availableRooms = state.roomsFeed.rooms
        state.agentChat.availablePlants = state.roomsFeed.plants
        state.agentChat.conversationScope = scope
        state.agentChat.pendingRetry = nil
        if didSwitchScope {
            state.agentChat.inFlightRunID = nil
        }
        if let cached = state.agentChat.itemsByThreadId[scope.threadId], !cached.isEmpty {
            state.agentChat.items = cached
        } else {
            state.agentChat.items = []
        }
        if didSwitchScope {
            return .merge(
                .cancel(id: AgentChatFeature.CancelID.chatTurn),
                .send(.agentChat(.onAppear))
            )
        }
        return .send(.agentChat(.onAppear))
    }

    private func handleDeepLink(url: URL, state: inout State) -> Effect<Action> {
        guard url.scheme?.lowercased() == "savia" else { return .none }
        let host = url.host?.lowercased() ?? ""
        let targetId = url.pathComponents.dropFirst().first

        switch host {
        case "plants":
            state.selectedTab = .plants
            return .send(.roomsFeed(.refresh))
        case "settings":
            state.selectedTab = .settings
            return .none
        case "camera":
            state.cameraOnboarding = CameraOnboardingFeature.State()
            return .none
        case "chat":
            if let plantId = targetId, !plantId.isEmpty {
                return .run { send in
                    if let plant = try? await databaseClient.fetchPlant(plantId) {
                        await send(.deepLinkPlantResolved(plant))
                    }
                }
            }
            state.selectedTab = .chat
            return .send(.agentChat(.onAppear))
        case "plant":
            guard let plantId = targetId, !plantId.isEmpty else { return .none }
            return .run { send in
                if let plant = try? await databaseClient.fetchPlant(plantId) {
                    await send(.deepLinkPlantResolved(plant))
                }
            }
        case "room":
            guard let roomId = targetId, !roomId.isEmpty else { return .none }
            return .run { send in
                let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
                if let matched = rooms.first(where: { $0.id == roomId }) {
                    await send(.deepLinkRoomResolved(matched))
                }
            }
        default:
            return .none
        }
    }
}
