import ComposableArchitecture
import CoreDomain
import CoreSync
import Foundation

extension AgentChatFeature {
    /// Bounded backoff delays for polling `GET /v1/runs/:id` after an in-progress idempotent replay.
    /// Max 6 polls (`500 ms`, `1 s`, `1.5 s`, `1.5 s`, `1.5 s`, `1.5 s`).
    static let runPollBackoffSchedule: [Duration] = [
        .milliseconds(500),
        .milliseconds(1_000),
        .milliseconds(1_500),
        .milliseconds(1_500),
        .milliseconds(1_500),
        .milliseconds(1_500)
    ]

    func startChatTurn(
        state: inout State,
        message: String,
        attachedPhotoIds: [String],
        appendUserBubble: Bool
    ) -> Effect<Action> {
        guard state.inFlightRunID == nil else { return .none }
        let runId = uuid()
        state.inFlightRunID = runId
        state.pendingRetry = nil
        var userBubbleToPersist: ChatTimelineItem?
        if appendUserBubble {
            state.composerText = ""
            let userBubble = ChatTimelineItem(
                id: "user-\(runId.uuidString.lowercased())",
                kind: .userMessage(text: message),
                timestamp: now
            )
            appendItemAndCache(userBubble, state: &state)
            userBubbleToPersist = userBubble
        }

        let scope = state.conversationScope
        let userSeq = state.items.count
        let request = ChatTurnRequest(
            threadId: scope?.threadId,
            plantId: scope?.plantId,
            roomId: scope?.roomId,
            message: message,
            attachedPhotoIds: attachedPhotoIds,
            language: state.language,
            measurementUnit: state.unit,
            idempotencyKey: runId.uuidString
        )

        let bubbleToPersist = userBubbleToPersist
        return .run { send in
            if let bubbleToPersist, let scope {
                await persistTimelineItem(bubbleToPersist, seq: userSeq, scope: scope)
            }
            do {
                let initialResponse = try await apiClient.sendChatTurn(request)
                let response = try await resolvePendingReplayIfNeeded(initialResponse)
                guard !Task.isCancelled else { return }
                await send(
                    .chatTurnResponse(
                        runId: runId,
                        sentMessage: message,
                        attachedPhotoIds: attachedPhotoIds,
                        .success(response)
                    )
                )
            } catch is CancellationError {
                return
            } catch let error as SaviaError {
                guard !Task.isCancelled else { return }
                await send(
                    .chatTurnResponse(
                        runId: runId,
                        sentMessage: message,
                        attachedPhotoIds: attachedPhotoIds,
                        .failure(error)
                    )
                )
            } catch {
                guard !Task.isCancelled else { return }
                await send(
                    .chatTurnResponse(
                        runId: runId,
                        sentMessage: message,
                        attachedPhotoIds: attachedPhotoIds,
                        .failure(.serverUnavailable)
                    )
                )
            }
        }
        .cancellable(id: CancelID.chatTurn, cancelInFlight: true)
    }

    func resolvePendingReplayIfNeeded(
        _ initialResponse: ChatTurnResponse
    ) async throws -> ChatTurnResponse {
        guard initialResponse.isPendingReplay else {
            return initialResponse
        }

        for delay in Self.runPollBackoffSchedule {
            try await clock.sleep(for: delay)
            try Task.checkCancellation()

            let polled = try await apiClient.pollRunResult(initialResponse.runId)
            switch polled.run.state {
            case .completed:
                guard let hydrated = polled.response, !hydrated.isPendingReplay else {
                    throw SaviaError.serverUnavailable
                }
                return hydrated
            case .failed:
                throw SaviaError.serverUnavailable
            case .queued, .contextLoaded, .executingTools, .escalatedExpert:
                continue
            }
        }

        throw SaviaError.serverUnavailable
    }
}
