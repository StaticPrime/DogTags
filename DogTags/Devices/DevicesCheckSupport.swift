#if DEBUG
import CryptoKit
import DogTagsKit
import Foundation
import IOKit

/// What the check of printers and the ways to them uses in place of real ones. Everything here is invented.
enum DevicesCheckSupport {
    // MARK: A catalog

    static let maker = PrinterMaker(
        id: "acme", name: "Acme", matches: ["Acme"], usbVendors: [0x1234],
        models: [model("roadster", ["Roadster"], [0x10]), model("bird", ["Bird"], [0x20]), model("closed", ["Closed"], nil)],
        direct: [PrinterDriver(id: "own", name: "Own", language: .evolis)])
    static let catalog = PrinterCatalog(makers: [maker])

    private static func model(_ id: String, _ matches: [String], _ products: [Int]?) -> PrinterModel {
        PrinterModel(id: id, name: id.capitalized, matches: matches, direct: products.map { DirectSupport(driver: "own", usbProducts: $0) })
    }

    static func queue(_ name: String, _ model: String, address: String, isPaused: Bool = false, isConnected: Bool? = nil) -> PrinterRegistry.Printer {
        var report = PrinterReport(name: "\(name) in macOS", queue: name, address: address, identity: PrinterIdentity(manufacturer: "Acme", model: model))
        report.isPaused = isPaused
        report.isConnected = isConnected
        return PrinterRegistry.Printer(report: report, profile: PrinterProfile.make(name: name, description: nil, address: address))
    }

    // MARK: Lists

    final class Plugged: PluggedList {
        private var all: [PluggedDevice]
        private(set) var changed: (() -> Void)?
        private(set) var reads = 0

        init(_ all: [PluggedDevice]) { self.all = all }

        func devices() -> [PluggedDevice] { reads += 1; return all }
        func watch(_ changed: @escaping () -> Void) { self.changed = changed }
        func stopWatching() { changed = nil }
        func change(to all: [PluggedDevice]) {
            self.all = all
            changed?()
        }
    }

    final class Announced: AnnouncedList {
        private(set) var tell: (@MainActor ([AnnouncedService], String?) -> Void)?
        private(set) var browses = 0

        func browse(_ changed: @escaping @MainActor ([AnnouncedService], String?) -> Void) {
            browses += 1
            tell = changed
        }
        func stopBrowsing() { tell = nil }
    }

    final class Queues {
        var all: [PrinterRegistry.Printer]
        private(set) var looks = 0

        init(_ all: [PrinterRegistry.Printer]) { self.all = all }
        func look() async -> [PrinterRegistry.Printer] { looks += 1; return all }
    }

    // MARK: A USB plug

    /// What a printer has taken, without keeping it.
    nonisolated struct Taken: Equatable {
        var bytes: Int
        var hash: SHA256Digest

        init(bytes: Int, hash: SHA256Digest) { (self.bytes, self.hash) = (bytes, hash) }
        init(_ jobs: Data...) {
            var hash = SHA256()
            jobs.forEach { hash.update(data: $0) }
            self.init(bytes: jobs.reduce(0) { $0 + $1.count }, hash: hash.finalize())
        }
    }

    /// The pipes of a printer that isn't there. They wait as a cable's do, until the printer's ready or somebody ends the wait.
    nonisolated final class Pipes: USBPipes, @unchecked Sendable {
        /// Taking nothing, as a printer does while it waits for a card.
        enum State { case taking, full, unplugged }

        let hasWayBack: Bool
        private let lock = NSCondition()
        private var state = State.taking
        private var isListening = true
        private var printer: VirtualPrinter?
        private var said: [Data] = [], repeats = 0
        private var stopsOut = 0, stopsBack = 0, isStopped = false
        /// It stops the pipe once it has this much, after it took half of the piece it was given.
        private var halfway: Int?
        /// It stops the pipe as soon as it has this much, whatever's left of the piece it was given.
        private var limit: Int?
        private var aborts = 0, waits = 0, writes = 0
        /// How long it takes from asking for what it says to waiting for it, and whether somebody is in between.
        private var hesitation: TimeInterval = 0, isHesitating = false
        private var bytes = 0, hash = SHA256(), largest = 0
        private var wasClosed = 0, wasUsedAfter = false, wasClosedInUse = false
        /// The printer goes into this state once it has this much.
        private var turn: (after: Int, to: State)?
        private var pause: TimeInterval = 0

        init(hasWayBack: Bool = true, printer: VirtualPrinter? = nil) {
            self.hasWayBack = hasWayBack
            self.printer = printer
        }

        private func change<T>(_ work: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            defer { lock.broadcast() }
            return work()
        }

        // What the check does to it, and asks it.
        func turn(_ state: State) { change { self.state = state } }
        func turn(_ state: State, after bytes: Int) { change { turn = (bytes, state) } }
        func stopListening() { change { isListening = false } }
        func say(_ data: Data, times: Int = 1) { change { said = [data]; repeats = times } }
        func say(_ all: [Data]) { change { said += all; repeats = 1 } }
        func stop(out: Int = 0, back: Int = 0) { change { (stopsOut, stopsBack) = (out, back) } }
        func stopHalfway(after bytes: Int) { change { halfway = bytes } }
        func stopPartway(at bytes: Int) { change { limit = bytes } }
        func hesitate(_ seconds: TimeInterval) { change { hesitation = seconds } }
        var isAboutToWait: Bool { change { isHesitating } }
        func slow(_ seconds: TimeInterval) { change { pause = seconds } }
        var taken: Taken { change { Taken(bytes: bytes, hash: hash.finalize()) } }
        var largestPiece: Int { change { largest } }
        /// Whether a piece is waiting to be taken.
        var isWaiting: Bool { change { writes > 0 } }
        var isLetGo: Bool { change { wasClosed == 1 && waits == 0 } }
        /// Whether it was closed twice, used after it was closed, or closed under somebody who was waiting.
        var wasMistreated: Bool { change { wasClosed > 1 || wasUsedAfter || wasClosedInUse } }

        private func enter() -> Bool {
            if wasClosed > 0 { wasUsedAfter = true }
            return wasClosed == 0
        }

        /// Waits until it's so, or the wait is ended.
        private func wait(until isSo: () -> Bool) -> IOReturn {
            let before = aborts
            waits += 1
            defer { waits -= 1 }
            while !isSo() {
                if state == .unplugged { return kIOReturnNotResponding }
                if aborts != before { return kIOReturnAborted }
                lock.wait()
            }
            return state == .unplugged ? kIOReturnNoDevice : kIOReturnSuccess
        }

        func write(_ piece: UnsafeRawBufferPointer) -> IOReturn {
            let rest = change { pause }
            if rest > 0 { Thread.sleep(forTimeInterval: rest) }
            return change {
                guard enter() else { return kIOReturnNotOpen }
                if isStopped { return USBTrouble.stopped }
                if stopsOut > 0 {
                    stopsOut -= 1
                    isStopped = true
                    return USBTrouble.stopped
                }
                writes += 1
                let result = wait { state == .taking }
                writes -= 1
                guard result == kIOReturnSuccess else { return result }
                // A packet isn't split.
                let isOver = limit.map { piece.count > 64 && bytes + piece.count > $0 } ?? false, isCut = isOver || halfway.map { bytes >= $0 } ?? false
                let data = Data(piece.prefix(isOver ? max((limit ?? 0) - bytes, 0) : isCut ? piece.count / 2 : piece.count))
                hash.update(data: data)
                (bytes, largest) = (bytes + data.count, max(largest, data.count))
                if let answer = printer?.take(data).answer, !answer.isEmpty { (said, repeats) = (said + [answer], 1) }
                if let turn, bytes >= turn.after { (state, self.turn) = (turn.to, nil) }
                if isCut {
                    (halfway, limit, isStopped) = (nil, nil, true)
                    return USBTrouble.stopped
                }
                return kIOReturnSuccess
            }
        }

        func read(into buffer: UnsafeMutableRawBufferPointer) -> (result: IOReturn, count: Int) {
            let rest = change { () -> TimeInterval in
                isHesitating = hesitation > 0
                return hesitation
            }
            if rest > 0 { Thread.sleep(forTimeInterval: rest) }
            return change {
                isHesitating = false
                guard enter() else { return (kIOReturnNotOpen, 0) }
                if stopsBack > 0 {
                    stopsBack -= 1
                    return (USBTrouble.stopped, 0)
                }
                let result = wait { !said.isEmpty }
                guard result == kIOReturnSuccess else { return (result, 0) }
                let next = said[0].prefix(buffer.count)
                next.copyBytes(to: buffer)
                if repeats > 1 { repeats -= 1 } else { said.removeFirst() }
                return (kIOReturnSuccess, next.count)
            }
        }

        func clear(_ pipe: USBPipe) -> IOReturn {
            change {
                guard enter() else { return kIOReturnNotOpen }
                isStopped = false
                return kIOReturnSuccess
            }
        }

        func abort() {
            change {
                _ = enter()
                aborts += 1
            }
        }

        func isAnswering() -> Bool { change { enter() && isListening && state != .unplugged } }
        func isPluggedIn() -> Bool { change { state != .unplugged } }

        func close() {
            change {
                wasClosed += 1
                if waits > 0 { wasClosedInUse = true }
            }
        }
    }

    // MARK: Helpers

    /// Something that looks like a job, the same each time.
    nonisolated static func job(_ count: Int) -> Data {
        // A stretch whose length is no piece's, over and over, so a piece that's lost or goes twice shows. No byte of it begins a command,
        // or a printer that understands would wait for the rest of that.
        let stretch = Data((0..<9973).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 >> 8) | 0x80 })
        var job = Data(capacity: count + stretch.count)
        while job.count < count { job.append(stretch) }
        return job.prefix(count)
    }

    /// An Evolis question, and how its answers end.
    nonisolated static func question(_ words: String) -> Data { Data([0x1B]) + Data(words.utf8) + Data([0x0D]) }
    nonisolated static func isWhole(_ answer: Data) -> Bool { answer.last == 0x0D }

    /// Shorter waits than with a real printer.
    nonisolated static var quick: WiredConnection.Pace {
        var pace = WiredConnection.Pace()
        (pace.lookEvery, pace.looksMissed, pace.rest, pace.quiet) = (.milliseconds(100), 3, .milliseconds(5), .milliseconds(40))
        return pace
    }

    /// How many times longer than usual things may take while the Mac is busy with something else: 1 when it isn't.
    nonisolated static var slack: Double {
        var load = [0.0]
        guard getloadavg(&load, 1) == 1 else { return 1 }
        return max(1, 3 * load[0] / Double(ProcessInfo.processInfo.activeProcessorCount))
    }

    /// What some work threw, and how many seconds it took.
    nonisolated static func outcome(_ work: () async throws -> Void) async -> (error: (any Error)?, seconds: Double) {
        let clock = ContinuousClock(), start = clock.now
        var caught: (any Error)?
        do { try await work() } catch { caught = error }
        return (caught, (clock.now - start) / .seconds(1))
    }

    nonisolated static func words(_ error: (any Error)?) -> String { error?.localizedDescription ?? "" }

    static func wait(_ seconds: Double = 30, until isSo: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(seconds)
        while clock.now < end {
            if await isSo() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await isSo()
    }
}
#endif
