import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation

public enum PhotoVariant: String, CaseIterable, Codable, Hashable, Sendable {
    case full
    case thumb
}

/// Canonical cloud API dependency interface covering every Savia Worker endpoint.
/// Swap path matches `docs/08-integration-swap-guide.md` Section 7.1.
@DependencyClient
public struct APIClient: Sendable {
    public var authenticateWithApple: @Sendable (AppleAuthRequest) async throws -> AuthSession
    public var refreshSession: @Sendable (_ refreshToken: String) async throws -> AuthSession
    public var logout: @Sendable () async throws -> Void
    public var deleteAccount: @Sendable (_ freshIdentityToken: String) async throws -> AccountDeletionResponse
    public var updatePreferences: @Sendable (PreferencesPatchRequest) async throws -> UserRecord
    public var fetchFlags: @Sendable () async throws -> FeatureFlagSet
    public var registerPushToken: @Sendable (DevicePushTokenRequest) async throws -> Void
    public var ingestPhoto: @Sendable (PhotoIngestRequest) async throws -> PhotoIngestResponse
    public var downloadPhoto: @Sendable (_ photoId: String, _ variant: PhotoVariant) async throws -> Data
    public var sendChatTurn: @Sendable (ChatTurnRequest) async throws -> ChatTurnResponse
    public var pollRun: @Sendable (_ runId: String) async throws -> AIRunRecord
    public var pollRunResult: @Sendable (_ runId: String) async throws -> PolledRunResult
    public var logCareAction: @Sendable (CareActionLogRequest) async throws -> CareActionLogResponse
    public var undoTool: @Sendable (_ auditId: String) async throws -> UndoActionResponse
    public var fetchRoomJournal: @Sendable (_ roomId: String) async throws -> RoomJournalSnapshot
    public var pushSync: @Sendable (SyncPushRequest) async throws -> SyncPushResponse
    public var pullSync: @Sendable (_ cursor: Int64) async throws -> SyncPullResponse
    public var verifyStoreKitTransaction: @Sendable (_ signedJWS: String) async throws -> Bool = { _ in true }
}

extension APIClient: DependencyKey {
    public static var liveValue: APIClient {
        let environment = AppEnvironment.load()
        switch environment.apiMode {
        case .mock:
            return MockAPIClient.makeClient()
        case .live:
            @Dependency(\.tokenStore) var tokenStore
            return LiveAPIClient(environment: environment, tokenStore: tokenStore).makeClient()
        }
    }

    public static var previewValue: APIClient {
        MockAPIClient.makeClient()
    }
}

extension DependencyValues {
    public var apiClient: APIClient {
        get { self[APIClient.self] }
        set { self[APIClient.self] = newValue }
    }
}
