import Clocks
import CoreDomain
import Foundation

/// Minimal HTTP transport abstraction enabling deterministic retry and header tests.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SaviaError.serverUnavailable
        }
        return (data, httpResponse)
    }
}

/// Bounded retry policy enforcing anti-loop safety:
/// - Maximum 2 retries (3 total attempts) on transient network/5xx errors.
/// - ZERO retries on 4xx or 429 responses to prevent runaway quota/billing loops.
public struct RetryPolicy: Equatable, Sendable {
    public let maxRetries: Int
    public let baseDelayMilliseconds: Int

    public init(maxRetries: Int = 2, baseDelayMilliseconds: Int = 250) {
        self.maxRetries = min(max(maxRetries, 0), 2)
        self.baseDelayMilliseconds = max(baseDelayMilliseconds, 0)
    }

    public static let standard = RetryPolicy(maxRetries: 2, baseDelayMilliseconds: 250)

    public func delay(forRetryAttempt attempt: Int) -> Duration {
        let multiplier = 1 << max(0, attempt - 1)
        return .milliseconds(baseDelayMilliseconds * multiplier)
    }

    public static func shouldRetry(statusCode: Int) -> Bool {
        statusCode >= 500 && statusCode <= 599
    }
}

/// Actor tracking active in-flight chat turns to prevent concurrent duplicate turn storms.
public actor InFlightRunGuard {
    private var activeScopes: [String: String] = [:]

    public init() {}

    public func acquire(scopeKey: String, runId: String) throws {
        if activeScopes[scopeKey] != nil {
            throw SaviaError.requestInFlight
        }
        activeScopes[scopeKey] = runId
    }

    public func release(scopeKey: String) {
        activeScopes.removeValue(forKey: scopeKey)
    }

    public func currentRunId(for scopeKey: String) -> String? {
        activeScopes[scopeKey]
    }
}

/// Production HTTP client targeting the Cloudflare Worker (`docs/08-integration-swap-guide.md` Section 7.1).
/// Uses strict internal wire DTOs (`LiveAPIWireRequests`, `LiveAPIWireResponses`, `LiveAPIMappers`)
/// matching `backend/src/routes/*.ts` verbatim while preserving `APIClient`'s Swift domain contract.
public final class LiveAPIClient: Sendable {
    public let environment: AppEnvironment
    private let transport: any HTTPTransport
    private let tokenStore: KeychainTokenStore
    private let retryPolicy: RetryPolicy
    private let clock: any Clock<Duration>
    private let inFlightGuard: InFlightRunGuard
    private let preferenceProvider: @Sendable () -> (AppLanguage, MeasurementUnit)

    public init(
        environment: AppEnvironment,
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        tokenStore: KeychainTokenStore = KeychainTokenStore(),
        retryPolicy: RetryPolicy = .standard,
        clock: any Clock<Duration> = ContinuousClock(),
        inFlightGuard: InFlightRunGuard = InFlightRunGuard(),
        preferenceProvider: @escaping @Sendable () -> (AppLanguage, MeasurementUnit) = LiveAPIClient.defaultPreferences
    ) {
        self.environment = environment
        self.transport = transport
        self.tokenStore = tokenStore
        self.retryPolicy = retryPolicy
        self.clock = clock
        self.inFlightGuard = inFlightGuard
        self.preferenceProvider = preferenceProvider
    }

    public func makeClient() -> APIClient {
        APIClient(
            authenticateWithApple: { [self] in try await authenticate($0) },
            refreshSession: { [self] in try await refresh($0) },
            logout: { [self] in try await sendEmptyResponse(path: "/v1/auth/logout", method: "POST") },
            deleteAccount: { [self] in try await performDeleteAccount($0) },
            updatePreferences: { [self] in try await performUpdatePreferences($0) },
            fetchFlags: { [self] in try await performFetchFlags() },
            registerPushToken: { [self] in
                try await sendEmptyResponse(path: "/v1/devices/push-token", method: "POST", body: $0)
            },
            ingestPhoto: { [self] in try await performPhotoIngest($0) },
            downloadPhoto: { [self] id, variant in try await downloadRaw(path: "/v1/photos/\(id)/\(variant.rawValue)") },
            sendChatTurn: { [self] in try await executeChatTurn($0) },
            pollRun: { [self] in try await performPollRun($0) },
            pollRunResult: { [self] in try await performPollRunResult($0) },
            logCareAction: { [self] in try await performLogCareAction($0) },
            undoTool: { [self] in try await performUndoTool($0) },
            fetchRoomJournal: { [self] in try await performFetchRoomJournal($0) },
            pushSync: { [self] in try await performSyncPush($0) },
            pullSync: { [self] in try await performSyncPull($0) },
            verifyStoreKitTransaction: { [self] in try await performVerifyBilling($0) }
        )
    }

    public static func defaultPreferences() -> (AppLanguage, MeasurementUnit) {
        let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
        let language = defaults.string(forKey: AppGroupConstants.appLanguageKey)
            .flatMap(AppLanguage.init(rawValue:)) ?? .en
        let unit = defaults.string(forKey: AppGroupConstants.measurementUnitKey)
            .flatMap(MeasurementUnit.init(rawValue:)) ?? .metric
        return (language, unit)
    }
}

private extension LiveAPIClient {
    func currentUserId() async -> String {
        await tokenStore.load()?.userId ?? ""
    }

    func nowEpochMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    func authenticate(_ request: AppleAuthRequest) async throws -> AuthSession {
        let wire: WireAuthResponse = try await sendJSON(
            path: "/v1/auth/apple",
            method: "POST",
            body: request,
            requiresAuth: false
        )
        return LiveAPIMappers.mapAuthSession(wire, fallbackUserId: "", nowMs: nowEpochMs())
    }

    func refresh(_ refreshToken: String) async throws -> AuthSession {
        let wire: WireAuthResponse = try await sendJSON(
            path: "/v1/auth/refresh",
            method: "POST",
            body: WireRefreshSessionRequest(refreshToken: refreshToken),
            requiresAuth: false
        )
        let fallbackUserId = await currentUserId()
        return LiveAPIMappers.mapAuthSession(wire, fallbackUserId: fallbackUserId, nowMs: nowEpochMs())
    }

    func performDeleteAccount(_ freshIdentityToken: String) async throws -> AccountDeletionResponse {
        let wire: WireDeleteAccountResponse = try await sendJSON(
            path: "/v1/account",
            method: "DELETE",
            body: WireDeleteAccountRequest(identityToken: freshIdentityToken)
        )
        return LiveAPIMappers.mapAccountDeletion(wire, fallbackNowMs: nowEpochMs())
    }

    func performUpdatePreferences(_ patch: PreferencesPatchRequest) async throws -> UserRecord {
        let wire: WirePreferencesResponse = try await sendJSON(
            path: "/v1/me/preferences",
            method: "PATCH",
            body: patch
        )
        return LiveAPIMappers.mapUser(wire.user)
    }

    func performFetchFlags() async throws -> FeatureFlagSet {
        let wire: WireFlagsResponse = try await sendGet(path: "/v1/flags", requiresAuth: false)
        return LiveAPIMappers.mapFlags(wire)
    }

    func performVerifyBilling(_ signedJWS: String) async throws -> Bool {
        let wire: WireBillingVerifyResponse = try await sendJSON(
            path: "/v1/billing/verify",
            method: "POST",
            body: WireVerifyBillingRequest(signedTransactionJWS: signedJWS)
        )
        return wire.active
    }

    func executeChatTurn(_ request: ChatTurnRequest) async throws -> ChatTurnResponse {
        let scopeKey = request.threadId ?? request.plantId ?? request.roomId ?? "global-chat"
        try await inFlightGuard.acquire(scopeKey: scopeKey, runId: request.idempotencyKey)
        do {
            let wireBody = WireChatTurnRequest(from: request)
            let wire: WireChatTurnResponse = try await sendJSON(
                path: "/v1/chat/turn",
                method: "POST",
                body: wireBody,
                idempotencyKey: request.idempotencyKey,
                languageOverride: request.language,
                unitOverride: request.measurementUnit
            )
            await inFlightGuard.release(scopeKey: scopeKey)
            if wire.state == .failed && wire.response == nil {
                throw SaviaError.serverUnavailable
            }
            let userId = await currentUserId()
            return LiveAPIMappers.mapChatTurn(wire, userId: userId, nowMs: nowEpochMs())
        } catch {
            await inFlightGuard.release(scopeKey: scopeKey)
            throw error
        }
    }

    func performPhotoIngest(_ request: PhotoIngestRequest) async throws -> PhotoIngestResponse {
        let nowMs = nowEpochMs()
        let wireBody = WirePhotoIngestRequest(from: request, capturedAt: nowMs)
        let wire: WirePhotoIngestResponse = try await sendJSON(
            path: "/v1/photos/ingest",
            method: "POST",
            body: wireBody,
            idempotencyKey: request.idempotencyKey,
            languageOverride: request.language,
            unitOverride: request.measurementUnit
        )
        let userId = await currentUserId()
        return LiveAPIMappers.mapPhotoIngest(wire, request: request, userId: userId, nowMs: nowMs)
    }

    func performPollRun(_ runId: String) async throws -> AIRunRecord {
        try await performPollRunResult(runId).run
    }

    func performPollRunResult(_ runId: String) async throws -> PolledRunResult {
        let wire: WireRunPollResponse = try await sendGet(path: "/v1/runs/\(runId)")
        let userId = await currentUserId()
        return LiveAPIMappers.mapRunPollResult(wire, userId: userId, nowMs: nowEpochMs())
    }

    func performLogCareAction(_ request: CareActionLogRequest) async throws -> CareActionLogResponse {
        let wireBody = WireCareActionLogRequest(from: request)
        let wire: WireCareActionLogResponse = try await sendJSON(
            path: "/v1/actions/log",
            method: "POST",
            body: wireBody,
            idempotencyKey: request.idempotencyKey
        )
        let userId = await currentUserId()
        return LiveAPIMappers.mapCareActionLog(wire, userId: userId, nowMs: nowEpochMs())
    }

    func performUndoTool(_ auditId: String) async throws -> UndoActionResponse {
        let wire: WireUndoResponse = try await sendJSONWithoutBody(
            path: "/v1/tools/\(auditId)/undo",
            method: "POST"
        )
        let (language, _) = preferenceProvider()
        return LiveAPIMappers.mapUndo(wire, language: language, nowMs: nowEpochMs())
    }

    func performFetchRoomJournal(_ roomId: String) async throws -> RoomJournalSnapshot {
        let wire: WireRoomDossierResponse = try await sendGet(path: "/v1/rooms/\(roomId)/dossier")
        let userId = await currentUserId()
        return LiveAPIMappers.mapRoomJournal(wire, userId: userId)
    }

    func performSyncPush(_ request: SyncPushRequest) async throws -> SyncPushResponse {
        let partitioned = LiveAPIMappers.partitionOfflineQueue(request.items)
        var acceptedIds: [String] = []
        var serverTime = nowEpochMs()

        for undoEntry in partitioned.undoItems {
            _ = try await performUndoTool(undoEntry.auditId)
            acceptedIds.append(undoEntry.itemId)
        }

        let hasDeltaPayload = partitioned.pushBody.preferences != nil
            || !partitioned.pushBody.rooms.isEmpty
            || !partitioned.pushBody.careActions.isEmpty
            || !partitioned.pushBody.jobUpdates.isEmpty

        if hasDeltaPayload {
            let wire: WireSyncPushResponse = try await sendJSON(
                path: "/v1/sync/push",
                method: "POST",
                body: partitioned.pushBody
            )
            serverTime = wire.serverTimeMs
            let skipped = Set(wire.skippedActionIds)
            acceptedIds.append(contentsOf: partitioned.nonActionPushItemIds)
            for (actionId, itemId) in partitioned.pushItemIdsByActionId where !skipped.contains(actionId) {
                acceptedIds.append(itemId)
            }
        }

        return SyncPushResponse(acceptedIds: acceptedIds, serverTimestamp: serverTime)
    }

    func performSyncPull(_ cursor: Int64) async throws -> SyncPullResponse {
        let wire: WireSyncPullResponse = try await sendGet(path: "/v1/sync/pull?cursor=\(cursor)")
        return LiveAPIMappers.mapSyncPull(wire)
    }

    func sendGet<Response: Decodable>(path: String, requiresAuth: Bool = true) async throws -> Response {
        let data = try await sendWithAutoRefresh(requiresAuth: requiresAuth) {
            try await buildRequest(path: path, method: "GET", bodyData: nil, requiresAuth: requiresAuth)
        }
        return try decodeResponse(Response.self, from: data)
    }

    func sendJSON<Body: Encodable, Response: Decodable>(
        path: String,
        method: String,
        body: Body,
        requiresAuth: Bool = true,
        idempotencyKey: String? = nil,
        languageOverride: AppLanguage? = nil,
        unitOverride: MeasurementUnit? = nil
    ) async throws -> Response {
        let encodedBody = try JSONEncoder().encode(body)
        let data = try await sendWithAutoRefresh(requiresAuth: requiresAuth) {
            try await buildRequest(
                path: path,
                method: method,
                bodyData: encodedBody,
                requiresAuth: requiresAuth,
                idempotencyKey: idempotencyKey,
                languageOverride: languageOverride,
                unitOverride: unitOverride
            )
        }
        return try decodeResponse(Response.self, from: data)
    }

    func sendJSONWithoutBody<Response: Decodable>(
        path: String,
        method: String,
        requiresAuth: Bool = true
    ) async throws -> Response {
        let data = try await sendWithAutoRefresh(requiresAuth: requiresAuth) {
            try await buildRequest(path: path, method: method, bodyData: nil, requiresAuth: requiresAuth)
        }
        return try decodeResponse(Response.self, from: data)
    }

    func sendEmptyResponse(path: String, method: String, requiresAuth: Bool = true) async throws {
        _ = try await sendWithAutoRefresh(requiresAuth: requiresAuth) {
            try await buildRequest(path: path, method: method, bodyData: nil, requiresAuth: requiresAuth)
        }
    }

    func sendEmptyResponse<Body: Encodable>(
        path: String,
        method: String,
        body: Body,
        requiresAuth: Bool = true
    ) async throws {
        let encodedBody = try JSONEncoder().encode(body)
        _ = try await sendWithAutoRefresh(requiresAuth: requiresAuth) {
            try await buildRequest(path: path, method: method, bodyData: encodedBody, requiresAuth: requiresAuth)
        }
    }

    func downloadRaw(path: String) async throws -> Data {
        try await sendWithAutoRefresh(requiresAuth: true) {
            try await buildRequest(path: path, method: "GET", bodyData: nil, requiresAuth: true)
        }
    }

    /// Executes an authenticated request and refreshes an expired 15m JWT AT MOST ONCE on HTTP 401.
    func sendWithAutoRefresh(
        requiresAuth: Bool,
        makeRequest: () async throws -> URLRequest
    ) async throws -> Data {
        let initialRequest = try await makeRequest()
        do {
            return try await executeWithBoundedRetry(initialRequest)
        } catch SaviaError.unauthorized where requiresAuth {
            guard await attemptSingleTokenRefresh() else {
                throw SaviaError.unauthorized
            }
            let retriedRequest = try await makeRequest()
            return try await executeWithBoundedRetry(retriedRequest)
        }
    }

    func attemptSingleTokenRefresh() async -> Bool {
        guard let existing = await tokenStore.load(), !existing.refreshToken.isEmpty else {
            return false
        }
        do {
            let bodyData = try JSONEncoder().encode(
                WireRefreshSessionRequest(refreshToken: existing.refreshToken)
            )
            let refreshReq = try await buildRequest(
                path: "/v1/auth/refresh",
                method: "POST",
                bodyData: bodyData,
                requiresAuth: false
            )
            let data = try await executeWithBoundedRetry(refreshReq)
            let wire = try decodeResponse(WireAuthResponse.self, from: data)
            let session = LiveAPIMappers.mapAuthSession(
                wire,
                fallbackUserId: existing.userId,
                nowMs: nowEpochMs()
            )
            try await tokenStore.save(
                StoredAuthTokens(
                    accessToken: session.accessToken,
                    refreshToken: session.refreshToken,
                    expiresAt: session.expiresAt,
                    userId: session.user.id
                )
            )
            return true
        } catch {
            return false
        }
    }

    func buildRequest(
        path: String,
        method: String,
        bodyData: Data?,
        requiresAuth: Bool,
        idempotencyKey: String? = nil,
        languageOverride: AppLanguage? = nil,
        unitOverride: MeasurementUnit? = nil
    ) async throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: environment.apiBaseURL)?.absoluteURL else {
            throw SaviaError.invalidRequest(reason: "Invalid endpoint path")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.timeoutInterval = 30
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")

        let (defaultLanguage, defaultUnit) = preferenceProvider()
        urlRequest.setValue((languageOverride ?? defaultLanguage).localeIdentifier, forHTTPHeaderField: "Accept-Language")
        urlRequest.setValue((unitOverride ?? defaultUnit).rawValue, forHTTPHeaderField: "X-Measurement-Unit")

        if let idempotencyKey {
            urlRequest.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        }
        if let tokens = await tokenStore.load() {
            urlRequest.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        } else if requiresAuth {
            // Unauthenticated calls proceed to surface clean HTTP 401 when required.
        }
        if let bodyData {
            urlRequest.httpBody = bodyData
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return urlRequest
    }

    func executeWithBoundedRetry(_ request: URLRequest) async throws -> Data {
        var attempt = 0

        while true {
            do {
                let (data, response) = try await transport.data(for: request)
                let statusCode = response.statusCode
                if (200 ... 299).contains(statusCode) {
                    return data
                }
                if RetryPolicy.shouldRetry(statusCode: statusCode), attempt < retryPolicy.maxRetries {
                    attempt += 1
                    try await clock.sleep(for: retryPolicy.delay(forRetryAttempt: attempt))
                    continue
                }
                throw mapHTTPStatus(statusCode, response: response)
            } catch let saviaError as SaviaError {
                throw saviaError
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where isOfflineURLError(urlError) {
                // Fail fast with 0 retries when offline so actions queue immediately.
                throw SaviaError.offline
            } catch {
                if attempt < retryPolicy.maxRetries {
                    attempt += 1
                    try await clock.sleep(for: retryPolicy.delay(forRetryAttempt: attempt))
                    continue
                }
                throw mapTransportError(error)
            }
        }
    }

    func decodeResponse<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SaviaError.decodingFailed
        }
    }

    func mapHTTPStatus(_ statusCode: Int, response: HTTPURLResponse) -> SaviaError {
        switch statusCode {
        case 401, 403:
            return .unauthorized
        case 404:
            return .notFound
        case 429:
            let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            return .rateLimited(retryAfterSeconds: retryAfter)
        case 400 ... 499:
            return .invalidRequest(reason: "HTTP \(statusCode)")
        default:
            return .serverUnavailable
        }
    }

    func isOfflineURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    func mapTransportError(_ error: Error) -> SaviaError {
        if let urlError = error as? URLError, isOfflineURLError(urlError) {
            return .offline
        }
        return .serverUnavailable
    }
}
