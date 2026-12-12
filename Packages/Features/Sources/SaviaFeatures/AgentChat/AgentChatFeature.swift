import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import SaviaMedia
import Sharing

@Reducer
public struct AgentChatFeature: Sendable {
    @ObservableState
    public struct State: Equatable, Sendable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var conversationScope: ChatConversationScope?
        public var availableRooms: [RoomRecord] = []
        public var availablePlants: [PlantRecord] = []
        public var items: IdentifiedArrayOf<ChatTimelineItem> = []
        public var itemsByThreadId: [String: IdentifiedArrayOf<ChatTimelineItem>] = [:]
        public var thumbnailsByPhotoId: [String: Data] = [:]
        public var composerText: String = ""
        /// Client Anti-Loop Guard: blocks concurrent double-sends while a turn is in flight.
        public var inFlightRunID: UUID?
        public var pendingRetry: PendingChatRetry?
        public var hasPendingOfflineSync: Bool = false
        public var activePopoverChange: QuietChangeReference?
        public var isShowingBackButton: Bool = false
        public var currentDate: Date = Date(timeIntervalSince1970: 1_765_441_800)
        @Presents public var quickCareSheet: QuickCareSheetFeature.State?

        public init(
            conversationScope: ChatConversationScope? = nil,
            availableRooms: [RoomRecord] = [],
            availablePlants: [PlantRecord] = [],
            items: IdentifiedArrayOf<ChatTimelineItem> = [],
            composerText: String = "",
            inFlightRunID: UUID? = nil,
            pendingRetry: PendingChatRetry? = nil,
            hasPendingOfflineSync: Bool = false,
            isShowingBackButton: Bool = false
        ) {
            self.conversationScope = conversationScope
            self.availableRooms = availableRooms
            self.availablePlants = availablePlants
            self.items = items
            self.composerText = composerText
            self.inFlightRunID = inFlightRunID
            self.pendingRetry = pendingRetry
            self.hasPendingOfflineSync = hasPendingOfflineSync
            self.isShowingBackButton = isShowingBackButton
        }

        public var currentRoom: RoomRecord? {
            guard let roomId = conversationScope?.roomId else { return availableRooms.first }
            return availableRooms.first(where: { $0.id == roomId })
        }

        public var currentPlant: PlantRecord? {
            if case let .singlePlant(plant) = conversationScope {
                return availablePlants.first(where: { $0.id == plant.id }) ?? plant
            }
            return nil
        }
    }

    public enum Action: BindableAction, Equatable, Sendable {
        case binding(BindingAction<State>)
        case onAppear
        case onDisappear
        case contextLoaded(
            rooms: [RoomRecord],
            plants: [PlantRecord],
            pendingOffline: Bool,
            loadedAt: Date
        )
        case selectScope(ChatConversationScope)
        case persistedThreadLoaded(
            threadId: String,
            items: [ChatTimelineItem],
            thumbnails: [String: Data]
        )
        case sendMessageTapped
        case sendQuickPrompt(String)
        case retryTapped
        case dismissErrorBanner
        case chatTurnResponse(
            runId: UUID,
            sentMessage: String,
            attachedPhotoIds: [String],
            Result<ChatTurnResponse, SaviaError>
        )
        case quickChipTapped(ActionChip)
        case chipCareLogged(
            runId: UUID,
            plantId: String,
            summary: String,
            response: CareActionLogResponse?,
            queuedOffline: Bool
        )
        case photoAttachmentSubmitted(Data, caption: String?)
        case photoIngestFinished(
            runId: UUID,
            imageData: Data,
            caption: String?,
            Result<PhotoIngestResponse, SaviaError>
        )
        case toggleDiagnosisStep(itemId: String, cardId: String, stepId: String)
        case confirmationCardTapped(itemId: String, cardId: String, confirmed: Bool)
        case quietChangeTapped(QuietChangeReference)
        case dismissQuietChangePopover
        case adjustInChatTapped(QuietChangeReference)
        case removeEntryTapped(QuietChangeReference)
        case undoCompleted(auditId: String, Result<UndoActionResponse, SaviaError>)
        case composerPlusTapped
        case quickCareSheet(PresentationAction<QuickCareSheetFeature.Action>)
        case backTapped
        case openJournalTapped
        case seedShowcaseThread
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case dismiss
            case openPlantDetail(PlantRecord)
            case openRoomJournal(RoomRecord)
            case plantsDidChange
        }
    }

    enum CancelID: Hashable, Sendable {
        case chatTurn
    }

    @Dependency(\.apiClient) var apiClient
    @Dependency(\.continuousClock) var clock
    @Dependency(\.undoReceiptClient) var undoReceiptClient
    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.mediaClient) var mediaClient
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            reduceCore(state: &state, action: action)
        }
        .ifLet(\.$quickCareSheet, action: \.quickCareSheet) {
            QuickCareSheetFeature()
        }
    }
}
