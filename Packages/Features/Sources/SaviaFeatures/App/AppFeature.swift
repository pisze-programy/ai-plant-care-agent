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

    @Reducer
    public enum DetailPath: Sendable {
        case plantDetail(PlantDetailFeature)
        case roomDetail(RoomJournalFeature)
        case plantChat(AgentChatFeature)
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
        public var plantsPath = StackState<DetailPath.State>()
        public var chatPath = StackState<DetailPath.State>()
        @Presents public var cameraOnboarding: CameraOnboardingFeature.State?

        public init(
            selectedTab: Tab = .plants,
            flags: FeatureFlagSet = .localDefaults,
            roomsFeed: RoomsFeedFeature.State = RoomsFeedFeature.State(),
            agentChat: AgentChatFeature.State = AgentChatFeature.State(),
            settings: SettingsFeature.State = SettingsFeature.State(),
            plantsPath: StackState<DetailPath.State> = StackState(),
            chatPath: StackState<DetailPath.State> = StackState(),
            cameraOnboarding: CameraOnboardingFeature.State? = nil
        ) {
            self.selectedTab = selectedTab
            self.flags = flags
            self.roomsFeed = roomsFeed
            self.agentChat = agentChat
            self.settings = settings
            self.plantsPath = plantsPath
            self.chatPath = chatPath
            self.cameraOnboarding = cameraOnboarding
        }

        public var isShowingPushedDetail: Bool {
            switch selectedTab {
            case .plants:
                return !plantsPath.isEmpty
            case .chat:
                return !chatPath.isEmpty || agentChat.isShowingBackButton
            case .settings:
                return false
            }
        }
    }

    public enum Action: Equatable, Sendable {
        case task
        case sceneBecameActive
        case tabSelected(Tab)
        case flagsLoaded(FeatureFlagSet)
        case cameraOrbTapped
        case openCameraReviewSample
        case handleDeepLink(URL)
        case deepLinkPlantResolved(PlantRecord)
        case deepLinkRoomResolved(RoomRecord)
        case roomsFeed(RoomsFeedFeature.Action)
        case agentChat(AgentChatFeature.Action)
        case settings(SettingsFeature.Action)
        case plantsPath(StackActionOf<DetailPath>)
        case chatPath(StackActionOf<DetailPath>)
        case cameraOnboarding(PresentationAction<CameraOnboardingFeature.Action>)
    }

    @Dependency(\.flagClient) var flagClient
    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.notificationClient) var notificationClient
    @Dependency(\.date.now) var now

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
            reduceCore(state: &state, action: action)
        }
        .forEach(\.plantsPath, action: \.plantsPath)
        .forEach(\.chatPath, action: \.chatPath)
        .ifLet(\.$cameraOnboarding, action: \.cameraOnboarding) {
            CameraOnboardingFeature()
        }
    }

    private func reduceCore(state: inout State, action: Action) -> Effect<Action> {
        if let effect = reduceLifecycleAndTabs(state: &state, action: action) {
            return effect
        }
        return reduceChildDelegatesAndPaths(state: &state, action: action)
    }

    private func reduceLifecycleAndTabs(state: inout State, action: Action) -> Effect<Action>? {
        switch action {
        case .task:
            return startAppTask(language: state.language)
        case .sceneBecameActive:
            return startSceneActiveSync()
        case let .flagsLoaded(flags):
            state.flags = flags
            state.settings.flags = flags
            return .none
        case let .tabSelected(tab):
            return handleTabSelected(tab, state: &state)
        case .cameraOrbTapped:
            state.cameraOnboarding = CameraOnboardingFeature.State()
            return .none
        case .openCameraReviewSample:
            state.cameraOnboarding = makeSampleCameraReviewState(language: state.language, unit: state.unit)
            return .none
        case let .handleDeepLink(url):
            return handleDeepLink(url: url, state: &state)
        case let .deepLinkPlantResolved(plant):
            return openChat(for: .singlePlant(plant), showBack: true, state: &state)
        case let .deepLinkRoomResolved(room):
            state.selectedTab = .plants
            state.plantsPath.append(.roomDetail(RoomJournalFeature.State(room: room)))
            return .none
        default:
            return nil
        }
    }

    private func reduceChildDelegatesAndPaths(state: inout State, action: Action) -> Effect<Action> {
        switch action {
        case let .roomsFeed(.delegate(delegate)):
            return reduceRoomsFeedDelegate(delegate, state: &state)
        case let .agentChat(.delegate(delegate)):
            return reduceAgentChatDelegate(delegate, state: &state)
        case let .settings(.delegate(delegate)):
            return reduceSettingsDelegate(delegate, state: &state)
        case let .cameraOnboarding(.presented(.delegate(delegate))):
            return reduceCameraDelegate(delegate, state: &state)
        case let .plantsPath(stackAction):
            return reducePathAction(stackAction, path: \.plantsPath, state: &state)
        case let .chatPath(stackAction):
            return reducePathAction(stackAction, path: \.chatPath, state: &state)
        default:
            return .none
        }
    }

    private func startAppTask(language: AppLanguage) -> Effect<Action> {
        .run { send in
            let fetchedFlags = await flagClient.fetch()
            await send(.flagsLoaded(fetchedFlags))
            await notificationClient.registerCategories(language)
            let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: databaseClient)
            _ = try? await coordinator.flushOfflineQueue()
            if AppEnvironment.load().apiMode == .live {
                _ = try? await coordinator.pullDeltas(since: 0)
            }
        }
    }

    private func startSceneActiveSync() -> Effect<Action> {
        .run { send in
            let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: databaseClient)
            let flushed = (try? await coordinator.flushOfflineQueue()) ?? 0
            if AppEnvironment.load().apiMode == .live {
                _ = try? await coordinator.pullDeltas(since: 0)
            }
            if flushed > 0 || AppEnvironment.load().apiMode == .live {
                await send(.roomsFeed(.onAppear))
            }
        }
    }

    private func handleTabSelected(_ tab: Tab, state: inout State) -> Effect<Action> {
        if state.selectedTab == tab {
            if tab == .plants { state.plantsPath.removeAll() }
            if tab == .chat { state.chatPath.removeAll() }
        }
        state.selectedTab = tab
        if tab == .chat {
            state.agentChat.isShowingBackButton = false
            return .send(.agentChat(.onAppear))
        }
        if tab == .plants {
            return .send(.roomsFeed(.refresh))
        }
        return .none
    }

    private func makeSampleCameraReviewState(
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> CameraOnboardingFeature.State {
        var cameraState = CameraOnboardingFeature.State()
        cameraState.candidates = MockBotanicalSeed.onboardingCandidates(
            for: .ficus,
            language: language,
            unit: unit
        )
        cameraState.selectedCandidateIndex = 0
        cameraState.stage = .review
        cameraState.selectedSamplePreset = .fiddleLeafFig
        let strings = SaviaStrings(language)
        cameraState.availableRooms = [
            strings.localizedRoomName("Living Room"),
            strings.localizedRoomName("Bedroom"),
            strings.localizedRoomName("Kitchen")
        ]
        cameraState.selectedRoomName = strings.localizedRoomName("Living Room")
        return cameraState
    }

    private func reduceRoomsFeedDelegate(
        _ delegate: RoomsFeedFeature.Action.Delegate,
        state: inout State
    ) -> Effect<Action> {
        switch delegate {
        case .openCamera:
            state.cameraOnboarding = CameraOnboardingFeature.State()
            return .none
        case .openChat:
            state.selectedTab = .chat
            state.agentChat.isShowingBackButton = false
            return .send(.agentChat(.onAppear))
        case let .openPlantDetail(plant):
            let roomTitle = state.roomsFeed.roomName(for: plant.roomId)
            state.selectedTab = .plants
            state.plantsPath.append(
                .plantDetail(
                    PlantDetailFeature.State(
                        plant: plant,
                        roomName: roomTitle,
                        currentDate: now
                    )
                )
            )
            return .none
        case let .openPlantChat(plant):
            return openChat(for: .singlePlant(plant), showBack: true, state: &state)
        case let .openRoomJournal(room):
            state.selectedTab = .plants
            state.plantsPath.append(.roomDetail(RoomJournalFeature.State(room: room)))
            return .none
        }
    }

    private func reduceAgentChatDelegate(
        _ delegate: AgentChatFeature.Action.Delegate,
        state: inout State
    ) -> Effect<Action> {
        switch delegate {
        case .dismiss:
            state.agentChat.isShowingBackButton = false
            state.selectedTab = .plants
            return .send(.roomsFeed(.refresh))
        case let .openPlantDetail(plant):
            let roomTitle = state.roomsFeed.roomName(for: plant.roomId)
            state.chatPath.append(
                .plantDetail(
                    PlantDetailFeature.State(
                        plant: plant,
                        roomName: roomTitle,
                        currentDate: now
                    )
                )
            )
            return .none
        case let .openRoomJournal(room):
            state.chatPath.append(.roomDetail(RoomJournalFeature.State(room: room)))
            return .none
        case .plantsDidChange:
            return .send(.roomsFeed(.refresh))
        }
    }

    private func reduceSettingsDelegate(
        _ delegate: SettingsFeature.Action.Delegate,
        state: inout State
    ) -> Effect<Action> {
        switch delegate {
        case .languageChanged, .unitChanged:
            if state.agentChat.items.count <= 1 {
                state.agentChat.items = []
            }
            state.agentChat.itemsByThreadId = state.agentChat.itemsByThreadId.filter { $0.value.count > 1 }
            return .send(.roomsFeed(.refresh))
        case .accountDeleted:
            state.roomsFeed.rooms = []
            state.roomsFeed.plants = []
            state.roomsFeed.pendingOfflineCount = 0
            state.plantsPath.removeAll()
            state.chatPath.removeAll()
            state.agentChat.conversationScope = nil
            state.agentChat.items = []
            state.agentChat.itemsByThreadId = [:]
            state.agentChat.availableRooms = []
            state.agentChat.availablePlants = []
            state.selectedTab = .plants
            return .send(.roomsFeed(.refresh))
        }
    }

    private func reduceCameraDelegate(
        _ delegate: CameraOnboardingFeature.Action.Delegate,
        state: inout State
    ) -> Effect<Action> {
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
    }

    private func reducePathAction(
        _ stackAction: StackActionOf<DetailPath>,
        path keyPath: WritableKeyPath<State, StackState<DetailPath.State>>,
        state: inout State
    ) -> Effect<Action> {
        switch stackAction {
        case let .element(_, action: .plantDetail(.delegate(delegate))):
            switch delegate {
            case let .openPlantChat(plant, prefill):
                let chatState = makePushedChatState(
                    scope: .singlePlant(plant),
                    prefill: prefill,
                    state: state
                )
                state[keyPath: keyPath].append(.plantChat(chatState))
                return .none
            case .plantDidChange:
                return .send(.roomsFeed(.refresh))
            case .plantDeleted:
                _ = state[keyPath: keyPath].popLast()
                return .send(.roomsFeed(.refresh))
            }

        case let .element(_, action: .roomDetail(.delegate(delegate))):
            switch delegate {
            case let .openPlantDetail(plant):
                let roomTitle = state.roomsFeed.roomName(for: plant.roomId)
                state[keyPath: keyPath].append(
                    .plantDetail(
                        PlantDetailFeature.State(
                            plant: plant,
                            roomName: roomTitle,
                            currentDate: now
                        )
                    )
                )
                return .none
            case let .openPlantChat(plant):
                let chatState = makePushedChatState(scope: .singlePlant(plant), prefill: nil, state: state)
                state[keyPath: keyPath].append(.plantChat(chatState))
                return .none
            case let .openRoomChat(room):
                let chatState = makePushedChatState(scope: .wholeRoom(room), prefill: nil, state: state)
                state[keyPath: keyPath].append(.plantChat(chatState))
                return .none
            case .dismiss:
                _ = state[keyPath: keyPath].popLast()
                return .none
            }

        case let .element(_, action: .plantChat(.delegate(delegate))):
            switch delegate {
            case .dismiss:
                _ = state[keyPath: keyPath].popLast()
                return .send(.roomsFeed(.refresh))
            case let .openPlantDetail(plant):
                let roomTitle = state.roomsFeed.roomName(for: plant.roomId)
                state[keyPath: keyPath].append(
                    .plantDetail(
                        PlantDetailFeature.State(
                            plant: plant,
                            roomName: roomTitle,
                            currentDate: now
                        )
                    )
                )
                return .none
            case let .openRoomJournal(room):
                state[keyPath: keyPath].append(.roomDetail(RoomJournalFeature.State(room: room)))
                return .none
            case .plantsDidChange:
                return .send(.roomsFeed(.refresh))
            }

        default:
            return .none
        }
    }

    private func makePushedChatState(
        scope: ChatConversationScope,
        prefill: String?,
        state: State
    ) -> AgentChatFeature.State {
        var chatState = AgentChatFeature.State(
            conversationScope: scope,
            availableRooms: state.roomsFeed.rooms,
            availablePlants: state.roomsFeed.plants,
            composerText: prefill ?? "",
            isShowingBackButton: true
        )
        if let cached = state.agentChat.itemsByThreadId[scope.threadId], !cached.isEmpty {
            chatState.items = cached
        }
        return chatState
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
        state.chatPath.removeAll()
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
            state.plantsPath.removeAll()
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

extension AppFeature.DetailPath.State: Equatable, Sendable {}
extension AppFeature.DetailPath.Action: Equatable, Sendable {}
