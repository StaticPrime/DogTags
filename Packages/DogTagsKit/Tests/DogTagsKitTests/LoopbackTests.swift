import Foundation
import Testing
@testable import DogTagsKit

/// Real jobs sent over this Mac's own network, a piece at a time, to a printer that isn't there: what it reads is what was drawn.
struct LoopbackTests {
    /// A listening port of this Mac's own that takes one connection, with a virtual printer behind it.
    private final class Port: @unchecked Sendable {
        let number: UInt16
        private let lock = NSLock()
        private var kept: [VirtualPrinter.Event] = []
        private var isDone = false

        init(_ printer: VirtualPrinter) throws {
            let listener = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
            let isOpen = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0 }
            }
            guard isOpen else { throw DirectError.notReached("no port") }
            number = UInt16(bigEndian: address.sin_port)
            Thread.detachNewThread { [self] in
                let caller = accept(listener, nil, nil)
                close(listener)
                var printer = printer, buffer = [UInt8](repeating: 0, count: 50_021)
                while true {
                    // Nothing for a moment is when a printer looks whether it has a whole job.
                    var waiting = pollfd(fd: caller, events: Int16(POLLIN), revents: 0)
                    let isQuiet = poll(&waiting, 1, 50) == 0, count = isQuiet ? 0 : recv(caller, &buffer, buffer.count, 0)
                    guard isQuiet || count > 0 else { break }
                    let made = isQuiet ? printer.pause() : printer.take(Data(buffer[..<count]))
                    lock.withLock { kept += made.events }
                    _ = made.answer.withUnsafeBytes { send(caller, $0.baseAddress, $0.count, 0) }
                }
                let last = printer.end()
                close(caller)
                lock.withLock {
                    kept += last
                    isDone = true
                }
            }
        }

        var events: [VirtualPrinter.Event] { lock.withLock { kept } }
        var hasEnded: Bool { lock.withLock { isDone } }
        var jobs: [JobReading] { events.compactMap { if case let .job(job, _) = $0 { job } else { nil } } }
        var questions: Int { events.count { if case .question = $0 { true } else { false } } }
    }

    /// The other end, with plain sockets, whose calls wait on threads of their own.
    private final class SocketWire: PrinterWire, @unchecked Sendable {
        let hearsAnswers = true, pieceSize: Int
        private let connection: Int32
        private let sending = DispatchQueue(label: "send"), hearing = DispatchQueue(label: "hear")

        init(_ port: UInt16, pieceSize: Int) throws {
            self.pieceSize = pieceSize
            connection = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
            let connection = connection
            let isOpen = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(connection, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            guard isOpen else { throw DirectError.notReached("no printer") }
        }

        deinit { close(connection) }

        func write(_ piece: Data) async throws {
            let isSent = await withCheckedContinuation { done in
                sending.async { [self] in
                    var rest = piece
                    while !rest.isEmpty {
                        let count = rest.withUnsafeBytes { send(connection, $0.baseAddress, $0.count, 0) }
                        guard count > 0 else { return done.resume(returning: false) }
                        rest = rest.dropFirst(count)
                    }
                    done.resume(returning: true)
                }
            }
            if !isSent { throw DirectError.cutOff }
        }

        func drain() async throws {}

        func read() async throws -> Data? {
            await withCheckedContinuation { done in
                hearing.async { [self] in
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    let count = recv(connection, &buffer, buffer.count, 0)
                    done.resume(returning: count > 0 ? Data(buffer[..<count]) : nil)
                }
            }
        }

        func isThere() async -> Bool { true }
        func letGo() async { shutdown(connection, SHUT_RDWR) }
    }

    /// Shades and blocks of black with nothing the same on any two edges.
    private static func side(_ width: Int, _ seed: Int) -> CardPanels {
        MagicardProbe.panels(width, 642, black: { x, y in (x / 90 + y / 70 + seed) % 5 == 0 || x < 3 && y < 9 }) { x, y in
            (UInt8(truncatingIfNeeded: x / 3 + seed), UInt8(truncatingIfNeeded: y / 2), UInt8(truncatingIfNeeded: (x + y) / 5 + seed * 40))
        }
    }

    /// Whether a side came out as it was drawn: black to the dot, and elsewhere each dye to the shades the printer has.
    private static func isSame(_ read: JobReading.Side, as drawn: CardPanels, shades: Int) throws -> Bool {
        let dyes = try #require(PanelDots.dyes(of: drawn.color)), black = try #require(drawn.others[.resinBlack].flatMap(PanelDots.init)), step = 256 / shades
        guard read.resinBlack == black else { return false }
        return try zip([dyes.yellow, dyes.magenta, dyes.cyan], [read.yellow, read.magenta, read.cyan]).allSatisfy { drawn, read in
            let read = try #require(read)
            guard read.width == drawn.width, read.values.count == drawn.values.count else { return false }
            return black.values.indices.allSatisfy { black.values[$0] != 0 || Int(drawn.values[$0]) / step == Int(read.values[$0]) / step }
        }
    }

    /// Each language and each of its variations. Pieces of odd sizes, so words, panels and answers are cut anywhere.
    @Test(arguments: [("enduro", 1016, 64, 9973), ("rio-pro", 1016, 64, 65_536), ("magicard-600", 1013, 256, 30_011)])
    func aRealJobArrivesAsItWasDrawn(model: String, width: Int, shades: Int, pieceSize: Int) async throws {
        let driver = MagicardProbe.driver(model), port = try Port(VirtualPrinter(.magicard)), way = await WiredConnection.over(try SocketWire(port.number, pieceSize: pieceSize))
        let isAsked = !driver.questions.isEmpty
        #expect(isAsked == (model != "magicard-600"))
        var setup: [String: String] = [:]
        if isAsked {
            let answer = try await way.ask(driver.questions[0], within: .ages, until: driver.isWhole), status = driver.status(from: [answer])
            #expect(status.state == .ready && status.cardsLeft == 200)
            setup = status.setup
        } else {
            // It isn't asked anything, so nothing's waited for either: this printer would answer, and nobody would hear it.
            #expect(try await way.status(with: driver) == DirectStatus())
        }

        // One side with a stripe, both sides, and then the two again with nothing between them.
        let front = Self.side(width, 1), back = Self.side(width, 2)
        let one = try driver.job(for: DirectCard(front: front, stripe: MagneticStripe(track1: "SILVA/ANA", track2: "12345"), copies: 3, setup: setup), choices: PrinterChoices([.backColors: "color"]))
        let two = try driver.job(for: DirectCard(front: front, back: back, setup: setup), choices: PrinterChoices([.backColors: "color"], turnsCards: true))
        try await way.send(one, sent: nil)
        try await way.send(two, sent: nil)
        if isAsked { #expect(try await way.ask(driver.questions[0], within: .ages, until: driver.isWhole).map(driver.isWhole) == true, "between two jobs") }
        try await way.send(one + two, sent: nil)
        #expect(await eventually { port.jobs.count == 4 })
        await way.close()
        #expect(await eventually { port.hasEnded })

        let jobs = port.jobs
        #expect(port.events.count == 4 + port.questions && port.questions == (isAsked ? 2 : 0), "nothing dropped, cut off or left over")
        #expect(jobs.allSatisfy { $0.problems.isEmpty } && jobs.map(\.sides.count) == [1, 2, 1, 2] && jobs.map(\.copies) == [3, 1, 3, 1])
        #expect(jobs[0].tracks == [.one: "SILVA/ANA", .two: "12345"] && jobs[1].tracks.isEmpty)
        #expect(jobs[2] == jobs[0] && jobs[3] == jobs[1], "two at once are split where one ends")
        #expect(try Self.isSame(jobs[0].sides[0], as: front, shades: shades))
        #expect(try Self.isSame(jobs[1].sides[0], as: front, shades: shades) && Self.isSame(jobs[1].sides[1], as: back, shades: shades))
        #expect(try !Self.isSame(jobs[1].sides[1], as: front, shades: shades), "or this would pass whatever came")
    }
}
