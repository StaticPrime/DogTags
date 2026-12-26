import Foundation

/// The bare way bytes go to a printer and back: a USB cable, or a connection over the network. `WiredConnection` does everything that's
/// the same for all of them, so a wire is only what its name says, and a check can put a made-up one in its place.
public protocol PrinterWire: Sendable {
    /// Whether anything comes back over it.
    var hearsAnswers: Bool { get }
    /// The most bytes it's given at a time.
    var pieceSize: Int { get }

    /// Gives the printer some bytes, and returns once they're taken. A printer that's full is waited for, however long that is: only
    /// `letGo` ends the wait, and then this throws. It's never called again before it has returned.
    func write(_ piece: Data) async throws
    /// Waits until everything written has really reached the printer. Ended by `letGo`, as `write` is.
    func drain() async throws
    /// Waits for whatever the printer says next. Empty when it said nothing but may yet, nil when nothing more can come. Ended by
    /// `letGo`, as `write` is, and never called again before it has returned.
    func read() async throws -> Data?
    /// Whether the printer is still there, asked now and then while it takes nothing. A busy one is there.
    func isThere() async -> Bool
    /// Lets go of the printer, soon, whatever is going on. Calling it again does nothing.
    func letGo() async
}

/// Lets one through at a time, in the order they came.
public final class Turns: @unchecked Sendable {
    private let lock = NSLock()
    private var isTaken = false
    private var line: [(id: Int, turn: CheckedContinuation<Void, any Error>)] = []
    private var nextID = 0

    public init() {}

    /// Waits for a turn, which `pass` has to follow. Throws `CancellationError`, and there's no turn to pass, when it's given up on.
    public func take() async throws {
        let id = lock.withLock {
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, any Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    turn.resume(throwing: CancellationError())
                } else if isTaken {
                    line.append((id, turn))
                    lock.unlock()
                } else {
                    isTaken = true
                    lock.unlock()
                    turn.resume()
                }
            }
        } onCancel: {
            let leaving: CheckedContinuation<Void, any Error>? = lock.withLock {
                line.firstIndex { $0.id == id }.map { line.remove(at: $0).turn }
            }
            leaving?.resume(throwing: CancellationError())
        }
    }

    public func pass() {
        let next: CheckedContinuation<Void, any Error>? = lock.withLock {
            if line.isEmpty {
                isTaken = false
                return nil
            }
            return line.removeFirst().turn
        }
        next?.resume()
    }
}
