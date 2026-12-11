import CoreDomain
import Foundation

struct WireSanitizedUser: Decodable, Sendable {
    let id: String
    let preferredLanguage: AppLanguage
    let measurementUnit: MeasurementUnit
    let reminderTime: String
    let quietHoursStart: String
    let quietHoursEnd: String
    let timezone: String
    let hasActiveSubscription: Bool
    let aiDailyQuota: Int
    let createdAt: Int64
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case preferredLanguage = "preferred_language"
        case measurementUnit = "measurement_unit"
        case reminderTime = "reminder_time"
        case quietHoursStart = "quiet_hours_start"
        case quietHoursEnd = "quiet_hours_end"
        case timezone
        case hasActiveSubscription = "has_active_subscription"
        case aiDailyQuota = "ai_daily_quota"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct WireAuthResponse: Decodable, Sendable {
    let accessToken: String
    let expiresIn: Int
    let refreshToken: String
    let deviceId: String?
    let user: WireSanitizedUser?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case deviceId = "device_id"
        case user
    }
}

struct WirePreferencesResponse: Decodable, Sendable {
    let user: WireSanitizedUser
}

struct WireDeleteAccountResponse: Decodable, Sendable {
    let deleted: Bool
    let deletedAtUTC: String
    let r2ObjectsPurged: Int?
    let cleanupQueued: Bool?

    enum CodingKeys: String, CodingKey {
        case deleted
        case deletedAtUTC = "deleted_at_utc"
        case r2ObjectsPurged = "r2_objects_purged"
        case cleanupQueued = "cleanup_queued"
    }
}

struct WireFlagsPayload: Decodable, Sendable {
    let aiAgentEnabled: Bool
    let aiPhotoOnboardingEnabled: Bool
    let aiProactiveCronsEnabled: Bool
    let aiExpertSubagentEnabled: Bool
    let aiWebSearchEnabled: Bool
    let aiPaywallEnabled: Bool
    let aiProvider: AIProviderMode

    enum CodingKeys: String, CodingKey {
        case aiAgentEnabled = "ai_agent_enabled"
        case aiPhotoOnboardingEnabled = "ai_photo_onboarding_enabled"
        case aiProactiveCronsEnabled = "ai_proactive_crons_enabled"
        case aiExpertSubagentEnabled = "ai_expert_subagent_enabled"
        case aiWebSearchEnabled = "ai_web_search_enabled"
        case aiPaywallEnabled = "ai_paywall_enabled"
        case aiProvider = "ai_provider"
    }
}

struct WireEntitlementsPayload: Decodable, Sendable {
    let hasActiveSubscription: Bool
    let isUnlimitedBeta: Bool
    let dailyLimit: Int

    enum CodingKeys: String, CodingKey {
        case hasActiveSubscription = "has_active_subscription"
        case isUnlimitedBeta = "is_unlimited_beta"
        case dailyLimit = "daily_limit"
    }
}

struct WireFlagsResponse: Decodable, Sendable {
    let flags: WireFlagsPayload
    let entitlements: WireEntitlementsPayload
}

struct WireBillingVerifyResponse: Decodable, Sendable {
    let active: Bool
    let productId: String?
    let originalTransactionId: String?
    let expiresAtUTC: String?
    let dailyQuota: Int?

    enum CodingKeys: String, CodingKey {
        case active
        case productId = "product_id"
        case originalTransactionId = "original_transaction_id"
        case expiresAtUTC = "expires_at_utc"
        case dailyQuota = "daily_quota"
    }
}

struct WireClarificationChip: Decodable, Sendable {
    let chipId: String
    let label: String
    let payloadText: String

    enum CodingKeys: String, CodingKey {
        case chipId = "chip_id"
        case label
        case payloadText = "payload_text"
    }
}

struct WireActionCardChip: Decodable, Sendable {
    let label: String
    let actionType: CareActionType
    let amountMl: Int?
    let requiresPhoto: Bool

    enum CodingKeys: String, CodingKey {
        case label
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case requiresPhoto = "requires_photo"
    }
}

struct WireActionCard: Decodable, Sendable {
    let cardId: String
    let plantId: String
    let kind: String?
    let title: String
    let subtitle: String
    let roomReassurance: String?
    let steps: [DiagnosisStep]?
    let sourceAttribution: String?
    let comparison: PhotoComparisonPayload?
    let confirmationActionId: String?
    let chips: [WireActionCardChip]?

    enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case plantId = "plant_id"
        case kind
        case title
        case subtitle
        case roomReassurance = "room_reassurance"
        case steps
        case sourceAttribution = "source_attribution"
        case comparison
        case confirmationActionId = "confirmation_action_id"
        case chips
    }
}

struct WireToolReceipt: Decodable, Sendable {
    let auditId: String
    let toolName: String
    let summary1Line: String
    let undoable: Bool

    enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case toolName = "tool_name"
        case summary1Line = "summary_1line"
        case undoable
    }
}

struct WireCitation: Decodable, Sendable {
    let title: String
    let url: String
}

struct WireAgentTurnOutput: Decodable, Sendable {
    let mode: String
    let language: String
    let assistantMessage: String
    let compactSummary: String
    let clarificationChips: [WireClarificationChip]
    let actionCards: [WireActionCard]
    let toolReceipts: [WireToolReceipt]
    let citations: [WireCitation]

    enum CodingKeys: String, CodingKey {
        case mode
        case language
        case assistantMessage = "assistant_message"
        case compactSummary = "compact_summary"
        case clarificationChips = "clarification_chips"
        case actionCards = "action_cards"
        case toolReceipts = "tool_receipts"
        case citations
    }
}

struct WireChatTurnResponse: Decodable, Sendable {
    let runId: String
    let threadId: String
    let state: AIRunState
    let replayed: Bool?
    let degradedToTier1: Bool?
    let response: WireAgentTurnOutput?
    let assistantMessageId: String?

    enum CodingKeys: String, CodingKey {
        case runId = "run_id"
        case threadId = "thread_id"
        case state
        case replayed
        case degradedToTier1 = "degraded_to_tier1"
        case response
        case assistantMessageId = "assistant_message_id"
    }
}

struct WirePhotoOnboardingResult: Decodable, Sendable {
    let status: String
    let confidence: Double
    let plantId: String?
    let threadId: String?
    let auditId: String?
    let proactiveJobId: String?
    let suggestedNickname: String?
    let speciesCommon: String?
    let speciesScientific: String?
    let careProfile: BotanicalCareProfile?
    let consumerMessage: String
    let clarificationChips: [WireClarificationChip]?
}

struct WirePhotoIngestResponse: Decodable, Sendable {
    let photoId: String
    let kind: PhotoKind
    let width: Int
    let height: Int
    let capturedAt: Int64
    let plantId: String?
    let roomId: String?
    let deduplicated: Bool
    let photoQuality: String?
    let retakeGuidance: String?
    let onboarding: WirePhotoOnboardingResult?

    enum CodingKeys: String, CodingKey {
        case photoId = "photo_id"
        case kind
        case width
        case height
        case capturedAt = "captured_at"
        case plantId = "plant_id"
        case roomId = "room_id"
        case deduplicated
        case photoQuality = "photo_quality"
        case retakeGuidance = "retake_guidance"
        case onboarding
    }
}

struct WireRunPollResponse: Decodable, Sendable {
    let runId: String
    let threadId: String
    let state: AIRunState
    let createdAt: Int64
    let completedAt: Int64?
    let response: WireAgentTurnOutput?
    let assistantMessageId: String?

    enum CodingKeys: String, CodingKey {
        case runId = "run_id"
        case threadId = "thread_id"
        case state
        case createdAt = "created_at"
        case completedAt = "completed_at"
        case response
        case assistantMessageId = "assistant_message_id"
    }
}

struct WireCareActionSummary: Decodable, Sendable {
    let id: String
    let plantId: String
    let roomId: String?
    let actionType: CareActionType
    let amountMl: Int?
    let summary1Line: String
    let source: CareActionSource
    let performedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case plantId = "plant_id"
        case roomId = "room_id"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case source
        case performedAt = "performed_at"
    }
}

struct WireCareActionLogResponse: Decodable, Sendable {
    let action: WireCareActionSummary
    let auditId: String?

    enum CodingKeys: String, CodingKey {
        case action
        case auditId = "audit_id"
    }
}

struct WireUndoResponse: Decodable, Sendable {
    let auditId: String
    let undone: Bool
    let alreadyUndone: Bool
    let entityType: String
    let entityId: String
    let restoredEntity: [String: WireJSONValue]?

    enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case undone
        case alreadyUndone = "already_undone"
        case entityType = "entity_type"
        case entityId = "entity_id"
        case restoredEntity = "restored_entity"
    }
}

struct WireDossierRoom: Decodable, Sendable {
    let id: String
    let name: String
    let lightNotes: String?
    let placementPhotoId: String?
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case lightNotes = "light_notes"
        case placementPhotoId = "placement_photo_id"
        case updatedAt = "updated_at"
    }
}

struct WireDossierPlant: Decodable, Sendable {
    let id: String
    let nickname: String
    let speciesCommon: String?
    let speciesScientific: String?
    let healthStatus: PlantHealthStatus
    let primaryPhotoId: String?
    let lastWateredAt: Int64?
    let nextCheckAt: Int64?
    let pausedUntil: Int64?
    let careProfile: [String: WireJSONValue]?
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case nickname
        case speciesCommon = "species_common"
        case speciesScientific = "species_scientific"
        case healthStatus = "health_status"
        case primaryPhotoId = "primary_photo_id"
        case lastWateredAt = "last_watered_at"
        case nextCheckAt = "next_check_at"
        case pausedUntil = "paused_until"
        case careProfile = "care_profile"
        case updatedAt = "updated_at"
    }
}

struct WireDossierCareAction: Decodable, Sendable {
    let id: String
    let plantId: String
    let plantName: String?
    let actionType: CareActionType
    let amountMl: Int?
    let summary1Line: String
    let photoId: String?
    let source: CareActionSource
    let performedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case plantId = "plant_id"
        case plantName = "plant_name"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case photoId = "photo_id"
        case source
        case performedAt = "performed_at"
    }
}

struct WireDossierMemoryHighlight: Decodable, Sendable {
    let plantId: String?
    let plantName: String?
    let notes: [String: WireJSONValue]
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case plantId = "plant_id"
        case plantName = "plant_name"
        case notes
        case updatedAt = "updated_at"
    }
}

struct WireDossierMemorySummary: Decodable, Sendable {
    let roomNotes: [String: WireJSONValue]
    let highlights: [WireDossierMemoryHighlight]

    enum CodingKeys: String, CodingKey {
        case roomNotes = "room_notes"
        case highlights
    }
}

struct WireDossierUpcomingCheck: Decodable, Sendable {
    let id: String
    let plantId: String
    let plantName: String?
    let jobType: ProactiveJobType
    let dueAt: Int64
    let promptGoal: String?
    let status: ProactiveJobStatus

    enum CodingKeys: String, CodingKey {
        case id
        case plantId = "plant_id"
        case plantName = "plant_name"
        case jobType = "job_type"
        case dueAt = "due_at"
        case promptGoal = "prompt_goal"
        case status
    }
}

struct WireRoomDossierResponse: Decodable, Sendable {
    let room: WireDossierRoom
    let plants: [WireDossierPlant]
    let recentCare: [WireDossierCareAction]
    let memorySummary: WireDossierMemorySummary
    let upcomingChecks: [WireDossierUpcomingCheck]

    enum CodingKeys: String, CodingKey {
        case room
        case plants
        case recentCare = "recent_care"
        case memorySummary = "memory_summary"
        case upcomingChecks = "upcoming_checks"
    }
}

struct WireSyncPushResponse: Decodable, Sendable {
    let preferencesUpdated: Bool
    let appliedRooms: Int
    let appliedActions: Int
    let skippedActionIds: [String]
    let appliedJobs: Int
    let serverTimeMs: Int64

    enum CodingKeys: String, CodingKey {
        case preferencesUpdated = "preferences_updated"
        case appliedRooms = "applied_rooms"
        case appliedActions = "applied_actions"
        case skippedActionIds = "skipped_action_ids"
        case appliedJobs = "applied_jobs"
        case serverTimeMs = "server_time_ms"
    }
}

struct WireSyncPullChanges: Decodable, Sendable {
    let user: WireSanitizedUser?
    let rooms: [RoomRecord]
    let plants: [PlantRecord]
    let careActions: [CareActionRecord]
    let proactiveJobs: [ProactiveJobRecord]

    enum CodingKeys: String, CodingKey {
        case user
        case rooms
        case plants
        case careActions = "care_actions"
        case proactiveJobs = "proactive_jobs"
    }
}

struct WireSyncPullResponse: Decodable, Sendable {
    let cursor: Int64
    let hasMore: Bool
    let changes: WireSyncPullChanges

    enum CodingKeys: String, CodingKey {
        case cursor
        case hasMore = "has_more"
        case changes
    }
}
