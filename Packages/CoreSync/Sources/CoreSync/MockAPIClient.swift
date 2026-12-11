import CoreDomain
import Foundation

/// Deterministic, bilingual EN/PL mock API client for local development and Simulator previews.
/// Swap path matches `docs/08-integration-swap-guide.md` Section 7.1.
/// Strictly zero engineering jargon in every reply, card, chip, and confirmation.
public actor MockAPIClient {
    struct AuditEntry {
        let auditId: String
        let actionId: String?
        let previousPlant: PlantRecord?
        let language: AppLanguage
        var undone: Bool
    }

    var user: UserRecord
    var rooms: [String: RoomRecord]
    var plants: [String: PlantRecord]
    var careActions: [CareActionRecord]
    var proactiveJobs: [ProactiveJobRecord]
    var photos: [String: PhotoRecord] = [:]
    var audits: [String: AuditEntry] = [:]
    var messageSequence: Int = 10
    var lastLoggedActionIdByPlant: [String: String] = [:]

    public init(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        extraPlants: [PlantRecord] = []
    ) {
        self.user = MockBotanicalSeed.makeDefaultUser(nowMs: nowMs)
        self.rooms = Dictionary(
            uniqueKeysWithValues: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs).map { ($0.id, $0) }
        )
        var allPlants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        allPlants.append(contentsOf: extraPlants)
        self.plants = Dictionary(uniqueKeysWithValues: allPlants.map { ($0.id, $0) })
        self.careActions = MockBotanicalSeed.makeDefaultCareActions(nowMs: nowMs)
        self.proactiveJobs = MockBotanicalSeed.makeDefaultProactiveJobs(nowMs: nowMs)
    }

    public static func makeClient() -> APIClient {
        let mock = MockAPIClient()
        return mock.asAPIClient()
    }

    public nonisolated func asAPIClient() -> APIClient {
        APIClient(
            authenticateWithApple: { [self] _ in await authenticate() },
            refreshSession: { [self] _ in await authenticate() },
            logout: {},
            deleteAccount: { [self] _ in await eraseAccount() },
            updatePreferences: { [self] patch in await applyPreferences(patch) },
            fetchFlags: { .localDefaults },
            registerPushToken: { _ in },
            ingestPhoto: { [self] request in await handlePhotoIngest(request) },
            downloadPhoto: { _, _ in Data() },
            sendChatTurn: { [self] request in await handleChatTurn(request) },
            pollRun: { [self] runId in await makeCompletedRun(runId: runId) },
            logCareAction: { [self] request in await handleCareLog(request) },
            undoTool: { [self] auditId in try await handleUndo(auditId: auditId) },
            fetchRoomJournal: { [self] roomId in try await buildRoomJournal(roomId: roomId) },
            pushSync: { [self] request in await handleSyncPush(request) },
            pullSync: { [self] _ in await buildSyncPull() },
            verifyStoreKitTransaction: { _ in true }
        )
    }

    // MARK: - Auth & Preferences

    func authenticate() -> AuthSession {
        let nowMs = currentEpochMs()
        return AuthSession(
            user: user,
            accessToken: "local-preview-access-token",
            refreshToken: "local-preview-refresh-token",
            expiresAt: nowMs + 900_000
        )
    }

    func eraseAccount() -> AccountDeletionResponse {
        rooms.removeAll()
        plants.removeAll()
        careActions.removeAll()
        proactiveJobs.removeAll()
        photos.removeAll()
        audits.removeAll()
        return AccountDeletionResponse(deletedAt: currentEpochMs())
    }

    func applyPreferences(_ patch: PreferencesPatchRequest) -> UserRecord {
        if let preferredLanguage = patch.preferredLanguage {
            user.preferredLanguage = preferredLanguage
        }
        if let measurementUnit = patch.measurementUnit {
            user.measurementUnit = measurementUnit
        }
        if let reminderTime = patch.reminderTime {
            user.reminderTime = reminderTime
        }
        if let quietHoursStart = patch.quietHoursStart {
            user.quietHoursStart = quietHoursStart
        }
        if let quietHoursEnd = patch.quietHoursEnd {
            user.quietHoursEnd = quietHoursEnd
        }
        if let timezone = patch.timezone {
            user.timezone = timezone
        }
        user.updatedAt = currentEpochMs()
        return user
    }

    // MARK: - Photo Ingestion & Deterministic Species Identification

    func handlePhotoIngest(_ request: PhotoIngestRequest) -> PhotoIngestResponse {
        let nowMs = currentEpochMs()
        let photoId = "photo-\(UUID().uuidString.lowercased())"
        let record = PhotoRecord(
            id: photoId,
            userId: user.id,
            plantId: request.plantId,
            roomId: request.roomId,
            kind: request.kind,
            r2FullKey: "users/\(user.id)/photos/\(photoId)/full.jpg",
            r2ThumbKey: "users/\(user.id)/photos/\(photoId)/thumb.jpg",
            sha256: request.sha256,
            bytesFull: request.fullJPEGData.count,
            bytesThumb: request.thumbJPEGData.count,
            width: request.width,
            height: request.height,
            altTextShort: "Indoor houseplant photograph",
            captionModel: "local-preview",
            capturedAt: nowMs,
            updatedAt: nowMs
        )
        photos[photoId] = record

        let quality = detectPhotoQuality(request: request)
        if quality != .clear {
            let retakeText = retakeMessage(for: quality, language: request.language)
            return PhotoIngestResponse(
                photo: record,
                photoQuality: quality,
                retakeGuidance: retakeText,
                candidates: [],
                isLowConfidence: false
            )
        }

        guard request.triggerOnboarding else {
            return PhotoIngestResponse(photo: record, photoQuality: .clear)
        }

        let preset = resolveSamplePreset(request: request)
        let candidates = MockBotanicalSeed.onboardingCandidates(
            for: preset,
            language: request.language,
            unit: request.measurementUnit
        )
        return PhotoIngestResponse(
            photo: record,
            photoQuality: .clear,
            retakeGuidance: nil,
            candidates: candidates,
            isLowConfidence: (candidates.first?.confidence ?? 1.0) < 0.85
        )
    }

    // MARK: - Direct Action Log, Undo, Journal, and Sync

    func handleCareLog(_ request: CareActionLogRequest) -> CareActionLogResponse {
        let nowMs = currentEpochMs()
        let plant = plants[request.plantId]
        let formattedVolume = request.amountMl.map {
            user.measurementUnit.formatVolume(ml: $0, language: user.preferredLanguage)
        }
        let summary = request.summary1Line ?? {
            if let formattedVolume, request.actionType == .water {
                return user.preferredLanguage == .pl
                    ? "Podlano \(formattedVolume)"
                    : "Watered \(formattedVolume)"
            }
            return user.preferredLanguage == .pl ? "Zapisano pielęgnację" : "Care logged"
        }()

        let action = CareActionRecord(
            id: "care-\(UUID().uuidString.lowercased())",
            userId: user.id,
            plantId: request.plantId,
            roomId: request.roomId ?? plant?.roomId,
            actionType: request.actionType,
            amountMl: request.amountMl,
            summary1Line: summary,
            photoId: request.photoId,
            source: request.source,
            performedAt: request.performedAt,
            updatedAt: nowMs
        )
        careActions.insert(action, at: 0)
        lastLoggedActionIdByPlant[request.plantId] = action.id

        guard var existing = plant else {
            return CareActionLogResponse(careAction: action, updatedPlant: nil)
        }

        let before = existing
        if request.actionType == .water {
            let days = Int64(existing.careProfile?.baseCheckIntervalDays ?? 8)
            existing.lastWateredAt = request.performedAt
            existing.nextCheckAt = request.performedAt + days * 86_400_000
            if existing.healthStatus == .actionNeeded {
                existing.healthStatus = .healthy
            }
            markWaterChecksCompleted(plantId: existing.id, nowMs: nowMs)
        }
        existing.updatedAt = nowMs
        plants[existing.id] = existing

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: action.id,
            previousPlant: before,
            language: user.preferredLanguage,
            undone: false
        )
        return CareActionLogResponse(
            careAction: action,
            updatedPlant: existing,
            quietChange: QuietChangeReference(auditId: auditId, summaryText: summary, plantId: existing.id)
        )
    }

    func handleUndo(auditId: String) throws -> UndoActionResponse {
        guard var entry = audits[auditId] else {
            throw SaviaError.notFound
        }
        if !entry.undone {
            let nowMs = currentEpochMs()
            if let actionId = entry.actionId,
               let idx = careActions.firstIndex(where: { $0.id == actionId }) {
                careActions[idx].revertedAt = nowMs
                careActions[idx].updatedAt = nowMs
            }
            if let previous = entry.previousPlant {
                plants[previous.id] = previous
            }
            entry.undone = true
            audits[auditId] = entry
        }
        let message = entry.language == .pl
            ? "Usunięto wpis z dziennika pielęgnacji."
            : "Entry removed from your care journal."
        return UndoActionResponse(
            auditId: auditId,
            undoneAt: currentEpochMs(),
            restoredPlant: entry.previousPlant,
            revertedActionId: entry.actionId,
            consumerConfirmation: message
        )
    }

    func buildRoomJournal(roomId: String) throws -> RoomJournalSnapshot {
        guard var room = rooms[roomId] else {
            throw SaviaError.notFound
        }
        room.name = localizedRoomName(roomId: roomId, language: user.preferredLanguage)
        let roomPlants = plants.values
            .filter { $0.roomId == roomId && $0.deletedAt == nil }
            .sorted { $0.nickname < $1.nickname }
        let recent = careActions
            .filter { $0.roomId == roomId && $0.revertedAt == nil }
            .prefix(15)
        let upcoming = proactiveJobs
            .filter { $0.roomId == roomId && $0.status == .pending }
            .sorted { $0.dueAt < $1.dueAt }

        let memories: [String] = user.preferredLanguage == .pl
            ? [
                "Wschodnie okno daje miękkie poranne słońce idealne dla Monstery i Fikusa.",
                "Zimą grzejnik przyspiesza przesychanie wierzchniej warstwy ziemi."
            ]
            : [
                "East window brings gentle morning sun suited to Monstera and Ficus.",
                "Winter radiator warmth dries topsoil slightly faster than in autumn."
            ]

        return RoomJournalSnapshot(
            room: room,
            plants: roomPlants,
            roomMemories: memories,
            recentCare: Array(recent),
            upcomingChecks: upcoming
        )
    }

    func handleSyncPush(_ request: SyncPushRequest) -> SyncPushResponse {
        SyncPushResponse(
            acceptedIds: request.items.map(\.id),
            serverTimestamp: currentEpochMs()
        )
    }

    func buildSyncPull() -> SyncPullResponse {
        SyncPullResponse(
            cursor: currentEpochMs(),
            rooms: Array(rooms.values),
            plants: Array(plants.values),
            careActions: careActions.filter { $0.revertedAt == nil },
            proactiveJobs: proactiveJobs
        )
    }

    func makeCompletedRun(runId: String) -> AIRunRecord {
        let nowMs = currentEpochMs()
        return AIRunRecord(
            id: runId,
            userId: user.id,
            threadId: "thread-\(MockBotanicalSeed.monsteraId)",
            idempotencyKey: runId,
            state: .completed,
            createdAt: nowMs,
            completedAt: nowMs
        )
    }

    func markWaterChecksCompleted(plantId: String, nowMs: Int64) {
        for index in proactiveJobs.indices {
            if proactiveJobs[index].plantId == plantId
                && proactiveJobs[index].jobType == .waterCheck
                && proactiveJobs[index].status == .pending {
                proactiveJobs[index].status = .completed
                proactiveJobs[index].updatedAt = nowMs
            }
        }
    }

    func currentEpochMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func detectPhotoQuality(request: PhotoIngestRequest) -> OnboardingPhotoQuality {
        let hint = request.sampleHint?.lowercased() ?? ""
        let rawText = String(data: request.fullJPEGData, encoding: .utf8)?.lowercased() ?? ""
        if hint.contains("dark") || rawText.contains("dark_photo") {
            return .tooDark
        }
        if hint.contains("blur") || rawText.contains("blurry_photo") || request.fullJPEGData.count < 120 {
            return .blurry
        }
        return .clear
    }

    private func retakeMessage(for quality: OnboardingPhotoQuality, language: AppLanguage) -> String {
        switch (quality, language) {
        case (.tooDark, .pl):
            return "To zdjęcie wyszło trochę zbyt ciemne. Zrób proszę drugie przy dziennym świetle bliżej liści."
        case (.tooDark, .en):
            return "That shot looks a little too dark. Please take one more photo in brighter light."
        case (_, .pl):
            return "To zdjęcie wyszło trochę nieostre. Zrób proszę drugie bliżej liści w dziennym świetle."
        case (_, .en):
            return "That shot came out a little blurry. Please take one more photo closer to the leaves in bright light."
        }
    }

    private func resolveSamplePreset(request: PhotoIngestRequest) -> MockBotanicalSeed.SamplePreset {
        let combined = [
            request.sampleHint ?? "",
            request.plantId ?? "",
            String(data: request.fullJPEGData, encoding: .utf8) ?? ""
        ]
        .joined(separator: " ")
        .lowercased()

        if combined.contains("echeveria") || combined.contains("succulent") || combined.contains("sukulent") {
            return .echeveria
        }
        if combined.contains("calathea") || combined.contains("kalatea") || combined.contains("orbifolia") {
            return .calathea
        }
        if combined.contains("ficus") || combined.contains("fiddle") || combined.contains("fikus") {
            return .ficus
        }
        if combined.contains("pothos") || combined.contains("epipremnum") {
            return .pothos
        }
        return .monstera
    }
}
