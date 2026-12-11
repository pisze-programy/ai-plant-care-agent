import Clocks
import CoreDomain
import CoreSync
import Foundation
import Testing

private actor WireCaptureTransport: HTTPTransport {
    struct Capture: Sendable {
        let path: String
        let method: String
        let bodyJSON: String
        let idempotencyKey: String?
        let acceptLanguage: String?
        let authorization: String?
    }

    private var planned: [Result<(Data, Int), Error>]
    private(set) var captures: [Capture] = []

    init(responses: [(String, Int)]) {
        self.planned = responses.map { .success((Data($0.0.utf8), $0.1)) }
    }

    init(results: [Result<(String, Int), Error>]) {
        self.planned = results.map { res in
            res.map { (Data($0.0.utf8), $0.1) }
        }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let bodyText = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        captures.append(
            Capture(
                path: request.url?.path ?? "",
                method: request.httpMethod ?? "",
                bodyJSON: bodyText,
                idempotencyKey: request.value(forHTTPHeaderField: "Idempotency-Key"),
                acceptLanguage: request.value(forHTTPHeaderField: "Accept-Language"),
                authorization: request.value(forHTTPHeaderField: "Authorization")
            )
        )
        let next = planned.isEmpty ? .success((Data("{}".utf8), 200)) : planned.removeFirst()
        switch next {
        case .success(let (data, status)):
            let url = request.url ?? URL(filePath: "/")
            guard let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                throw SaviaError.serverUnavailable
            }
            return (data, http)
        case .failure(let error):
            throw error
        }
    }

    func allCaptures() -> [Capture] { captures }
}

@Suite("LiveAPIClient Wire Contract Tests")
struct LiveAPIWireContractTests {
    private func makeLiveClient(
        transport: WireCaptureTransport,
        tokenStore: KeychainTokenStore = KeychainTokenStore(backend: .inMemory)
    ) throws -> APIClient {
        let baseURL = try #require(URL(string: "https://api.savia.app"))
        return LiveAPIClient(
            environment: AppEnvironment(apiMode: .live, apiBaseURL: baseURL),
            transport: transport,
            tokenStore: tokenStore,
            retryPolicy: .standard,
            clock: ImmediateClock()
        ).makeClient()
    }

    private func decodeJSONObject(_ raw: String) throws -> [String: Any] {
        let data = Data(raw.utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("POST /v1/chat/turn sends strict body and decodes backend SaviaAgentTurnOutput envelope")
    func chatTurnWireContract() async throws {
        let transport = WireCaptureTransport(responses: [(WireFixtures.chatTurn, 200)])
        let client = try makeLiveClient(transport: transport)

        let reply = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: "plt_monstera",
                message: "Should I water?",
                language: .en,
                measurementUnit: .metric,
                idempotencyKey: "idem-chat-12345"
            )
        )

        let capture = try #require(await transport.allCaptures().first)
        let body = try decodeJSONObject(capture.bodyJSON)
        #expect(body["language"] == nil)
        #expect(body["measurement_unit"] == nil)
        #expect(body["idempotency_key"] == nil)
        #expect(body["plant_id"] as? String == "plt_monstera")
        #expect(capture.idempotencyKey == "idem-chat-12345")

        #expect(reply.runId == "run_1")
        #expect(reply.threadId == "thr_1")
        #expect(reply.assistantMessage.id == "msg_99")
        #expect(reply.quickChips.count == 2)
        #expect(reply.quietChanges.first?.auditId == "aud_7")
        #expect(reply.actionCards.first?.sourceAttribution == "Care notes verified with RHS")
    }

    @Test("POST /v1/photos/ingest sends strict JSON body and decodes retake onboarding response")
    func photoIngestWireContract() async throws {
        let transport = WireCaptureTransport(responses: [(WireFixtures.photoRetake, 201)])
        let client = try makeLiveClient(transport: transport)

        let result = try await client.ingestPhoto(
            PhotoIngestRequest(
                kind: .onboarding,
                fullJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0]),
                thumbJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0]),
                sha256: String(repeating: "a", count: 64),
                width: 1600,
                height: 1200,
                triggerOnboarding: true
            )
        )

        let capture = try #require(await transport.allCaptures().first)
        let body = try decodeJSONObject(capture.bodyJSON)
        #expect(body["sha256"] == nil)
        #expect(body["language"] == nil)
        #expect(body["measurement_unit"] == nil)
        #expect(result.photo.id == "img_10")
        #expect(result.photoQuality == .blurry)
        #expect(result.retakeGuidance == "Please retake in brighter light.")
    }

    @Test("Actions log, tool undo, run polling, and StoreKit billing verify match backend")
    func actionsUndoRunsAndBillingWireContracts() async throws {
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.actionLogResponse, 201),
            (WireFixtures.undoResponse, 200),
            (WireFixtures.runPollResponse, 200),
            (WireFixtures.billingVerifyResponse, 200)
        ])
        let client = try makeLiveClient(transport: transport)

        let logged = try await client.logCareAction(
            CareActionLogRequest(
                plantId: "plt_1",
                roomId: "rm_1",
                actionType: .water,
                amountMl: 400,
                source: .chatChip,
                performedAt: 1_765_483_200_000,
                idempotencyKey: "idem-act-1"
            )
        )
        #expect(logged.careAction.id == "act_1")
        #expect(logged.quietChange?.auditId == "aud_55")

        let undone = try await client.undoTool("aud_55")
        #expect(undone.auditId == "aud_55")

        let polled = try await client.pollRun("run_88")
        #expect(polled.id == "run_88")
        #expect(polled.state == .completed)

        let verified = try await client.verifyStoreKitTransaction("signed.jws.token")
        #expect(verified == true)

        let captures = await transport.allCaptures()
        let actionBody = try decodeJSONObject(captures[0].bodyJSON)
        #expect(actionBody["room_id"] == nil)
        #expect(actionBody["idempotency_key"] == nil)

        let billingBody = try decodeJSONObject(captures[3].bodyJSON)
        #expect(billingBody["signed_transaction_jws"] as? String == "signed.jws.token")
    }

    @Test("Auth, preferences, flags, and account deletion match backend envelopes")
    func authPrefsFlagsAndDeleteWireContracts() async throws {
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.authResponse, 200),
            (WireFixtures.prefsResponse, 200),
            (WireFixtures.flagsResponse, 200),
            (WireFixtures.deleteResponse, 200)
        ])
        let client = try makeLiveClient(transport: transport)

        let session = try await client.authenticateWithApple(
            AppleAuthRequest(identityToken: "tok", authorizationCode: "code")
        )
        #expect(session.user.id == "usr_1")
        #expect(session.user.preferredLanguage == .pl)

        let updatedUser = try await client.updatePreferences(PreferencesPatchRequest(measurementUnit: .imperial))
        #expect(updatedUser.measurementUnit == .imperial)

        let flags = try await client.fetchFlags()
        #expect(flags.aiDailyQuota == -1)

        let deleted = try await client.deleteAccount("fresh-tok")
        #expect(deleted.deletedAt > 0)
    }

    @Test("Room dossier and Sync Push/Pull match strict backend envelopes")
    func dossierAndSyncWireContracts() async throws {
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.dossierResponse, 200),
            (WireFixtures.undoResponse, 200),
            (WireFixtures.syncPushResponse, 200),
            (WireFixtures.syncPullResponse, 200)
        ])
        let client = try makeLiveClient(transport: transport)

        let journal = try await client.fetchRoomJournal("rm_1")
        #expect(journal.room.name == "Living Room")
        #expect(journal.plants.count == 1)
        #expect(journal.roomMemories == ["Bright east light"])

        let actionData = try JSONEncoder().encode(
            CareActionLogRequest(
                plantId: "plt_1",
                actionType: .water,
                amountMl: 300,
                summary1Line: "Watered 300 ml",
                source: .notificationAction,
                performedAt: 1_765_483_200_000
            )
        )
        let actionPayload = try #require(String(data: actionData, encoding: .utf8))
        let pushResult = try await client.pushSync(
            SyncPushRequest(items: [
                OfflineQueueItem(id: "q-undo", kind: .undoAction, payloadJson: #"{"audit_id":"aud_55"}"#, createdAt: 1),
                OfflineQueueItem(id: "q-act", kind: .careAction, payloadJson: actionPayload, createdAt: 2)
            ])
        )
        #expect(Set(pushResult.acceptedIds) == Set(["q-undo", "q-act"]))

        let pullResult = try await client.pullSync(0)
        #expect(pullResult.cursor == 1_765_483_600_000)

        let captures = await transport.allCaptures()
        let syncPushBody = try decodeJSONObject(captures[2].bodyJSON)
        #expect(syncPushBody["items"] == nil)
        #expect(syncPushBody["care_actions"] != nil)
    }

    @Test("Shared tokenStore propagates Bearer JWT on sign-in and omits it immediately after sign-out")
    func sharedTokenStoreLifecycleAndPolishAttributionAndNullAuditReplay() async throws {
        let sharedStore = KeychainTokenStore(backend: .inMemory)
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.authResponse, 200),
            (WireFixtures.chatTurnPolish, 200),
            (#"{"ok":true}"#, 200),
            (WireFixtures.actionLogReplayNullAudit, 200)
        ])
        let apiClient = try makeLiveClient(transport: transport, tokenStore: sharedStore)
        let authClient = AuthClient.live(apiClient: apiClient, tokenStore: sharedStore)

        _ = try await authClient.completeAppleSignIn(
            AppleSignInCredentialPayload(
                identityToken: "siwa-token",
                authorizationCode: "siwa-code",
                userIdentifier: "apple-user"
            )
        )

        let polishReply = try await apiClient.sendChatTurn(
            ChatTurnRequest(plantId: "plt_ficus", message: "Brązowe plamy", language: .pl)
        )
        #expect(polishReply.actionCards.first?.sourceAttribution == "Wskazówki potwierdzone przez RHS")

        try await authClient.signOut()

        let replayLog = try await apiClient.logCareAction(
            CareActionLogRequest(
                plantId: "plt_1",
                actionType: .water,
                amountMl: 400,
                source: .chatChip,
                performedAt: 1_765_483_200_000
            )
        )
        #expect(replayLog.quietChange == nil)

        let captures = await transport.allCaptures()
        #expect(captures[1].authorization == "Bearer jwt_1")
        #expect(captures[3].authorization == nil)
    }

    @Test("LiveAPIClient auto-refreshes expired JWT once on 401 and fails fast offline with 0 retries")
    func liveAutoRefreshAndOfflineFailFast() async throws {
        let store = KeychainTokenStore(backend: .inMemory)
        try await store.save(
            StoredAuthTokens(accessToken: "expired-jwt", refreshToken: "refresh-1", expiresAt: 1, userId: "usr_1")
        )
        let refreshedAuth = """
        { "access_token": "fresh-jwt", "expires_in": 900, "refresh_token": "refresh-2", "device_id": "dev_1" }
        """
        let transport = WireCaptureTransport(responses: [
            ("{}", 401),
            (refreshedAuth, 200),
            (WireFixtures.runPollResponse, 200)
        ])
        let client = try makeLiveClient(transport: transport, tokenStore: store)

        let run = try await client.pollRun("run_88")
        #expect(run.id == "run_88")

        let captures = await transport.allCaptures()
        #expect(captures.count == 3)
        #expect(captures[0].authorization == "Bearer expired-jwt")
        #expect(captures[1].path == "/v1/auth/refresh")
        #expect(captures[2].authorization == "Bearer fresh-jwt")

        let offlineTransport = WireCaptureTransport(results: [
            .failure(URLError(.notConnectedToInternet))
        ])
        let offlineClient = try makeLiveClient(transport: offlineTransport, tokenStore: store)
        await #expect(throws: SaviaError.offline) {
            _ = try await offlineClient.pollRun("run_88")
        }
        #expect(await offlineTransport.allCaptures().count == 1)
    }

    @Test("LiveAPIMappers preserves rich ActionCards, non-onboarding photo quality, promptGoal, and revertedActionId")
    func richMappersParity() async throws {
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.richChatResponse, 200),
            (WireFixtures.chatPhotoBlurry, 201),
            (WireFixtures.dossierWithGoal, 200),
            (WireFixtures.undoResponse, 200)
        ])
        let client = try makeLiveClient(transport: transport)

        let turn = try await client.sendChatTurn(ChatTurnRequest(plantId: "plt_1", message: "Help"))
        #expect(turn.actionCards.count == 2)
        #expect(turn.actionCards[0].steps.count == 1)
        #expect(turn.actionCards[0].roomReassurance == "Neighbors look happy")
        #expect(turn.actionCards[0].comparison?.earlierPhotoId == "p_old")
        #expect(turn.actionCards[1].kind == .confirmationRequired)
        #expect(turn.actionCards[1].confirmationActionId == "del_123")

        let photo = try await client.ingestPhoto(
            PhotoIngestRequest(
                kind: .chatAttachment,
                fullJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0]),
                thumbJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0]),
                sha256: String(repeating: "b", count: 64),
                width: 1600,
                height: 1200,
                triggerOnboarding: false
            )
        )
        #expect(photo.photoQuality == .blurry)
        #expect(photo.retakeGuidance == "Hold steady in bright light.")

        let dossier = try await client.fetchRoomJournal("rm_1")
        #expect(dossier.upcomingChecks.first?.promptGoal == "Check top 3 cm")

        let undone = try await client.undoTool("aud_55")
        #expect(undone.revertedActionId == "act_1")
    }

    @Test("POST /v1/chat/turn decodes in-progress idempotent replay and GET /v1/runs/:id hydrates completed reply")
    func inProgressReplayAndRunPollHydrationWireContract() async throws {
        let transport = WireCaptureTransport(responses: [
            (WireFixtures.chatTurnPendingReplay, 200),
            (WireFixtures.chatTurnPendingQueued, 202),
            (WireFixtures.runPollInProgress, 200),
            (WireFixtures.runPollCompletedHydrated, 200),
            (WireFixtures.chatTurnFailedReplay, 200)
        ])
        let client = try makeLiveClient(transport: transport)

        // HTTP 200 executing_tools replay with response: null decodes cleanly as pending replay
        let pending200 = try await client.sendChatTurn(
            ChatTurnRequest(plantId: "plt_monstera", message: "Should I water?", idempotencyKey: "idem-replay-42")
        )
        #expect(pending200.runId == "run_replay_42")
        #expect(pending200.threadId == "thr_1")
        #expect(pending200.isPendingReplay == true)
        #expect(pending200.pendingRunState == .executingTools)

        // HTTP 202 queued replay with response: null also decodes cleanly
        let pending202 = try await client.sendChatTurn(
            ChatTurnRequest(plantId: "plt_monstera", message: "Should I water?", idempotencyKey: "idem-queued-43")
        )
        #expect(pending202.runId == "run_queued_43")
        #expect(pending202.isPendingReplay == true)
        #expect(pending202.pendingRunState == .queued)

        // GET /v1/runs/:id while in-progress reports isInProgress and nil response
        let inProgressPoll = try await client.pollRunResult("run_replay_42")
        #expect(inProgressPoll.run.id == "run_replay_42")
        #expect(inProgressPoll.run.state == .executingTools)
        #expect(inProgressPoll.isInProgress == true)
        #expect(inProgressPoll.response == nil)

        // GET /v1/runs/:id once completed hydrates full ChatTurnResponse
        let completedPoll = try await client.pollRunResult("run_replay_42")
        #expect(completedPoll.run.id == "run_replay_42")
        #expect(completedPoll.run.state == .completed)
        #expect(completedPoll.run.completedAt == 1_765_483_205_000)
        #expect(completedPoll.isInProgress == false)

        let hydrated = try #require(completedPoll.response)
        #expect(hydrated.isPendingReplay == false)
        #expect(hydrated.runId == "run_replay_42")
        #expect(hydrated.threadId == "thr_1")
        #expect(hydrated.assistantMessage.id == "msg_hydrated_42")
        #expect(hydrated.assistantMessage.contentText.contains("450 ml"))
        #expect(hydrated.assistantMessage.createdAt == 1_765_483_205_000)
        #expect(hydrated.quickChips.count == 2)
        #expect(hydrated.actionCards.first?.sourceAttribution == "Care notes verified with RHS")
        #expect(hydrated.quietChanges.first?.auditId == "aud_poll_9")

        // Failed replay with response: null throws serverUnavailable instead of emitting a blank reply
        await #expect(throws: SaviaError.serverUnavailable) {
            _ = try await client.sendChatTurn(
                ChatTurnRequest(plantId: "plt_monstera", message: "Retry", idempotencyKey: "idem-failed-44")
            )
        }

        let captures = await transport.allCaptures()
        #expect(captures[2].path == "/v1/runs/run_replay_42")
        #expect(captures[2].method == "GET")
        #expect(captures[3].path == "/v1/runs/run_replay_42")
    }
}
