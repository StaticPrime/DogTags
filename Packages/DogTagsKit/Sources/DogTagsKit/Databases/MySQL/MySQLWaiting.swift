import Foundation
import os

/// A value that's given once, by whoever comes first, and waited for. Waiting for it isn't canceled: whoever gives it sees to that.
final class MySQLOnce<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var value: Value?
        var waiting: [@Sendable (Value) -> Void] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Whether it was the first.
    @discardableResult
    func give(_ value: Value) -> Bool {
        let waiting = state.withLock { state -> [@Sendable (Value) -> Void]? in
            guard state.value == nil else { return nil }
            state.value = value
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting?.forEach { $0(value) }
        return waiting != nil
    }

    /// Does something with it, now or when it comes.
    func then(_ work: @escaping @Sendable (Value) -> Void) {
        let value = state.withLock { state -> Value? in
            if state.value == nil { state.waiting.append(work) }
            return state.value
        }
        if let value { work(value) }
    }

    func value() async -> Value {
        await withCheckedContinuation { waiting in then { waiting.resume(returning: $0) } }
    }

    var isGiven: Bool { state.withLock { $0.value != nil } }
}

/// Lets one task at a time use a connection, in the order they asked.
final class MySQLTurns: Sendable {
    private struct State: Sendable {
        var isTaken = false
        var waiting: [(id: Int, turn: CheckedContinuation<Void, any Error>)] = []
        var lastID = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Waits for a turn. A task that's canceled meanwhile leaves the line.
    func take() async throws {
        try Task.checkCancellation()
        let id = state.withLock { state in
            state.lastID += 1
            return state.lastID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, any Error>) in
                let isMine = state.withLock { state -> Bool in
                    guard state.isTaken else {
                        state.isTaken = true
                        return true
                    }
                    state.waiting.append((id, turn))
                    return false
                }
                if isMine { turn.resume() } else if Task.isCancelled { leave(id) }
            }
        } onCancel: {
            leave(id)
        }
    }

    func giveBack() {
        let next = state.withLock { state -> CheckedContinuation<Void, any Error>? in
            guard !state.waiting.isEmpty else {
                state.isTaken = false
                return nil
            }
            return state.waiting.removeFirst().turn
        }
        next?.resume()
    }

    private func leave(_ id: Int) {
        let turn = state.withLock { state in
            state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0).turn }
        }
        turn?.resume(throwing: CancellationError())
    }
}

/// Ends what's being waited for on a connection when time's up or the task is canceled.
final class MySQLHangUp: Sendable {
    private struct State: Sendable {
        var end: (@Sendable () -> Void)?
        var reason: (any Error)?
        var isOver = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Says how to end it. It's ended at once when it should have been already.
    func set(_ end: @escaping @Sendable () -> Void) {
        let isLate = state.withLock { state in
            state.end = end
            return state.reason != nil
        }
        if isLate { end() }
    }

    private func fire(_ reason: any Error) {
        let end = state.withLock { state -> (@Sendable () -> Void)? in
            guard state.reason == nil, !state.isOver else { return nil }
            state.reason = reason
            return state.end
        }
        end?()
    }

    /// Runs `work`, which has `seconds` to finish. What it throws because it was ended is why it was.
    static func within<Value: Sendable>(_ seconds: Double, _ work: (MySQLHangUp) async throws -> Value) async throws -> Value {
        let hangUp = MySQLHangUp()
        let timer = Task {
            try await Task.sleep(for: .seconds(seconds))
            hangUp.fire(DatabaseError.timedOut)
        }
        defer { timer.cancel() }
        let result: Result<Value, any Error>
        do {
            result = .success(try await withTaskCancellationHandler { try await work(hangUp) } onCancel: { hangUp.fire(CancellationError()) })
        } catch {
            result = .failure(error)
        }
        let reason = hangUp.state.withLock { state in
            state.isOver = true
            return state.reason
        }
        // There may be more to say than that it took too long.
        if case let .failure(error as DatabaseError) = result, case .cantReach = error, reason is DatabaseError { throw error }
        if let reason { throw reason }
        return try result.get()
    }
}
