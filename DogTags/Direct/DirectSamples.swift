#if DEBUG
import AppKit
import DogTagsKit

/// Invented printers for Print Directly's check and pictures, by a maker that doesn't exist, spoken to in a language of their own: a driver
/// that writes it, a reader that says what a printer would make of it, and printers that answer, run out of cards and get stuck when they're
/// told to. Nothing here depends on what the real drivers send.
enum DirectSamples {
    static let ribbons = [
        DriverChoice(id: "ymcko", title: "Color, black and clear coat (YMCKO)", front: [.color, .resinBlack, .overlay], back: [.color, .resinBlack, .overlay]),
        DriverChoice(id: "ymcko-k", title: "Color, with a black back (YMCKOK)", front: [.color, .resinBlack, .overlay], back: [.resinBlack]),
        DriverChoice(id: "k", title: "Black (K)", front: [.resinBlack], back: [.resinBlack]),
    ]

    private static func driver(_ language: DirectLanguage) -> PrinterDriver {
        func coats(_ role: SettingRole) -> DriverSetting {
            DriverSetting(role: role, keyword: role.rawValue, choices: [DriverChoice(id: "all", title: "Whole card", bare: []),
                                                                      DriverChoice(id: "stripe", title: "All but the magnetic stripe", bare: [.magneticStripe]),
                                                                      DriverChoice(id: "none", title: "None", bare: [.everything])])
        }
        return PrinterDriver(id: language.rawValue, name: "DogTags", settings: [
            DriverSetting(role: .ribbon, keyword: "ribbon", choices: ribbons),
            DriverSetting(role: .black, keyword: "black", choices: [DriverChoice(id: "over", title: "Resin over color", black: .resinOverColor), DriverChoice(id: "only", title: "Resin only", black: .resinOnly)]),
            coats(.frontCoat), coats(.backCoat),
        ], language: language)
    }

    /// One that prints a side at a time and takes a picture for its clear coat, one that turns cards over, one that's sold both ways and has
    /// no say in its clear coat, and one that only takes a small card. They have few dots, so a thousand cards are quick.
    static let maker: PrinterMaker = {
        func model(_ name: String, _ language: DirectLanguage = .evolis, sides: Int = 1, varies: Bool = false, dots: Double = 100, stripe: Bool = true) -> PrinterModel {
            PrinterModel(id: name.lowercased().replacingOccurrences(of: " ", with: "-"), name: name, matches: [name], dotsPerInch: dots, sides: sides, sidesVary: varies,
                         direct: DirectSupport(driver: language.rawValue, writesStripe: stripe))
        }
        return PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], usbVendors: [0xFFF0], models: [
            model("Heron 1"), model("Heron 2 Duo", sides: 2), model("Egret 3", .magicard, varies: true, stripe: false), model("Wren Mini", stripe: false), model("Heron 9 Fine", sides: 2, dots: 300),
        ], direct: [driver(.evolis), driver(.magicard)])
    }()

    static let catalog = PrinterCatalog(makers: [maker])

    static func profile(_ name: String) -> PrinterProfile { PrinterProfile.direct(maker.models.first { $0.name == name }!, of: maker)! }

    static func printer(_ name: String, called title: String? = nil, _ way: DirectPrinter.Way = .usb(7)) -> DirectPrinter {
        DirectPrinter(id: "acme:\(title ?? name)", name: title ?? "Acme \(name)", profile: profile(name), way: way)
    }

    /// Puts all this in place of the Mac's own printers, everywhere anything could look for one, until `end()`. With `drivers`, the
    /// catalog and the drivers are DogTags' real ones, and only the printers are invented.
    static func begin(_ finder: HeronFinder, drivers: Bool = false) {
        DirectReach.standIn = finder
        DirectReach.forgetCards()
        DirectReach.catalogStandIn = drivers ? nil : catalog
        DirectReach.driverStandIn = drivers ? nil : { HeronDriver(profile: $0) }
        DirectPrinters.standIn = (printers: finder.printers, connect: { try await finder.connect(to: $0) })
    }

    static func end() {
        DirectReach.standIn = nil
        DirectReach.catalogStandIn = nil
        DirectReach.driverStandIn = nil
        // `DirectPrinters.standIn` stays, with nothing in it: what comes after is still a check.
        DirectPrinters.standIn = (printers: [], connect: { _ in throw DirectError.notReached("") })
    }

    /// The badge most of it prints: two sides, a number on the magnetic stripe, black words, and a clear coat mark on the front. Its
    /// background runs far enough past the card to get into every corner of a printer's dots.
    static func badge(people: Int, spoiled: Bool = false) -> BadgeDesign {
        var design = PrintBench.design(people: people, spoiled: spoiled)
        design.margins.bleed = 2.5
        design.stripe = MagneticStripe(track1: "Card {Number}", track2: "{Number}")
        design.back?.zones = [Zone(kind: .magneticStripe)]
        design.front.layers.append(Layer(name: "Black", content: .text(TextContent(string: "{Number}", font: .bold.withSize(16), color: .black)),
                                         placement: Placement(x: 12, y: 38, width: 40, height: 9), channel: .resinBlack))
        design.front.layers.append(Layer(name: "Mark", content: .shape(ShapeContent(kind: .ellipse, fill: .solid(.black))),
                                         placement: Placement(x: 62, y: 30, width: 16, height: 16), channel: .overlayMask))
        return design
    }
}

/// What a Heron is sent: a line that says what comes, and then every panel's ink, a byte a dot.
nonisolated struct HeronDriver: DirectDriver {
    let profile: PrinterProfile

    /// The line a job starts with.
    struct Header: Codable {
        struct Side: Codable {
            var side: String, width: Int, height: Int
            /// "y", "m", "c", "k" and "o", in the order they follow.
            var panels: String
        }

        var sides: [Side] = []
        var tracks: [String: String] = [:]
        var copies = 1
        var choices: [String: String] = [:]
        var setup: [String: String] = [:]
    }

    static let start = Data("HERON ".utf8), question = Data("HOW ARE YOU?\n".utf8), out = Data("OUT\n".utf8)

    func raster(for card: CGSize) throws -> CardRaster {
        guard max(card.width, card.height) <= (profile.match?.model?.name == "Wren Mini" ? 60 : 87) else { throw DirectError.cardSize }
        return CardRaster(card: card, dotsPerInch: profile.match?.model?.dotsPerInch ?? 300)
    }

    func job(for card: DirectCard, choices: PrinterChoices) throws -> Data {
        // A mark that's fine on track 1, and that a Heron needs for itself.
        if card.stripe?.track1.contains("!") == true { throw DirectError.stripe(.characterNotAllowed("!", .one)) }
        var header = Header(), ink = Data()
        for (side, panels) in [("front", card.front), ("back", card.back)] {
            guard let panels, let dyes = PanelDots.dyes(of: panels.color) else { continue }
            let parts = [("y", dyes.yellow), ("m", dyes.magenta), ("c", dyes.cyan)] + [("k", Panel.resinBlack), ("o", .overlay)].compactMap { name, panel in
                panels.others[panel].flatMap(PanelDots.init).map { (name, $0) }
            }
            header.sides.append(.init(side: side, width: dyes.yellow.width, height: dyes.yellow.height, panels: parts.map(\.0).joined()))
            for (_, dots) in parts { ink.append(contentsOf: dots.values) }
        }
        guard !header.sides.isEmpty else { throw DirectError.nothingToPrint }
        for track in StripeTrack.allCases { if let text = card.stripe?[track], !text.isEmpty { header.tracks["\(track.rawValue)"] = text } }
        (header.copies, header.setup) = (card.copies, card.setup)
        header.choices = Dictionary(uniqueKeysWithValues: choices.values.map { ($0.key.rawValue, $0.value) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Self.start + (try encoder.encode(header)) + Data("\n".utf8) + ink
    }

    var questions: [Data] { [Self.question] }
    func isWhole(_ answer: Data) -> Bool { answer.last == 0x0A }

    /// "stopped cards,cover|Color ribbon|12|1.4|7": how it is, its ribbon, the cards left on it, its version, and where its head sits.
    func status(from answers: [Data?]) -> DirectStatus {
        guard let answer = answers.first ?? nil else { return DirectStatus() }
        let parts = String(decoding: answer.prefix(500), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|"), words = parts[0].split(separator: " ")
        let state: DirectStatus.State = switch words.first {
        case "ready": .ready
        case "busy": .busy
        case "stopped": .stopped(words.dropFirst().joined(separator: " ").split(separator: ",").map { Self.problems[String($0)] ?? .other(String($0)) })
        default: .unknown
        }
        return DirectStatus(state, ribbon: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil, cardsLeft: parts.count > 2 ? Int(parts[2]) : nil, firmware: parts.count > 3 ? parts[3] : nil, setup: parts.count > 4 ? ["head": parts[4]] : [:])
    }

    static let problems: [String: DirectProblem] = ["cards": .noCards, "cover": .coverOpen, "jam": .cardStuck, "ribbon": .ribbonOut, "noribbon": .ribbonMissing, "wrong": .wrongRibbon,
                                                    "stripe": .stripeNotWritten, "hot": .headTooHot]

    func takingCard(to station: ChipStation) -> Data? { nil }
    /// Nobody knows how an Egret is told to.
    var ejecting: Data? { profile.match?.model?.name == "Egret 3" ? nil : Self.out }

    /// What a printer would make of a job, from its bytes alone.
    static func read(_ job: Data) -> JobReading? {
        let job = Data(job)
        guard job.starts(with: start), let end = job.firstIndex(of: 0x0A), let header = try? JSONDecoder().decode(Header.self, from: job[start.count..<end]) else { return nil }
        var reading = JobReading(), place = end + 1
        for part in header.sides {
            var side = JobReading.Side(part.side == "back" ? .back : .front)
            for panel in part.panels {
                let size = part.width * part.height
                guard place + size <= job.count, let dots = PanelDots(width: part.width, height: part.height, values: Array(job[place..<place + size])) else { return nil }
                switch panel {
                case "y": side.yellow = dots
                case "m": side.magenta = dots
                case "c": side.cyan = dots
                case "k": side.resinBlack = dots
                default: side.overlay = dots
                }
                place += size
            }
            reading.sides.append(side)
        }
        if place != job.count { reading.problems.append("\(job.count - place) bytes too many") }
        for track in StripeTrack.allCases { reading.tracks[track] = header.tracks["\(track.rawValue)"] }
        reading.copies = header.copies
        reading.commands = header.choices.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" } + header.setup.map { "setup \($0.key)=\($0.value)" }
        return reading
    }
}

/// How a stand-in for a real maker's printer is spoken to, in place of a Heron's language: what it says to its driver's questions, and what
/// its jobs are read as.
nonisolated struct RealTongue: Sendable {
    var answers: [Data: Data]
    var ejecting: Data?
    var language: DirectLanguage

    func read(_ job: Data) -> JobReading? {
        guard let (read, length) = JobReading.read(job, as: language) else { return nil }
        var reading = read
        if length != job.count { reading.problems.append("\(job.count - length) bytes too many") }
        return reading
    }
}

/// An invented printer. It takes jobs and answers questions from any thread, and does what a check tells it to.
nonisolated final class HeronPrinter: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [JobReading] = [], count = 0, sizes = 0, opened = 0, closed = 0, connected = 0, asked = 0
    private var isHoldingCard = false, emptied = 0, onAnother = 0
    private var state = "ready|Color ribbon (YMCKO)|120|1.4", script: [String] = []

    /// How it is when it's asked, or for each of the next questions.
    var answer: String {
        get { lock.withLock { state } }
        set { lock.withLock { state = newValue } }
    }
    func willAnswer(_ answers: [String]) { lock.withLock { script = answers } }

    /// What a check changes. They're set before a print and read by it.
    var tongue: RealTongue?
    var hears = true
    /// Whether it answers at all.
    var isMute = false
    /// Whether it can be reached.
    var isGone = false
    /// Whether it stops taking anything, after some of a card.
    var isStuck = false
    /// Whether it has all of a card by the time it's called off, and prints it.
    var finishesAnyway = false
    /// Why the card with this number, counting from 1, goes wrong halfway.
    var fails: (card: Int, error: DirectError)?
    /// Whether what it's sent is kept, and read. A thousand cards would fill the memory.
    var keepsJobs = true
    /// How long it takes over a card.
    var pace = Duration.zero
    /// Called as each card has come, with how many have.
    var cardCame: (@Sendable (Int) -> Void)?

    var jobs: [JobReading] { lock.withLock { kept } }
    var jobCount: Int { lock.withLock { count } }
    var bytes: Int { lock.withLock { sizes } }
    /// How many have hold of it now, and the most there have ever been at once.
    var connections: (now: Int, most: Int, ever: Int) { lock.withLock { (opened - closed, connected, opened) } }
    var questions: Int { lock.withLock { asked } }

    /// Whether a card that didn't come out is inside. The next prints on it, unless it's put out first.
    var holdsCard: Bool {
        get { lock.withLock { isHoldingCard } }
        set { lock.withLock { isHoldingCard = newValue } }
    }
    /// How many times it was told to put out a card, and how many cards printed on one that was still inside.
    var timesEmptied: Int { lock.withLock { emptied } }
    var cardsOnOthers: Int { lock.withLock { onAnother } }

    func forget() {
        lock.withLock { emptied = 0 }
        lock.withLock { (kept, count, sizes, script, connected, asked, opened, closed) = ([], 0, 0, [], 0, 0, opened - closed, 0) }
    }

    func open() throws -> any DirectConnection {
        if isGone { throw DirectError.notReached("Nothing answers there. Check that the printer is turned on and its cable is in.") }
        lock.withLock {
            opened += 1
            connected = max(connected, opened - closed)
        }
        return Connection(printer: self)
    }

    fileprivate func say(_ answer: Data) -> Data {
        lock.withLock { asked += 1 }
        return answer
    }

    fileprivate func ask() -> Data {
        lock.withLock {
            asked += 1
            let answer = (script.isEmpty ? nil : script.removeFirst()) ?? state
            // What stops it in the middle of a card leaves that inside.
            if count > 0, answer.hasPrefix("stopped"), !answer.hasPrefix("stopped cards"), !answer.hasPrefix("stopped hot") { isHoldingCard = true }
            return Data(answer.utf8) + Data("\n".utf8)
        }
    }

    fileprivate func putOut() { lock.withLock { (isHoldingCard, emptied) = (false, emptied + 1) } }

    fileprivate func take(_ job: Data) {
        let reading = keepsJobs ? (tongue.map { $0.read(job) } ?? HeronDriver.read(job)) ?? { var bad = JobReading(); bad.problems = ["can't be read"]; return bad }() : nil
        let number = lock.withLock {
            count += 1
            if isHoldingCard { (onAnother, isHoldingCard) = (onAnother + 1, false) }
            sizes += job.count
            if let reading { kept.append(reading) }
            return count
        }
        cardCame?(number)
    }

    fileprivate func letGo() { lock.withLock { closed += 1 } }

    private final class Connection: DirectConnection, @unchecked Sendable {
        let printer: HeronPrinter
        private let lock = NSLock()
        private var answers = Data(), isClosed = false

        init(printer: HeronPrinter) { self.printer = printer }

        var hearsAnswers: Bool { printer.hears }

        func send(_ data: Data, sent: (@Sendable (Int) -> Void)?) async throws {
            guard !lock.withLock({ isClosed }), !printer.isGone else { throw DirectError.cutOff }
            if let answer = printer.tongue?.answers[data] {
                if !printer.isMute { lock.withLock { answers += printer.say(answer) } }
                return
            }
            if data == HeronDriver.question {
                if !printer.isMute { lock.withLock { answers += printer.ask() } }
                return
            }
            if data == HeronDriver.out || data == printer.tongue?.ejecting { return printer.putOut() }
            sent?(data.count / 2)
            do {
                while printer.isStuck { try await Task.sleep(for: .milliseconds(5)) }
            } catch {
                if printer.finishesAnyway { return printer.take(data) }
                printer.holdsCard = true
                throw error
            }
            if let fails = printer.fails, fails.card == printer.jobCount + 1 {
                printer.holdsCard = true
                throw fails.error
            }
            if printer.pace > .zero { try await Task.sleep(for: printer.pace) }
            printer.take(data)
            sent?(data.count)
        }

        func hear(within patience: Duration) async throws -> Data {
            if printer.isGone { throw DirectError.cutOff }
            let heard = lock.withLock {
                defer { answers = Data() }
                return answers
            }
            if heard.isEmpty, patience > .zero { try await Task.sleep(for: min(patience, .milliseconds(5))) }
            return heard
        }

        func close() async {
            let isFirst = lock.withLock {
                defer { isClosed = true }
                return !isClosed
            }
            if isFirst { printer.letGo() }
        }
    }
}

/// Finds invented printers, and the way to them.
@Observable
final class HeronFinder: DirectPrinterFinding {
    var printers: [DirectPrinter]
    var isLooking = false
    var looksOnNetwork = false
    var networkTrouble: String?
    /// How many are looking now, and what was asked of it.
    private(set) var lookers = 0
    private(set) var removed: [String] = []
    @ObservationIgnored let printer = HeronPrinter()

    init(_ printers: [DirectPrinter] = []) { self.printers = printers }

    func look() { lookers += 1 }
    func stop() { lookers -= 1 }

    func add(address: String, model: PrinterModel, of maker: PrinterMaker) throws -> DirectPrinter {
        guard !address.contains(" "), address.contains(".") else { throw DirectError.notReached("“\(address)” isn’t a network address. Type one like 192.168.1.40.") }
        let added = DirectPrinter(id: "net:\(address)", name: maker.title(of: model), profile: PrinterProfile.direct(model, of: maker)!, way: .address(address, port: 9100))
        printers.append(added)
        return added
    }

    func remove(_ printer: DirectPrinter) {
        removed.append(printer.id)
        printers.removeAll { $0.id == printer.id }
    }

    func connect(to printer: DirectPrinter) async throws -> any DirectConnection { try self.printer.open() }
}
#endif
