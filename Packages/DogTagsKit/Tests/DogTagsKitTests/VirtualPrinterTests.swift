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
    private func copies(_ events: [VirtualPrinter.Event]) -> [Int] { events.compactMap { if case let .job(job, _, _) = $0 { job.copies } else { nil } } }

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

    /// The question is the driver's own, and so is what makes sense of the answer.
    @Test func answersWhatTheMagicardDriverAsks() throws {
        let driver = MagicardProbe.driver("enduro"), question = try #require(driver.questions.first)
        #expect(driver.questions == [MagicardAnswer.question])
        var printer = printer(.magicard)
        let (events, answer) = printer.take(question)
        #expect(driver.isWhole(answer) && !driver.isWhole(answer.dropLast()) && events.count == 1)
        let status = driver.status(from: [answer]), read = try #require(MagicardAnswer(answer))
        #expect(status.state == .ready && status.ribbon == "Color, black and clear coat (YMCKO)" && status.cardsLeft == 200 && status.firmware == "1.0")
        #expect(read.setup.head == "KGE2" && read.setup.headPosition == 50, "as a reader takes a printer to be that hasn't said")
        // Something's wrong, and nobody knows what the numbers mean.
        for condition in VirtualPrinter.Condition.allCases where condition != .silent {
            printer.condition = condition
            let answer = printer.take(question).answer
            #expect(driver.status(from: [answer]).state == ([.ready, .busy].contains(condition) ? .ready : .unknown), "\(condition)")
        }
        printer.condition = .silent
        #expect(printer.take(question) == ([.question("REQ,INF,", answer: nil)], Data()))
        // Putting out a card isn't a question, and one that isn't written down gets no answer.
        let moved = printer.take(MagicardAnswer.eject)
        #expect(moved.events == [.command("EJT,")] && moved.answer.isEmpty)
        printer.condition = .ready
        #expect(printer.take(ask("REQ,XYZ,", .magicard)) == ([.question("REQ,XYZ,", answer: nil)], Data()))
    }

    @Test func answersEvolisQuestions() {
        var printer = printer(.evolis, .noCards)
        func answer(_ words: String) -> String { String(decoding: printer.take(ask(words, .evolis)).answer, as: UTF8.self) }
        #expect(answer("Rfv") == "1.0\r" && answer("Rlr") == "NO CARD\r" && answer("Rcr") == "OK\r" && answer("Rr") == "ymcko\r")
        printer.condition = .ready
        #expect(answer("Rlr") == "OK\r" && answer("Rco;I") == "100\r")
        printer.condition = .ribbonOut
        #expect(answer("Rcr") == "ERR\r" && answer("Rco;I") == "0\r")
        printer.condition = .coverOpen
        #expect(answer("Rlr") == "\u{15}C", "a mark and a letter are whole by themselves")
        // One that takes a card to a station is a command by itself, with how it's fed before it or not, and so is the one that puts it out. The
        // ones jobs are made of aren't.
        #expect(printer.take(ask("Sis", .evolis)).events == [.command("Sis")])
        #expect(printer.take(ask("Pmi;B", .evolis) + ask("Sic", .evolis) + ask("Rfv", .evolis)).events == [.command("Pmi;B Sic"), .question("Rfv", answer: "1.0")])
        #expect(printer.take(ask("Se", .evolis)).events == [.command("Se")])
        #expect(printer.take(ask("Pr;ymcko", .evolis)).events.isEmpty && printer.take(ask("Ss", .evolis)).events.isEmpty)
        #expect(copies(printer.take(job(12, .evolis)).events + printer.pause().events) == [12])
    }

    /// The guide doesn't say how an answer ends, so the driver has to understand each way, from every model.
    @Test(arguments: VirtualPrinter.Ending.allCases) func answersWhatTheEvolisDriversAsk(ending: VirtualPrinter.Ending) {
        let states: [VirtualPrinter.Condition: DirectStatus.State] = [
            .ready: .ready, .busy: .unknown, .silent: .unknown, .noCards: .stopped([.noCards]), .coverOpen: .stopped([.coverOpen]), .cardStuck: .stopped([.cardStuck]),
            .ribbonOut: .stopped([.ribbonOut]), .noRibbon: .stopped([.other("Ribbon error")]), .stripeNotWritten: .stopped([.stripeNotWritten]), .tooHot: .stopped([.other("ERR HEAD")])
        ]
        #expect(states.count == VirtualPrinter.Condition.allCases.count && EvolisProbe.models.count == 6)
        for model in EvolisProbe.models {
            let driver = EvolisProbe.driver(model.id)
            for (condition, state) in states {
                var printer = VirtualPrinter(.evolis, condition: condition, ending: ending), answers: [Data] = []
                for question in driver.questions {
                    let (events, answer) = printer.take(question)
                    #expect(events.count == 1)
                    answers.append(answer)
                }
                #expect(answers.allSatisfy(condition == .silent ? \.isEmpty : driver.isWhole), "\(model.id), \(condition)")
                let status = driver.status(from: answers.map { $0.isEmpty ? nil : $0 })
                // The Tattoo isn't asked for the mark at its ribbon's end.
                #expect(status.state == (model.id == "tattoo" && condition == .ribbonOut ? .ready : state), "\(model.id), \(condition)")
                #expect(status.cardsLeft == (condition == .silent ? nil : condition == .ribbonOut ? 0 : 100))
            }
        }
        var printer = VirtualPrinter(.evolis, ending: ending)
        #expect(printer.take(ask("Rlr", .evolis)).answer == Data(ending == .line ? "OK\r".utf8 : ending == .zero ? "OK\0".utf8 : "OK".utf8))
    }

    /// Copies are asked for after the card, and can come when the rest has been read.
    @Test func copiesThatComeLateAreOfTheLastCard() throws {
        let job = try EvolisProbe.driver("new-pebble").job(for: DirectCard(front: EvolisProbe.panels(.landscape), copies: 3), choices: PrinterChoices([.ribbon: "kb"]))
        let end = try #require(job.range(of: EvolisProbe.say("Sc"))).lowerBound
        var printer = VirtualPrinter(.evolis), events = printer.take(job[..<end]).events
        events += printer.pause().events
        #expect(copies(events) == [1] && events.count == 1)
        #expect(printer.take(job[end...].prefix(2)).events.isEmpty && printer.pause().events.isEmpty, "the start of one")
        events = printer.take(job[(end + 2)...]).events + printer.pause().events
        #expect(events == [.copies(2)] && printer.end().isEmpty)
        // All at once, they're in the job.
        #expect(copies(printer.take(job).events + printer.pause().events) == [3])
    }

    // MARK: What a stripe's encoder holds on to

    /// A black card and its stripe.
    private func striped(_ stripe: MagneticStripe?) throws -> Data {
        try EvolisProbe.driver("dualys").job(for: DirectCard(front: EvolisProbe.panels(.landscape), stripe: stripe), choices: PrinterChoices([.ribbon: "kb"]))
    }
    private func kept(_ events: [VirtualPrinter.Event]) -> [Set<StripeTrack>] { events.compactMap { if case let .job(_, _, kept) = $0 { kept } else { nil } } }

    @Test func aTrackThatIsntSentKeepsAnEarlierCards() throws {
        var printer = VirtualPrinter(.evolis)
        func print(_ job: Data) -> [Set<StripeTrack>] { kept(printer.take(job).events + printer.pause().events) }
        let whole = MagneticStripe(track1: "SILVA/ANA", track2: "12345")
        #expect(try print(striped(whole)) == [[]], "nobody before")
        #expect(try print(striped(MagneticStripe(track2: "67"))) == [[.one]])
        #expect(try print(striped(nil)) == [[]], "nothing's written on this one")
        #expect(try print(striped(MagneticStripe(track3: "8"))) == [[.one, .two]], "still there after a card without a stripe")
        #expect(try print(striped(MagneticStripe(track1: "A", track2: "1", track3: "2"))) == [[]], "every track sent")
        // A track that's sent with nothing in it is wiped, and stays so.
        let wiped = try #require(striped(whole).range(of: EvolisProbe.say("Dm;1;SILVA/ANA")))
        var job = try striped(whole)
        job.replaceSubrange(wiped, with: EvolisProbe.say("Dm;1;"))
        #expect(print(job) == [[.three]])
        #expect(try print(striped(MagneticStripe(track2: "9"))) == [[.three]])
        // Told to write, and sent nothing.
        #expect(print(EvolisProbe.say("Ss", "Smw", "Se")) == [[.two, .three]])
    }

    @Test func itsKeptWhoeverConnectsAndFromAJobThatWasCutOff() throws {
        let encoder = VirtualEncoder(), job = try striped(MagneticStripe(track1: "SILVA/ANA", track3: "5"))
        var first = VirtualPrinter(.evolis, encoder: encoder)
        #expect(first.take(job.prefix(20_000)).events.isEmpty)
        #expect(first.end() == [.cutOff(20_000)])
        #expect(encoder.held == [.one, .three])
        var second = VirtualPrinter(.evolis, encoder: encoder)
        #expect(try kept(second.take(striped(MagneticStripe(track2: "1"))).events + second.pause().events) == [[.one, .three]])
        // Cut off in the middle of a track's text, before its end, that one never got there.
        let cut = try #require(job.range(of: Data("SILVA".utf8))).upperBound
        var third = VirtualPrinter(.evolis)
        _ = third.take(job.prefix(upTo: cut))
        #expect(third.end() == [.cutOff(cut)])
        #expect(try kept(third.take(striped(MagneticStripe(track2: "1"))).events + third.pause().events) == [[]])
        // Another printer has nothing of the first's, and a Magicard's tracks belong to their job.
        var other = VirtualPrinter(.magicard, encoder: encoder)
        let card = DirectCard(front: MagicardProbe.panels(1016, 642), stripe: MagneticStripe(track1: "A"))
        #expect(try kept(other.take(MagicardProbe.driver("enduro").job(for: card, choices: PrinterChoices())).events + other.pause().events) == [[]])
    }

    @Test(arguments: DirectLanguage.allCases) func goesOnAfterRubbish(language: DirectLanguage) {
        var printer = printer(language)
        #expect(printer.take(Data("GET / HTTP/1.1\r\n\r\n".utf8)).events == [.dropped(18)])
        #expect(printer.take(Data("<html><?xm nothing".utf8)).events == [.dropped(18)])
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
        #expect(try await way.ask(ask("Rlr", .evolis), within: .ages) { $0.count == 2 } == Data("\u{15}C".utf8))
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
        // An earlier card's text isn't known, so it can't be told.
        for shows in [false, true] {
            let kept = card.summary(showsTracks: shows, kept: [.one, .three])
            #expect(kept.contains("Track 3: kept from an earlier card") && kept.count { $0.hasPrefix("Track 1") } == 1 && kept.contains { $0.hasPrefix("Track 1: written") })
        }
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
