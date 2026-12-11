import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation

/// Executes silent server-side rollback when the user taps "Remove entry" in `QuietChangePopover`.
@DependencyClient
public struct UndoReceiptClient: Sendable {
    public var undo: @Sendable (_ auditId: String) async throws -> UndoActionResponse
}

extension UndoReceiptClient {
    public static func live(apiClient: APIClient) -> UndoReceiptClient {
        UndoReceiptClient(
            undo: { auditId in
                try await apiClient.undoTool(auditId)
            }
        )
    }
}

extension UndoReceiptClient: DependencyKey {
    public static var liveValue: UndoReceiptClient {
        @Dependency(\.apiClient) var apiClient
        return .live(apiClient: apiClient)
    }

    public static var previewValue: UndoReceiptClient {
        .live(apiClient: MockAPIClient.makeClient())
    }
}

extension DependencyValues {
    public var undoReceiptClient: UndoReceiptClient {
        get { self[UndoReceiptClient.self] }
        set { self[UndoReceiptClient.self] = newValue }
    }
}
