import Foundation
@testable import DogTagsKit

/// A wire that does what a test tells it to.
final class FakeWire: PrinterWire, @unchecked Sendable {
    let hearsAnswers: Bool
    let pieceSize: Int
    private let lock = NSLock()
    private var isFull = false, isGone = false, isAnsweringLooks = true, isEnded = false
    private var writer: CheckedContinuation<Void, any Error>?, drainer: CheckedContinuation<Void, any Error>?, reader: CheckedContinuation<Data?, any Error>?
    private var said: [Data] = []
    private var pieces: [Data] = []
    private var failure: (any Error)?
    private var goes = 0, lookCount = 0, overlaps = 0
    /// What's said back to a piece.
    var reply: (@Sendable (Data) -> Data?)?
    /// What it still says a moment after it's let go of.
    var lastWords: Data?
    private var isAllSaid = false
    var hasSaidLast: Bool { lock.withLock { isAllSaid } }
    /// How many things it says can wait to be heard before it takes no more.
    var mostUnread = Int.max
    /// How many bytes it has room for that haven't really reached the printer.
    var holdsBack = false

    init(hearsAnswers: Bool = true, pieceSize: Int = 1000) {
        self.hearsAnswers = hearsAnswers
        self.pieceSize = pieceSize
    }

    var taken: Data { lock.withLock { pieces.reduce(Data(), +) } }
    var pieceCounts: [Int] { lock.withLock { pieces.map(\.count) } }
    var timesLetGo: Int { lock.withLock { goes } }
    var looks: Int { lock.withLock { lookCount } }
    /// How often something was asked of it before it had finished.
    var clashes: Int { lock.withLock { overlaps } }
    var isAllHeard: Bool { lock.withLock { said.isEmpty } }
    var isWaiting: Bool { lock.withLock { writer != nil || drainer != nil } }

    /// Takes nothing more, like a printer that's out of cards.
    func fill() { lock.withLock { isFull = true } }

    func empty() {
        let waiting: [CheckedContinuation<Void, any Error>] = lock.withLock {
            isFull = false
            holdsBack = false
            defer { (writer, drainer) = (nil, nil) }
            return [writer, drainer].compactMap(\.self)
        }
        waiting.forEach { $0.resume() }
    }

    /// The next write fails, and so does everything after it.
    func fail(_ error: any Error = URLError(.networkConnectionLost)) {
        let waiting: [CheckedContinuation<Void, any Error>] = lock.withLock {
            failure = error
            defer { (writer, drainer) = (nil, nil) }
            return [writer, drainer].compactMap(\.self)
        }
        waiting.forEach { $0.resume(throwing: error) }
    }

    /// Stops answering when it's looked in on.
    func goQuiet() { lock.withLock { isAnsweringLooks = false } }

    func say(_ data: Data) {
        let reader: CheckedContinuation<Data?, any Error>? = lock.withLock {
            guard let reader = self.reader else {
                said.append(data)
                return nil
            }
            self.reader = nil
            return reader
        }
        reader?.resume(returning: data)
    }

    func say(_ text: String) { say(Data(text.utf8)) }

    /// Nothing more will be said.
    func hangUp() {
        let reader: CheckedContinuation<Data?, any Error>? = lock.withLock {
            isEnded = true
            defer { self.reader = nil }
            return self.reader
        }
        reader?.resume(returning: nil)
    }

    func write(_ piece: Data) async throws {
        while lock.withLock({ said.count > mostUnread && !isGone }) { try? await Task.sleep(for: .milliseconds(1)) }
        try await withCheckedThrowingContinuation { (writer: CheckedContinuation<Void, any Error>) in
            let now: Result<Void, any Error>? = lock.withLock {
                if self.writer != nil || drainer != nil { overlaps += 1 }
                if isGone { return .failure(URLError(.cancelled)) }
                if let failure { return .failure(failure) }
                pieces.append(piece)
                if isFull {
                    self.writer = writer
                    return nil
                }
                return .success(())
            }
            if let now { writer.resume(with: now) }
        }
        if let answer = reply?(piece) { say(answer) }
    }

    func drain() async throws {
        try await withCheckedThrowingContinuation { (drainer: CheckedContinuation<Void, any Error>) in
            let now: Result<Void, any Error>? = lock.withLock {
                if writer != nil || self.drainer != nil { overlaps += 1 }
                if isGone { return .failure(URLError(.cancelled)) }
                if let failure { return .failure(failure) }
                if holdsBack {
                    self.drainer = drainer
                    return nil
                }
                return .success(())
            }
            if let now { drainer.resume(with: now) }
        }
    }

    func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { (reader: CheckedContinuation<Data?, any Error>) in
            let now: Data?? = lock.withLock {
                if self.reader != nil { overlaps += 1 }
                if !said.isEmpty { return .some(said.removeFirst()) }
                if isGone || isEnded { return .some(nil) }
                self.reader = reader
                return nil
            }
            if let now { reader.resume(returning: now) }
        }
    }

    func isThere() async -> Bool {
        lock.withLock {
            lookCount += 1
            return isAnsweringLooks
        }
    }

    func letGo() async {
        let (waiting, reader): ([CheckedContinuation<Void, any Error>], CheckedContinuation<Data?, any Error>?) = lock.withLock {
            goes += 1
            isGone = true
            defer { (writer, drainer, self.reader) = (nil, nil, nil) }
            return ([writer, drainer].compactMap(\.self), self.reader)
        }
        waiting.forEach { $0.resume(throwing: URLError(.cancelled)) }
        guard let reader, let lastWords else { return reader?.resume(returning: nil) ?? () }
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            reader.resume(returning: lastWords)
            lock.withLock { isAllSaid = true }
        }
    }
}

extension Duration {
    /// Longer than any test runs. What's waited for this long and doesn't come would hang the test, and what mustn't wait this long can't:
    /// how long things really take isn't measured, since a Mac that's busy with other tests can hold any of them up for minutes.
    static let ages: Duration = .seconds(100_000)
}

/// Waits for something to come true. It gives up only after ten minutes, for the same reason.
func eventually(within seconds: Double = 600, _ condition: @Sendable () async -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return await condition()
}
