import CoreDomain
import Foundation

/// Sendable recursive JSON value for decoding backend `Record<string, unknown>` envelopes
/// without breaking Swift 6 strict concurrency.
enum WireJSONValue: Codable, Equatable, Hashable, Sendable {
    case string(String)
    case integer(Int64)
    case number(Double)
    case bool(Bool)
    case object([String: WireJSONValue])
    case array([WireJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolVal = try? container.decode(Bool.self) {
            self = .bool(boolVal)
        } else if let intVal = try? container.decode(Int64.self) {
            self = .integer(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .number(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else if let arrayVal = try? container.decode([WireJSONValue].self) {
            self = .array(arrayVal)
        } else if let objectVal = try? container.decode([String: WireJSONValue].self) {
            self = .object(objectVal)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let val): try container.encode(val)
        case .integer(let val): try container.encode(val)
        case .number(let val): try container.encode(val)
        case .bool(let val): try container.encode(val)
        case .object(let val): try container.encode(val)
        case .array(let val): try container.encode(val)
        case .null: try container.encodeNil()
        }
    }

    func toJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

struct WireRefreshSessionRequest: Encodable, Sendable {
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

struct WireDeleteAccountRequest: Encodable, Sendable {
    let identityToken: String

    enum CodingKeys: String, CodingKey {
        case identityToken = "identity_token"
    }
}

struct WireVerifyBillingRequest: Encodable, Sendable {
    let signedTransactionJWS: String

    enum CodingKeys: String, CodingKey {
        case signedTransactionJWS = "signed_transaction_jws"
    }
}

/// Strict request body matching `ChatTurnBodySchema` in `backend/src/routes/chat.ts`.
/// Strictly omits `language`, `measurement_unit`, and `idempotency_key` (sent via headers).
struct WireChatTurnRequest: Encodable, Sendable {
    let threadId: String?
    let plantId: String?
    let roomId: String?
    let message: String
    let attachedPhotoIds: [String]

    enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case plantId = "plant_id"
        case roomId = "room_id"
        case message
        case attachedPhotoIds = "attached_photo_ids"
    }

    init(from request: ChatTurnRequest) {
        self.threadId = request.threadId
        self.plantId = request.plantId
        self.roomId = request.roomId
        self.message = request.message
        self.attachedPhotoIds = request.attachedPhotoIds
    }
}

/// Strict request body matching `JsonPhotoIngestSchema` in `backend/src/routes/photos.ts`.
/// Strictly omits `sha256`, `language`, and `measurement_unit`.
struct WirePhotoIngestRequest: Encodable, Sendable {
    let fullBase64: String
    let thumbBase64: String
    let kind: PhotoKind
    let plantId: String?
    let roomId: String?
    let width: Int
    let height: Int
    let capturedAt: Int64?
    let triggerOnboarding: Bool

    enum CodingKeys: String, CodingKey {
        case fullBase64 = "full_base64"
        case thumbBase64 = "thumb_base64"
        case kind
        case plantId = "plant_id"
        case roomId = "room_id"
        case width
        case height
        case capturedAt = "captured_at"
        case triggerOnboarding = "trigger_onboarding"
    }

    init(from request: PhotoIngestRequest, capturedAt: Int64) {
        self.fullBase64 = request.fullJPEGData.base64EncodedString()
        self.thumbBase64 = request.thumbJPEGData.base64EncodedString()
        self.kind = request.kind
        self.plantId = request.plantId
        self.roomId = request.roomId
        self.width = request.width
        self.height = request.height
        self.capturedAt = capturedAt
        self.triggerOnboarding = request.triggerOnboarding
    }
}

/// Strict request body matching `LogActionBodySchema` in `backend/src/routes/chat.ts`.
/// Strictly omits `room_id` and `idempotency_key`.
struct WireCareActionLogRequest: Encodable, Sendable {
    let id: String?
    let plantId: String
    let actionType: CareActionType
    let amountMl: Int?
    let summary1Line: String?
    let detailsJson: [String: WireJSONValue]?
    let photoId: String?
    let source: CareActionSource
    let performedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case plantId = "plant_id"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case detailsJson = "details_json"
        case photoId = "photo_id"
        case source
        case performedAt = "performed_at"
    }

    init(from request: CareActionLogRequest, id: String? = nil) {
        self.id = id
        self.plantId = request.plantId
        self.actionType = request.actionType
        self.amountMl = request.amountMl
        self.summary1Line = request.summary1Line
        self.detailsJson = nil
        self.photoId = request.photoId
        self.source = request.source
        self.performedAt = request.performedAt > 0 ? request.performedAt : nil
    }
}

struct WireSyncPushPreferences: Encodable, Sendable {
    let preferredLanguage: AppLanguage?
    let measurementUnit: MeasurementUnit?
    let reminderTime: String?
    let quietHoursStart: String?
    let quietHoursEnd: String?
    let timezone: String?
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case preferredLanguage = "preferred_language"
        case measurementUnit = "measurement_unit"
        case reminderTime = "reminder_time"
        case quietHoursStart = "quiet_hours_start"
        case quietHoursEnd = "quiet_hours_end"
        case timezone
        case updatedAt = "updated_at"
    }
}

struct WireSyncPushRoom: Codable, Sendable {
    let id: String
    let name: String
    let lightNotes: String?
    let updatedAt: Int64
    let deletedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case lightNotes = "light_notes"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct WireSyncPushCareAction: Encodable, Sendable {
    let id: String
    let plantId: String
    let actionType: CareActionType
    let amountMl: Int?
    let summary1Line: String
    let photoId: String?
    let source: CareActionSource
    let performedAt: Int64
    let revertedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case plantId = "plant_id"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case photoId = "photo_id"
        case source
        case performedAt = "performed_at"
        case revertedAt = "reverted_at"
    }
}

struct WireSyncPushJobUpdate: Codable, Sendable {
    let jobId: String
    let status: String
    let dueAt: Int64?
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case jobId = "job_id"
        case status
        case dueAt = "due_at"
        case updatedAt = "updated_at"
    }
}

/// Strict request body matching `SyncPushBodySchema` in `backend/src/routes/sync.ts`.
struct WireSyncPushRequest: Encodable, Sendable {
    let preferences: WireSyncPushPreferences?
    let rooms: [WireSyncPushRoom]
    let careActions: [WireSyncPushCareAction]
    let jobUpdates: [WireSyncPushJobUpdate]

    enum CodingKeys: String, CodingKey {
        case preferences
        case rooms
        case careActions = "care_actions"
        case jobUpdates = "job_updates"
    }
}
