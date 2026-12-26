import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The printer that isn't there: what it makes of what it's sent, whatever that is.
struct VirtualPrinterTests {
    /// Jobs in these tests are "<", a count of bytes as two digits, that many bytes, ">", after whatever the language begins with.
    private static let reader: VirtualPrinter.Reader = { data in
        let bytes = [UInt8](data)
        guard let start = bytes.firstIndex(of: UInt8(ascii: "<")), bytes.count >= start + 3, let count = Int(String(decoding: bytes[(start + 1)..<(start + 3)], as: UTF8.self)),
              bytes.count >= start + 4 + count else { return nil }
        var job = JobReading()
        job.copies = count
        if bytes[start + 3 + count] != UInt8(ascii: ">") { job.problems = ["no end"] }
        return (job, start + 4 + count)
    }

    private func printer(_ language: DirectLanguage, _ condition: VirtualPrinter.Condition = .ready) -> VirtualPrinter { VirtualPrinter(language, condition: condition, read: Self.reader) }
    private func start(_ language: DirectLanguage) -> Data { language == .magicard ? Data(repeating: 5, count: 9) + Data([1]) : Data([0x1B]) }
    private func job(_ count: Int, _ language: DirectLanguage) -> Data { start(language) + Data("<\(count)".utf8) + Data(repeating: 0x1B, count: count) + Data(">".utf8) }
    private func ask(_ words: String, _ language: DirectLanguage) -> Data {
        language == .magicard ? start(language) + Data(words.utf8) + Data([0x1C, 3]) : start(language) + Data("\(words)\r".utf8)
    }
    private func copies(_ events: [VirtualPrinter.Event]) -> [Int] { events.compactMap { if case let .job(job, _) = $0 { job.copies } else { nil } } }

    @Test(arguments: DirectLanguage.allCases) func readsJobsHoweverTheyCome(language: DirectLanguage) {
        let question = language == .magicard ? "REQ,INF," : "Rfv"
        let stream = job(12, language) + Data([0, 0, 13]) + ask(question, language) + job(34, language) + job(56, language) + ask(question, language)
        for size in [1, 2, 3, 7, 50, stream.count] {
            var printer = printer(language), events: [VirtualPrinter.Event] = [], answer = Data(), rest = stream[...]
            while !rest.isEmpty {
                let made = printer.take(Data(rest.prefix(size)))
                rest = rest.dropFirst(size)
                (events, answer) = (events + made.events, answer + made.answer)
                if size > 1 { continue }
                let paused = printer.pause()
                (events, answer) = (events + paused.events, answer + paused.answer)
            }
            let paused = printer.pause()
            events += paused.events
            answer += paused.answer
            #expect(copies(events) == [12, 34, 56] && events.count == 5, "in pieces of \(size): \(events)")
            #expect(printer.end().isEmpty)
            #expect(answer.count > 3)
        }
    }

    @Test func answersMagicardQuestions() {
        var printer = printer(.magicard, .noCards)
        // As the maker's own filter asks, with a comma first and no guard bytes.
        let (events, answer) = printer.take(Data([1]) + Data(",REQ,INF,".utf8) + Data([0x1C, 3]))
        #expect(answer.first == 1 && answer.last == 3 && answer.dropFirst().starts(with: Data("STA$$".utf8)))
        let values = String(decoding: answer.dropFirst(6).dropLast(), as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false)
        #expect(values.count == 36 && values[1] == "Virtual" && values[19] == "1025" && values[6] == "1.0")
        #expect(events.count == 1)
        printer.condition = .ready
        #expect(printer.take(ask("REQ,STA,VRS,", .magicard)).answer == Data([1]) + Data("STA,VRS1.0,".utf8) + Data([3]))
        #expect(printer.take(ask("QPR1", .magicard)).answer == Data("END".utf8))
        let moved = printer.take(ask("REQ,EJT,", .magicard))
        #expect(moved.events == [.command("REQ,EJT,")] && moved.answer.isEmpty)
        printer.condition = .silent
        let silent = printer.take(ask("REQ,INF,", .magicard))
        #expect(silent.answer.isEmpty && silent.events == [.question("REQ,INF,", answer: nil)])
    }

    @Test func answersEvolisQuestions() {
        var printer = printer(.evolis, .noCards)
        #expect(printer.take(ask("Rfv", .evolis)).answer == Data("1.0\r".utf8) && printer.take(ask("Rlr;p", .evolis)).answer == Data("NO CARD\r".utf8))
        printer.condition = .ready
        #expect(printer.take(ask("Rlr", .evolis)).answer == Data("OK\r".utf8) && printer.take(ask("Rco;l", .evolis)).answer == Data("100\r".utf8))
        // One that takes a card to a station is a command by itself. The ones jobs are made of aren't.
        #expect(printer.take(ask("Sis", .evolis)).events == [.command("Sis")])
        #expect(printer.take(ask("Pr;ymcko", .evolis)).events.isEmpty && printer.take(ask("Ss", .evolis)).events.isEmpty)
        #expect(copies(printer.take(job(12, .evolis)).events + printer.pause().events) == [12])
    }

    @Test(arguments: DirectLanguage.allCases) func goesOnAfterRubbish(language: DirectLanguage) {
        var printer = printer(language)
        #expect(printer.take(Data("GET / HTTP/1.1\r\n\r\n".utf8)).events == [.dropped(18)])
        #expect(printer.take(Data(repeating: 0, count: 5000)).events.isEmpty, "padding is nothing to speak of")
        #expect(copies(printer.take(job(12, language)).events) == [12])
        // Half a job, and then nobody.
        _ = printer.take(job(40, language).prefix(30))
        #expect(printer.end() == [.cutOff(30)] && printer.end().isEmpty)
        #expect(copies(printer.take(job(13, language)).events) == [13])
    }

    @Test(arguments: DirectLanguage.allCases) func anythingAtAllLeavesItRunning(language: DirectLanguage) {
        var numbers = Numbers(seed: 7)
        for reader in [Self.reader, { JobReading.read($0, as: language) }, { _ in (JobReading(), -5) }, { _ in (JobReading(), Int.max) }] as [VirtualPrinter.Reader] {
            var printer = VirtualPrinter(language, read: reader)
            for _ in 0..<400 {
                var bytes = numbers.next(3) == 0 ? job(10 + numbers.next(80), language) : ask(["REQ,STA,", "Rlr", "REQ,", ""].randomElement(using: &numbers)!, language)
                for _ in 0..<numbers.next(4) where !bytes.isEmpty { bytes[numbers.next(bytes.count)] = [0x05, 0x01, 0x1B, 0x1C, 0x0D, 0xFF].randomElement(using: &numbers)! }
                _ = printer.take(bytes.prefix(numbers.next(bytes.count + 1)))
                if numbers.next(5) == 0 { _ = printer.pause() }
                if numbers.next(50) == 0 { _ = printer.end() }
            }
            _ = printer.end()
            _ = printer.take(ask(language == .magicard ? "REQ,INF" : "Rfv", language))
        }
    }

    @Test func aJobThatDribblesInIsntReadOverAndOver() {
        // A reader that counts how much it's been given.
        final class Count: @unchecked Sendable { var bytes = 0 }
        let count = Count()
        var printer = VirtualPrinter(.evolis) { data in
            count.bytes += data.count
            return nil
        }
        _ = printer.take(start(.evolis))
        let piece = Data(repeating: 1, count: 100)
        for _ in 0..<20_000 { _ = printer.take(piece) }
        #expect(count.bytes < 40_000_000, "two million bytes in small pieces: \(count.bytes) read")
    }

    @Test func aWireLeadsToIt() async throws {
        let told = Told(), wire = VirtualWire(printer(.evolis)) { told.add($0) }, way = await WiredConnection.over(wire)
        try await way.send(job(12, .evolis), sent: nil)
        #expect(copies(told.all) == [12])
        #expect(try await way.ask(ask("Rlr", .evolis), within: .ages) { $0.last == 13 } == Data("OK\r".utf8))
        wire.change(to: .coverOpen)
        #expect(try await way.ask(ask("Rlr", .evolis), within: .ages) { $0.last == 13 } == Data("ERR COVER\r".utf8))
        await way.close()
        #expect(await wire.isThere() == false && told.all.count == 3)
    }

    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [VirtualPrinter.Event] = []
        func add(_ event: VirtualPrinter.Event) { lock.withLock { kept.append(event) } }
        var all: [VirtualPrinter.Event] { lock.withLock { kept } }
    }

    // MARK: What a job asked for

    private var card: JobReading {
        var job = JobReading(), front = JobReading.Side(.front), back = JobReading.Side(.back)
        front.yellow = PanelDots(width: 20, height: 10, ink: 255)
        front.resinBlack = PanelDots(width: 20, height: 10)
        back.resinBlack = PanelDots(width: 20, height: 10, ink: 255)
        job.sides = [front, back]
        job.tracks = [.one: "SILVA/ANA", .two: "5"]
        job.coercivity = .high
        job.copies = 2
        job.commands = ["HKT1", "MAG1,SILVA/ANA", "\u{1B}[2J"]
        job.problems = ["odd \u{7}", "SILVA/ANA is long"]
        return job
    }

    @Test func aSummaryKeepsTheStripeToItself() {
        let quiet = card.summary().joined(separator: "\n"), open = card.summary(showsTracks: true).joined(separator: "\n")
        #expect(!quiet.contains("SILVA") && quiet.contains("Track 1: written, 9 characters\n") && quiet.contains("Track 2: written, 1 character\n") && !quiet.contains("Track 3"))
        #expect(open.contains("Track 1: written, 9 characters: SILVA/ANA"))
        #expect(quiet.contains("Front: yellow, black (blank), 20 by 10 dots") && quiet.contains("Back: black, 20 by 10 dots") && quiet.contains("Copies: 2") && quiet.contains("high coercivity"))
        #expect(!open.contains("\u{1B}") && !open.contains("\u{7}"), "nothing in it can play with a terminal")
        #expect(JobReading().summary() == ["No sides to print"])
    }

    @Test func savesAPictureASideAndNeverOverAnother() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VirtualPrinterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try card.savePictures(in: folder, job: 3).map(\.lastPathComponent) == ["job-3-front.png", "job-3-back.png"])
        #expect(try card.savePictures(in: folder, job: 3).map(\.lastPathComponent) == ["job-3-front 2.png", "job-3-back 2.png"])
        var twice = card
        twice.sides[1].side = .front
        #expect(try twice.savePictures(in: folder, job: 4).map(\.lastPathComponent) == ["job-4-front.png", "job-4-front-2.png"])
        #expect(try JobReading().savePictures(in: folder, job: 5).isEmpty)
        #expect(throws: (any Error).self) { try card.savePictures(in: folder.appendingPathComponent("nowhere"), job: 1) }
        #expect(try Data(contentsOf: folder.appendingPathComponent("job-3-front.png")).starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }
}
