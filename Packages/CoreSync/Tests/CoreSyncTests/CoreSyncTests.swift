import Clocks
import CoreDomain
import CorePersistence
import CoreSync
import Foundation
import Testing

private struct StubHTTPResponse: Sendable {
    let data: Data
    let status: Int
    let headers: [String: String]

    init(data: Data = Data(), status: Int, headers: [String: String] = [:]) {
        self.data = data
        self.status = status
        self.headers = headers
    }
}

private actor StubHTTPTransport: HTTPTransport {
    struct RecordedRequest: Sendable {
        let url: String
        let method: String
        let idempotencyKey: String?
        let acceptLanguage: String?
        let measurementUnit: String?
        let authorization: String?
    }

    private var plannedResponses: [Result<StubHTTPResponse, Error>]
    private(set) var recordedRequests: [RecordedRequest] = []

    init(responses: [Result<StubHTTPResponse, Error>]) {
        self.plannedResponses = responses
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recordedRequests.append(
            RecordedRequest(
                url: request.url?.absoluteString ?? "",
                method: request.httpMethod ?? "",
                idempotencyKey: request.value(forHTTPHeaderField: "Idempotency-Key"),
                acceptLanguage: request.value(forHTTPHeaderField: "Accept-Language"),
                measurementUnit: request.value(forHTTPHeaderField: "X-Measurement-Unit"),
                authorization: request.value(forHTTPHeaderField: "Authorization")
            )
        )

        let next = plannedResponses.isEmpty
            ? Result<StubHTTPResponse, Error>.success(StubHTTPResponse(status: 500))
            : plannedResponses.removeFirst()

        switch next {
        case .success(let stub):
            let url = request.url ?? URL(filePath: "/")
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: stub.status,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
            ) else {
                throw SaviaError.serverUnavailable
            }
            return (stub.data, response)
        case .failure(let error):
            throw error
        }
    }

    func requestCount() -> Int {
        recordedRequests.count
    }

    func allRequests() -> [RecordedRequest] {
        recordedRequests
    }
}

@Suite("CoreSync Tests")
struct CoreSyncTests {
    @Test("AppEnvironment enforces live HTTPS in Release builds and supports mock in Debug")
    func appEnvironmentRules() {
        let debugDefault = AppEnvironment.load(from: [:], isDebugBuild: true)
        #expect(debugDefault.apiMode == .mock)

        let debugLive = AppEnvironment.load(
            from: [
                "SAVIA_API_MODE": "live",
                "SAVIA_API_BASE_URL": "http://localhost:8787"
            ],
            isDebugBuild: true
        )
        #expect(debugLive.apiMode == .live)
        #expect(debugLive.apiBaseURL.absoluteString == "http://localhost:8787")

        let releaseAttemptMock = AppEnvironment.load(
            from: [
                "SAVIA_API_MODE": "mock",
                "SAVIA_API_BASE_URL": "http://insecure.example.com"
            ],
            isDebugBuild: false
        )
        #expect(releaseAttemptMock.apiMode == .live)
        #expect(releaseAttemptMock.apiBaseURL.scheme == "https")
        #expect(releaseAttemptMock.apiBaseURL.host == "api.savia.app")

        let releaseValidHTTPS = AppEnvironment.load(
            from: [
                "SAVIA_API_MODE": "mock",
                "SAVIA_API_BASE_URL": "https://staging.savia.app"
            ],
            isDebugBuild: false
        )
        #expect(releaseValidHTTPS.apiMode == .live)
        #expect(releaseValidHTTPS.apiBaseURL.absoluteString == "https://staging.savia.app")
    }

    @Test("Anti-loop retry policy retries 429 and 400 zero times")
    func neverRetries4xxOr429() async throws {
        let baseURL = try #require(URL(string: "https://api.savia.app"))
        let env = AppEnvironment(apiMode: .live, apiBaseURL: baseURL)

        let transport429 = StubHTTPTransport(responses: [
            .success(StubHTTPResponse(status: 429, headers: ["Retry-After": "45"]))
        ])
        let client429 = LiveAPIClient(
            environment: env,
            transport: transport429,
            tokenStore: KeychainTokenStore(backend: .inMemory),
            retryPolicy: .standard,
            clock: ImmediateClock()
        ).makeClient()

        await #expect(throws: SaviaError.rateLimited(retryAfterSeconds: 45)) {
            _ = try await client429.sendChatTurn(ChatTurnRequest(plantId: "p1", message: "Hi"))
        }
        #expect(await transport429.requestCount() == 1)

        let transport400 = StubHTTPTransport(responses: [
            .success(StubHTTPResponse(status: 400))
        ])
        let client400 = LiveAPIClient(
            environment: env,
            transport: transport400,
            tokenStore: KeychainTokenStore(backend: .inMemory),
            retryPolicy: .standard,
            clock: ImmediateClock()
        ).makeClient()

        await #expect(throws: SaviaError.invalidRequest(reason: "HTTP 400")) {
            _ = try await client400.sendChatTurn(ChatTurnRequest(plantId: "p1", message: "Hi"))
        }
        #expect(await transport400.requestCount() == 1)
    }

    @Test("5xx errors retry at most 2 times (3 attempts total) with stable Idempotency-Key and auth headers")
    func boundedRetryAndStableIdempotencyKey() async throws {
        let baseURL = try #require(URL(string: "https://api.savia.app"))
        let env = AppEnvironment(apiMode: .live, apiBaseURL: baseURL)
        let tokenStore = KeychainTokenStore(backend: .inMemory)
        try await tokenStore.save(
            StoredAuthTokens(
                accessToken: "jwt-test-token",
                refreshToken: "refresh-test",
                expiresAt: 2_000_000_000_000,
                userId: "u1"
            )
        )

        let transport500 = StubHTTPTransport(responses: [
            .success(StubHTTPResponse(status: 500)),
            .success(StubHTTPResponse(status: 502)),
            .success(StubHTTPResponse(status: 503)),
            .success(StubHTTPResponse(status: 200))
        ])
        let client500 = LiveAPIClient(
            environment: env,
            transport: transport500,
            tokenStore: tokenStore,
            retryPolicy: .standard,
            clock: ImmediateClock()
        ).makeClient()

        let turnRequest = ChatTurnRequest(
            plantId: "plant-monstera",
            message: "Should I water today?",
            language: .pl,
            measurementUnit: .imperial,
            idempotencyKey: "stable-idem-key-001"
        )
        await #expect(throws: SaviaError.serverUnavailable) {
            _ = try await client500.sendChatTurn(turnRequest)
        }

        let requests = await transport500.allRequests()
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.idempotencyKey == "stable-idem-key-001" })
        #expect(requests.allSatisfy { $0.acceptLanguage == "pl" })
        #expect(requests.allSatisfy { $0.measurementUnit == "imperial" })
        #expect(requests.allSatisfy { $0.authorization == "Bearer jwt-test-token" })
    }

    @Test("InFlightRunGuard blocks overlapping turns for the same plant scope")
    func inFlightRunGuardPreventsDuplicateStorms() async throws {
        let guardActor = InFlightRunGuard()
        try await guardActor.acquire(scopeKey: "plant-monstera", runId: "run-1")

        await #expect(throws: SaviaError.requestInFlight) {
            try await guardActor.acquire(scopeKey: "plant-monstera", runId: "run-2")
        }

        await guardActor.release(scopeKey: "plant-monstera")
        try await guardActor.acquire(scopeKey: "plant-monstera", runId: "run-2")
        #expect(await guardActor.currentRunId(for: "plant-monstera") == "run-2")
    }

    @Test("MockAPIClient differentiates Floor Monstera, compact Succulent, and recovering Fiddle Leaf Fig")
    func mockAPIClientDistinctPlantBiology() async throws {
        let client = MockAPIClient.makeClient()

        let monsteraReply = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: MockBotanicalSeed.monsteraId,
                message: "Should I water my Monstera?",
                language: .en,
                measurementUnit: .metric
            )
        )
        #expect(monsteraReply.assistantMessage.contentText.contains("490 ml"))
        #expect(monsteraReply.assistantMessage.contentText.contains("9 days"))
        #expect(!monsteraReply.quickChips.contains { $0.kind == .sendPhoto })

        let succulentReply = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: MockBotanicalSeed.succulentId,
                message: "How much water for my succulent?",
                language: .en,
                measurementUnit: .imperial
            )
        )
        #expect(succulentReply.assistantMessage.contentText.contains("1.5 fl oz"))
        #expect(succulentReply.assistantMessage.contentText.contains("16 days"))
        #expect(succulentReply.assistantMessage.contentText.lowercased().contains("terracotta"))

        let ficusReply = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: MockBotanicalSeed.ficusId,
                message: "My Fiddle Leaf Fig has brown spots",
                attachedPhotoIds: ["photo-ficus-today"],
                language: .pl,
                measurementUnit: .metric
            )
        )
        #expect(ficusReply.actionCards.count == 1)
        #expect(ficusReply.actionCards[0].steps.count == 3)
        #expect(ficusReply.actionCards[0].steps[2].title.contains("30 cm"))
        #expect(ficusReply.actionCards[0].comparison != nil)
        #expect(ficusReply.actionCards[0].sourceAttribution == "Wskazówki potwierdzone przez RHS")
    }

    @Test("MockAPIClient supports room-wide watering, silent undo, blurry-photo retake, and zero jargon")
    func mockAPIClientRoomUpdatesUndoAndZeroJargon() async throws {
        let client = MockAPIClient.makeClient()

        // Whole-room watering waters Monstera + Pothos while skipping recovering Fiddle Leaf Fig!
        let roomReply = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.livingRoomId,
                message: "I watered everything in the living room",
                language: .en,
                measurementUnit: .metric
            )
        )
        #expect(roomReply.updatedPlants.count == 2)
        #expect(roomReply.quietChanges.count == 2)
        #expect(roomReply.loggedActions.count == 2)

        let firstAuditId = try #require(roomReply.quietChanges.first?.auditId)
        let undoResponse = try await client.undoTool(firstAuditId)
        #expect(undoResponse.auditId == firstAuditId)
        #expect(undoResponse.revertedActionId != nil)
        #expect(!undoResponse.consumerConfirmation.isEmpty)

        let blurryResponse = try await client.ingestPhoto(
            PhotoIngestRequest(
                kind: .onboarding,
                fullJPEGData: Data("BLURRY_PHOTO".utf8),
                thumbJPEGData: Data("thumb".utf8),
                sha256: String(repeating: "0", count: 64),
                width: 800,
                height: 600,
                triggerOnboarding: true,
                language: .pl
            )
        )
        #expect(blurryResponse.photoQuality == .blurry)
        #expect(blurryResponse.candidates.isEmpty)
        #expect(blurryResponse.retakeGuidance != nil)

        let bannedTerms = [
            "gemini", "hydrogen", "cron", "zod", "alt-text", "dossier",
            "storekit", "exif", "subagent", "tool receipt", "clinical memory"
        ]
        let texts = [
            roomReply.assistantMessage.contentText,
            undoResponse.consumerConfirmation,
            blurryResponse.retakeGuidance ?? ""
        ]
        for text in texts {
            let lower = text.lowercased()
            for banned in bannedTerms {
                #expect(!lower.contains(banned), "Jargon '\(banned)' leaked in: \(text)")
            }
        }
    }

    @Test("SyncCoordinator flushes queued offline items and clears accepted rows")
    func syncCoordinatorFlushesQueue() async throws {
        let dbClient = try DatabaseClient.inMemory()
        let apiClient = MockAPIClient.makeClient()
        let coordinator = SyncCoordinator(apiClient: apiClient, databaseClient: dbClient)

        let item = OfflineQueueItem(
            id: "offline-1",
            kind: .careAction,
            payloadJson: #"{"plant_id":"plant-monstera"}"#,
            idempotencyKey: "sync-idem-1",
            createdAt: 1_765_483_200_000
        )
        try await dbClient.enqueueOfflineItem(item)
        #expect(try await dbClient.fetchPendingOfflineItems().count == 1)

        let flushed = try await coordinator.flushOfflineQueue()
        #expect(flushed == 1)
        #expect(try await dbClient.fetchPendingOfflineItems().isEmpty)
    }

    @Test("StoreKit paywall stays strictly flag-gated")
    func storeKitPaywallFlagGating() {
        #expect(
            StoreKitClient.shouldShowPaywall(
                flags: .localDefaults,
                dailyQuotaRemaining: 0,
                entitlement: .free
            ) == false
        )

        var paywallFlags = FeatureFlagSet.localDefaults
        paywallFlags.aiPaywallEnabled = true
        paywallFlags.aiDailyQuota = 20
        #expect(
            StoreKitClient.shouldShowPaywall(
                flags: paywallFlags,
                dailyQuotaRemaining: 0,
                entitlement: .free
            ) == true
        )

        paywallFlags.aiDailyQuota = -1
        #expect(
            StoreKitClient.shouldShowPaywall(
                flags: paywallFlags,
                dailyQuotaRemaining: 0,
                entitlement: .free
            ) == false
        )
    }

    @Test("MockAPIClient matches species presets deterministically and handles pests and clarifications")
    func mockAPIClientSpeciesAndPestSafety() async throws {
        let nowMs: Int64 = 1_765_483_200_000
        let plasticSucculent = PlantRecord(
            id: "plant-plastic-ech",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.bedroomId,
            nickname: "Window Echeveria",
            speciesCommon: "Pearl Echeveria",
            speciesScientific: "Echeveria elegans",
            careProfile: BotanicalCareProfile(
                canopySize: .compact,
                potDiameterCm: 9,
                potMaterial: .plastic,
                hasDrainageHole: nil,
                waterVolumeMl: 50,
                baseCheckIntervalDays: 19
            ),
            createdAt: nowMs,
            updatedAt: nowMs
        )
        let client = MockAPIClient(nowMs: nowMs, extraPlants: [plasticSucculent]).asAPIClient()

        let validBytes = Data(repeating: 0xAA, count: 256)
        let echIngest = try await client.ingestPhoto(
            PhotoIngestRequest(
                kind: .onboarding,
                fullJPEGData: validBytes,
                thumbJPEGData: validBytes,
                sha256: String(repeating: "1", count: 64),
                width: 800,
                height: 600,
                triggerOnboarding: true,
                sampleHint: "echeveria"
            )
        )
        #expect(echIngest.candidates.first?.commonName == "Pearl Echeveria")
        #expect(echIngest.candidates.first?.careProfile.waterVolumeMl == 50)
        #expect(echIngest.candidates.first?.careProfile.baseCheckIntervalDays == 19)

        let plasticReply = try await client.sendChatTurn(
            ChatTurnRequest(plantId: plasticSucculent.id, message: "Watering advice?", language: .en)
        )
        #expect(!plasticReply.assistantMessage.contentText.lowercased().contains("terracotta"))
        #expect(plasticReply.assistantMessage.contentText.lowercased().contains("plastic"))

        let pothosReply = try await client.sendChatTurn(
            ChatTurnRequest(plantId: MockBotanicalSeed.pothosId, message: "Care check", language: .en)
        )
        #expect(!pothosReply.assistantMessage.contentText.lowercased().contains("floor golden pothos"))
        #expect(pothosReply.assistantMessage.contentText.contains("220 ml"))

        let clarifyReply = try await client.sendChatTurn(
            ChatTurnRequest(plantId: plasticSucculent.id, message: "Leaves turning yellow", language: .en)
        )
        #expect(clarifyReply.actionCards.isEmpty)
        #expect(clarifyReply.assistantMessage.contentText.lowercased().contains("drainage"))

        let pestReply = try await client.sendChatTurn(
            ChatTurnRequest(plantId: MockBotanicalSeed.monsteraId, message: "I see tiny black flies in the soil", language: .en)
        )
        #expect(pestReply.actionCards.first?.roomReassurance?.lowercased().contains("isolated") == true)
        #expect(pestReply.updatedPlants.first?.canQuickWater == false)
    }

    @Test("MockAPIClient handles mixed rooms, Imperial named corrections, and Calathea near radiator")
    func mockAPIClientMixedRoomsAndImperialCorrections() async throws {
        let client = MockAPIClient.makeClient()

        let mixedReply = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.livingRoomId,
                message: "I watered Golden Pothos in the Living Room, but Ficus soil was still damp",
                language: .en
            )
        )
        #expect(mixedReply.loggedActions.contains { $0.plantId == MockBotanicalSeed.pothosId && $0.actionType == .water })
        #expect(mixedReply.loggedActions.contains { $0.plantId == MockBotanicalSeed.ficusId && $0.actionType == .soilCheck })

        let corrReply = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.livingRoomId,
                message: "Actually 8 fl oz for Monstera",
                language: .en,
                measurementUnit: .imperial
            )
        )
        #expect(corrReply.loggedActions.first?.plantId == MockBotanicalSeed.monsteraId)
        #expect(corrReply.loggedActions.first?.amountMl == 237)

        let calReply = try await client.sendChatTurn(
            ChatTurnRequest(message: "My Calathea is next to a winter radiator", language: .pl)
        )
        #expect(calReply.actionCards.isEmpty)
        #expect(!calReply.assistantMessage.contentText.contains("Fikus"))
        #expect(!calReply.assistantMessage.contentText.lowercased().contains("brązow"))
    }
}

extension CoreSyncTests {
    @Test("MockAPIClient tailors no-drainage Step 2 guidance and Polish singular room watering")
    func mockAPIClientNoDrainageGuidanceAndPolishSingularInflection() async throws {
        let nowMs: Int64 = 1_765_483_200_000
        let noDrainageFicus = PlantRecord(
            id: "plant-no-drainage-ficus",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.livingRoomId,
            nickname: "Ceramic Ficus",
            speciesCommon: "Fiddle Leaf Fig",
            speciesScientific: "Ficus lyrata",
            careProfile: BotanicalCareProfile(
                canopySize: .medium,
                potDiameterCm: 20,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: false,
                waterVolumeMl: 280,
                baseCheckIntervalDays: 10
            ),
            createdAt: nowMs,
            updatedAt: nowMs
        )
        let client = MockAPIClient(nowMs: nowMs, extraPlants: [noDrainageFicus]).asAPIClient()

        let noDrainageEn = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: noDrainageFicus.id,
                message: "Lower leaves have brown spots",
                attachedPhotoIds: ["photo-1"],
                language: .en
            )
        )
        let enStep2 = try #require(noDrainageEn.actionCards.first?.steps.dropFirst().first?.title)
        #expect(enStep2.lowercased().contains("drainage"))
        #expect(enStep2.lowercased().contains("repot"))
        #expect(!enStep2.lowercased().contains("saucer"))

        let noDrainagePl = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: noDrainageFicus.id,
                message: "Dolne liście mają brązowe plamy",
                attachedPhotoIds: ["photo-1"],
                language: .pl
            )
        )
        let plStep2 = try #require(noDrainagePl.actionCards.first?.steps.dropFirst().first?.title)
        #expect(plStep2.lowercased().contains("korzenie"))
        #expect(plStep2.lowercased().contains("otworami odpływowymi"))
        #expect(!plStep2.lowercased().contains("podstawki"))

        // Polish singular room watering: 1 plant -> "dla 1 rośliny", not "dla 1 roślin"
        let singularPl = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.bedroomId,
                message: "Podlałem wszystkie rośliny w Sypialni",
                language: .pl
            )
        )
        #expect(singularPl.assistantMessage.contentText.contains("dla 1 rośliny"))
        #expect(!singularPl.assistantMessage.contentText.contains("dla 1 roślin "))

        // Mixed room watering with 1 watered plant in Living Room also uses singular "dla 1 rośliny"
        let mixedSingularPl = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.livingRoomId,
                message: "Podlałem Monsterę w Salonie, ale Fikus miał wilgotną ziemię",
                language: .pl
            )
        )
        #expect(mixedSingularPl.assistantMessage.contentText.contains("dla 1 rośliny"))
        #expect(!mixedSingularPl.assistantMessage.contentText.contains("dla 1 roślin "))

        // Plural room watering with 2+ plants retains "dla 2 roślin"
        let pluralPl = try await client.sendChatTurn(
            ChatTurnRequest(
                roomId: MockBotanicalSeed.livingRoomId,
                message: "Podlałem wszystkie rośliny w Salonie",
                language: .pl
            )
        )
        let pluralText = pluralPl.assistantMessage.contentText
        #expect(pluralText.contains("dla 3 roślin") || pluralText.contains("dla 2 roślin"))
    }

    @Test("MockAPIClient omits water, soil, and sendPhoto chips after watering today")
    func mockAPIClientPostWateringChipSuppression() async throws {
        let client = MockAPIClient.makeClient()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        _ = try await client.logCareAction(
            CareActionLogRequest(
                plantId: MockBotanicalSeed.monsteraId,
                roomId: MockBotanicalSeed.livingRoomId,
                actionType: .water,
                amountMl: 490,
                source: .chatChip,
                performedAt: nowMs
            )
        )

        let followUpPL = try await client.sendChatTurn(
            ChatTurnRequest(
                plantId: MockBotanicalSeed.monsteraId,
                message: "Zobacz, rozwija się nowy liść!",
                attachedPhotoIds: ["photo-monstera-newleaf"],
                language: .pl,
                measurementUnit: .metric
            )
        )
        #expect(followUpPL.assistantMessage.contentText.contains("Postaw Monsterę"))
        #expect(followUpPL.assistantMessage.contentText.contains("9 dni"))
        #expect(!followUpPL.quickChips.contains { $0.kind == .logWater })
        #expect(!followUpPL.quickChips.contains { $0.kind == .soilStillDamp || $0.kind == .soilDry })
        #expect(!followUpPL.quickChips.contains { $0.kind == .sendPhoto })
        #expect(followUpPL.quickChips.count <= 2)
        #expect(followUpPL.quickChips.first?.kind == .snoozeCheck)
    }
}
