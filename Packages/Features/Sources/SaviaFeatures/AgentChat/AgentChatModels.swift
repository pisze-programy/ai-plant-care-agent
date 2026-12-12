import CoreDomain
import Foundation

/// Scope of an active Savia conversation: a single plant, an entire room, or the whole home.
public enum ChatConversationScope: Equatable, Hashable, Sendable {
    case singlePlant(PlantRecord)
    case wholeRoom(RoomRecord)
    case wholeHome

    public var threadId: String {
        switch self {
        case let .singlePlant(plant): return "thread-\(plant.id)"
        case let .wholeRoom(room): return "thread-\(room.id)"
        case .wholeHome: return "thread-whole-home"
        }
    }

    public var plantId: String? {
        switch self {
        case let .singlePlant(plant): return plant.id
        case .wholeRoom, .wholeHome: return nil
        }
    }

    public var roomId: String? {
        switch self {
        case let .singlePlant(plant): return plant.roomId
        case let .wholeRoom(room): return room.id
        case .wholeHome: return nil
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

/// Codable envelope persisted inside `AIMessageRecord.actionCardsJson` so messages,
/// checklists, quick chips, and quiet changes survive tab switches and app relaunches.
struct PersistedChatEnvelope: Codable, Equatable, Sendable {
    enum EntryKind: String, Codable {
        case assistant
        case user
        case photo
        case whisper
    }

    var entryKind: EntryKind
    var quickChips: [ActionChip]
    var actionCards: [ActionCard]
    var quietChanges: [QuietChangeReference]
    var photoId: String?
    var isOfflineQueued: Bool

    init(
        entryKind: EntryKind,
        quickChips: [ActionChip] = [],
        actionCards: [ActionCard] = [],
        quietChanges: [QuietChangeReference] = [],
        photoId: String? = nil,
        isOfflineQueued: Bool = false
    ) {
        self.entryKind = entryKind
        self.quickChips = quickChips
        self.actionCards = actionCards
        self.quietChanges = quietChanges
        self.photoId = photoId
        self.isOfflineQueued = isOfflineQueued
    }

    func toJSONString() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func fromJSONString(_ json: String?) -> PersistedChatEnvelope? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PersistedChatEnvelope.self, from: data)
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

/// Strips any duplicated trailing `" · Change"` / `" · Zmień"` suffix before UI display.
public func sanitizeQuietChangeSummary(_ summary: String) -> String {
    let suffixes = [" · Change", " · Zmień", " · change", " · zmień"]
    var cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
    for suffix in suffixes where cleaned.hasSuffix(suffix) {
        cleaned = String(cleaned.dropLast(suffix.count))
    }
    return cleaned
}
