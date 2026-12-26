import DogTagsKit
import Foundation
import IOKit

/// The two ways bytes go through a USB printer's plug, and the few things that can be done about them. Each call waits until it's done,
/// on whatever thread it's made from. The real ones are `IOKitPipes`; checks have ones of their own.
nonisolated protocol USBPipes: AnyObject, Sendable {
    /// Whether the printer has a way back.
    var hasWayBack: Bool { get }
    /// Waits, for ever if it has to, until the printer has taken all of it, `abort` is called, or something goes wrong.
    func write(_ bytes: UnsafeRawBufferPointer) -> IOReturn
    /// Waits as `write` does, for whatever the printer says next, which can be nothing at all.
    func read(into buffer: UnsafeMutableRawBufferPointer) -> (result: IOReturn, count: Int)
    /// Lets the pipe the printer stopped work again.
    func clear(_ pipe: USBPipe) -> IOReturn
    /// Ends whatever's being waited for, from another thread.
    func abort()
    /// Whether the printer answers when it's asked for the state of its port, which it can while it's taking nothing.
    func isAnswering() -> Bool
    /// Whether it's still plugged in.
    func isPluggedIn() -> Bool
    /// Gives the printer up, for others to use.
    func close()
}

nonisolated enum USBPipe: Sendable { case out, back }

/// A USB cable to a printer.
nonisolated final class USBWire: PrinterWire, @unchecked Sendable {
    /// Small enough that a printer that stops partway through one loses little, large enough to be quick.
    static let piece = 1 << 14
    /// What a job begins with: a single packet. How much of a piece has gone isn't told when it fails, and a packet goes whole or not at all. So
    /// when this one hasn't gone none of the job has, and it can be sent again.
    static let firstPiece = 64
    /// How many times in a row a pipe that stops is set going again.
    static let mostStops = 3

    let hearsAnswers: Bool
    var pieceSize: Int { isMidJob ? Self.piece : Self.firstPiece }

    private let pipes: any USBPipes
    // Each waits on a thread of its own: a printer can take minutes over a piece.
    private let sending = DispatchQueue(label: "DogTags.usb.out"), hearing = DispatchQueue(label: "DogTags.usb.back"), asking = DispatchQueue(label: "DogTags.usb.ask")
    /// Whether the printer has taken some of a job and not all of it. It changes on `sending`, and is looked at from elsewhere only between pieces.
    private var isMidJob = false
    private let lock = NSLock()
    private var isGone = false
    /// Held while the pipes are closed, and while waits on them are ended: one never happens during the other.
    private let closing = NSLock()
    private var isClosed = false

    init(_ pipes: any USBPipes) {
        self.pipes = pipes
        hearsAnswers = pipes.hasWayBack
    }

    private var hasLetGo: Bool { lock.withLock { isGone } }

    private func on<T: Sendable>(_ queue: DispatchQueue, _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    func write(_ piece: Data) async throws {
        let failure = await on(sending) { [self] () -> DirectError? in
            for _ in 0..<Self.mostStops {
                guard !hasLetGo else { return .cutOff }
                let result = piece.withUnsafeBytes { $0.isEmpty ? kIOReturnSuccess : pipes.write($0) }
                if result == kIOReturnSuccess {
                    isMidJob = true
                    return nil
                }
                // At the start of a job nothing has gone: the pipe was left stopped by what went before. In the middle some of the piece can
                // have, and sending that twice would move the rest of the picture and leave bytes over, which the printer would take for
                // commands. So the card's given up on, and the pipe left in order for the next.
                guard result == USBTrouble.stopped, !hasLetGo, pipes.clear(.out) == kIOReturnSuccess else {
                    return USBTrouble.error(result, isPluggedIn: pipes.isPluggedIn())
                }
                if isMidJob { break }
            }
            return .cutOff
        }
        if let failure { throw failure }
    }

    /// Whatever has been taken over USB is in the printer already, so this only ends the job.
    func drain() async throws { await on(sending) { [self] in isMidJob = false } }

    func read() async throws -> Data? {
        guard hearsAnswers else { return nil }
        return await on(hearing) { [self] in
            var bytes = [UInt8](repeating: 0, count: 1 << 12)
            for _ in 0..<Self.mostStops {
                guard !hasLetGo else { return nil }
                let (result, count) = bytes.withUnsafeMutableBytes { pipes.read(into: $0) }
                if result == kIOReturnSuccess { return Data(bytes.prefix(max(count, 0))) }
                guard result == USBTrouble.stopped, !hasLetGo, pipes.clear(.back) == kIOReturnSuccess else { return nil }
            }
            return nil
        }
    }

    func isThere() async -> Bool { await on(asking) { [self] in !hasLetGo && pipes.isPluggedIn() && pipes.isAnswering() } }

    func letGo() async {
        let isFirst = lock.withLock {
            defer { isGone = true }
            return !isGone
        }
        guard isFirst else { return }
        // A wait can begin just after one is ended, so they're ended until nobody waits. Then nothing uses the pipes, and they can go.
        Task { [self] in
            for queue in [sending, hearing, asking] { await on(queue) {} }
            closing.withLock {
                pipes.close()
                isClosed = true
            }
        }
        // Two seconds is plenty. If it isn't, they're closed when the last wait ends, and nobody is kept waiting here for that.
        for turn in 0..<100 {
            let isDone = await on(.global()) { [self] in
                closing.withLock {
                    if !isClosed { pipes.abort() }
                    return isClosed
                }
            }
            if isDone { return }
            // Not a task's sleep: that's over at once for somebody who has given up, and a wait can still be about to begin.
            await withCheckedContinuation { done in DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(turn < 10 ? 2 : 22)) { done.resume() } }
        }
    }
}

/// What IOKit's numbers mean, in plain words.
nonisolated enum USBTrouble {
    /// The printer stopped a pipe, and it has to be cleared.
    static let stopped = IOReturn(bitPattern: 0xE000_404F)

    /// What to tell somebody when a printer can't be opened. `holder` is the program that has it, when that's known.
    static func opening(_ result: IOReturn, name: String, isPluggedIn: Bool = true, holder: String? = nil) -> DirectError {
        guard isPluggedIn else { return unplugged(name) }
        switch result {
        case kIOReturnExclusiveAccess, kIOReturnBusy, kIOReturnStillOpen:
            // What macOS's own printing sends through is named for the kind of plug.
            if holder == "usb" { return .notReached("macOS is printing to \(name) itself right now. Wait until its queue is empty, or pause the queue, then try again.") }
            if let holder { return .notReached("“\(holder)” is using \(name). Quit it, or wait until it’s finished, then try again.") }
            return .notReached("Something else is using \(name): most likely macOS is printing to it. Wait until it’s finished, then try again.")
        case kIOReturnNotPermitted, kIOReturnNotPrivileged:
            return .notReached("macOS isn’t letting DogTags use \(name). Unplug it, plug it in again, and choose Allow if macOS asks.")
        case kIOReturnNoDevice, kIOReturnNotAttached, kIOReturnNotResponding, kIOReturnNotFound: return unplugged(name)
        default: return .notReached("\(name) couldn’t be opened. Turn it off and on again, then try once more. (\(code(result)))")
        }
    }

    /// Why a piece didn't go. One that's cut off is told apart from one that's only full: a full one is waited for, and gives no error.
    static func error(_ result: IOReturn, isPluggedIn: Bool) -> DirectError {
        isPluggedIn ? .cutOff : .notReached("The printer was unplugged or turned off.")
    }

    static func unplugged(_ name: String) -> DirectError { .notReached("\(name) isn’t plugged in, or it’s off.") }

    static func code(_ result: IOReturn) -> String { "0x" + String(UInt32(bitPattern: result), radix: 16) }

    /// The program's name out of what IOKit keeps for whoever has something open: "pid 123, usb".
    static func holder(from creator: String?) -> String? {
        guard let creator, let comma = creator.firstIndex(of: ",") else { return nil }
        let name = creator[creator.index(after: comma)...].trimmingCharacters(in: .whitespaces).prefix(60)
        return name.isEmpty ? nil : String(name)
    }
}
