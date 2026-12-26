import DogTagsKit
import Foundation

/// The printers, and what they print.
final class Bench: Sendable {
    private let options: ToolOptions
    private let page = Page()

    init(_ options: ToolOptions) { self.options = options }

    /// What's written on the terminal and the number of the next job, for all the connections at once.
    private final class Page: @unchecked Sendable {
        private let lock = NSLock()
        private var jobs = 0

        func nextJob() -> Int {
            lock.withLock {
                jobs += 1
                return jobs
            }
        }

        /// The lines stay together, whoever else is writing.
        func write(_ lines: [String]) { lock.withLock { lines.forEach { print($0) } } }
    }

    func open() throws {
        if let folder = options.folder {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw PortError(words: "The folder couldn’t be made: \(error.localizedDescription)")
            }
        }
        let troubles = options.hasEveryTrouble ? ToolOptions.Trouble.allCases : [options.trouble]
        // All of them open before any takes a job.
        let ports = try troubles.indices.map { try PrinterPort(options.port + UInt16($0), isOnNetwork: options.isOnNetwork) }
        for (port, trouble) in zip(ports, troubles) {
            // The printer behind a port is the same one, whoever connects.
            let encoder = VirtualEncoder()
            port.start { [self] in serve($0, trouble: trouble, encoder: encoder) }
            let name = options.language == .magicard ? "Magicard" : "Evolis"
            page.write(["A virtual \(name) printer is on port \(port.number)" + (trouble == .none ? "" : ", with trouble: \(trouble.rawValue)")])
        }
        page.write([options.isOnNetwork ? "Other computers on this network can reach it." : "Only this Mac can reach it, at 127.0.0.1.", "Press Control-C to stop."])
    }

    private func serve(_ caller: Caller, trouble: ToolOptions.Trouble, encoder: VirtualEncoder) {
        var printer = VirtualPrinter(options.language, condition: trouble == .silent ? .silent : options.condition, ending: options.ending, encoder: encoder), taken = 0
        while true {
            // One that's stopped goes on holding the line, and lets go only when the other end does.
            if trouble == .stall, taken >= 100_000 {
                guard waitOut(caller) else { return }
                continue
            }
            let events: [VirtualPrinter.Event], answer: Data
            switch caller.hear(upTo: options.isSlow ? 1 << 14 : 1 << 16) {
            case .end:
                printer.end().forEach(tell)
                return
            case .pause: (events, answer) = printer.pause()
            case let .some(data):
                taken += data.count
                if trouble == .hangUp, taken >= 100_000 { return page.write(["Hung up partway through a job, as it was told to."]) }
                (events, answer) = printer.take(data)
                // About five seconds for a card in color.
                if options.isSlow { usleep(useconds_t(data.count * 3)) }
            }
            events.forEach(tell)
            guard say(answer, to: caller, trouble: trouble) else { return }
            if trouble == .shortTempered, !events.isEmpty { return }
        }
    }

    private func say(_ answer: Data, to caller: Caller, trouble: ToolOptions.Trouble) -> Bool {
        guard !answer.isEmpty else { return true }
        switch trouble {
        case .dribble:
            return answer.allSatisfy { byte in
                usleep(5000)
                return caller.say(Data([byte]))
            }
        case .flood:
            let nothing = Data(repeating: 0x20, count: 1 << 16)
            return (0..<160).allSatisfy { _ in caller.say(nothing) }
        default: return caller.say(answer)
        }
    }

    /// Whether whoever is connected still is. Nothing's taken off the line.
    private func waitOut(_ caller: Caller) -> Bool {
        usleep(100_000)
        return caller.isThere
    }

    private func tell(_ event: VirtualPrinter.Event) {
        switch event {
        case let .job(job, bytes, kept):
            let number = page.nextJob()
            var lines = ["Job \(number), \(bytes) bytes"] + job.summary(showsTracks: options.showsTracks, kept: kept)
            if let folder = options.folder {
                do {
                    lines += try job.savePictures(in: folder, job: number).map { "Saved \($0.lastPathComponent)" }
                } catch {
                    lines.append("A picture couldn’t be saved: \(error.localizedDescription)")
                }
            }
            page.write(lines.enumerated().map { ($0.offset == 0 ? "" : "  ") + $0.element })
        case let .copies(count): page.write(["The last card again, \(count) time\(count == 1 ? "" : "s")"])
        case let .question(words, answer): page.write(["Asked \(words)" + (answer.map { ": said \($0)" } ?? ": said nothing")])
        case let .command(words): page.write(["Told to \(words)"])
        case let .dropped(count): page.write(["Dropped \(count) bytes that are nothing it knows"])
        case let .cutOff(count): page.write(["The connection ended partway through a job, after \(count) bytes"])
        }
    }
}
