import Foundation
import os

/// An answer that's given once, by whichever comes first of several: the network, a time limit, a task that's canceled. Whoever waits for it may
/// come before it or after.
final class TDSOnce<Value: Sendable>: Sendable {
    private enum State: Sendable {
        case open
        case waiting(CheckedContinuation<Value, any Error>)
        case given(Result<Value, any Error>)
    }

    private let state = OSAllocatedUnfairLock(initialState: State.open)

    /// Gives the answer, unless there is one already.
    func give(_ result: Result<Value, any Error>) {
        let waiting = state.withLock { state -> CheckedContinuation<Value, any Error>? in
            switch state {
            case .open:
                state = .given(result)
                return nil
            case let .waiting(continuation):
                state = .given(result)
                return continuation
            case .given:
                return nil
            }
        }
        waiting?.resume(with: result)
    }

    /// Waits for the answer. Only one may wait.
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let given = state.withLock { state -> Result<Value, any Error>? in
                if case let .given(result) = state { return result }
                state = .waiting(continuation)
                return nil
            }
            if let given { continuation.resume(with: given) }
        }
    }
}

extension Task where Failure == any Error {
    /// The task's answer, or an error as soon as the one waiting is canceled or `limit` seconds have passed: the task is canceled then, and ends
    /// by itself without anybody waiting for it.
    func answer(within limit: Double? = nil) async throws -> Success {
        let once = TDSOnce<Success>()
        Task<Void, Never> { once.give(await result) }
        let alarm = limit.map { limit in
            Task<Void, Never> {
                guard (try? await Task<Never, Never>.sleep(for: .seconds(limit))) != nil else { return }
                once.give(.failure(DatabaseError.timedOut))
                cancel()
            }
        }
        defer { alarm?.cancel() }
        return try await withTaskCancellationHandler {
            try await once.value()
        } onCancel: {
            once.give(.failure(_Concurrency.CancellationError()))
            cancel()
        }
    }
}
