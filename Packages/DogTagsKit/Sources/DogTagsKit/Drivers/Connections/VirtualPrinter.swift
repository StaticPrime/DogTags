import Foundation

/// A card printer that isn't there: it takes what a real one would be sent, and answers what a real one would be asked. The
/// `virtual-card-printer` tool puts one on a network port, and `VirtualWire` puts one at the other end of a connection.
///
/// What comes is anything at all: it drops what it can't make out and goes on.
public struct VirtualPrinter: Sendable {
    /// How it says it is.
    public enum Condition: String, CaseIterable, Sendable {
        case ready, busy
        case noCards = "no-cards"
        case coverOpen = "cover-open"
        case cardStuck = "card-stuck"
        case ribbonOut = "ribbon-out"
        case noRibbon = "no-ribbon"
        case stripeNotWritten = "stripe-error"
        case tooHot = "too-hot"
        /// It never answers.
        case silent
    }

    /// How an Evolis ends what it says. Its guide doesn't tell, so it has to be understood each way.
    public enum Ending: String, CaseIterable, Sendable {
        /// With the end of a line.
        case line
        /// With a zero.
        case zero
        /// With nothing after "OK", and the end of a line after anything longer, which nobody could tell is whole without it.
        case bare
    }

    public enum Event: Hashable, Sendable {
        /// A job, how many bytes it was, and the tracks it had written that it didn't send: those still hold an earlier card's text.
        case job(JobReading, bytes: Int, kept: Set<StripeTrack>)
        /// The last card again, so many times, asked for when the rest had been read already.
        case copies(Int)
        /// A question, and what was answered; nil for one it has no answer to.
        case question(String, answer: String?)
        /// Something to do that isn't a job, like putting out a card.
        case command(String)
        /// Bytes that are nothing it knows.
        case dropped(Int)
        /// The connection ended before a job had all come.
        case cutOff(Int)
    }

    public typealias Reader = @Sendable (Data) -> (job: JobReading, length: Int)?

    /// The most of a job that's kept while the rest comes: ten times the largest.
    static let largestJob = 64 << 20

    public let language: DirectLanguage
    public var condition: Condition
    public var ending: Ending
    private let encoder: VirtualEncoder
    private let read: Reader
    private var waiting = Data()
    /// How much had come when a job was last looked for in it: looking after every byte would take for ever.
    private var looked = 0

    /// One that's reached again and again has the same `encoder` each time. `read` is for tests, with a reader of their own.
    public init(_ language: DirectLanguage, condition: Condition = .ready, ending: Ending = .line, encoder: VirtualEncoder = VirtualEncoder(), read: Reader? = nil) {
        self.language = language
        self.condition = condition
        self.ending = ending
        self.encoder = encoder
        self.read = read ?? { JobReading.read($0, as: language) }
    }

    /// Takes what came. Returns what it made of it, and what it says back.
    public mutating func take(_ data: Data) -> (events: [Event], answer: Data) {
        waiting.append(data)
        return work(isPause: false)
    }

    /// Nothing has come for a moment: a good time to look whether what's here is a whole job.
    public mutating func pause() -> (events: [Event], answer: Data) { work(isPause: true) }

    /// The connection ended.
    public mutating func end() -> [Event] {
        let events = work(isPause: true).events
        defer { (waiting, looked) = (Data(), 0) }
        // What came of a card that was stopped partway is in the printer all the same.
        if language == .evolis { encoder.take(Self.tracks(startOf: waiting)) }
        return waiting.isEmpty ? events : events + [.cutOff(waiting.count)]
    }

    private mutating func work(isPause: Bool) -> (events: [Event], answer: Data) {
        var events: [Event] = [], answer = Data()
        while true {
            let junk = language.junk(before: waiting)
            if junk.count > 0 {
                drop(junk.count)
                if junk.isOdd { events.append(.dropped(junk.count)) }
            }
            guard !waiting.isEmpty else { break }
            if let request = language.request(in: waiting) {
                drop(request.length)
                guard request.isQuestion else {
                    events.append(.command(request.words))
                    continue
                }
                let reply = condition == .silent ? nil : language.answer(to: request.words, when: condition, ending: ending)
                answer += reply ?? Data()
                events.append(.question(request.words, answer: reply.map(Self.readable)))
                continue
            }
            // Half as much again has to have come since the last look. What's whole before that is found at the next pause.
            guard isPause ? waiting.count > looked : waiting.count >= looked + looked / 2 + 4096 || looked == 0 else { break }
            guard let (job, length) = read(waiting) else {
                looked = waiting.count
                if waiting.count > Self.largestJob {
                    events.append(.dropped(waiting.count))
                    drop(waiting.count)
                }
                break
            }
            let taken = min(max(length, 1), waiting.count)
            if language == .evolis, job.sides.isEmpty, !job.commands.isEmpty, job.commands.allSatisfy({ $0 == "Sc" }) {
                events.append(.copies(job.copies))
            } else {
                events.append(.job(job, bytes: taken, kept: kept(by: job)))
            }
            drop(taken)
        }
        return (events, answer)
    }

    /// The tracks a job has written with what was sent for a card before it. A Magicard's tracks belong to their job. What an Evolis does with
    /// the ones it was sent once they're written isn't in its guide, so this one does the worst it could: it holds on to them, and writes all it
    /// holds each time.
    private func kept(by job: JobReading) -> Set<StripeTrack> {
        guard language == .evolis else { return [] }
        encoder.take(job.tracks.mapValues { !$0.isEmpty })
        return job.commands.contains("Smw") ? encoder.held.subtracting(job.tracks.keys) : []
    }

    /// Which tracks the start of an Evolis job sends, before its pictures, and whether there's anything in them.
    private static func tracks(startOf job: Data) -> [StripeTrack: Bool] {
        var tracks: [StripeTrack: Bool] = [:], rest = job.prefix(1 << 12).drop { $0 == 0 }
        while rest.first == 0x1B, let end = rest.firstIndex(of: 0x0D), !rest.starts(with: Data("\u{1B}Db".utf8)) {
            let words = rest[(rest.startIndex + 1)..<end].split(separator: UInt8(ascii: ";"), maxSplits: 2, omittingEmptySubsequences: false)
            if words.count == 3, words[0].elementsEqual("Dm".utf8), let track = Int(String(decoding: words[1], as: UTF8.self)).flatMap(StripeTrack.init) {
                tracks[track] = !words[2].isEmpty
            }
            rest = rest[(end + 1)...].drop { $0 == 0 }
        }
        return tracks
    }

    private mutating func drop(_ count: Int) {
        waiting = Data(waiting.dropFirst(count))
        looked = 0
    }

    /// Bytes as a line of text: what isn't a letter is left out, or a dot in the middle.
    static func readable(_ data: Data) -> String {
        let text = data.prefix(500).map { (0x20..<0x7F).contains($0) ? Character(Unicode.Scalar($0)) : "." }
        return String(text).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
}

/// What a virtual printer's stripe encoder still holds. It belongs to the printer, whoever is connected, for as long as it's on. Only which
/// tracks there's something for is remembered, never what.
public final class VirtualEncoder: @unchecked Sendable {
    private let lock = NSLock()
    private var tracks: Set<StripeTrack> = []

    public init() {}

    public var held: Set<StripeTrack> { lock.withLock { tracks } }

    /// Takes the place of what it held for these tracks; false for one that was sent with nothing in it.
    func take(_ sent: [StripeTrack: Bool]) {
        lock.withLock { for (track, hasText) in sent { if hasText { tracks.insert(track) } else { tracks.remove(track) } } }
    }
}

/// Something short a printer is sent that isn't a job.
struct VirtualRequest: Hashable, Sendable {
    /// Its words, without the marks around them.
    var words: String
    var length: Int
    var isQuestion: Bool
}

/// What a virtual printer knows of its language besides jobs. Only as much as it takes to answer: the drivers know the rest.
extension DirectLanguage {
    /// No question or command is longer.
    private static var longestRequest: Int { 300 }

    /// How many bytes at the start can't begin anything, and whether they're more than the padding that's sent between jobs.
    func junk(before data: Data) -> (count: Int, isOdd: Bool) {
        let xml = Data("<?xml".utf8)
        let end = data.indices.first { place in
            switch data[place] {
            case 0x05, 0x01: self == .magicard
            // The newer Magicards' jobs. The rest of the word may still be on its way.
            case xml[0]: self == .magicard && xml.starts(with: data[place...].prefix(xml.count))
            case 0x1B: self == .evolis
            default: false
            }
        } ?? data.endIndex
        let junk = data[..<end]
        return (junk.count, !junk.allSatisfy { [0x00, 0x03, 0x0A, 0x0D, 0x20].contains($0) })
    }

    /// The question or command that all of has come at the start; nil when it's a job, or there's more to come.
    func request(in data: Data) -> VirtualRequest? {
        let start = data.prefix(Self.longestRequest)
        switch self {
        case .magicard:
            // Guard bytes or none, a mark, words between commas, and two marks at the end.
            guard let mark = start.firstIndex(where: { $0 != 0x05 }), start[mark] == 0x01 else { return nil }
            let rest = start[(mark + 1)...], words = rest.first == 0x2C ? rest.dropFirst() : rest
            let isQuestion = words.starts(with: Data("REQ,".utf8))
            guard isQuestion || words.starts(with: Data("EJT,".utf8)), let end = words.firstIndex(of: 0x1C), end + 1 < start.endIndex else { return nil }
            return VirtualRequest(words: VirtualPrinter.readable(words[words.startIndex..<end]), length: end + (start[end + 1] == 0x03 ? 2 : 1) - data.startIndex, isQuestion: isQuestion)
        case .evolis:
            var said: [String] = [], place = start.startIndex
            while place < start.endIndex, start[place] == 0x1B, let end = start[place...].firstIndex(of: 0x0D) {
                let text = VirtualPrinter.readable(start[(place + 1)..<end]), word = text.prefix { $0 != ";" }
                said.append(text)
                place = end + 1
                // How cards are fed can be said before one is taken to a station. It's also how a job begins.
                if word.first == "P" { continue }
                // Reading commands start with R.
                if word.first == "R" { return said.count == 1 ? VirtualRequest(words: text, length: place - data.startIndex, isQuestion: true) : nil }
                // The ones that move a card by themselves start with S or M, and aren't any that a job goes on with. One with nothing before
                // its end puts out the card.
                guard word.first == "S" || word.first == "M", !["Ss", "Sr", "Sv", "Sc", "Si", "Smw", "Smr", "Mr"].contains(word) else { return nil }
                return VirtualRequest(words: said.joined(separator: " "), length: place - data.startIndex, isQuestion: false)
            }
            return nil
        }
    }

    /// What a printer of this kind says; nil when nobody has written down what it would.
    func answer(to question: String, when condition: VirtualPrinter.Condition, ending: VirtualPrinter.Ending = .line) -> Data? {
        switch self {
        case .magicard:
            return question.hasPrefix("REQ,INF") ? Self.magicardReport(condition) : nil
        case .evolis:
            let said: String = switch question {
            case "Rfv": "1.0"
            case "Rr": "ymcko"
            // The mark at the end of a color ribbon.
            case "Rcr": condition == .ribbonOut ? "ERR" : "OK"
            case "Rco;l": condition == .ribbonOut ? "0" : "100"
            case _ where question.hasPrefix("Rlr"): Self.evolisReply(condition)
            // What it says to a question it doesn't know isn't written down.
            default: "ERR"
            }
            // A mark with a letter is whole by itself.
            if said.hasPrefix("\u{15}") { return Data(said.utf8) }
            let end = switch ending {
            case .line: "\r"
            case .zero: "\0"
            case .bare: said == "OK" ? "" : "\r"
            }
            return Data((said + end).utf8)
        }
    }

    /// The Enduro and Rio Pro families' answer, in the order the maker's own filter reads it (`MagicardAnswer`).
    ///
    /// Nobody has written down what its error numbers mean, nor that there's one for being busy. So every condition that stops a printer has
    /// a made-up number here: whoever asks can tell that something's wrong, and not what, as with a real one.
    private static func magicardReport(_ condition: VirtualPrinter.Condition) -> Data {
        var values = [String](repeating: "0", count: 35)
        values[1] = "Virtual"
        // The middle, where most print heads are.
        values[16] = "50"
        values[6] = "1.0"
        if ![.ready, .busy, .silent].contains(condition) { values[19] = String(1 + (VirtualPrinter.Condition.allCases.firstIndex(of: condition) ?? 0)) }
        // The cards the ribbon had, those it has printed, and which ribbon it is.
        (values[22], values[23], values[24]) = ("300", condition == .ribbonOut ? "300" : "100", "LC1")
        return Data([0x01]) + Data(("STA$$" + values.joined(separator: ",") + ",").utf8) + Data([0x03])
    }

    /// How an Evolis says its last command went: the texts and the marks with a letter that its guide has, as far as it has any. "BUSY",
    /// "ERR HEAD" and a used-up ribbon stopping nothing by itself are made up.
    private static func evolisReply(_ condition: VirtualPrinter.Condition) -> String {
        switch condition {
        case .ready, .silent, .ribbonOut: "OK"
        case .busy: "BUSY"
        case .noCards: "NO CARD"
        case .cardStuck: "ERR CARD"
        case .stripeNotWritten: "ERR_MAGN"
        case .coverOpen: "\u{15}C"
        case .noRibbon: "\u{15}R"
        case .tooHot: "ERR HEAD"
        }
    }
}

/// A wire with a virtual printer at the other end, in the same process.
public final class VirtualWire: PrinterWire, @unchecked Sendable {
    public let hearsAnswers: Bool
    public let pieceSize = 1 << 16
    private let lock = NSLock()
    private var printer: VirtualPrinter
    private let told: (@Sendable (VirtualPrinter.Event) -> Void)?
    private var said: [Data] = []
    private var listener: CheckedContinuation<Data?, Never>?
    private var isGone = false

    /// `told` hears of everything the printer makes of what it's sent.
    public init(_ printer: VirtualPrinter, hearsAnswers: Bool = true, told: (@Sendable (VirtualPrinter.Event) -> Void)? = nil) {
        self.printer = printer
        self.hearsAnswers = hearsAnswers
        self.told = told
    }

    public func write(_ piece: Data) async throws { try work { $0.take(piece) } }
    public func drain() async throws { try work { $0.pause() } }

    /// How the printer says it is from now on.
    public func change(to condition: VirtualPrinter.Condition) { lock.withLock { printer.condition = condition } }

    private func work(_ body: (inout VirtualPrinter) -> (events: [VirtualPrinter.Event], answer: Data)) throws {
        let (events, answer, listener) = try lock.withLock { () -> ([VirtualPrinter.Event], Data, CheckedContinuation<Data?, Never>?) in
            guard !isGone else { throw DirectError.cutOff }
            let (events, answer) = body(&printer)
            guard hearsAnswers, !answer.isEmpty else { return (events, answer, nil) }
            guard let waiting = self.listener else {
                said.append(answer)
                return (events, answer, nil)
            }
            self.listener = nil
            return (events, answer, waiting)
        }
        events.forEach { told?($0) }
        listener?.resume(returning: answer)
    }

    public func read() async throws -> Data? {
        await withCheckedContinuation { listener in
            let now: Data?? = lock.withLock {
                if !said.isEmpty { return .some(said.removeFirst()) }
                if isGone { return .some(nil) }
                self.listener = listener
                return nil
            }
            if let now { listener.resume(returning: now) }
        }
    }

    public func isThere() async -> Bool { lock.withLock { !isGone } }

    public func letGo() async {
        let (events, listener) = lock.withLock { () -> ([VirtualPrinter.Event], CheckedContinuation<Data?, Never>?) in
            guard !isGone else { return ([], nil) }
            isGone = true
            defer { self.listener = nil }
            return (printer.end(), self.listener)
        }
        events.forEach { told?($0) }
        listener?.resume(returning: nil)
    }
}
