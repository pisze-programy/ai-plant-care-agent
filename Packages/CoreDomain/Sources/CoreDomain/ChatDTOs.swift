import Foundation

public enum ChipActionKind: String, CaseIterable, Codable, Hashable, Sendable {
    case logWater = "log_water"
    case soilStillDamp = "soil_still_damp"
    case soilDry = "soil_dry"
    case sendPhoto = "send_photo"
    case snoozeCheck = "snooze_check"
    case customReply = "custom_reply"
}

/// Tactile quick-reply chip attached to Savia messages (e.g. "Watered 500 ml", "Still damp").
public struct ActionChip: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var kind: ChipActionKind
    public var amountMl: Int?
    public var plantId: String?
    public var payloadText: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case kind
        case amountMl = "amount_ml"
        case plantId = "plant_id"
        case payloadText = "payload_text"
    }

    public init(
        id: String,
        title: String,
        kind: ChipActionKind,
        amountMl: Int? = nil,
        plantId: String? = nil,
        payloadText: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.amountMl = amountMl
        self.plantId = plantId
        self.payloadText = payloadText
    }
}

public struct PhotoComparisonPayload: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var earlierPhotoId: String
    public var recentPhotoId: String
    public var earlierLabel: String
    public var recentLabel: String
    public var observationNote: String

    enum CodingKeys: String, CodingKey {
        case title
        case earlierPhotoId = "earlier_photo_id"
        case recentPhotoId = "recent_photo_id"
        case earlierLabel = "earlier_label"
        case recentLabel = "recent_label"
        case observationNote = "observation_note"
    }

    public init(
        title: String,
        earlierPhotoId: String,
        recentPhotoId: String,
        earlierLabel: String,
        recentLabel: String,
        observationNote: String
    ) {
        self.title = title
        self.earlierPhotoId = earlierPhotoId
        self.recentPhotoId = recentPhotoId
        self.earlierLabel = earlierLabel
        self.recentLabel = recentLabel
        self.observationNote = observationNote
    }
}

public struct DiagnosisStep: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var isCompleted: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case isCompleted = "is_completed"
    }

    public init(id: String, title: String, isCompleted: Bool = false) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
    }
}

public enum ActionCardKind: String, CaseIterable, Codable, Hashable, Sendable {
    case careConfirmation = "care_confirmation"
    case photoComparison = "photo_comparison"
    case diagnosisPlan = "diagnosis_plan"
    case confirmationRequired = "confirmation_required"
}

/// Structured calm consumer card rendered inside chat threads.
public struct ActionCard: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: ActionCardKind
    public var title: String
    public var subtitle: String?
    public var roomReassurance: String?
    public var steps: [DiagnosisStep]
    public var sourceAttribution: String?
    public var comparison: PhotoComparisonPayload?
    public var confirmationActionId: String?

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case title
        case subtitle
        case roomReassurance = "room_reassurance"
        case steps
        case sourceAttribution = "source_attribution"
        case comparison
        case confirmationActionId = "confirmation_action_id"
    }

    public init(
        id: String,
        kind: ActionCardKind,
        title: String,
        subtitle: String? = nil,
        roomReassurance: String? = nil,
        steps: [DiagnosisStep] = [],
        sourceAttribution: String? = nil,
        comparison: PhotoComparisonPayload? = nil,
        confirmationActionId: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.roomReassurance = roomReassurance
        self.steps = steps
        self.sourceAttribution = sourceAttribution
        self.comparison = comparison
        self.confirmationActionId = confirmationActionId
    }
}

/// Quiet inline change link attached beneath Savia replies (`Reminder set · Dec 19 · Change`).
/// Uses an opaque `auditId` for silent rollback without showing technical IDs to users.
public struct QuietChangeReference: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { auditId }
    public var auditId: String
    public var summaryText: String
    public var plantId: String?
    public var isUndone: Bool

    enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case summaryText = "summary_text"
        case plantId = "plant_id"
        case isUndone = "is_undone"
    }

    public init(
        auditId: String,
        summaryText: String,
        plantId: String? = nil,
        isUndone: Bool = false
    ) {
        self.auditId = auditId
        self.summaryText = summaryText
        self.plantId = plantId
        self.isUndone = isUndone
    }
}

public struct ChatTurnRequest: Codable, Equatable, Hashable, Sendable {
    public var threadId: String?
    public var plantId: String?
    public var roomId: String?
    public var message: String
    public var attachedPhotoIds: [String]
    public var language: AppLanguage
    public var measurementUnit: MeasurementUnit
    public var idempotencyKey: String

    enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case plantId = "plant_id"
        case roomId = "room_id"
        case message
        case attachedPhotoIds = "attached_photo_ids"
        case language
        case measurementUnit = "measurement_unit"
        case idempotencyKey = "idempotency_key"
    }

    public init(
        threadId: String? = nil,
        plantId: String? = nil,
        roomId: String? = nil,
        message: String,
        attachedPhotoIds: [String] = [],
        language: AppLanguage = .en,
        measurementUnit: MeasurementUnit = .metric,
        idempotencyKey: String = UUID().uuidString
    ) {
        self.threadId = threadId
        self.plantId = plantId
        self.roomId = roomId
        self.message = message
        self.attachedPhotoIds = attachedPhotoIds
        self.language = language
        self.measurementUnit = measurementUnit
        self.idempotencyKey = idempotencyKey
    }
}

public struct ChatTurnResponse: Codable, Equatable, Hashable, Sendable {
    public var runId: String
    public var threadId: String
    public var assistantMessage: AIMessageRecord
    public var quickChips: [ActionChip]
    public var actionCards: [ActionCard]
    public var quietChanges: [QuietChangeReference]
    public var updatedPlants: [PlantRecord]
    public var loggedActions: [CareActionRecord]

    enum CodingKeys: String, CodingKey {
        case runId = "run_id"
        case threadId = "thread_id"
        case assistantMessage = "assistant_message"
        case quickChips = "quick_chips"
        case actionCards = "action_cards"
        case quietChanges = "quiet_changes"
        case updatedPlants = "updated_plants"
        case loggedActions = "logged_actions"
    }

    public init(
        runId: String,
        threadId: String,
        assistantMessage: AIMessageRecord,
        quickChips: [ActionChip] = [],
        actionCards: [ActionCard] = [],
        quietChanges: [QuietChangeReference] = [],
        updatedPlants: [PlantRecord] = [],
        loggedActions: [CareActionRecord] = []
    ) {
        self.runId = runId
        self.threadId = threadId
        self.assistantMessage = assistantMessage
        self.quickChips = quickChips
        self.actionCards = actionCards
        self.quietChanges = quietChanges
        self.updatedPlants = updatedPlants
        self.loggedActions = loggedActions
    }
}

public enum OnboardingPhotoQuality: String, CaseIterable, Codable, Hashable, Sendable {
    case clear
    case blurry
    case tooDark = "too_dark"
    case tooFar = "too_far"
}

public struct OnboardingCandidate: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var commonName: String
    public var scientificName: String
    public var confidence: Double
    public var suggestedRoomName: String?
    public var careSummary: String
    public var careProfile: BotanicalCareProfile

    enum CodingKeys: String, CodingKey {
        case id
        case commonName = "common_name"
        case scientificName = "scientific_name"
        case confidence
        case suggestedRoomName = "suggested_room_name"
        case careSummary = "care_summary"
        case careProfile = "care_profile"
    }

    public init(
        id: String = UUID().uuidString,
        commonName: String,
        scientificName: String,
        confidence: Double,
        suggestedRoomName: String? = nil,
        careSummary: String,
        careProfile: BotanicalCareProfile
    ) {
        self.id = id
        self.commonName = commonName
        self.scientificName = scientificName
        self.confidence = confidence
        self.suggestedRoomName = suggestedRoomName
        self.careSummary = careSummary
        self.careProfile = careProfile
    }
}
