import ComposableArchitecture
import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import SaviaFeatures
import SaviaMedia
import Testing

@MainActor
@Suite("Settings and LanguagePicker Tests")
struct SettingsAndLanguageTests {
    @Test("Searchable Language Picker filters accurately and switches language immediately")
    func searchableLanguagePickerAndInstantSwitch() async {
        let store = TestStore(initialState: LanguagePickerFeature.State()) {
            LanguagePickerFeature()
        }

        #expect(store.state.filteredLanguages == [.en, .pl])

        await store.send(.binding(.set(\.searchQuery, "pol"))) {
            $0.searchQuery = "pol"
        }
        #expect(store.state.filteredLanguages == [.pl])

        await store.send(.selectLanguage(.pl)) {
            $0.$selectedLanguage.withLock { $0 = .pl }
        }
        await store.receive(\.delegate.languageChanged)

        // Reset back to English
        await store.send(.binding(.set(\.searchQuery, "ang"))) {
            $0.searchQuery = "ang"
        }
        #expect(store.state.filteredLanguages == [.en])
        await store.send(.selectLanguage(.en)) {
            $0.$selectedLanguage.withLock { $0 = .en }
        }
        await store.receive(\.delegate.languageChanged)
    }

    @Test("Settings unit switch, journal CSV/JSON export, and permanent Account Deletion")
    func settingsUnitsExportAndDeleteAccount() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        for plant in MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs) {
            try await db.upsertPlant(plant)
        }
        for action in MockBotanicalSeed.makeDefaultCareActions(nowMs: nowMs) {
            try await db.upsertCareAction(action)
        }

        let mediaErased = LockIsolated(false)
        let notificationsCancelled = LockIsolated(false)
        let widgetsReloaded = LockIsolated(0)
        let accountRevoked = LockIsolated(false)

        var media = MediaClient.previewValue
        media.eraseAllMedia = { mediaErased.setValue(true) }

        var notif = NotificationClient.previewValue
        notif.cancelAllScheduled = { notificationsCancelled.setValue(true) }

        let api = MockAPIClient(nowMs: nowMs).asAPIClient()
        var auth = AuthClient.live(apiClient: api, tokenStore: KeychainTokenStore(backend: .inMemory))
        auth.deleteAccountWithFreshToken = { _ in
            accountRevoked.setValue(true)
            return AccountDeletionResponse(deletedAt: nowMs)
        }

        let store = TestStore(initialState: SettingsFeature.State(isSignedIn: true, isLiveAPIMode: false)) {
            SettingsFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.authClient = auth
            $0.mediaClient = media
            $0.notificationClient = notif
            $0.storeKitClient = .mock()
            $0.widgetClient = WidgetClient(
                updateSnapshot: { _ in },
                reloadTimelines: { widgetsReloaded.withValue { $0 += 1 } }
            )
            $0.date.now = fixedNow
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Measurement unit switch Metric -> Imperial
        await store.send(.selectMeasurementUnit(.imperial))
        await store.receive(\.delegate.unitChanged)
        #expect(store.state.unit == .imperial)
        #expect(widgetsReloaded.value >= 1)

        // Export Plant Journal in CSV and JSON
        await store.send(.exportFormatTapped(.csv))
        await store.receive(\.exportCompleted)
        #expect(store.state.exportedFileURL?.pathExtension == "csv")
        #expect((store.state.lastExportedByteCount ?? 0) > 20)

        await store.send(.exportFormatTapped(.json))
        await store.receive(\.exportCompleted)
        #expect(store.state.exportedFileURL?.pathExtension == "json")
        #expect((store.state.lastExportedByteCount ?? 0) > 50)

        // Guideline 5.1.1(v): Permanent Account Deletion erases DB, media, notifications, and Apple token
        await store.send(.deleteAccountRowTapped) {
            $0.isShowingDeleteConfirmation = true
        }
        await store.send(.confirmDeleteAccountTapped) {
            $0.isDeletingAccount = true
        }
        await store.receive(\.deleteAccountCompleted) {
            $0.isShowingDeleteConfirmation = false
            $0.isDeletingAccount = false
            $0.isSignedIn = false
        }
        await store.receive(\.delegate.accountDeleted)

        #expect(accountRevoked.value)
        #expect(mediaErased.value)
        #expect(notificationsCancelled.value)
        #expect(try await db.fetchActivePlants(nil).isEmpty)
        #expect(try await db.fetchActiveRooms().isEmpty)

        // Restore default metric unit so shared storage stays clean
        await store.send(.selectMeasurementUnit(.metric))
    }

    @Test("Live account deletion requires fresh Apple token and preserves local data if cloud deletion fails")
    func failedCloudAccountDeletionPreservesLocalDataAndSurfacesError() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        for plant in MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs) {
            try await db.upsertPlant(plant)
        }

        let mediaErased = LockIsolated(false)
        let receivedTokens = LockIsolated<[String]>([])
        var media = MediaClient.previewValue
        media.eraseAllMedia = { mediaErased.setValue(true) }

        let api = MockAPIClient(nowMs: nowMs).asAPIClient()
        var auth = AuthClient.live(apiClient: api, tokenStore: KeychainTokenStore(backend: .inMemory))
        auth.deleteAccountWithFreshToken = { token in
            receivedTokens.withValue { $0.append(token) }
            throw SaviaError.serverUnavailable
        }

        let initialState = SettingsFeature.State(isSignedIn: true, isLiveAPIMode: true)
        #expect(initialState.accountDisplayName == nil)

        let store = TestStore(initialState: initialState) {
            SettingsFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.authClient = auth
            $0.mediaClient = media
            $0.notificationClient = .previewValue
            $0.storeKitClient = .mock()
            $0.widgetClient = .testValue
            $0.date.now = fixedNow
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Calling confirmDeleteAccountTapped without fresh SIWA token in live mode refuses safely
        await store.send(.confirmDeleteAccountTapped) {
            $0.statusMessage = SaviaError.accountDeletionRequiresFreshSignIn.consumerMessage(in: .en)
        }
        #expect(receivedTokens.value.isEmpty)
        #expect(try await db.fetchActivePlants(nil).count == 4)

        // Fresh Apple token reaches cloud, cloud throws -> local data MUST remain intact
        await store.send(.confirmDeleteAccountWithFreshToken("fresh-apple-jwt-123")) {
            $0.isDeletingAccount = true
        }
        await store.receive(\.deleteAccountCompleted) {
            $0.isDeletingAccount = false
            $0.isSignedIn = true
            $0.statusMessage = SaviaError.serverUnavailable.consumerMessage(in: .en)
        }

        #expect(receivedTokens.value == ["fresh-apple-jwt-123"])
        #expect(!mediaErased.value)
        #expect(try await db.fetchActivePlants(nil).count == 4)
        #expect(try await db.fetchActiveRooms().count == 2)
        #expect(store.state.deleteSheetErrorMessage == SaviaError.serverUnavailable.consumerMessage(in: .en))
    }

    @Test("Offline preference changes persist to SQLite, enqueue sync patch, reschedule alerts, and sign-out confirms")
    func offlinePreferencesAndSignOutConfirmation() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) { try await db.upsertRoom(room) }
        for plant in MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs) { try await db.upsertPlant(plant) }
        for job in MockBotanicalSeed.makeDefaultProactiveJobs(nowMs: nowMs) { try await db.upsertProactiveJob(job) }

        var offlineAPI = MockAPIClient(nowMs: nowMs).asAPIClient()
        offlineAPI.updatePreferences = { _ in throw SaviaError.offline }

        let scheduledCount = LockIsolated(0)
        var notif = NotificationClient.previewValue
        notif.scheduleGroupedRoomAlerts = { _ in scheduledCount.withValue { $0 += 1 } }

        let store = TestStore(initialState: SettingsFeature.State(isSignedIn: true, isLiveAPIMode: false)) {
            SettingsFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = offlineAPI
            $0.authClient = .previewValue
            $0.mediaClient = .previewValue
            $0.notificationClient = notif
            $0.storeKitClient = .mock()
            $0.widgetClient = .testValue
            $0.date.now = fixedNow
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Tapping signed-in account row opens confirmation instead of signing out immediately
        await store.send(.signOutRowTapped) {
            $0.isShowingSignOutConfirmation = true
        }
        #expect(store.state.isSignedIn)

        // Switching to Imperial while offline persists to SQLite, enqueues offline patch, and reschedules alerts
        await store.send(.selectMeasurementUnit(.imperial))
        await store.receive(\.delegate.unitChanged)

        let updatedUser = try await db.fetchPrimaryUser()
        #expect(updatedUser?.measurementUnit == .imperial)
        let offlineItems = try await db.fetchPendingOfflineItems()
        #expect(offlineItems.contains(where: { $0.kind == .preferencesPatch }))
        #expect(scheduledCount.value >= 1)

        // Restore metric default cleanly
        await store.send(.selectMeasurementUnit(.metric))
    }
}
