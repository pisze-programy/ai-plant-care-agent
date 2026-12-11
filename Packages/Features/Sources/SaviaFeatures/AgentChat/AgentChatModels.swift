import CoreDomain
import Foundation

/// Scope of an active Savia conversation: either a single plant or an entire room.
public enum ChatConversationScope: Equatable, Hashable, Sendable {
    case singlePlant(PlantRecord)
    case wholeRoom(RoomRecord)

    public var threadId: String {
        switch self {
        case let .singlePlant(plant): return "thread-\(plant.id)"
        case let .wholeRoom(room): return "thread-\(room.id)"
        }
    }

    public var plantId: String? {
        switch self {
        case let .singlePlant(plant): return plant.id
        case .wholeRoom: return nil
        }
    }

    public var roomId: String? {
        switch self {
        case let .singlePlant(plant): return plant.roomId
        case let .wholeRoom(room): return room.id
        }
    }
}

/// Visual timeline entry inside `AgentChatView`.
/// Strictly zero developer receipts, alt-text captions, or raw internal IDs displayed.
public struct ChatTimelineItem: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case assistantMessage(
            text: String,
            quickChips: [ActionChip],
            actionCards: [ActionCard],
            quietChanges: [QuietChangeReference]
        )
        case userMessage(text: String)
        case userPhoto(photoId: String, imageData: Data?, caption: String?)
        case loggedWhisper(summaryText: String, quietChange: QuietChangeReference?, isOfflineQueued: Bool)
    }

    public let id: String
    public var kind: Kind
    public let timestamp: Date

    public init(id: String, kind: Kind, timestamp: Date) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
    }
}

/// Stored failed request allowing explicit user-initiated Retry (never auto-looping).
public struct PendingChatRetry: Equatable, Sendable {
    public let message: String
    public let attachedPhotoIds: [String]
    public let errorMessage: String

    public init(message: String, attachedPhotoIds: [String] = [], errorMessage: String) {
        self.message = message
        self.attachedPhotoIds = attachedPhotoIds
        self.errorMessage = errorMessage
    }
}
