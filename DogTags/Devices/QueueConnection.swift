import ApplicationServices
import CUPS
import DogTagsKit
import Foundation

/// A way to a printer through a queue the Mac already has for it, whose own driver is passed by. Each job is a print of its own in the
/// queue. The printer can't answer this way.
///
/// A queue takes whatever it's given at once, and would have thousands of cards in it in a minute, each a file of its own that DogTags can't
/// take back. So it's only given one when there's hardly any left in it.
actor QueueConnection: DirectConnection {
    /// Hands a file to a queue: the queue's id, the file, and what kind of file it says it is.
    typealias Submit = @Sendable (_ queue: String, _ file: URL, _ kind: String) throws -> Void
    /// How many prints of this person's a queue still has that it was given since then; nil when that can't be told.
    typealias Waiting = @Sendable (_ queue: String, _ since: Date) -> Int?

    struct Pace {
        /// How many cards a queue has at most: one that prints, and the next, so the printer never waits for DogTags.
        var most = 2
        /// How often it's looked at.
        var look = Duration.seconds(1)
        /// How long a card can take before the printer seems to be waiting for somebody.
        var card = Duration.seconds(90)
    }

    /// Tells macOS's printing to send the file on just as it is.
    static let kind = "application/vnd.cups-raw"

    nonisolated let hearsAnswers = false
    private let queue: String
    private let folder: URL
    private let pace: Pace
    private let submit: Submit
    private let waiting: Waiting
    private let start = Date()
    private let turns = Turns()
    private var isClosed = false

    init(queue: String, folder: URL = FileManager.default.temporaryDirectory, pace: Pace = Pace(), submit: @escaping Submit = QueueConnection.print,
         waiting: @escaping Waiting = QueueConnection.waiting) {
        self.queue = queue
        self.folder = folder
        self.pace = pace
        self.submit = submit
        self.waiting = waiting
    }

    /// Waits until the queue has room. `sent` is told now and then that nothing has gone yet, for as long as the cards before this one get on.
    func send(_ data: Data, sent: (@Sendable (Int) -> Void)?) async throws {
        guard !data.isEmpty else { return }
        try await turns.take()
        defer { turns.pass() }
        try await waitForRoom { sent?(0) }
        guard !isClosed else { throw DirectError.cutOff }
        try Task.checkCancellation()
        // What's on somebody's card is in it, so only this user can read it, and it's gone as soon as macOS has its own copy.
        let file = folder.appendingPathComponent("DogTags-\(UUID().uuidString).prn")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw DirectError.notReached("There’s no room on this Mac to put the print together.")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
        } catch {
            throw DirectError.notReached("There’s no room on this Mac to put the print together.")
        }
        try Task.checkCancellation()
        try submit(queue, file, Self.kind)
        sent?(data.count)
    }

    private func waitForRoom(_ isMoving: () -> Void) async throws {
        var before: Int?, since = ContinuousClock.now
        while !isClosed, let count = await count(), count >= pace.most {
            if before != count { (before, since) = (count, .now) }
            if ContinuousClock.now - since < pace.card { isMoving() }
            try await Task.sleep(for: pace.look)
        }
    }

    /// macOS's printing can take a moment to say, so it's asked on a thread that nobody else needs.
    private func count() async -> Int? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { [waiting, queue, start] in done.resume(returning: waiting(queue, start)) }
        }
    }

    func hear(within patience: Duration) async throws -> Data { Data() }

    func close() async { isClosed = true }

    // MARK: macOS's printing

    /// The one call that prints. No check makes it.
    static let print: Submit = { queue, file, kind in
        guard DeviceAccess.isAllowed else { throw DeviceAccess.refusal }
        guard let printer = PMPrinterCreateFromPrinterID(queue as CFString) else { throw DirectError.notReached("macOS doesn’t have that printer any more.") }
        defer { PMRelease(UnsafeMutableRawPointer(printer)) }
        var session: PMPrintSession?, settings: PMPrintSettings?
        guard PMCreateSession(&session) == noErr, let session else { throw refused(nil) }
        defer { PMRelease(UnsafeMutableRawPointer(session)) }
        guard PMCreatePrintSettings(&settings) == noErr, let settings else { throw refused(nil) }
        defer { PMRelease(UnsafeMutableRawPointer(settings)) }
        guard PMSessionDefaultPrintSettings(session, settings) == noErr else { throw refused(nil) }
        // Nobody's name: a queue's list can be seen by others.
        PMPrintSettingsSetJobName(settings, "DogTags card" as CFString)
        let result = PMPrinterPrintWithFile(printer, settings, nil, kind as CFString, file as CFURL)
        guard result == noErr else { throw refused(result) }
    }

    /// Asks macOS's printing.
    static let waiting: Waiting = { queue, start in DeviceAccess.isAllowed ? jobs(in: queue, since: start) : nil }

    /// The prints that a queue, or any of them, hasn't finished, but for the ones somebody has put on hold. This only reads.
    static func jobs(in queue: String?, since start: Date) -> Int? {
        var jobs: UnsafeMutablePointer<cups_job_t>?
        let count = cupsGetJobs2(nil, &jobs, queue, 1, CUPS_WHICHJOBS_ACTIVE)
        guard count >= 0 else { return nil }
        defer { cupsFreeJobs(count, jobs) }
        // Its times are whole seconds.
        let start = time_t(start.timeIntervalSince1970.rounded(.down))
        return UnsafeBufferPointer(start: jobs, count: Int(count)).count { $0.state != IPP_JSTATE_HELD && $0.creation_time >= start }
    }

    private static func refused(_ result: OSStatus?) -> DirectError {
        .notReached("macOS didn’t take the print. Look at the printer in Printer Doctor, then try again." + (result.map { " (\($0))" } ?? ""))
    }
}
