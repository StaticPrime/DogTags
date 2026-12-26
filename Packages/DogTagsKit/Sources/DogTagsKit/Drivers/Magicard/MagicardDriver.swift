import CoreGraphics
import Foundation

/// Speaks to Magicard printers, and to those sold under other names that are the same inside.
///
/// They come in two languages. The Enduro and Rio Pro families take a page of words and then the panels (`MagicardTextJob`); the 100, 300, 360
/// and 600 families take XML and then the panels (`Magicard360Job`). A model's `dialect` in the catalog says which it is. The retransfer
/// printers have a third, which isn't here.
///
/// Nobody has printed a card with it yet.
struct MagicardDriver: DirectDriver {
    enum Dialect: String, CaseIterable { case enduro, rioPro = "rio-pro", xml = "360" }

    let model: PrinterModel
    let use: DirectSupport
    let profile: PrinterProfile

    /// The catalog names every one but the usual, the Enduro's.
    private var dialect: Dialect { use.dialect.flatMap(Dialect.init) ?? .enduro }
    private var pageWidth: Int { dialect == .xml ? Magicard360Job.width : MagicardTextJob.width }
    private var pageHeight: Int { MagicardTextJob.height }

    // MARK: The card's dots

    /// The dots a card lying down is drawn on. A CR80 fills the page, a little past the card's ends.
    private func dots(for stock: CardStock) -> (width: Int, height: Int) { stock.id == CardStock.cr79.id ? (991, 615) : (pageWidth, pageHeight) }

    private var stocks: [CardStock] { [.cr80, .cr79].filter { model.cards.contains($0.id) } }

    func raster(for card: CGSize) throws -> CardRaster {
        let isUpright = card.height > card.width
        let long = max(card.width, card.height), short = min(card.width, card.height)
        guard let stock = stocks.first(where: { abs($0.width - long) < 0.75 && abs($0.height - short) < 0.75 }) else { throw DirectError.cardSize }
        let dots = dots(for: stock), dotsPerInch = 300.0
        let paper = CGSize(width: Double(isUpright ? dots.height : dots.width) * 72 / dotsPerInch, height: Double(isUpright ? dots.width : dots.height) * 72 / dotsPerInch)
        return CardRaster(card: card, paper: paper, dotsPerInch: dotsPerInch)
    }

    // MARK: Jobs

    func job(for card: DirectCard, choices: PrinterChoices) throws -> Data {
        let tracks = try tracks(card.stripe)
        guard card.front != nil || card.back != nil || !tracks.isEmpty else { throw DirectError.nothingToPrint }
        let sides: [SideKind] = [card.front.map { _ in .front }, card.back.map { _ in .back }].compactMap(\.self)
        let plan = profile.plan(for: choices, sides: sides) ?? CardPlan(black: .resinOnly)
        // Whoever asks prints the sides one at a time on a printer that doesn't turn cards.
        let turnsCards = profile.printsBothSides(with: choices)
        guard sides.count < 2 || turnsCards else { throw DirectError.wrongDots }
        let panels = [card.front, card.back].compactMap(\.self)
        let isSmall = try panels.map(isSmall)
        guard Set(isSmall).count < 2 else { throw DirectError.wrongDots }
        let pages = try zip(sides, panels).map { try page($0, $1, plan: plan, choices: choices, turnsCards: turnsCards) }
        let quality = profile.choice(.quality, in: choices)?.id, coercivity = card.stripe?.coercivity ?? .high

        if dialect == .xml {
            var job = Magicard360Job(copies: card.copies, tracks: tracks, coercivity: coercivity, pages: pages)
            job.quality = quality == "best" ? .best : quality == "fast" ? .fast : .normal
            do { return try job.data() } catch { throw DirectError.stripe(error) }
        }
        var job = MagicardTextJob(isRioPro: dialect == .rioPro, copies: card.copies, isSmall: isSmall.first ?? false, tracks: tracks, coercivity: coercivity,
                                  setup: MagicardSetup(card.setup), pages: pages)
        job.speed = quality == "best" ? .best : quality == "fast" ? .fast : .normal
        return job.data()
    }

    /// The tracks with something to write, with their marks.
    private func tracks(_ stripe: MagneticStripe?) throws -> [(track: StripeTrack, text: String)] {
        guard let stripe, !stripe.isEmpty else { return [] }
        guard use.writesStripe else { throw DirectError.noStripe }
        return try StripeTrack.allCases.compactMap { track in
            do {
                let text = try track.marked(stripe[track])
                // Commas are what stands between an Enduro's or a Rio Pro's words. The maker's filter sends one as it is, but nothing says the
                // printer keeps it with the text, and what comes after it could be taken for a word: another number of copies, say.
                if dialect != .xml, text.contains(",") { throw StripeError.characterNotAllowed(",", track) }
                return text.isEmpty ? nil : (track, text)
            } catch let error as StripeError { throw DirectError.stripe(error) }
        }
    }

    /// Whether a side was drawn for a CR79. Throws for one that wasn't drawn for this printer at all.
    private func isSmall(_ panels: CardPanels) throws -> Bool {
        let width = panels.color.width, height = panels.color.height
        guard panels.others.values.allSatisfy({ $0.width == width && $0.height == height }),
              let stock = stocks.first(where: { dots(for: $0) == (max(width, height), min(width, height)) }) else { throw DirectError.wrongDots }
        return stock.id == CardStock.cr79.id
    }

    private func page(_ side: SideKind, _ panels: CardPanels, plan: CardPlan, choices: PrinterChoices, turnsCards: Bool) throws -> MagicardPage {
        // An upright card's top is the end that goes in first, where the chip is. Its back is seen from the other side, once the printer has
        // turned the card over; but turned over by hand, like a page, that end still goes in first.
        let isUpright = panels.color.height > panels.color.width, isTurnedOver = side == .back && turnsCards
        let quarters = isUpright ? isTurnedOver ? 1 : 3 : 0
        let inks = plan.panels(on: side), ribbon = profile.choice(.ribbon, in: choices)?.front.map(Set.init) ?? inks
        var page = MagicardPage(side: isTurnedOver ? .back : .front, hasColor: inks.contains(.color), hasBlack: inks.contains(.resinBlack))
        if page.hasBlack, let panel = panels.others[.resinBlack] {
            guard let black = PanelDots(panel) else { throw DirectError.wrongDots }
            page.black = laidDown(black, quarters: quarters) { $0 >= 128 ? 255 : 0 }
        }
        if page.hasColor {
            guard let dyes = PanelDots.dyes(of: panels.color) else { throw DirectError.wrongDots }
            page.dyes = zip([dyes.yellow, dyes.magenta, dyes.cyan], MagicardColors.standard.tables).map { dye, table in
                laidDown(dye, quarters: quarters) { table[Int($0)] }
            }
            // Resin prints over what's under it, and with nothing under it too, it's as sharp as it gets. The maker's filter leaves some color
            // along the edges on the older printers, and none on the newer ones.
            if plan.black == .resinOnly {
                MagicardTextJob.clearDyes(&page.dyes, under: page.black, width: pageWidth, reach: dialect == .xml ? 0 : 25)
            }
            for index in page.dyes.indices where !page.dyes[index].contains(where: { $0 >= smallestInk }) { page.dyes[index] = [] }
        }
        if !page.black.contains(where: { $0 != 0 }) { page.black = [] }
        if inks.contains(.overlay), ribbon.contains(.overlay), let coat = profile.choice(side == .front ? .frontCoat : .backCoat, in: choices), coat.bare?.contains(.everything) != true {
            // An upright back that was turned over by hand has its stripe at the other long edge.
            page.coat = MagicardCoat(bare: MagicardCoat.Bare(rawValue: coat.id), watermark: watermark(in: choices), isTurned: side == .back && !turnsCards && isUpright)
        }
        return page
    }

    func barePlaces(on side: SideKind, of card: CGSize, choices: PrinterChoices, printedWith sides: [SideKind]) -> [CGRect]? {
        guard let raster = try? raster(for: card) else { return nil }
        guard let bare = profile.choice(side == .front ? .frontCoat : .backCoat, in: choices).flatMap({ MagicardCoat.Bare(rawValue: $0.id) }) else { return [] }
        // As `page` lays it down: turned by quarters, in the page's top right corner.
        let isUpright = card.height > card.width, isTurnedOver = side == .back && profile.printsBothSides(with: choices), isTurned = side == .back && !isTurnedOver && isUpright
        let hole = dialect == .xml ? Magicard360Job.frame(of: bare, isTurned: isTurned) : MagicardTextJob.frame(of: bare, isTurned: isTurned)
        guard isUpright else { return [raster.place(of: hole.offsetBy(dx: Double(raster.width - pageWidth), dy: 0))] }
        let left = Double(pageWidth - raster.height), width = Double(raster.width), height = Double(raster.height)
        let turned = isTurnedOver ? CGRect(x: hole.minY, y: height - hole.maxX + left, width: hole.height, height: hole.width)
            : CGRect(x: width - hole.maxY, y: hole.minX - left, width: hole.height, height: hole.width)
        return [raster.place(of: turned)]
    }

    /// The least ink that isn't none: the older printers take 64 shades.
    private var smallestInk: UInt8 { dialect == .xml ? 1 : 4 }

    /// The watermark's number: one of the maker's patterns, or on the newer printers, a slot that holds one.
    private func watermark(in choices: PrinterChoices) -> Int? {
        guard let id = profile.choice(.watermark, in: choices)?.id else { return nil }
        if dialect == .xml { return id.hasPrefix("slot-") ? Int(id.dropFirst(5)).flatMap { (1...10).contains($0) ? $0 : nil } : nil }
        return MagicardTextJob.patterns[id]
    }

    /// A panel on the printer's page, turned clockwise by quarters so the card lies down, each dot through `ink`. A card that's smaller than
    /// the page is in its top right corner.
    private func laidDown(_ dots: PanelDots, quarters: Int, ink: (UInt8) -> UInt8) -> [UInt8] {
        let inks = (0...255).map { ink(UInt8($0)) }
        let (width, height) = quarters.isMultiple(of: 2) ? (dots.width, dots.height) : (dots.height, dots.width)
        guard width <= pageWidth, height <= pageHeight else { return [] }
        let left = pageWidth - width
        // Where in the picture the page's first dot comes from, and how far on the next ones across and down are.
        let (first, across, down) = switch quarters {
        case 1: ((dots.height - 1) * dots.width, -dots.width, 1)
        case 3: (dots.width - 1, dots.width, -1)
        default: (0, 1, dots.width)
        }
        var page = [UInt8](repeating: 0, count: pageWidth * pageHeight)
        dots.values.withUnsafeBufferPointer { from in
            inks.withUnsafeBufferPointer { inks in
                page.withUnsafeMutableBufferPointer { page in
                    for y in 0..<height {
                        var source = first + y * down
                        for x in 0..<width {
                            page[y * pageWidth + left + x] = inks[Int(from[source])]
                            source += across
                        }
                    }
                }
            }
        }
        return page
    }

    // MARK: Talking

    /// The newer printers' answers aren't in any source, so they aren't asked.
    var questions: [Data] { dialect == .xml ? [] : [MagicardAnswer.question] }

    func isWhole(_ answer: Data) -> Bool { MagicardAnswer.isWhole(answer) }

    func status(from answers: [Data?]) -> DirectStatus {
        guard dialect != .xml, let answer = answers.first.flatMap(\.self).flatMap(MagicardAnswer.init) else { return DirectStatus() }
        // What its error numbers mean isn't in any source, nor whether they go back to 0 by themselves. So a printer that gives one isn't
        // called ready, and isn't called stopped either.
        let isWell = answer.error == (0, 0), firmware = answer.setup.firmware
        return DirectStatus(isWell ? .ready : .unknown, ribbon: answer.ribbon, cardsLeft: answer.cardsLeft, firmware: firmware.isEmpty ? nil : firmware,
                            setup: answer.setup.words)
    }

    /// The sources name a command that moves a card to the chip encoder, but not which way it goes or what the printer does after.
    func takingCard(to station: ChipStation) -> Data? { nil }

    var ejecting: Data? { dialect == .xml ? nil : MagicardAnswer.eject }
}
