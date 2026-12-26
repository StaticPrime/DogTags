import ApplicationServices
import DogTagsKit
import Foundation

/// A way to a printer through a queue the Mac already has for it, whose own driver is passed by. Each job is a print of its own in the
/// queue. The printer can't answer this way.
actor QueueConnection: DirectConnection {
    /// Hands a file to a queue: the queue's id, the file, and what kind of file it says it is.
    typealias Submit = @Sendable (_ queue: String, _ file: URL, _ kind: String) throws -> Void

    /// Tells macOS's printing to send the file on just as it is.
    static let kind = "application/vnd.cups-raw"

    nonisolated let hearsAnswers = false
    private let queue: String
    private let folder: URL
    private let submit: Submit
    private var isClosed = false

    init(queue: String, folder: URL = FileManager.default.temporaryDirectory, submit: @escaping Submit = QueueConnection.print) {
        self.queue = queue
        self.folder = folder
        self.submit = submit
    }

    /// Nothing waits here, so jobs go one at a time, in order.
    func send(_ data: Data, sent: (@Sendable (Int) -> Void)?) async throws {
        guard !data.isEmpty else { return }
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

    private static func refused(_ result: OSStatus?) -> DirectError {
        .notReached("macOS didn’t take the print. Look at the printer in Printer Doctor, then try again." + (result.map { " (\($0))" } ?? ""))
    }
}
