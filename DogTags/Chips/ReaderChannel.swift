import DogTagsKit
import Foundation

/// A card that's open, for as long as it's read and written. Nobody else can use the card meanwhile, and no command waits forever.
nonisolated final class ReaderChannel: ChipChannel {
    /// How long a card is waited for. The slowest take a tenth of a second for a command.
    static let usualPatience = Duration.seconds(5)
    /// The longest answer there is: what the longest kind of command can ask for, and the two status bytes.
    private static let longestAnswer = 65_538

    let greeting: Data
    private let card: any SlotCard
    private let patience: Duration
    private let isOpen = Locked(true)

    /// Opens a card. Throws `ChipReaderError.inUse` when somebody else has it and doesn't let go.
    init(opening card: any SlotCard, patience: Duration = usualPatience) async throws {
        self.card = card
        self.patience = patience
        greeting = card.greeting
        do {
            // One that opens after all, once nobody's waiting for it, is let go of.
            try await Patience.wait(patience, for: { try await card.begin() }, late: { card.end() })
        } catch is Patience.RanOut {
            throw ChipReaderError.inUse
        } catch {
            throw Self.error(for: error)
        }
    }

    func send(_ command: Data) async throws -> Data {
        guard isOpen.withLock({ $0 }) else { throw ChipError.cardGone }
        do {
            let answer = try await Patience.wait(patience, for: { [card] in try await card.transmit(command) })
            // Every answer has its two status bytes.
            guard (2...Self.longestAnswer).contains(answer.count) else { throw ChipError.cardGone }
            return answer
        } catch {
            // What comes after an answer that never came could be answered by it.
            if error is Patience.RanOut { close() }
            throw Self.error(for: error)
        }
    }

    /// Lets go of the card, once, however many times it's asked. Nothing's sent to it after.
    func close() {
        let wasOpen = isOpen.withLock { isOpen in
            defer { isOpen = false }
            return isOpen
        }
        if wasOpen { card.end() }
    }

    /// macOS has many words for a card that isn't there any more.
    private static func error(for error: any Error) -> any Error {
        error is ChipError || error is ChipReaderError || error is CancellationError ? error : ChipError.cardGone
    }
}

/// Why a reader can't be used, besides what `ChipError` says of the card.
nonisolated enum ChipReaderError: Error, Hashable, Sendable {
    /// It's been unplugged, or never was there.
    case noReader
    /// Another app has the card.
    case inUse
}

// MARK: - Waiting

/// Work that somebody else does, which might never finish.
nonisolated enum Patience {
    struct RanOut: Error {}

    /// Waits so long for `work`, and throws `RanOut` when that's not enough. The work isn't stopped then; `late` is told if it's done after all.
    static func wait<Value: Sendable>(_ patience: Duration, for work: @escaping @Sendable () async throws -> Value, late: (@Sendable () -> Void)? = nil) async throws -> Value {
        let answer = Locked<CheckedContinuation<Value, any Error>?>(nil), isOver = Locked(false)
        /// Whether this was the first there was to say.
        @Sendable func say(_ result: Result<Value, any Error>) -> Bool {
            let waiting = answer.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }
            waiting?.resume(with: result)
            if waiting == nil { isOver.withLock { $0 = true } }
            return waiting != nil
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                answer.withLock { $0 = continuation }
                let timer = Task.detached {
                    try await Task.sleep(for: patience)
                    _ = say(.failure(RanOut()))
                }
                Task.detached {
                    let result: Result<Value, any Error>
                    do { result = .success(try await work()) } catch { result = .failure(error) }
                    timer.cancel()
                    if !say(result), case .success = result { late?() }
                }
                // Canceled before there was anybody to tell.
                if isOver.withLock({ $0 }) { _ = say(.failure(CancellationError())) }
            }
        } onCancel: {
            _ = say(.failure(CancellationError()))
        }
    }
}

/// Waits for things that SwiftUI would watch: the readers, or what somebody pressed.
enum Watching {
    /// Waits until something's so, looking again each time anything it depends on changes. False when it isn't in time.
    @discardableResult
    static func until(within patience: Duration? = nil, _ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock(), end = patience.map { clock.now + $0 }
        while true {
            try Task.checkCancellation()
            let change = Change()
            if withObservationTracking(condition, onChange: { change.happen() }) { return true }
            if let end, clock.now >= end { return false }
            await change.wait(until: end)
        }
    }

    /// Something that happens once.
    private nonisolated final class Change: Sendable {
        private enum State { case waiting(CheckedContinuation<Void, Never>?), happened }
        private let state = Locked(State.waiting(nil))

        func happen() {
            let waiting: CheckedContinuation<Void, Never>? = state.withLock { state in
                guard case let .waiting(continuation) = state else { return nil }
                state = .happened
                return continuation
            }
            waiting?.resume()
        }

        func wait(until end: ContinuousClock.Instant?) async {
            let timer = end.map { end in Task.detached { [self] in
                try await Task.sleep(until: end)
                happen()
            } }
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let hasHappened = state.withLock { state in
                        if case .happened = state { return true }
                        state = .waiting(continuation)
                        return false
                    }
                    if hasHappened { continuation.resume() }
                }
            } onCancel: { happen() }
            timer?.cancel()
        }
    }
}
