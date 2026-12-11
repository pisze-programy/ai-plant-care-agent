import CoreDomain
import Foundation

/// Hydrated result returned by `GET /v1/runs/:id`.
/// Carries both the durable `AIRunRecord` metadata and the completed `ChatTurnResponse` when ready.
public struct PolledRunResult: Equatable, Hashable, Sendable {
    public let run: AIRunRecord
    public let response: ChatTurnResponse?

    public var isInProgress: Bool {
        run.state.isInProgress
    }

    public init(run: AIRunRecord, response: ChatTurnResponse? = nil) {
        self.run = run
        self.response = response
    }
}

public extension AIRunState {
    /// True while the backend durable run is still executing and has not reached a terminal state.
    var isInProgress: Bool {
        switch self {
        case .queued, .contextLoaded, .executingTools, .escalatedExpert:
            return true
        case .completed, .failed:
            return false
        }
    }
}

public extension ChatTurnResponse {
    private static let pendingReplayPrefix = "pending:"

    /// Constructs a pending in-progress replay shell returned when an idempotent `POST /v1/chat/turn`
    /// retry hits an active server run whose assistant reply has not completed yet.
    static func pendingReplay(
        runId: String,
        threadId: String,
        runState: AIRunState = .executingTools,
        userId: String = "",
        nowMs: Int64 = 0
    ) -> ChatTurnResponse {
        ChatTurnResponse(
            runId: runId,
            threadId: threadId,
            assistantMessage: AIMessageRecord(
                id: "pending-\(runId)",
                userId: userId,
                threadId: threadId,
                seq: 0,
                role: .assistant,
                contentText: "",
                modelUsed: "\(Self.pendingReplayPrefix)\(runState.rawValue)",
                createdAt: nowMs
            )
        )
    }

    /// Non-nil run state when this response represents an in-progress idempotent replay.
    var pendingRunState: AIRunState? {
        guard let marker = assistantMessage.modelUsed,
              marker.hasPrefix(Self.pendingReplayPrefix) else {
            return nil
        }
        let rawState = String(marker.dropFirst(Self.pendingReplayPrefix.count))
        guard let state = AIRunState(rawValue: rawState), state.isInProgress else {
            return nil
        }
        return state
    }

    /// True when `POST /v1/chat/turn` returned an in-progress replay (`response == nil`)
    /// that requires bounded `GET /v1/runs/:id` polling to retrieve the completed reply.
    var isPendingReplay: Bool {
        if pendingRunState != nil {
            return true
        }
        return assistantMessage.contentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && quickChips.isEmpty
            && actionCards.isEmpty
            && quietChanges.isEmpty
            && !runId.isEmpty
    }
}
