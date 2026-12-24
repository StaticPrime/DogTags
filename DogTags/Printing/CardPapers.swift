import AppKit
import ApplicationServices
import DogTagsKit

/// A paper a printer lists, as it names it.
nonisolated struct CardPaperOption: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    /// In points, as it's fed.
    var size: CGSize
    /// The four edges the printer leaves blank on it, added up, in points.
    var margins: Double
}

/// The papers of an ordinary printer that a card can be printed on: ones the size of the card, for printers with a tray for cards,
/// and ones without borders. Only what the printer lists is ever offered.
struct CardPapers: Equatable {
    /// The size of the card, the one a print starts with first.
    private(set) var cards: [CardPaperOption] = []
    /// Larger than the card, with no borders, the smallest first.
    private(set) var borderless: [CardPaperOption] = []
    /// The rest.
    private(set) var others: [CardPaperOption] = []
    private var hasBorders = false

    /// The most offered of either kind: some printers list a hundred.
    private static let most = 20

    /// - Parameter card: The card's size, in millimeters.
    init(_ papers: [CardPaperOption] = [], card: CGSize = .zero) {
        // Card printers have no borders on any of their papers, and nothing's made of it. An inkjet that prints to the edge has the
        // same papers with borders too.
        hasBorders = papers.contains { $0.margins > 0.01 }
        let sizes = papers.map { PrintPaper.Candidate(width: $0.size.width, height: $0.size.height, margins: $0.margins) }
        let usual = PrintPaper.bestMatch(for: card, among: sizes, preferring: .borderless)
        let width = Units.points(fromMillimeters: card.width), height = Units.points(fromMillimeters: card.height)
        for (index, paper) in papers.enumerated() {
            if PrintPaper.fits(paper.size, card) {
                cards.insert(paper, at: index == usual ? 0 : cards.count)
            } else if isBorderless(paper), min(paper.size.width, paper.size.height) >= min(width, height), max(paper.size.width, paper.size.height) >= max(width, height) {
                borderless.append(paper)
            } else {
                others.append(paper)
            }
        }
        cards = Array(cards.prefix(Self.most))
        borderless = Array(borderless.sorted { $0.size.width * $0.size.height < $1.size.width * $1.size.height }.prefix(Self.most))
    }

    var offered: [CardPaperOption] { cards + borderless }

    /// Whether a paper is one the printer prints to the edges of, among others that it doesn't.
    func isBorderless(_ paper: CardPaperOption) -> Bool { hasBorders && paper.margins <= 0.01 }

    /// A paper as it's listed, which says when it has no borders.
    func title(_ paper: CardPaperOption) -> String {
        isBorderless(paper) && paper.title.range(of: "borderless", options: .caseInsensitive) == nil ? "\(paper.title) (Borderless)" : paper.title
    }

    /// What a printer with nothing for cards does have: "It has US Letter, A4 and 3 more."
    func note(printer: String) -> String {
        guard offered.isEmpty else { return "" }
        var seen = Set<String>()
        let names = others.map(\.title).filter { !$0.isEmpty && seen.insert($0).inserted }
        // One whose papers all come without borders has nothing marked as such.
        let start = "“\(printer)” lists no paper the size of a card\(others.contains { $0.margins <= 0.01 } ? "" : ", and none without borders")."
        guard !names.isEmpty else { return start }
        let shown = names.count > 3 ? Array(names.prefix(2)) + ["\((names.count - 2).formatted()) more"] : names
        return "\(start) It has \(shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))). Print on Sheets, in the File menu, fits several badges on those."
    }

    #if DEBUG
    /// Checks put lists of their own in place of the printer's.
    static var standIn: ((NSPrintInfo) -> [CardPaperOption]?)?
    #endif

    /// Everything the printer of a print lists.
    static func list(of info: NSPrintInfo) -> [CardPaperOption] {
        #if DEBUG
        if let papers = standIn?(info) { return papers }
        #endif
        guard let printer = PrinterFacts.printer(of: info) else { return [] }
        return PrintPaper.papers(of: printer).compactMap { paper in
            let size = PrintPaper.candidate(paper)
            guard let id = PrintPaper.id(of: paper), size.width > 0, size.height > 0 else { return nil }
            var name: Unmanaged<CFString>?
            let title = PMPaperCreateLocalizedName(paper, printer, &name) == noErr ? name?.takeRetainedValue() as String? : nil
            return CardPaperOption(id: id, title: title ?? id, size: CGSize(width: size.width, height: size.height), margins: size.margins)
        }
    }
}

/// The paper an ordinary printer prints a card on: the panel offers what the printer lists, and the page follows.
final class CardPaperChoice {
    private let card: CGSize
    private(set) var papers = CardPapers()
    /// The one a print is on, when it's one of those offered.
    private(set) var current: CardPaperOption?
    private(set) var printerName = ""
    /// Whether the printer prints on cards and nothing else: there's nothing to choose then, or to say.
    private(set) var isCardPrinter = false
    private var queue: String?

    /// - Parameter card: The card's size, in millimeters.
    init(card: CGSize) { self.card = card }

    /// Whether the paper has no borders, so the artwork runs off the card into the bleed.
    var isBorderless: Bool { current.map(papers.isBorderless) ?? false }

    /// Looks at a print's settings again. True when something here has changed.
    @discardableResult
    func refresh(_ info: NSPrintInfo, isCardPrinter: Bool) -> Bool {
        let before = (papers, current, printerName, self.isCardPrinter)
        let queue = PrinterFacts.id(of: info) ?? "", name = info.printer.name
        #if DEBUG
        let isInvented = CardPapers.standIn != nil
        #else
        let isInvented = false
        #endif
        if queue != self.queue || isInvented {
            self.queue = queue
            papers = CardPapers(CardPapers.list(of: info), card: card)
        }
        printerName = name
        self.isCardPrinter = isCardPrinter
        let id = CardPaper.paper(of: info)
        current = isCardPrinter ? nil : papers.offered.first { $0.id == id } ?? (chosen?.queue == queue && isSame(info, chosen?.paper) ? chosen?.paper : nil)
        return before != (papers, current, printerName, self.isCardPrinter)
    }

    /// One that was chosen here but isn't the printer's any longer is a custom paper of its size.
    private var chosen: (queue: String, paper: CardPaperOption)?

    private func isSame(_ info: NSPrintInfo, _ paper: CardPaperOption?) -> Bool {
        guard let paper else { return false }
        let size = info.paperSize
        return abs(min(size.width, size.height) - min(paper.size.width, paper.size.height)) < 1 && abs(max(size.width, size.height) - max(paper.size.width, paper.size.height)) < 1
    }

    /// Puts a print on one of the papers offered.
    func choose(_ paper: CardPaperOption, for info: NSPrintInfo) {
        CardPaper.apply(paper, cardSize: card, to: info)
        chosen = (PrinterFacts.id(of: info) ?? "", paper)
        current = paper
    }
}
