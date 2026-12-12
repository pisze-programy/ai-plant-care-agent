import ComposableArchitecture
import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import OSLog
import SaviaMedia
import Sharing

@Reducer
public struct SettingsFeature: Sendable {
    private static let logger = Logger(subsystem: "com.piszeprogramy.savia", category: "Settings")
    public struct ExportedJournalResult: Equatable, Sendable {
        public let url: URL
        public let byteCount: Int

        public init(url: URL, byteCount: Int) {
            self.url = url
            self.byteCount = byteCount
        }
    }

    public enum ExportFormat: String, Equatable, Sendable {
        case csv
        case json
    }

    public enum LegalDocument: Equatable, Identifiable, Sendable {
        case privacy
        case terms

        public var id: String {
            switch self {
            case .privacy: return "privacy"
            case .terms: return "terms"
            }
        }
    }

    @ObservableState
    public struct State: Equatable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var flags: FeatureFlagSet = .localDefaults
        public var isSignedIn: Bool = false
        public var accountDisplayName: String?
        public var isLiveAPIMode: Bool = (AppEnvironment.load().apiMode == .live)
        public var reminderTimeHHMM: String = "08:30"
        public var quietHoursStartHHMM: String = "22:00"
        public var quietHoursEndHHMM: String = "08:00"
        public var entitlement: SubscriptionEntitlementStatus = .free
        public var offers: [SubscriptionOffer] = []
        public var isShowingRemindersSheet: Bool = false
        public var isShowingQuietHoursSheet: Bool = false
        public var isShowingUnitsSheet: Bool = false
        public var isShowingExportSheet: Bool = false
        public var isShowingDeleteConfirmation: Bool = false
        public var isShowingSignOutConfirmation: Bool = false
        public var isShowingUpgradeSheet: Bool = false
        public var isShowingDebugDiagnostics: Bool = false
        public var activeLegalDocument: LegalDocument?
        public var exportedFileURL: URL?
        public var lastExportedByteCount: Int?
        public var statusMessage: String?
        public var deleteSheetErrorMessage: String?
        public var isDeletingAccount: Bool = false
        @Presents public var languagePicker: LanguagePickerFeature.State?

        public init(
            flags: FeatureFlagSet = .localDefaults,
            isSignedIn: Bool = false,
            accountDisplayName: String? = nil,
            isLiveAPIMode: Bool = (AppEnvironment.load().apiMode == .live),
            reminderTimeHHMM: String = "08:30",
            quietHoursStartHHMM: String = "22:00",
            quietHoursEndHHMM: String = "08:00"
        ) {
            self.flags = flags
            self.isSignedIn = isSignedIn
            self.accountDisplayName = accountDisplayName
            self.isLiveAPIMode = isLiveAPIMode
            self.reminderTimeHHMM = reminderTimeHHMM
            self.quietHoursStartHHMM = quietHoursStartHHMM
            self.quietHoursEndHHMM = quietHoursEndHHMM
        }
    }

    public enum Action: BindableAction, Equatable, Sendable {
        case binding(BindingAction<State>)
        case onAppear
        case stateHydrated(isSignedIn: Bool, user: UserRecord?, entitlement: SubscriptionEntitlementStatus)
        case signInWithAppleTapped
        case appleCredentialReceived(AppleSignInCredentialPayload, displayName: String?)
        case appleSignInFailed(SaviaError)
        case signInCompleted(Result<AuthSession, SaviaError>)
        case signOutRowTapped
        case signOutTapped
        case signOutCompleted
        case languageRowTapped
        case languagePicker(PresentationAction<LanguagePickerFeature.Action>)
        case remindersRowTapped
        case updateReminderTime(String)
        case quietHoursRowTapped
        case updateQuietHours(start: String, end: String)
        case unitsRowTapped
        case selectMeasurementUnit(MeasurementUnit)
        case exportJournalRowTapped
        case exportFormatTapped(ExportFormat)
        case exportCompleted(Result<ExportedJournalResult, SaviaError>)
        case deleteAccountRowTapped
        case confirmDeleteAccountTapped
        case confirmDeleteAccountWithFreshToken(String)
        case deleteAccountCompleted(SaviaError?)
        case upgradeRowTapped
        case offersLoaded([SubscriptionOffer])
        case purchaseOfferTapped(String)
        case restorePurchasesTapped
        case entitlementUpdated(SubscriptionEntitlementStatus, message: String?)
        case privacyTapped
        case termsTapped
        case openDebugDiagnosticsTapped
        case dismissSheets
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case languageChanged(AppLanguage)
            case unitChanged(MeasurementUnit)
            case accountDeleted
        }
    }

    @Dependency(\.apiClient) var apiClient
    @Dependency(\.authClient) var authClient
    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.mediaClient) var mediaClient
    @Dependency(\.notificationClient) var notificationClient
    @Dependency(\.storeKitClient) var storeKitClient
    @Dependency(\.widgetClient) var widgetClient
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .onAppear:
                return .run { send in
                    let tokens = await authClient.currentTokens()
                    let user = try? await databaseClient.fetchPrimaryUser()
                    let entitlement = await storeKitClient.currentEntitlement()
                    await send(.stateHydrated(isSignedIn: tokens != nil, user: user, entitlement: entitlement))
                }

            case let .stateHydrated(isSignedIn, user, entitlement):
                state.isSignedIn = isSignedIn
                state.entitlement = entitlement
                if let user {
                    state.reminderTimeHHMM = user.reminderTime
                    state.quietHoursStartHHMM = user.quietHoursStart
                    state.quietHoursEndHHMM = user.quietHoursEnd
                }
                return .none

            case .signInWithAppleTapped:
                return .run { send in
                    do {
                        let session = try await authClient.mockSignInForSimulator()
                        try await databaseClient.upsertUser(session.user)
                        await send(.signInCompleted(.success(session)))
                    } catch let error as SaviaError {
                        await send(.signInCompleted(.failure(error)))
                    } catch {
                        Self.logger.error("Sign in persistence failed: \(error.localizedDescription)")
                        await send(.signInCompleted(.failure(.serverUnavailable)))
                    }
                }

            case let .appleCredentialReceived(payload, displayName):
                if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    state.accountDisplayName = displayName
                }
                return .run { send in
                    do {
                        let session = try await authClient.completeAppleSignIn(payload)
                        try await databaseClient.upsertUser(session.user)
                        await send(.signInCompleted(.success(session)))
                    } catch let error as SaviaError {
                        await send(.signInCompleted(.failure(error)))
                    } catch {
                        Self.logger.error("Apple sign in persistence failed: \(error.localizedDescription)")
                        await send(.signInCompleted(.failure(.serverUnavailable)))
                    }
                }

            case let .appleSignInFailed(error):
                let message = error.consumerMessage(in: state.language)
                if state.isShowingDeleteConfirmation {
                    state.deleteSheetErrorMessage = message
                } else {
                    state.statusMessage = message
                }
                return .none

            case let .signInCompleted(result):
                switch result {
                case .success:
                    state.isSignedIn = true
                    state.statusMessage = nil
                case let .failure(error):
                    state.statusMessage = error.consumerMessage(in: state.language)
                }
                return .none

            case .signOutRowTapped:
                state.isShowingSignOutConfirmation = true
                return .none

            case .signOutTapped:
                state.isShowingSignOutConfirmation = false
                return .run { send in
                    try? await authClient.signOut()
                    await send(.signOutCompleted)
                }

            case .signOutCompleted:
                state.isSignedIn = false
                state.accountDisplayName = nil
                return .none

            case .languageRowTapped:
                state.languagePicker = LanguagePickerFeature.State()
                return .none

            case let .languagePicker(.presented(.delegate(.languageChanged(newLanguage)))):
                state.languagePicker = nil
                let patch = PreferencesPatchRequest(preferredLanguage: newLanguage)
                return .concatenate(
                    persistAndSyncPreferences(patch: patch, state: state),
                    .send(.delegate(.languageChanged(newLanguage)))
                )

            case .languagePicker(.presented(.delegate(.dismiss))):
                state.languagePicker = nil
                return .none

            case .languagePicker:
                return .none

            case .remindersRowTapped:
                state.isShowingRemindersSheet = true
                return .none

            case let .updateReminderTime(hhmm):
                state.reminderTimeHHMM = hhmm
                state.isShowingRemindersSheet = false
                return syncSchedulePreferences(state: state)

            case .quietHoursRowTapped:
                state.isShowingQuietHoursSheet = true
                return .none

            case let .updateQuietHours(start, end):
                state.quietHoursStartHHMM = start
                state.quietHoursEndHHMM = end
                state.isShowingQuietHoursSheet = false
                return syncSchedulePreferences(state: state)

            case .unitsRowTapped:
                state.isShowingUnitsSheet = true
                return .none

            case let .selectMeasurementUnit(newUnit):
                state.$unit.withLock { $0 = newUnit }
                state.isShowingUnitsSheet = false
                let patch = PreferencesPatchRequest(measurementUnit: newUnit)
                return .concatenate(
                    persistAndSyncPreferences(patch: patch, state: state),
                    .send(.delegate(.unitChanged(newUnit)))
                )

            case .exportJournalRowTapped:
                state.isShowingExportSheet = true
                state.exportedFileURL = nil
                state.lastExportedByteCount = nil
                return .none

            case let .exportFormatTapped(format):
                let timestamp = Int(now.timeIntervalSince1970)
                return .run { send in
                    do {
                        let data: Data
                        let ext: String
                        switch format {
                        case .csv:
                            data = try await databaseClient.exportPlantJournalCSV()
                            ext = "csv"
                        case .json:
                            data = try await databaseClient.exportPlantJournalJSON()
                            ext = "json"
                        }
                        let fileURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("savia-plant-journal-\(timestamp).\(ext)")
                        try data.write(to: fileURL, options: [.atomic])
                        await send(
                            .exportCompleted(
                                .success(ExportedJournalResult(url: fileURL, byteCount: data.count))
                            )
                        )
                    } catch let error as SaviaError {
                        await send(.exportCompleted(.failure(error)))
                    } catch {
                        await send(.exportCompleted(.failure(.persistenceFailure(reason: "Export failed"))))
                    }
                }

            case let .exportCompleted(result):
                switch result {
                case let .success(exported):
                    state.exportedFileURL = exported.url
                    state.lastExportedByteCount = exported.byteCount
                    state.statusMessage = SaviaStrings(state.language).exportReadyNotice
                case let .failure(error):
                    state.statusMessage = error.consumerMessage(in: state.language)
                }
                return .none

            case .deleteAccountRowTapped:
                state.deleteSheetErrorMessage = nil
                state.isShowingDeleteConfirmation = true
                return .none

            case .confirmDeleteAccountTapped:
                if state.isSignedIn && state.isLiveAPIMode {
                    let msg = SaviaError.accountDeletionRequiresFreshSignIn
                        .consumerMessage(in: state.language)
                    state.statusMessage = msg
                    state.deleteSheetErrorMessage = msg
                    return .none
                }
                return performHardAccountDeletion(
                    state: &state,
                    freshIdentityToken: state.isSignedIn ? "mock-siwa-fresh-delete-token" : nil
                )

            case let .confirmDeleteAccountWithFreshToken(freshIdentityToken):
                return performHardAccountDeletion(
                    state: &state,
                    freshIdentityToken: freshIdentityToken
                )

            case let .deleteAccountCompleted(error):
                state.isDeletingAccount = false
                if let error {
                    let msg = error.consumerMessage(in: state.language)
                    state.statusMessage = msg
                    state.deleteSheetErrorMessage = msg
                    return .none
                }
                state.isShowingDeleteConfirmation = false
                state.deleteSheetErrorMessage = nil
                state.isSignedIn = false
                state.accountDisplayName = nil
                state.statusMessage = nil
                return .send(.delegate(.accountDeleted))

            case .upgradeRowTapped:
                guard state.flags.aiPaywallEnabled else { return .none }
                state.isShowingUpgradeSheet = true
                return .run { send in
                    let fetched = (try? await storeKitClient.fetchOffers()) ?? []
                    await send(.offersLoaded(fetched))
                }

            case let .offersLoaded(offers):
                state.offers = offers
                return .none

            case let .purchaseOfferTapped(productId):
                let lang = state.language
                return .run { send in
                    do {
                        let status = try await storeKitClient.purchase(productId)
                        await send(.entitlementUpdated(status, message: nil))
                    } catch let error as SaviaError {
                        let current = await storeKitClient.currentEntitlement()
                        await send(.entitlementUpdated(current, message: error.consumerMessage(in: lang)))
                    } catch {
                        let current = await storeKitClient.currentEntitlement()
                        let fallback = SaviaError.purchaseFailed(reason: "").consumerMessage(in: lang)
                        await send(.entitlementUpdated(current, message: fallback))
                    }
                }

            case .restorePurchasesTapped:
                let lang = state.language
                return .run { send in
                    do {
                        let status = try await storeKitClient.restorePurchases()
                        await send(.entitlementUpdated(status, message: nil))
                    } catch let error as SaviaError {
                        let current = await storeKitClient.currentEntitlement()
                        await send(.entitlementUpdated(current, message: error.consumerMessage(in: lang)))
                    } catch {
                        let current = await storeKitClient.currentEntitlement()
                        let fallback = SaviaError.purchaseFailed(reason: "").consumerMessage(in: lang)
                        await send(.entitlementUpdated(current, message: fallback))
                    }
                }

            case let .entitlementUpdated(entitlement, message):
                state.entitlement = entitlement
                state.statusMessage = message
                if entitlement.isProActive {
                    state.isShowingUpgradeSheet = false
                }
                return .none

            case .privacyTapped:
                state.activeLegalDocument = .privacy
                return .none

            case .termsTapped:
                state.activeLegalDocument = .terms
                return .none

            case .openDebugDiagnosticsTapped:
                #if DEBUG
                state.isShowingDebugDiagnostics = true
                #endif
                return .none

            case .dismissSheets:
                state.isShowingRemindersSheet = false
                state.isShowingQuietHoursSheet = false
                state.isShowingUnitsSheet = false
                state.isShowingExportSheet = false
                state.isShowingDeleteConfirmation = false
                state.isShowingSignOutConfirmation = false
                state.deleteSheetErrorMessage = nil
                state.isShowingUpgradeSheet = false
                state.isShowingDebugDiagnostics = false
                state.activeLegalDocument = nil
                return .none

            case .delegate:
                return .none
            }
        }
        .ifLet(\.$languagePicker, action: \.languagePicker) {
            LanguagePickerFeature()
        }
    }
}

extension SettingsFeature {
    func performHardAccountDeletion(
        state: inout State,
        freshIdentityToken: String?
    ) -> Effect<Action> {
        state.deleteSheetErrorMessage = nil
        state.isDeletingAccount = true
        let wasSignedIn = state.isSignedIn
        return .run { send in
            do {
                if wasSignedIn {
                    guard let token = freshIdentityToken, !token.isEmpty else {
                        throw SaviaError.accountDeletionRequiresFreshSignIn
                    }
                    // Strictly propagate cloud deletion errors (Guideline 5.1.1(v)):
                    // never wipe local data if cloud D1/R2/Apple token revocation failed.
                    _ = try await authClient.deleteAccountWithFreshToken(token)
                } else {
                    try? await authClient.signOut()
                }
                try await databaseClient.eraseAllLocalData()
                await mediaClient.eraseAllMedia()
                await notificationClient.cancelAllScheduled()
                await widgetClient.reloadTimelines()
                await send(.deleteAccountCompleted(nil))
            } catch let error as SaviaError {
                await send(.deleteAccountCompleted(error))
            } catch {
                await send(.deleteAccountCompleted(.serverUnavailable))
            }
        }
    }

    func syncSchedulePreferences(state: State) -> Effect<Action> {
        let patch = PreferencesPatchRequest(
            reminderTime: state.reminderTimeHHMM,
            quietHoursStart: state.quietHoursStartHHMM,
            quietHoursEnd: state.quietHoursEndHHMM,
            timezone: TimeZone.current.identifier
        )
        return persistAndSyncPreferences(patch: patch, state: state)
    }

    func persistAndSyncPreferences(
        patch: PreferencesPatchRequest,
        state: State
    ) -> Effect<Action> {
        let reminder = state.reminderTimeHHMM
        let quietStart = state.quietHoursStartHHMM
        let quietEnd = state.quietHoursEndHHMM
        let language = state.language
        let unit = state.unit
        let currentNow = now
        let nowMs = Int64(currentNow.timeIntervalSince1970 * 1000)

        return .run { _ in
            // 1. Update local SQLite user preferences immediately.
            do {
                if var user = try await databaseClient.fetchPrimaryUser() {
                    user.preferredLanguage = language
                    user.measurementUnit = unit
                    user.reminderTime = reminder
                    user.quietHoursStart = quietStart
                    user.quietHoursEnd = quietEnd
                    user.timezone = TimeZone.current.identifier
                    user.updatedAt = nowMs
                    try await databaseClient.upsertUser(user)
                }
            } catch {
                Self.logger.error("Failed persisting local user preferences: \(error.localizedDescription)")
            }

            // 2. Push to cloud or enqueue offline patch if offline/unreachable.
            do {
                _ = try await apiClient.updatePreferences(patch)
            } catch {
                do {
                    if let encoded = try? JSONEncoder().encode(patch),
                       let json = String(data: encoded, encoding: .utf8) {
                        let item = OfflineQueueItem(
                            id: "offline-pref-\(nowMs)-\(UUID().uuidString.lowercased())",
                            kind: .preferencesPatch,
                            payloadJson: json,
                            idempotencyKey: "pref-\(nowMs)",
                            createdAt: nowMs
                        )
                        try await databaseClient.enqueueOfflineItem(item)
                    }
                } catch {
                    Self.logger.error("Failed queueing offline preference patch: \(error.localizedDescription)")
                }
            }

            // 3. Re-register notification categories, reschedule local alerts, and reload widgets.
            await notificationClient.registerCategories(language)
            let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
            let plants = (try? await databaseClient.fetchActivePlants(nil)) ?? []
            let jobs = (try? await databaseClient.fetchUpcomingProactiveJobs(nil)) ?? []
            let schedule = QuietHoursSchedule(
                reminderTimeHHMM: reminder,
                quietStartHHMM: quietStart,
                quietEndHHMM: quietEnd,
                timezoneIdentifier: TimeZone.current.identifier
            )
            let alerts = RoomNotificationGrouper().buildGroupedNotifications(
                jobs: jobs,
                plants: plants,
                rooms: rooms,
                settings: RoomNotificationSettings(
                    language: language,
                    unit: unit,
                    schedule: schedule,
                    now: currentNow
                )
            )
            try? await notificationClient.scheduleGroupedRoomAlerts(alerts)
            await widgetClient.reloadTimelines()
        }
    }
}
