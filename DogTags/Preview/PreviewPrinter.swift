import CoreGraphics
import DogTagsKit

/// Where the preview gets its printers and what's been chosen for them: the registry, or in a check, invented ones.
protocol PreviewPrinterSource: AnyObject {
    var printers: [PrinterRegistry.Printer] { get }
    /// The same, and the ones DogTags prints to by itself.
    var previewPrinters: [PrinterRegistry.Printer] { get }
    var isLooking: Bool { get }
    var previewQueue: String? { get set }
    func refresh() async
    func choices(forQueue queue: String) -> PrinterChoices
    func choose(_ choices: PrinterChoices, forQueue queue: String)
}

extension PreviewPrinterSource {
    var previewPrinters: [PrinterRegistry.Printer] { printers }
}

extension PrinterRegistry: PreviewPrinterSource {}

/// The printer the canvas previews for, set as it was last: one of this Mac's card printers, or a standard one when there's none.
nonisolated struct PreviewPrinter: Equatable, Sendable {
    /// Nil for the standard printer.
    let queue: String?
    let profile: PrinterProfile
    let choices: PrinterChoices

    var name: String { profile.name }
    var isStandard: Bool { queue == nil }

    init(queue: String?, profile: PrinterProfile, choices: PrinterChoices = PrinterChoices()) {
        self.queue = queue
        self.profile = profile
        self.choices = choices
    }

    @MainActor init(in source: any PreviewPrinterSource) {
        if let queue = source.previewQueue, let printer = source.previewPrinters.first(where: { $0.id == queue }) {
            self.init(queue: queue, profile: printer.profile, choices: source.choices(forQueue: queue))
        } else {
            self = .standard
        }
    }

    /// The card printers there are to choose from.
    @MainActor static func all(in source: any PreviewPrinterSource) -> [PrinterRegistry.Printer] {
        source.previewPrinters.filter { $0.profile.isCardPrinter && $0.report.queue != nil }
    }

    /// What most card printers are: 300 dots to the inch, and a ribbon with color, resin black and a clear coat.
    static let standard: PreviewPrinter = {
        let name = "Standard card printer"
        // It takes whatever size the badge is.
        let model = PrinterModel(id: "standard", name: name, matches: [], cards: [])
        return PreviewPrinter(queue: nil, profile: PrinterProfile(name: name, match: CatalogMatch(maker: PrinterMaker(id: "standard", name: name, matches: [], models: [model]), model: model)))
    }()

    // MARK: Its ribbon and panels

    /// How it prints a badge with these sides.
    func plan(for sides: [SideKind]) -> CardPlan { profile.plan(for: choices, sides: sides) ?? CardPlan() }

    /// Where one of DogTags' own drivers leaves the clear coat out; nil for a maker's.
    func barePlaces(on side: SideKind, of design: BadgeDesign) -> [CGRect]? {
        profile.directDriver?.barePlaces(on: side, of: design.size, choices: choices, printedWith: design.sides)
    }

    /// The ribbons that can be chosen, and the one that's in the printer as far as anyone has said.
    var ribbons: [DriverChoice] { profile.setting(.ribbon)?.choices ?? [] }
    var ribbon: DriverChoice? { profile.choice(.ribbon, in: choices) }

    /// The ribbon in a word: "YMCKO", when that's in brackets after its description.
    static func shortTitle(of ribbon: DriverChoice) -> String {
        guard ribbon.title.hasSuffix(")"), let start = ribbon.title.lastIndex(of: "(") else { return ribbon.title }
        let word = ribbon.title[ribbon.title.index(after: start)...].dropLast()
        return word.isEmpty ? ribbon.title : String(word)
    }

    /// The panels of the ribbon that can be looked at one by one. UV and metallic ones are among them only for a driver of DogTags' own that
    /// prints them: no maker's prints anything with those yet.
    static func panels(of plan: CardPlan, on side: SideKind) -> [Panel] {
        let ribbon = plan.panels(on: side), shaped = plan.shaped(on: side)
        return [.color, .resinBlack, .dyeBlack, .overlay].filter(ribbon.contains) + [.uv, .metallic].filter(shaped.contains)
    }

    /// What there is to say about a badge on it.
    func advice(for design: BadgeDesign) -> [PrintAdvice] {
        var advice = design.advice(for: profile, choices: choices)
        // Sold both ways, and nobody has said which this is: the details ask.
        if profile.mayPrintBothSides, choices.turnsCards == nil, let index = advice.firstIndex(where: { $0.kind == .needsTurning }) {
            advice[index].message = "This printer is sold with and without the part that turns cards over. Without it, the backs print in a second pass, once the cards are put back in turned over."
        }
        // Whether a stripe can be written is up to a real printer.
        return isStandard ? advice.filter { $0.kind != .stripeNotWritten } : advice
    }

    // MARK: What isn't certain

    /// What the preview can't show or doesn't know, a sentence each. `unready` is a card printer that's plugged in and not set up, and
    /// `isLooking` says the printers are still being looked for, so nobody knows yet that there's none.
    func notes(unready: String?, isLooking: Bool = false) -> [String] {
        var notes: [String] = []
        if isStandard {
            let why = unready.map { "\($0) is plugged in but isn’t set up yet: File ▸ Printer Doctor says what it needs. Until then," }
                ?? (isLooking ? "DogTags is still looking for this Mac’s printers. Until it finds a card printer," : "DogTags found no card printer it knows on this Mac, so")
            notes.append("\(why) this is how a standard one prints: 300 dots to the inch, with a color, resin black and clear coat (YMCKO) ribbon.")
        } else {
            if ribbon == nil { notes.append("DogTags can’t tell which ribbon is in this printer, so this goes by the usual one.") }
            if !profile.isDirect, profile.plan(for: choices)?.resin == nil {
                notes.append("How this printer picks what prints in resin black isn’t known, so black may come out differently.")
            }
            // Printed over everything unless it's turned off, and the simulator has no picture of it. A black ribbon and a retransfer one
            // have no clear coat for it to go with.
            if profile.isDirect {
                if let mark = profile.watermark(in: choices, sides: SideKind.allCases) { notes.append("The printer’s own watermark (\(mark.title)) is printed with the clear coat, and isn’t shown here.") }
            } else if let watermark = profile.choice(.watermark, in: choices), watermark.title != "None" {
                let plan = profile.plan(for: choices), isCoated = plan.map { $0.front.union($0.back).contains(.overlay) } ?? false
                notes.append(isCoated ? "The printer’s own watermark (\(watermark.title)) is printed with the clear coat, and isn’t shown here."
                    : "The printer is set to add its own watermark (\(watermark.title)), which isn’t shown here.")
            }
            if let untried = profile.untried {
                notes.append(untried)
            } else if !profile.isDirect, let match = profile.match, [match.model?.evidence, match.driver?.evidence].contains(.guide) {
                notes.append("What DogTags knows of this printer is from \(match.maker.name)’s own guides. None of it has been checked with the printer itself.")
            }
        }
        notes.append("Colors are a fair impression of a printed card, not an exact match.")
        return notes
    }
}
