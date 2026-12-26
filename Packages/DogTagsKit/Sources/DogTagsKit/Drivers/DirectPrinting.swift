import CoreGraphics
import Foundation

// Printing with DogTags' own drivers: a card is taken apart into what each of the ribbon's panels prints, and sent in the printer's own
// language, with nothing from its maker in between. What the panels print is worked out by `CardComposer.panels`.

/// What a card printer is spoken to in.
public enum DirectLanguage: String, CaseIterable, Codable, Sendable { case magicard, evolis }

/// How DogTags prints to a model by itself.
public struct DirectSupport: Hashable, Codable, Sendable {
    /// The id of its driver among its maker's `direct` ones.
    public var driver: String
    /// Which of the language's variations it speaks, in the driver's own words; nil for the usual one.
    public var dialect: String?
    /// The USB product numbers it's plugged in as. Empty when they aren't known: it's found by its name then.
    public var usbProducts: [Int]
    /// Whether it can have a magnetic stripe encoder that the driver writes with.
    public var writesStripe: Bool
    /// Where in the printer a chip can be written, if it has the part for it.
    public var stations: [ChipStation]
    /// `printed` once somebody has looked at a card that DogTags printed on one. Until then, DogTags says it hasn't been tried.
    public var evidence: PrinterEvidence

    public init(driver: String, dialect: String? = nil, usbProducts: [Int] = [], writesStripe: Bool = false, stations: [ChipStation] = [],
                evidence: PrinterEvidence = .guide) {
        self.driver = driver
        self.dialect = dialect
        self.usbProducts = usbProducts
        self.writesStripe = writesStripe
        self.stations = stations
        self.evidence = evidence
    }
}

/// Where a card is held in a printer while its chip is read and written, by an ordinary card reader inside it.
public enum ChipStation: String, CaseIterable, Codable, Sendable { case contact, contactless }

/// One card to print: what each panel prints on each side, and what's written to its stripe.
public struct DirectCard: Sendable {
    /// Nil for a side that isn't printed.
    public var front: CardPanels?
    public var back: CardPanels?
    /// The tracks as they're to be written, with a person's details in them; nil to leave the stripe alone.
    public var stripe: MagneticStripe?
    public var copies: Int
    /// `DirectStatus.setup` from the printer it goes to, as it was; empty when it hasn't said.
    public var setup: [String: String]

    public init(front: CardPanels? = nil, back: CardPanels? = nil, stripe: MagneticStripe? = nil, copies: Int = 1, setup: [String: String] = [:]) {
        self.front = front
        self.back = back
        self.stripe = stripe
        self.copies = copies
        self.setup = setup
    }
}

/// Makes a printer's jobs and reads its answers. It never talks to a printer itself: `DirectConnection` does.
public protocol DirectDriver: Sendable {
    /// The dots cards are drawn on for the printer, for a card this size in millimeters (turned either way). Panels given to `job` are
    /// all of this size; the driver turns them the way the printer takes them.
    func raster(for card: CGSize) throws -> CardRaster
    /// Everything the printer needs to make a card, to send as it is. The same card and choices give the same bytes.
    func job(for card: DirectCard, choices: PrinterChoices) throws -> Data
    /// The places a side's clear coat is left out of, in millimeters on the side as it's designed, when it prints together with `sides`.
    /// They're where the printer has them for its choices, whether or not the design has its stripe or chip there. Nil when that isn't known.
    func barePlaces(on side: SideKind, of card: CGSize, choices: PrinterChoices, printedWith sides: [SideKind]) -> [CGRect]?

    /// What to ask a printer that can answer, one after another, to know how it is. Only questions: none of them moves or changes anything.
    var questions: [Data] { get }
    /// Whether an answer has all come. Answers arrive in pieces.
    func isWhole(_ answer: Data) -> Bool
    /// How the printer is, from its answer to each of `questions`, nil for one it didn't give. Answers come from outside: they can be anything.
    func status(from answers: [Data?]) -> DirectStatus

    /// Whether the printer may still have the tracks of a magnetic stripe it was sent for an earlier card, and write one again on a card that
    /// leaves it out. One person's stripe would end up on another's card, so cards that don't all write the same tracks don't go to it one
    /// after another (`SharedTracks`), and an earlier print's tracks are asked about (`SentTracks`).
    var keepsTracks: Bool { get }

    /// Moves a card from the feeder to a station, to have its chip written before it prints; nil when the printer can't.
    func takingCard(to station: ChipStation) -> Data?
    /// Puts out a card that's in the printer, unprinted; nil when that isn't known.
    var ejecting: Data? { get }
}

extension DirectDriver {
    public var keepsTracks: Bool { false }
    public func barePlaces(on side: SideKind, of card: CGSize, choices: PrinterChoices, printedWith sides: [SideKind]) -> [CGRect]? { nil }

    /// Why the printer can't be sent a magnetic stripe that's fine by itself: its language can need a mark for its own use that somebody's
    /// details have in them. Nil when it can. It's quick enough to ask for everybody before a print begins, since no card is drawn for it.
    public func refusal(of stripe: MagneticStripe) -> StripeError? {
        guard !stripe.isEmpty, let dot = CardPanels.dot else { return nil }
        do {
            // Stripes are looked at before pictures, and one of a single dot is no picture for any card.
            _ = try job(for: DirectCard(front: dot, stripe: stripe), choices: PrinterChoices())
        } catch let DirectError.stripe(error) {
            return error
        } catch {}
        return nil
    }
}

private extension CardPanels {
    /// One white dot.
    static let dot: CardPanels? = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
        context?.setFillColor(RenderPaint.color(.white))
        context?.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return context?.makeImage().map { CardPanels(color: $0, others: [:]) }
    }()
}

/// How a printer is, as far as it says.
public struct DirectStatus: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case ready, busy
        /// It needs somebody.
        case stopped([DirectProblem])
        /// It answered nothing that could be read, or can't answer the way it's connected.
        case unknown
    }

    public var state: State
    /// The ribbon it says it has, in plain words.
    public var ribbon: String?
    /// How many cards the ribbon has left.
    public var cardsLeft: Int?
    /// What its own program calls itself, for Printer Doctor.
    public var firmware: String?
    /// How this one printer is set up, in its driver's own words, for `DirectCard.setup`: where its print head sits, say, so the picture
    /// isn't printed to one side.
    public var setup: [String: String]

    public init(_ state: State = .unknown, ribbon: String? = nil, cardsLeft: Int? = nil, firmware: String? = nil, setup: [String: String] = [:]) {
        self.state = state
        self.ribbon = ribbon
        self.cardsLeft = cardsLeft
        self.firmware = firmware
        self.setup = setup
    }
}

/// Something that stops a printer.
public enum DirectProblem: Hashable, Sendable {
    case noCards, coverOpen, cardStuck, ribbonOut, ribbonMissing, wrongRibbon, stripeNotWritten, headTooHot
    /// What the printer said, when it's something else.
    case other(String)

    /// What's wrong and what to do, for the screen.
    public var words: String {
        switch self {
        case .noCards: "The printer is out of cards. Put some in its feeder."
        case .coverOpen: "The printer’s cover is open. Close it to go on."
        case .cardStuck: "A card is stuck in the printer. Open it and take the card out."
        case .ribbonOut: "The ribbon is used up. Put in a new one."
        case .ribbonMissing: "The printer has no ribbon in it, or it isn’t in place."
        case .wrongRibbon: "The ribbon in the printer isn’t the one chosen here."
        case .stripeNotWritten: "The magnetic stripe couldn’t be written. Check that the card has one, and that it’s the right kind."
        case .headTooHot: "The printer is cooling down. It goes on by itself."
        case let .other(said): "The printer says: \(said)"
        }
    }
}

/// Why a card couldn't be sent.
public enum DirectError: Error, Hashable, Sendable {
    /// The printer takes no cards of this size.
    case cardSize
    /// A side's picture isn't the size the printer needs. It's DogTags' own mistake.
    case wrongDots
    case nothingToPrint
    case stripe(StripeError)
    /// The printer has no encoder DogTags can write a stripe with.
    case noStripe
    /// There's no printer there, or somebody else is using it.
    case notReached(String)
    /// It went away while something was being sent.
    case cutOff
    case noAnswer
}

extension DirectError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .cardSize: "This printer doesn’t take cards of this size."
        case .wrongDots: "The card couldn’t be drawn for this printer."
        case .nothingToPrint: "There’s nothing on this card to print."
        case let .stripe(error): error.localizedDescription
        case .noStripe: "DogTags can’t write a magnetic stripe with this printer."
        case let .notReached(why): why
        case .cutOff: "The printer stopped listening partway through. Look at the card in it before you go on."
        case .noAnswer: "The printer didn’t answer."
        }
    }
}

/// A way to a printer that's open: over USB, the network, or a queue macOS already has for it.
public protocol DirectConnection: Sendable {
    /// Whether anything the printer says comes back this way. A queue only sends.
    var hearsAnswers: Bool { get }
    /// Sends all of it, or throws. `sent` is told how many bytes have gone so far, from any thread. A printer that's full is waited for.
    func send(_ data: Data, sent: (@Sendable (Int) -> Void)?) async throws
    /// What the printer has said since last time, waiting up to `patience` for something; empty when there's nothing.
    func hear(within patience: Duration) async throws -> Data
    /// Asks something and waits for the whole answer; nil when none comes in time, or the printer is too busy to take the question.
    /// There's one below for connections that don't have their own.
    func ask(_ question: Data, within patience: Duration, until isWhole: (Data) -> Bool) async throws -> Data?
    /// Lets go of the printer. Nothing's sent after it.
    func close() async
}

extension DirectConnection {
    /// Asks something and waits two seconds for the whole answer; nil when none comes in time.
    public func ask(_ question: Data, until isWhole: (Data) -> Bool) async throws -> Data? {
        try await ask(question, within: .seconds(2), until: isWhole)
    }

    /// Asks something and waits for the whole answer; nil when none comes in time. No answer is taken past 64 KB.
    public func ask(_ question: Data, within patience: Duration, until isWhole: (Data) -> Bool) async throws -> Data? {
        guard hearsAnswers else { return nil }
        // What was left from before isn't the answer.
        _ = try await hear(within: .zero)
        try await send(question, sent: nil)
        var answer = Data()
        let clock = ContinuousClock(), end = clock.now + patience
        while clock.now < end, answer.count <= 1 << 16 {
            try Task.checkCancellation()
            answer += try await hear(within: min(end - clock.now, .milliseconds(200)))
            if isWhole(answer) { return answer }
        }
        return nil
    }

    /// How the printer is.
    public func status(with driver: any DirectDriver) async throws -> DirectStatus {
        guard hearsAnswers else { return DirectStatus() }
        var answers: [Data?] = []
        for question in driver.questions {
            let answer = try await ask(question, until: driver.isWhole)
            answers.append(answer)
            // One that doesn't answer the first won't answer the rest.
            if answers.count == 1, answer == nil { break }
        }
        return driver.status(from: answers + Array(repeating: nil, count: driver.questions.count - answers.count))
    }
}

extension PrinterProfile {
    /// The printer as DogTags' own driver prints to it, with that driver's settings; nil when there isn't one for the model.
    public static func direct(_ model: PrinterModel, of maker: PrinterMaker) -> PrinterProfile? {
        guard let use = model.direct, let driver = maker.direct.first(where: { $0.id == use.driver }) else { return nil }
        let settings = driver.settings.map { setting in
            Setting(role: setting.role, keyword: setting.keyword, choices: setting.choices, defaultChoice: setting.choices.first?.id)
        }
        return PrinterProfile(name: model.name, match: CatalogMatch(maker: maker, model: model, driver: driver), settings: settings)
    }

    /// DogTags' own driver for it, for a profile made by `direct`; nil for any other.
    public var directDriver: (any DirectDriver)? {
        guard let model = match?.model, let use = model.direct, let language = match?.driver?.language else { return nil }
        return switch language {
        case .magicard: MagicardDriver(model: model, use: use, profile: self)
        case .evolis: EvolisDriver(model: model, use: use, profile: self)
        }
    }
}
