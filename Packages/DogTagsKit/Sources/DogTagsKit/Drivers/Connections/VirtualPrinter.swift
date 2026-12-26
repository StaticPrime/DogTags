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

    public enum Event: Hashable, Sendable {
        /// A job, and how many bytes it was.
        case job(JobReading, bytes: Int)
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
    private let read: Reader
    private var waiting = Data()
    /// How much had come when a job was last looked for in it: looking after every byte would take for ever.
    private var looked = 0

    /// `read` is for tests, with a reader of their own.
    public init(_ language: DirectLanguage, condition: Condition = .ready, read: Reader? = nil) {
        self.language = language
        self.condition = condition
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
                let reply = condition == .silent ? nil : language.answer(to: request.words, when: condition)
                answer += reply ?? Data()
                events.append(.question(request.words, answer: reply.map(Self.readable)))
                continue
            }
            // A tenth more has to have come since the last look.
            guard isPause ? waiting.count > looked : waiting.count >= looked + looked / 10 + 4096 || looked == 0 else { break }
            guard let (job, length) = read(waiting) else {
                looked = waiting.count
                if waiting.count > Self.largestJob {
                    events.append(.dropped(waiting.count))
                    drop(waiting.count)
                }
                break
            }
            let taken = min(max(length, 1), waiting.count)
            events.append(.job(job, bytes: taken))
            drop(taken)
        }
        return (events, answer)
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
        let end = data.firstIndex { byte in
            switch self {
            case .magicard: byte == 0x05 || byte == 0x01
            case .evolis: byte == 0x1B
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
            // Guard bytes, a mark, words between commas, and two marks at the end.
            guard let mark = start.firstIndex(where: { $0 != 0x05 }), start[mark] == 0x01 else { return nil }
            let rest = start[(mark + 1)...], words = rest.first == 0x2C ? rest.dropFirst() : rest
            let isRequest = words.starts(with: Data("REQ,".utf8)), isList = ["QPR", "SNR"].contains { words.starts(with: Data($0.utf8)) }
            guard isRequest || isList, let end = words.firstIndex(of: 0x1C), end + 1 < start.endIndex else { return nil }
            let text = VirtualPrinter.readable(words[words.startIndex..<end])
            let isQuestion = isList || ["REQ,STA", "REQ,INF"].contains { text.hasPrefix($0) }
            return VirtualRequest(words: text, length: end + (start[end + 1] == 0x03 ? 2 : 1) - data.startIndex, isQuestion: isQuestion)
        case .evolis:
            guard start.first == 0x1B, let end = start.firstIndex(of: 0x0D) else { return nil }
            let text = VirtualPrinter.readable(start[(start.startIndex + 1)..<end]), word = text.prefix { $0 != ";" }
            // Reading commands start with R. The ones that move a card by themselves start with S or M, and aren't any of a job's.
            let isQuestion = word.first == "R"
            guard isQuestion || ((word.first == "S" || word.first == "M") && !["Ss", "Se", "Sr", "Sv", "Sc", "Smw", "Smr", "Mr"].contains(word)) else { return nil }
            return VirtualRequest(words: text, length: end + 1 - data.startIndex, isQuestion: isQuestion)
        }
    }

    /// What a printer of this kind says; nil when nobody has written down what it would.
    func answer(to question: String, when condition: VirtualPrinter.Condition) -> Data? {
        switch self {
        case .magicard:
            if question.hasPrefix("REQ,INF") { return Self.magicardReport(condition) }
            guard question.hasPrefix("REQ,STA,") else { return question.hasPrefix("QPR") || question.hasPrefix("SNR") ? Data("END".utf8) : nil }
            let key = question.dropFirst(8).prefix(3)
            let value = ["MSR": "VIRTUAL1", "PSR": "VIRTUAL1", "BSR": "VIRTUAL1", "VRS": "1.0", "MDL": "0", "DFR": "200", "TCQ": "0", "TCN": "0", "CCQ": "0"][key] ?? "0"
            return Data([0x01]) + Data("STA,\(key)\(value),".utf8) + Data([0x03])
        case .evolis:
            let said: String = switch question {
            case "Rfv": "1.0"
            case "Rtp": "Virtual"
            case "Rsn", "Rkn": "0000000000"
            case "Rr": "ymcko"
            case "Rco;l", "Rco;I": condition == .ribbonOut ? "0" : "100"
            case _ where question.hasPrefix("Rco;"): "0"
            default: Self.evolisReply(condition)
            }
            return Data((said + "\r").utf8)
        }
    }

    /// The long report, in the order the maker's own filter reads it: thirty-five values, with what's wrong in the twentieth.
    private static func magicardReport(_ condition: VirtualPrinter.Condition) -> Data {
        var values = [String](repeating: "0", count: 35)
        values[1] = "Virtual"
        for index in 3...5 { values[index] = "VIRTUAL1" }
        values[6] = "1.0"
        values[19] = switch condition {
        case .ready, .busy, .silent: "0"
        case .noCards: "1025"
        case .cardStuck: "1026"
        case .stripeNotWritten: "1037"
        case .coverOpen: "1038"
        case .ribbonOut: "1042"
        case .noRibbon: "1046"
        case .tooHot: "9001"
        }
        values[21] = "0"
        values[22] = "300"
        values[23] = condition == .ribbonOut ? "300" : "100"
        values[24] = "LC1"
        return Data([0x01]) + Data(("STA$$" + values.joined(separator: ",") + ",").utf8) + Data([0x03])
    }

    private static func evolisReply(_ condition: VirtualPrinter.Condition) -> String {
        switch condition {
        case .ready, .silent: "OK"
        case .busy: "BUSY"
        case .noCards: "NO CARD"
        case .cardStuck: "ERR CARD"
        case .coverOpen: "ERR COVER"
        case .ribbonOut: "ERR RIBBON END"
        case .noRibbon: "ERR RIBBON"
        case .stripeNotWritten: "ERR MAGNETIC"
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
