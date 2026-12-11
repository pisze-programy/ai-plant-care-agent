import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Foundation
import SaviaMedia

extension AgentChatFeature {
    func loadPersistedThreadEffect(scope: ChatConversationScope) -> Effect<Action> {
        let threadId = scope.threadId
        return .run { send in
            let records = (try? await databaseClient.fetchMessages(threadId, 100)) ?? []
            var items: [ChatTimelineItem] = []
            var thumbs: [String: Data] = [:]

            for record in records {
                let item = Self.decodeTimelineItem(from: record)
                items.append(item)
                for photoId in Self.referencedPhotoIds(in: item) {
                    if let data = await mediaClient.loadThumbnail(photoId) {
                        thumbs[photoId] = data
                    }
                }
            }
            await send(.persistedThreadLoaded(threadId: threadId, items: items, thumbnails: thumbs))
        }
    }

    func persistTimelineItem(
        _ item: ChatTimelineItem,
        seq: Int,
        scope: ChatConversationScope
    ) async {
        let nowMs = Int64(item.timestamp.timeIntervalSince1970 * 1000)
        let userId = (try? await databaseClient.fetchPrimaryUser()?.id) ?? MockBotanicalSeed.userId
        let thread = AIThreadRecord(
            id: scope.threadId,
            userId: userId,
            plantId: scope.plantId,
            roomId: scope.roomId,
            updatedAt: nowMs
        )
        try? await databaseClient.upsertThread(thread)

        let record = Self.encodeMessageRecord(
            item: item,
            seq: seq,
            threadId: scope.threadId,
            userId: userId
        )
        try? await databaseClient.upsertMessage(record)
    }

    func seedInitialConversationIfNeeded(state: inout State) {
        guard let scope = state.conversationScope else { return }
        switch scope {
        case let .singlePlant(plant):
            if plant.healthStatus == .watch
                || plant.healthStatus == .urgent
                || plant.careProfile?.activeRecoveryPlan != nil {
                state.items = [makeRecoveryHelpItem(plant: plant, state: state)]
            } else {
                state.items = [makeMorningCheckInItem(plant: plant, state: state)]
            }
        case let .wholeRoom(room):
            state.items = [makeRoomScopeIntroItem(room: room, state: state)]
        }
    }

    private func makeRecoveryHelpItem(plant: PlantRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let plantLabel = strings.localizedPlantName(plant.nickname)
        let depth = state.unit.formatDepth(cm: 5.0, language: state.language)
        let roomName = state.availableRooms
            .first(where: { $0.id == plant.roomId })
            .map { strings.localizedRoomName($0.name) } ?? ""

        let healthyNeighbors = state.availablePlants
            .filter { $0.roomId == plant.roomId && $0.id != plant.id && $0.healthStatus == .healthy }
            .map { strings.localizedPlantName($0.nickname) }

        let reassurance: String? = {
            guard !healthyNeighbors.isEmpty else { return nil }
            let joined: String
            if healthyNeighbors.count <= 2 {
                joined = healthyNeighbors.joined(separator: state.language == .pl ? " i " : " and ")
            } else {
                let prefix = healthyNeighbors.dropLast().joined(separator: ", ")
                let last = healthyNeighbors.last ?? ""
                joined = state.language == .pl ? "\(prefix) i \(last)" : "\(prefix), and \(last)"
            }
            let isSingular = healthyNeighbors.count == 1
            let enVerb = isSingular ? "looks healthy" : "look healthy"
            let plVerb = isSingular ? "wygląda zdrowo" : "wyglądają zdrowo"
            let enRoom = roomName.isEmpty ? "" : " in \(roomName)"
            let plRoom = roomName.isEmpty ? "" : " \(strings.polishInRoomPhrase(roomName))"
            return strings.text(
                en: "Good news — \(joined)\(enRoom) \(enVerb), so this looks isolated to \(plantLabel).",
                pl: "Dobra wiadomość — \(joined)\(plRoom) \(plVerb), więc to dotyczy tylko tej rośliny."
            )
        }()

        let recovery = plant.careProfile?.activeRecoveryPlan
        let cardTitle = recovery?.issue ?? strings.text(
            en: "Care check for \(plantLabel)",
            pl: "Plan regeneracji: \(plantLabel)"
        )
        let defaultSteps: [DiagnosisStep] = [
            DiagnosisStep(
                id: "s1",
                title: strings.text(
                    en: "Skip watering until top \(depth) feels dry",
                    pl: "Wstrzymaj podlewanie, aż górne \(depth) podłoża przeschnie"
                ),
                isCompleted: false
            ),
            DiagnosisStep(
                id: "s2",
                title: strings.text(
                    en: "Check drainage and keep leaves away from cold drafts",
                    pl: "Sprawdź odpływ wody i chroń liście przed zimnym przeciągiem"
                ),
                isCompleted: false
            ),
            DiagnosisStep(
                id: "s3",
                title: strings.text(
                    en: "Send a quick follow-up photo in 4 days",
                    pl: "Wyślij krótkie zdjęcie kontrolne za 4 dni"
                ),
                isCompleted: false
            )
        ]

        // All steps start unchecked (`isCompleted: false`) on Day 0.
        let steps: [DiagnosisStep] = {
            guard let planSteps = recovery?.steps, !planSteps.isEmpty else {
                return defaultSteps
            }
            return planSteps.enumerated().map { idx, title in
                DiagnosisStep(id: "s\(idx + 1)", title: title, isCompleted: false)
            }
        }()

        let isSeededFicus = plant.id == MockBotanicalSeed.ficusId
        let comparison: PhotoComparisonPayload? = isSeededFicus
            ? PhotoComparisonPayload(
                title: strings.text(
                    en: "Your \(plantLabel) · Nov 28 → Today",
                    pl: "Twój \(plantLabel) · 28 lis → Dziś"
                ),
                earlierPhotoId: "photo-ficus-nov28",
                recentPhotoId: "photo-ficus-today",
                earlierLabel: strings.text(en: "Nov 28", pl: "28 lis"),
                recentLabel: strings.chatTodayLabel,
                observationNote: strings.text(
                    en: "The lower leaf edge has yellowed over the last two weeks while soil stayed cool.",
                    pl: "Brzeg dolnego liścia zżółkł przez ostatnie dwa tygodnie przy chłodnej ziemi."
                )
            )
            : nil

        let card = ActionCard(
            id: "seed-diagnosis-\(plant.id)",
            kind: .diagnosisPlan,
            title: cardTitle,
            roomReassurance: reassurance,
            steps: steps,
            sourceAttribution: strings.text(
                en: "Care notes verified with RHS",
                pl: "Wskazówki potwierdzone przez RHS"
            ),
            comparison: comparison
        )
        let introText = isSeededFicus
            ? strings.text(
                en: "I compared today's leaf check with late November. Here is a calm recovery plan.",
                pl: "Porównano dzisiejszy stan z końcem listopada. Oto spokojny plan powrotu do formy."
            )
            : strings.text(
                en: "Here is a calm recovery plan tailored to your \(plantLabel). Tap each step as you finish it.",
                pl: "Oto spokojny plan pielęgnacji dla rośliny \(plantLabel). Oznaczaj kolejne kroki po wykonaniu."
            )

        return ChatTimelineItem(
            id: "seed-help-\(plant.id)",
            kind: .assistantMessage(
                text: introText,
                quickChips: [],
                actionCards: [card],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
    }

    private func makeMorningCheckInItem(plant: PlantRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let greetingPrefix = strings.timeAwareGreeting(at: state.currentDate)
        let plantLabel = strings.localizedPlantName(plant.nickname)
        let plantGenitive = strings.polishPlantGenitive(plant.nickname)
        let volumeMl = plant.careProfile?.waterVolumeMl
        let formattedVolume = volumeMl.map { state.unit.formatVolume(ml: $0, language: state.language) }

        let nowMs = Int64(state.currentDate.timeIntervalSince1970 * 1000)
        let elapsedDays: Int? = plant.lastWateredAt.map { max(0, Int((nowMs - $0) / 86_400_000)) }

        let bodyText: String
        if let days = elapsedDays, let formattedVolume {
            let enElapsed = days == 0
                ? "\(plantLabel) was watered today."
                : "It has been \(strings.dayCount(days)) since \(plantLabel)'s last watering."
            let plElapsed = days == 0
                ? "Podlano dziś \(plantLabel)."
                : "Minęło \(strings.dayCount(days)) od ostatniego podlania \(plantGenitive)."
            bodyText = strings.text(
                en: "\(greetingPrefix) \(enElapsed) If the top soil feels dry, pour about \(formattedVolume) today.",
                pl: "\(greetingPrefix) \(plElapsed) Jeśli ziemia z wierzchu jest sucha, wlej dziś ok. \(formattedVolume)."
            )
        } else if let formattedVolume {
            bodyText = strings.text(
                en: "\(greetingPrefix) \(plantLabel) is ready for its first soil check — about \(formattedVolume) when dry.",
                pl: "\(greetingPrefix) \(plantLabel) czeka na pierwsze sprawdzenie ziemi — ok. \(formattedVolume), gdy przeschnie."
            )
        } else {
            bodyText = strings.text(
                en: "\(greetingPrefix) Let us check how \(plantLabel) looks today before watering.",
                pl: "\(greetingPrefix) Sprawdźmy dziś, jak wygląda \(plantLabel), zanim podlejesz."
            )
        }

        var chips: [ActionChip] = []
        if let volumeMl, let formattedVolume, plant.canQuickWater {
            chips.append(
                ActionChip(
                    id: "seed-water-\(plant.id)",
                    title: strings.wateredVolume(formattedVolume),
                    kind: .logWater,
                    amountMl: volumeMl,
                    plantId: plant.id
                )
            )
        }
        chips.append(
            ActionChip(
                id: "seed-damp-\(plant.id)",
                title: strings.chatStillDampChip,
                kind: .soilStillDamp,
                plantId: plant.id
            )
        )
        chips.append(
            ActionChip(
                id: "seed-photo-\(plant.id)",
                title: strings.chatSendPhotoChip,
                kind: .sendPhoto,
                plantId: plant.id
            )
        )

        return ChatTimelineItem(
            id: "seed-checkin-\(plant.id)",
            kind: .assistantMessage(
                text: bodyText,
                quickChips: chips,
                actionCards: [],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
    }

    private func makeRoomScopeIntroItem(room: RoomRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let roomLabel = strings.localizedRoomName(room.name)
        let count = state.availablePlants.filter { $0.roomId == room.id }.count
        let greeting = strings.text(
            en: "You are chatting about \(roomLabel) (\(strings.plantCount(count))). "
                + "Tell me what you watered or want to adjust.",
            pl: "Rozmawiasz o roślinach \(strings.polishInRoomPhrase(roomLabel)) (\(strings.plantCount(count))). "
                + "Daj znać, co zostało podlane lub co chcesz zmienić."
        )
        return ChatTimelineItem(
            id: "seed-room-\(room.id)",
            kind: .assistantMessage(
                text: greeting,
                quickChips: [],
                actionCards: [],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
    }

    static func encodeMessageRecord(
        item: ChatTimelineItem,
        seq: Int,
        threadId: String,
        userId: String
    ) -> AIMessageRecord {
        let createdAtMs = Int64(item.timestamp.timeIntervalSince1970 * 1000)
        switch item.kind {
        case let .assistantMessage(text, chips, cards, quietChanges):
            let envelope = PersistedChatEnvelope(
                entryKind: .assistant,
                quickChips: chips,
                actionCards: cards,
                quietChanges: quietChanges
            )
            return AIMessageRecord(
                id: item.id,
                userId: userId,
                threadId: threadId,
                seq: seq,
                role: .assistant,
                contentText: text,
                actionCardsJson: envelope.toJSONString(),
                createdAt: createdAtMs
            )

        case let .userMessage(text):
            let envelope = PersistedChatEnvelope(entryKind: .user)
            return AIMessageRecord(
                id: item.id,
                userId: userId,
                threadId: threadId,
                seq: seq,
                role: .user,
                contentText: text,
                actionCardsJson: envelope.toJSONString(),
                createdAt: createdAtMs
            )

        case let .userPhoto(photoId, _, caption):
            let envelope = PersistedChatEnvelope(entryKind: .photo, photoId: photoId)
            return AIMessageRecord(
                id: item.id,
                userId: userId,
                threadId: threadId,
                seq: seq,
                role: .user,
                contentText: caption ?? "",
                actionCardsJson: envelope.toJSONString(),
                attachedPhotoIdsJson: "[\"\(photoId)\"]",
                createdAt: createdAtMs
            )

        case let .loggedWhisper(summaryText, quietChange, isOfflineQueued):
            let envelope = PersistedChatEnvelope(
                entryKind: .whisper,
                quietChanges: quietChange.map { [$0] } ?? [],
                isOfflineQueued: isOfflineQueued
            )
            return AIMessageRecord(
                id: item.id,
                userId: userId,
                threadId: threadId,
                seq: seq,
                role: .tool,
                contentText: summaryText,
                actionCardsJson: envelope.toJSONString(),
                createdAt: createdAtMs
            )
        }
    }

    static func decodeTimelineItem(from record: AIMessageRecord) -> ChatTimelineItem {
        let timestamp = Date(timeIntervalSince1970: Double(record.createdAt) / 1000.0)
        if let envelope = PersistedChatEnvelope.fromJSONString(record.actionCardsJson) {
            switch envelope.entryKind {
            case .assistant:
                return ChatTimelineItem(
                    id: record.id,
                    kind: .assistantMessage(
                        text: record.contentText,
                        quickChips: envelope.quickChips,
                        actionCards: envelope.actionCards,
                        quietChanges: envelope.quietChanges
                    ),
                    timestamp: timestamp
                )
            case .user:
                return ChatTimelineItem(
                    id: record.id,
                    kind: .userMessage(text: record.contentText),
                    timestamp: timestamp
                )
            case .photo:
                let caption = record.contentText.isEmpty ? nil : record.contentText
                return ChatTimelineItem(
                    id: record.id,
                    kind: .userPhoto(
                        photoId: envelope.photoId ?? record.id,
                        imageData: nil,
                        caption: caption
                    ),
                    timestamp: timestamp
                )
            case .whisper:
                return ChatTimelineItem(
                    id: record.id,
                    kind: .loggedWhisper(
                        summaryText: record.contentText,
                        quietChange: envelope.quietChanges.first,
                        isOfflineQueued: envelope.isOfflineQueued
                    ),
                    timestamp: timestamp
                )
            }
        }

        if record.role == .user {
            return ChatTimelineItem(
                id: record.id,
                kind: .userMessage(text: record.contentText),
                timestamp: timestamp
            )
        }
        return ChatTimelineItem(
            id: record.id,
            kind: .assistantMessage(
                text: record.contentText,
                quickChips: [],
                actionCards: [],
                quietChanges: []
            ),
            timestamp: timestamp
        )
    }

    static func referencedPhotoIds(in item: ChatTimelineItem) -> [String] {
        switch item.kind {
        case let .userPhoto(photoId, _, _):
            return [photoId]
        case let .assistantMessage(_, _, cards, _):
            return cards.compactMap(\.comparison).flatMap { [$0.earlierPhotoId, $0.recentPhotoId] }
        default:
            return []
        }
    }
}
