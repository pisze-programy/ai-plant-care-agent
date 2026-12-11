import Foundation

public enum CareActionType: String, CaseIterable, Codable, Hashable, Sendable {
    case water
    case soilCheck = "soil_check"
    case mist
    case fertilize
    case repot
    case prune
    case move
    case observe
    case custom
}

public enum CareActionSource: String, CaseIterable, Codable, Hashable, Sendable {
    case chatChip = "chat_chip"
    case agentTool = "agent_tool"
    case notificationAction = "notification_action"
}

/// Mirrors D1 `care_actions` table (table 5 of 12).
public struct CareActionRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var plantId: String
    public var roomId: String?
    public var actionType: CareActionType
    public var amountMl: Int?
    public var summary1Line: String
    public var detailsJson: String
    public var photoId: String?
    public var source: CareActionSource
    public var performedAt: Int64
    public var revertedAt: Int64?
    public var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case plantId = "plant_id"
        case roomId = "room_id"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case detailsJson = "details_json"
        case photoId = "photo_id"
        case source
        case performedAt = "performed_at"
        case revertedAt = "reverted_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        userId: String,
        plantId: String,
        roomId: String? = nil,
        actionType: CareActionType,
        amountMl: Int? = nil,
        summary1Line: String,
        detailsJson: String = "{}",
        photoId: String? = nil,
        source: CareActionSource,
        performedAt: Int64,
        revertedAt: Int64? = nil,
        updatedAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.plantId = plantId
        self.roomId = roomId
        self.actionType = actionType
        self.amountMl = amountMl
        self.summary1Line = summary1Line
        self.detailsJson = detailsJson
        self.photoId = photoId
        self.source = source
        self.performedAt = performedAt
        self.revertedAt = revertedAt
        self.updatedAt = updatedAt
    }
}

/// Mirrors D1 `ai_threads` table (table 6 of 12).
/// Supports per-plant unique threads (`plantId != nil`) and optional room-scoped threads (`plantId == nil, roomId != nil`).
public struct AIThreadRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var plantId: String?
    public var roomId: String?
    public var clinicalMemoryJson: String
    public var activeCardVersion: Int
    public var lastCompactedSeq: Int
    public var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case plantId = "plant_id"
        case roomId = "room_id"
        case clinicalMemoryJson = "clinical_memory_json"
        case activeCardVersion = "active_card_version"
        case lastCompactedSeq = "last_compacted_seq"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        userId: String,
        plantId: String? = nil,
        roomId: String? = nil,
        clinicalMemoryJson: String = "{}",
        activeCardVersion: Int = 0,
        lastCompactedSeq: Int = 0,
        updatedAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.plantId = plantId
        self.roomId = roomId
        self.clinicalMemoryJson = clinicalMemoryJson
        self.activeCardVersion = activeCardVersion
        self.lastCompactedSeq = lastCompactedSeq
        self.updatedAt = updatedAt
    }
}

public enum AIMessageRole: String, CaseIterable, Codable, Hashable, Sendable {
    case user
    case assistant
    case tool
    case proactive
}

/// Mirrors D1 `ai_messages` table (table 7 of 12).
public struct AIMessageRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var threadId: String
    public var seq: Int
    public var role: AIMessageRole
    public var contentText: String
    public var compactSummary: String?
    public var actionCardsJson: String?
    public var toolReceiptsJson: String?
    public var attachedPhotoIdsJson: String?
    public var modelUsed: String?
    public var createdAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case threadId = "thread_id"
        case seq
        case role
        case contentText = "content_text"
        case compactSummary = "compact_summary"
        case actionCardsJson = "action_cards_json"
        case toolReceiptsJson = "tool_receipts_json"
        case attachedPhotoIdsJson = "attached_photo_ids_json"
        case modelUsed = "model_used"
        case createdAt = "created_at"
    }

    public init(
        id: String,
        userId: String,
        threadId: String,
        seq: Int,
        role: AIMessageRole,
        contentText: String,
        compactSummary: String? = nil,
        actionCardsJson: String? = nil,
        toolReceiptsJson: String? = nil,
        attachedPhotoIdsJson: String? = nil,
        modelUsed: String? = nil,
        createdAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.threadId = threadId
        self.seq = seq
        self.role = role
        self.contentText = contentText
        self.compactSummary = compactSummary
        self.actionCardsJson = actionCardsJson
        self.toolReceiptsJson = toolReceiptsJson
        self.attachedPhotoIdsJson = attachedPhotoIdsJson
        self.modelUsed = modelUsed
        self.createdAt = createdAt
    }
}

public enum AIRunState: String, CaseIterable, Codable, Hashable, Sendable {
    case queued
    case contextLoaded = "context_loaded"
    case executingTools = "executing_tools"
    case escalatedExpert = "escalated_expert"
    case completed
    case failed
}

/// Mirrors D1 `ai_runs` table (table 8 of 12).
public struct AIRunRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var threadId: String
    public var idempotencyKey: String
    public var state: AIRunState
    public var checkpointJson: String?
    public var modelTier: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var imageTokens: Int
    public var costMicrousd: Int
    public var estimatedCostUsd: Double
    public var errorCode: String?
    public var createdAt: Int64
    public var completedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case threadId = "thread_id"
        case idempotencyKey = "idempotency_key"
        case state
        case checkpointJson = "checkpoint_json"
        case modelTier = "model_tier"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case imageTokens = "image_tokens"
        case costMicrousd = "cost_microusd"
        case estimatedCostUsd = "estimated_cost_usd"
        case errorCode = "error_code"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }

    public init(
        id: String,
        userId: String,
        threadId: String,
        idempotencyKey: String,
        state: AIRunState,
        checkpointJson: String? = nil,
        modelTier: String? = nil,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        imageTokens: Int = 0,
        costMicrousd: Int = 0,
        estimatedCostUsd: Double = 0,
        errorCode: String? = nil,
        createdAt: Int64,
        completedAt: Int64? = nil
    ) {
        self.id = id
        self.userId = userId
        self.threadId = threadId
        self.idempotencyKey = idempotencyKey
        self.state = state
        self.checkpointJson = checkpointJson
        self.modelTier = modelTier
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.imageTokens = imageTokens
        self.costMicrousd = costMicrousd
        self.estimatedCostUsd = estimatedCostUsd
        self.errorCode = errorCode
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}
