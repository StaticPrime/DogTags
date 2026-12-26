import Foundation

/// A way to a printer over a wire that carries both ways. Jobs go one after another, in pieces, as fast as the printer takes them, and
/// what it says is kept until somebody asks.
///
/// A job that stops partway, because it was cancelled or the printer went, ends the connection: the printer has half a job, and would take
/// whatever came next for the rest of it.
public actor WiredConnection: DirectConnection {
    /// How long things are waited for. Checks use shorter ones.
    public struct Pace: Sendable {
        /// How often a printer that takes nothing is looked in on, and how many times in a row it can be gone before it's given up on.
        public var lookEvery: Duration = .seconds(10)
        public var looksMissed = 6
        /// The rest after hearing nothing: some printers answer at once, over and over, that they have nothing to say.
        public var rest: Duration = .milliseconds(100)
        /// How long a printer has to be quiet before a question, when it may still have something else to say: that isn't taken for the answer.
        public var quiet: Duration = .milliseconds(200)
        /// How long the Mac has been asleep, all in all, since it was started.
        public var asleep: @Sendable () -> Duration = {
            let (all, awake) = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
            return .nanoseconds(all > awake ? all - awake : 0)
        }

        public init() {}
    }

    /// About this much is kept of what it says and nobody asks for, the last of it.
    private static let mostUnheard = 1 << 16

    public nonisolated let hearsAnswers: Bool
    private var wire: any PrinterWire
    /// Opens the way again, for a printer that hangs up between jobs. Many do on a network, after a minute or so.
    private let again: (@Sendable () async throws -> any PrinterWire)?
    private let pace: Pace

    private nonisolated let sending = Turns()
    private nonisolated let asking = Turns()
    private var isClosed = false
    /// A job stopped partway.
    private var isBroken = false
    /// The printer hung up, or nothing more can be heard from it.
    public private(set) var hasHungUp = false
    /// How long the Mac had been asleep, all in all, when the printer was last known to be there.
    private var asleep: Duration
    /// Pieces taken so far, to tell a printer that's slow from one that's stopped.
    private var taken = 0

    private(set) var unheard = Data()
    private var listening: Task<Void, Never>?
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
    private var nextWait = 0

    private enum Question { case onItsWay, taken, failed(any Error) }
    /// The last question, which a busy printer may not have taken yet.
    private var question: Question?
    /// What it says next may not be an answer to the next question. The last one's can still come when it was late, a printer on a cable
    /// keeps what nobody took and gives it to whoever opens it next, and it can have something to say of a job.
    private var maySayMore = true

    private init(_ wire: any PrinterWire, again: (@Sendable () async throws -> any PrinterWire)?, pace: Pace) {
        self.wire = wire
        self.again = again
        self.pace = pace
        asleep = pace.asleep()
        hearsAnswers = wire.hearsAnswers
    }

    /// Takes over a wire that's open. With `again`, a printer that hangs up between jobs is reached again for the next.
    public static func over(_ wire: any PrinterWire, pace: Pace = Pace(), again: (@Sendable () async throws -> any PrinterWire)? = nil) async -> WiredConnection {
        let connection = WiredConnection(wire, again: again, pace: pace)
        await connection.listen()
        return connection
    }

    deinit {
        // Somebody forgot to close it. The printer is let go of all the same.
        listening?.cancel()
        let wire = wire
        if !isClosed { Task.detached { await wire.letGo() } }
    }

    // MARK: Sending

    public func send(_ data: Data, sent: (@Sendable (Int) -> Void)?) async throws { try await deliver(data, isJob: true, sent: sent) }

    private func deliver(_ data: Data, isJob: Bool, sent: (@Sendable (Int) -> Void)?) async throws {
        try await sending.take()
        defer { sending.pass() }
        try Task.checkCancellation()
        guard !data.isEmpty else { return }
        guard !isClosed, !isBroken else { throw DirectError.cutOff }
        // One that hangs up while the Mac sleeps isn't heard to. What's sent then seems to go, and never arrives.
        if again != nil, pace.asleep() - asleep > .seconds(1) { hasHungUp = true }
        if hasHungUp { try await reach() }

        let watch = watch(wire)
        defer { watch.cancel() }
        var start = data.startIndex
        do {
            while start < data.endIndex {
                if start > data.startIndex { try Task.checkCancellation() }
                let end = data.index(start, offsetBy: max(wire.pieceSize, 1), limitedBy: data.endIndex) ?? data.endIndex
                // A slice: the job itself isn't copied.
                let piece = data[start..<end]
                try await endingWithTask { try await $0.write(piece) }
                start = end
                taken += 1
                sent?(data.distance(from: data.startIndex, to: start))
            }
            try await endingWithTask { try await $0.drain() }
            asleep = pace.asleep()
            if isJob { maySayMore = true }
        } catch {
            // Half a question spoils nothing, once the way is opened again.
            if isJob { isBroken = true } else { hasHungUp = true }
            await wire.letGo()
            wakeAll()
            if Task.isCancelled { throw CancellationError() }
            // One that was gone before it got anything has nothing in it to look at.
            if start == data.startIndex, let error = error as? DirectError { throw error }
            throw isJob ? DirectError.cutOff : Self.gone
        }
        if Task.isCancelled {
            // Too late to stop the job, but the wire may have been let go of.
            hasHungUp = true
            await wire.letGo()
        }
    }

    private static let gone = DirectError.notReached("The printer isn’t there any more. Check that it’s on and connected, then try again.")

    /// Does something with the wire that only letting go of it ends, and lets go when the task is cancelled.
    private func endingWithTask(_ work: @Sendable (any PrinterWire) async throws -> Void) async throws {
        let wire = wire
        try await withTaskCancellationHandler {
            try await work(wire)
        } onCancel: {
            Task.detached { await wire.letGo() }
        }
    }

    /// Looks in on a printer that takes nothing. One that's waiting for cards, or cooling down, is still there, and is waited for.
    private func watch(_ wire: any PrinterWire) -> Task<Void, Never> {
        Task { [weak self, pace] in
            var last = -1, missed = 0
            while (try? await Task.sleep(for: pace.lookEvery)) != nil {
                guard let taken = await self?.taken else { return }
                if taken == last, await !wire.isThere() { missed += 1 } else { missed = 0 }
                last = taken
                if missed >= pace.looksMissed, !Task.isCancelled { return await wire.letGo() }
            }
        }
    }

    /// Reaches a printer again that hung up between jobs.
    private func reach() async throws {
        guard let again else { throw Self.gone }
        listening?.cancel()
        await wire.letGo()
        let wire = try await again()
        guard !isClosed else {
            await wire.letGo()
            throw DirectError.cutOff
        }
        self.wire = wire
        asleep = pace.asleep()
        unheard = Data()
        maySayMore = true
        hasHungUp = false
        listen()
    }

    // MARK: Hearing

    public func hear(within patience: Duration) async throws -> Data { try await hear(within: patience, orHangingUp: false) }

    /// With `orHangingUp`, it stops waiting when there's nobody left to wait for.
    private func hear(within patience: Duration, orHangingUp: Bool) async throws -> Data {
        guard hearsAnswers else { return Data() }
        let clock = ContinuousClock(), end = clock.now + patience
        while unheard.isEmpty, !isClosed, !(orHangingUp && hasHungUp), case let left = end - clock.now, left > .zero {
            try Task.checkCancellation()
            await news(within: left)
        }
        try Task.checkCancellation()
        defer { unheard = Data() }
        return unheard
    }

    /// Takes what the printer says as it comes, whether or not anybody asked, so it never has to wait to be heard before it goes on.
    private func listen() {
        guard hearsAnswers else { return }
        listening = Task { [weak self, wire, pace] in
            var count = 0
            while !Task.isCancelled {
                // What still comes from a wire that was let go of isn't said by the printer that was reached instead.
                guard let said = try? await wire.read(), !Task.isCancelled else { break }
                if !said.isEmpty { await self?.heard(said) }
                // One that never stops talking is only heard so fast.
                count += said.count
                if said.isEmpty || count >= Self.mostUnheard {
                    count = 0
                    try? await Task.sleep(for: pace.rest)
                }
            }
            if !Task.isCancelled { await self?.hungUp() }
        }
    }

    private func heard(_ said: Data) {
        unheard.append(said)
        if unheard.count > 2 * Self.mostUnheard { unheard = Data(unheard.suffix(Self.mostUnheard)) }
        wakeAll()
    }

    private func hungUp() {
        hasHungUp = true
        wakeAll()
    }

    /// Waits for anything to change, or for the time to pass, or for the task to be cancelled.
    private func news(within patience: Duration) async {
        nextWait += 1
        let id = nextWait
        let alarm = Task { [weak self] in
            try? await Task.sleep(for: patience)
            await self?.wake(id)
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting[id] = $0 }
        } onCancel: {
            // It wakes at once, and wakes the wait.
            alarm.cancel()
        }
        alarm.cancel()
    }

    private func wake(_ id: Int) { waiting.removeValue(forKey: id)?.resume() }

    private func wakeAll() {
        let all = waiting
        waiting = [:]
        for wait in all.values { wait.resume() }
    }

    // MARK: Asking

    /// Asks something and waits for the whole answer; nil when none comes in time, and also when the printer is too busy to take the
    /// question. That stays in line then, and no other is put behind it.
    public nonisolated func ask(_ question: Data, within patience: Duration, until isWhole: (Data) -> Bool) async throws -> Data? {
        guard hearsAnswers else { return nil }
        let clock = ContinuousClock(), end = clock.now + patience
        try await asking.take()
        defer { asking.pass() }
        guard try await put(question, by: end) else { return nil }
        var answer = Data()
        while clock.now < end, answer.count <= 1 << 16 {
            let heard = try await hear(within: end - clock.now, orHangingUp: true)
            guard !heard.isEmpty else { break }
            answer += heard
            if isWhole(answer) {
                await settled()
                return answer
            }
        }
        return nil
    }

    private func settled() { maySayMore = false }

    /// Sends a question, once the one before it is out of the way. False when the printer didn't take it in time.
    private func put(_ words: Data, by end: ContinuousClock.Instant) async throws -> Bool {
        guard try await isQuestionTaken(by: end) else { return false }
        if maySayMore {
            let clock = ContinuousClock(), quiet = pace.quiet
            // It can be saying something for ever: the time for the question is all there is.
            while case let left = end - clock.now, left > .zero, try await !hear(within: min(left, quiet), orHangingUp: true).isEmpty {}
        }
        // What was left from before isn't the answer.
        unheard = Data()
        maySayMore = true
        question = .onItsWay
        Task {
            do {
                try await self.deliver(words, isJob: false, sent: nil)
                self.question = .taken
            } catch {
                self.question = .failed(error)
            }
            self.wakeAll()
        }
        return try await isQuestionTaken(by: end)
    }

    private func isQuestionTaken(by end: ContinuousClock.Instant) async throws -> Bool {
        let clock = ContinuousClock()
        while case .onItsWay = question {
            try Task.checkCancellation()
            guard !isClosed, case let left = end - clock.now, left > .zero else { return false }
            await news(within: left)
        }
        defer { question = nil }
        if case let .failed(error) = question { throw error }
        return true
    }

    // MARK: Letting go

    public func close() async {
        guard !isClosed else { return }
        isClosed = true
        listening?.cancel()
        wakeAll()
        await wire.letGo()
    }
}
