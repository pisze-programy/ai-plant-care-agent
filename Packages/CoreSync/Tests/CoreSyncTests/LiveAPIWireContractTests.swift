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

    private var responses: [(Data, Int)]
    private(set) var captures: [Capture] = []

    init(responses: [(String, Int)]) {
        self.responses = responses.map { (Data($0.0.utf8), $0.1) }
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
        let next = responses.isEmpty ? (Data("{}".utf8), 200) : responses.removeFirst()
        let url = request.url ?? URL(filePath: "/")
        guard let http = HTTPURLResponse(url: url, statusCode: next.1, httpVersion: "HTTP/1.1", headerFields: nil) else {
            throw SaviaError.serverUnavailable
        }
        return (next.0, http)
    }

    func allCaptures() -> [Capture] { captures }
}

private enum WireFixtures {
    static let chatTurn = """
    {
      "run_id": "run_1",
      "thread_id": "thr_1",
      "state": "completed",
      "replayed": false,
      "degraded_to_tier1": false,
      "assistant_message_id": "msg_99",
      "response": {
        "mode": "act_and_reply",
        "language": "EN",
        "assistant_message": "Your Monstera is ready for 500 ml today.",
        "compact_summary": "Suggested 500 ml for Monstera.",
        "clarification_chips": [
          { "chip_id": "c1", "label": "Still damp", "payload_text": "Soil is still damp" }
        ],
        "action_cards": [
          {
            "card_id": "card_1",
            "plant_id": "plt_monstera",
            "title": "Water Monstera",
            "subtitle": "Top 3 cm is dry",
            "chips": [
              { "label": "Watered 500 ml", "action_type": "water", "amount_ml": 500, "requires_photo": false }
            ]
          }
        ],
        "tool_receipts": [
          {
            "audit_id": "aud_7",
            "tool_name": "schedule_proactive_check",
            "summary_1line": "Reminder set · Dec 19",
            "undoable": true
          }
        ],
        "citations": [
          { "title": "RHS", "url": "https://www.rhs.org.uk" }
        ]
      }
    }
    """

    static let photoRetake = """
    {
      "photo_id": "img_10",
      "kind": "onboarding",
      "width": 1600,
      "height": 1200,
      "captured_at": 1765483200000,
      "plant_id": null,
      "room_id": null,
      "deduplicated": false,
      "onboarding": {
        "status": "needs_retake",
        "confidence": 0.2,
        "plantId": null,
        "threadId": null,
        "auditId": null,
        "proactiveJobId": null,
        "suggestedNickname": null,
        "speciesCommon": null,
        "speciesScientific": null,
        "careProfile": null,
        "consumerMessage": "Please retake in brighter light.",
        "clarificationChips": []
      }
    }
    """

    static let authResponse = """
    {
      "access_token": "jwt_1",
      "expires_in": 900,
      "refresh_token": "ref_1",
      "device_id": "dev_1",
      "user": {
        "id": "usr_1",
        "preferred_language": "pl",
        "measurement_unit": "metric",
        "reminder_time": "08:30",
        "quiet_hours_start": "22:00",
        "quiet_hours_end": "08:00",
        "timezone": "Europe/Warsaw",
        "has_active_subscription": false,
        "ai_daily_quota": -1,
        "created_at": 1765483200000,
        "updated_at": 1765483200000
      }
    }
    """

    static let prefsResponse = """
    {
      "user": {
        "id": "usr_1",
        "preferred_language": "en",
        "measurement_unit": "imperial",
        "reminder_time": "09:00",
        "quiet_hours_start": "22:00",
        "quiet_hours_end": "08:00",
        "timezone": "UTC",
        "has_active_subscription": true,
        "ai_daily_quota": 200,
        "created_at": 1765483200000,
        "updated_at": 1765483300000
      }
    }
    """

    static let flagsResponse = """
    {
      "flags": {
        "ai_agent_enabled": true,
        "ai_photo_onboarding_enabled": true,
        "ai_proactive_crons_enabled": true,
        "ai_expert_subagent_enabled": true,
        "ai_web_search_enabled": true,
        "ai_paywall_enabled": false,
        "ai_provider": "gemini"
      },
      "entitlements": {
        "has_active_subscription": false,
        "is_unlimited_beta": true,
        "daily_limit": 250
      }
    }
    """

    static let deleteResponse = """
    {
      "deleted": true,
      "deleted_at_utc": "2026-12-11T21:00:00.000Z",
      "r2_objects_purged": 4,
      "cleanup_queued": false
    }
    """

    static let dossierResponse = """
    {
      "room": {
        "id": "rm_1",
        "name": "Living Room",
        "light_notes": "East window",
        "placement_photo_id": null,
        "updated_at": 1765483200000
      },
      "placement_photo": null,
      "plants": [
        {
          "id": "plt_1",
          "nickname": "Monstera",
          "species_common": "Monstera",
          "species_scientific": "Monstera deliciosa",
          "health_status": "healthy",
          "primary_photo_id": null,
          "last_watered_at": null,
          "next_check_at": null,
          "paused_until": null,
          "care_profile": { "water_volume_ml": 500 },
          "updated_at": 1765483200000
        }
      ],
      "recent_care": [],
      "memory_summary": {
        "room_notes": { "light": "Bright east light" },
        "highlights": []
      },
      "upcoming_checks": []
    }
    """

    static let actionLogResponse = """
    {
      "action": {
        "id": "act_1",
        "plant_id": "plt_1",
        "room_id": "rm_1",
        "action_type": "water",
        "amount_ml": 400,
        "summary_1line": "Watered 400 ml",
        "source": "chat_chip",
        "performed_at": 1765483200000
      },
      "audit_id": "aud_55"
    }
    """

    static let actionLogReplayNullAudit = """
    {
      "action": {
        "id": "act_1",
        "plant_id": "plt_1",
        "room_id": "rm_1",
        "action_type": "water",
        "amount_ml": 400,
        "summary_1line": "Watered 400 ml",
        "source": "chat_chip",
        "performed_at": 1765483200000
      },
      "audit_id": null
    }
    """

    static let chatTurnPolish = """
    {
      "run_id": "run_pl",
      "thread_id": "thr_pl",
      "state": "completed",
      "replayed": false,
      "degraded_to_tier1": false,
      "assistant_message_id": "msg_pl",
      "response": {
        "mode": "escalate_expert",
        "language": "PL",
        "assistant_message": "Ziemia jest zbyt wilgotna.",
        "compact_summary": "Wstrzymaj podlewanie.",
        "clarification_chips": [],
        "action_cards": [
          {
            "card_id": "card_pl",
            "plant_id": "plt_ficus",
            "title": "Plan ratunkowy",
            "subtitle": "Przesusz podłoże",
            "chips": [
              { "label": "Ziemia wilgotna", "action_type": "soil_check", "amount_ml": null, "requires_photo": false }
            ]
          }
        ],
        "tool_receipts": [],
        "citations": [
          { "title": "RHS", "url": "https://www.rhs.org.uk" }
        ]
      }
    }
    """

    static let undoResponse = """
    {
      "audit_id": "aud_55",
      "undone": true,
      "already_undone": false,
      "entity_type": "care_action",
      "entity_id": "act_1",
      "restored_entity": { "plant_last_watered_at": null }
    }
    """

    static let runPollResponse = """
    {
      "run_id": "run_88",
      "thread_id": "thr_1",
      "state": "completed",
      "created_at": 1765483200000,
      "completed_at": 1765483205000,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let billingVerifyResponse = """
    {
      "active": true,
      "product_id": "com.piszeprogramy.savia.pro.monthly",
      "original_transaction_id": "1000001",
      "expires_at_utc": "2027-01-11T00:00:00.000Z",
      "daily_quota": 200
    }
    """

    static let syncPushResponse = """
    {
      "preferences_updated": true,
      "applied_rooms": 0,
      "applied_actions": 1,
      "skipped_action_ids": [],
      "applied_jobs": 0,
      "server_time_ms": 1765483500000
    }
    """

    static let syncPullResponse = """
    {
      "cursor": 1765483600000,
      "has_more": false,
      "changes": {
        "user": null,
        "rooms": [],
        "plants": [],
        "care_actions": [],
        "proactive_jobs": []
      }
    }
    """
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
}
