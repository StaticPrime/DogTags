import CoreGraphics
import Foundation

/// Speaks to Evolis printers, in the commands their maker's programming guide documents (A5013, revisions D2 and E).
///
/// A card is a sequence: the ribbon and how it's fed come first, then, between `Ss` and `Se`, what's written to its stripe and a bitmap
/// for each of the ribbon's panels, in the ribbon's order. `Se` puts the card out. Where the guide says two things, this does what
/// jobs known to have printed do, or what can't cost more than a card:
///
/// - **Bitmaps** go as they are (`Db`). The guide gives the packed ones (`Dbc`) two different forms.
/// - **How the card lies:** 1016 lines of 648 dots. The first line is a landscape card's left edge, from the bottom up, as the
///   maker's own driver sends it.
/// - **The stripe:** the printer adds each track's marks and check character itself (`Pmtc` sets which), so it's sent only the text.
///   A track's own format has its density, so `Pmd`, which doesn't say for which track it is, is left alone.
/// - **Copies** of one side are asked for with `Sc`, from the bitmaps the printer still has. It has five, too few to be sure of both
///   sides, so a card with two is sent again.
/// - **The end** is followed by zeros, as in the jobs known to have printed.
///
/// Nothing here changes what a printer keeps after it's switched off.
struct EvolisDriver: DirectDriver {
    let model: PrinterModel
    let use: DirectSupport
    let profile: PrinterProfile
    /// How much of a dye's ink each shade takes.
    var tone = EvolisTone.plain

    /// The guide says that what's written depends on the data sent before, and nothing in it says the printer forgets that between cards.
    var keepsTracks: Bool { true }

    // MARK: Jobs

    func raster(for card: CGSize) throws -> CardRaster {
        // Typed sizes for the same card differ a little.
        let near = 0.5, stock = CardStock.cr80
        guard abs(max(card.width, card.height) - stock.width) <= near, abs(min(card.width, card.height) - stock.height) <= near else {
            throw DirectError.cardSize
        }
        return EvolisSheet.raster(for: card)
    }

    func job(for card: DirectCard, choices: PrinterChoices) throws -> Data {
        let sides = [(SideKind.front, card.front), (.back, card.back)].compactMap { side, panels in panels.map { (side, $0) } }
        guard !sides.isEmpty else { throw DirectError.nothingToPrint }
        // A card printed in two passes comes here a side at a time.
        let turnsOver = sides.count > 1
        guard !turnsOver || profile.printsBothSides(with: choices) else { throw DirectError.wrongDots }
        let tracks = try tracks(of: card.stripe), plan = profile.plan(for: choices, sides: sides.map(\.0)) ?? CardPlan()

        var once = EvolisCommands()
        if let ribbon = profile.choice(.ribbon, in: choices)?.id { set(ribbon, printing: plan, sides: sides.map(\.0), in: &once) }
        if let feeding { once.say("Pmi", feeding) }
        if let stripe = card.stripe, !tracks.isEmpty {
            once.say("Pmc", stripe.coercivity == .high ? "h" : "l")
            for (track, _) in tracks { once.say("Pmt", "\(track.rawValue)", "\(track.rawValue)") }
        }
        once.say("Ss")
        if !tracks.isEmpty {
            for (track, text) in tracks { once.say("Dm", "\(track.rawValue)", text) }
            once.say("Si")
            once.say("Smw")
        }
        for (side, panels) in sides {
            if canTurnCards { once.say(turnsOver && side == .back ? "Sv" : "Sr") }
            let sheet = try EvolisSheet(panels, of: side, isTurnedOver: turnsOver && side == .back, plan: plan, tone: tone)
            for (panel, levels, dots) in sheet.bitmaps { once.download(panel, levels: levels, dots) }
        }
        once.say("Se")

        let copies = max(card.copies, 1)
        var job = once
        if turnsOver {
            job.repeatAll(times: copies)
        } else {
            for _ in 1..<copies { job.say("Sc") }
        }
        job.pad()
        return job.data
    }

    func barePlaces(on side: SideKind, of card: CGSize, choices: PrinterChoices, printedWith sides: [SideKind]) -> [CGRect]? {
        guard let raster = try? raster(for: card), let plan = profile.plan(for: choices, sides: sides) else { return nil }
        let orientation: Orientation = card.width >= card.height ? .landscape : .portrait
        return plan.gaps(on: side).compactMap { EvolisSheet.frame(of: $0, orientation: orientation, side: side).map(raster.place(of:)) }
    }

    /// The ribbon that's in, and the usual strength for each panel that prints: whatever printed last may have left another.
    private func set(_ ribbon: String, printing plan: CardPlan, sides: [SideKind], in job: inout EvolisCommands) {
        job.say("Pr", ribbon)
        let panels = sides.reduce(into: Set<Panel>()) { $0.formUnion(plan.panels(on: $1)) }
        var words = panels.contains(.color) ? ["y", "m", "c"] : []
        // The guide has a word for the strength of each one-color ribbon, but none for the black of a color one.
        if panels.contains(.resinBlack), !panels.contains(.color) { words += Self.contrastWord(of: ribbon) }
        if panels.contains(.overlay) { words.append("o") }
        for word in words { job.say("Pc", word, "=", "10") }
    }

    private static func contrastWord(of ribbon: String) -> [String] {
        switch ribbon {
        case "k", "kb", "kw", "kr", "kbl", "kgr", "kgo", "ksi", "ksc": [ribbon]
        case "ko": ["kb"]
        // The guide has none for wax.
        default: []
        }
    }

    /// Whether it's told which side comes next. One that never turns cards over prints without being told.
    private var canTurnCards: Bool { model.sides > 1 || model.sidesVary }

    /// How it's told to feed cards. One that can have a card in it already when it prints, put at a station for its chip or fed to have its
    /// stripe written, only feeds when it has none, or it would take a second. The guide gives the Tattoo no choice, so it isn't told.
    private var feeding: String? {
        if use.dialect == "tattoo" { return nil }
        return use.writesStripe || !use.stations.isEmpty ? "B" : "F"
    }

    /// What's written to each track that isn't left alone, without its marks.
    private func tracks(of stripe: MagneticStripe?) throws -> [(StripeTrack, String)] {
        guard let stripe, !stripe.isEmpty else { return [] }
        guard use.writesStripe else { throw DirectError.noStripe }
        do {
            return try StripeTrack.allCases.filter { !stripe[$0].isEmpty }.map { track in
                _ = try track.marked(stripe[track])
                let text = track.written(stripe[track])
                // It's what stands between a command's parts, and the guide doesn't say that one inside the text is kept.
                if text.contains(";") { throw StripeError.characterNotAllowed(";", track) }
                return (track, text)
            }
        } catch let error as StripeError {
            throw DirectError.stripe(error)
        }
    }

    // MARK: Chips

    func takingCard(to station: ChipStation) -> Data? {
        guard use.stations.contains(station) else { return nil }
        var commands = EvolisCommands()
        commands.say("Pmi", "B")
        commands.say(station == .contact ? "Sis" : "Sic")
        return commands.data
    }

    var ejecting: Data? {
        var commands = EvolisCommands()
        commands.say("Se")
        return commands.data
    }
}

/// Commands as they're sent: a start mark, a word, what it's given with semicolons between, and an end mark.
struct EvolisCommands {
    private(set) var data = Data()

    private static let start: UInt8 = 27, separator: UInt8 = 59, end: UInt8 = 13

    mutating func say(_ words: String...) {
        data.append(Self.start)
        data.append(contentsOf: words.joined(separator: ";").utf8)
        data.append(Self.end)
    }

    /// A panel's bitmap. Its length isn't sent: the printer knows it from the number of levels.
    mutating func download(_ panel: String, levels: Int, _ dots: Data) {
        data.append(Self.start)
        data.append(contentsOf: "Db;\(panel);\(levels)".utf8)
        data.append(Self.separator)
        data.append(dots)
        data.append(Self.end)
    }

    /// Makes it this many times what it is.
    mutating func repeatAll(times: Int) {
        guard times > 1 else { return }
        let once = data
        data.reserveCapacity(once.count * times + Self.padding)
        for _ in 1..<times { data.append(once) }
    }

    private static let padding = 64
    mutating func pad() { data.append(Data(count: Self.padding)) }
}
