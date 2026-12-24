import AppKit
import DogTagsKit

/// A view whose pages are badges: what a finished print of it is noted as in the badge's history.
protocol BadgePrinting: NSView {
    var run: BadgeRun { get }
    /// The people on the pages sent, and which sides of theirs were; nobody when it's the design alone.
    var sent: [SentBadges] { get }
}

/// People whose badges were sent to a printer with the same sides, in order.
nonisolated struct SentBadges {
    let records: [BadgeRecord]
    let sides: [SideKind]

    /// People put together by the sides that were sent: a range of pages can stop between someone's front and back.
    ///
    /// - Parameter pages: On each page sent, its side and the people on it, by their places in `records`.
    static func grouped(_ pages: [(side: SideKind, people: [Int])], of records: [BadgeRecord]) -> [SentBadges] {
        var fronts = IndexSet(), backs = IndexSet()
        for page in pages {
            for person in page.people where records.indices.contains(person) {
                if page.side == .front { fronts.insert(person) } else { backs.insert(person) }
            }
        }
        let both = fronts.intersection(backs)
        return [(both, [.front, .back]), (fronts.subtracting(both), [.front]), (backs.subtracting(both), [.back])]
            .compactMap { people, sides in people.isEmpty ? nil : SentBadges(records: people.map { records[$0] }, sides: sides) }
    }
}

/// The pages drawn in a print. Drawing begins again for each preview in the print panel and once more for the print itself, so
/// what's here at the end is what was sent, even when only some of the pages were asked for.
struct DrawnPages {
    private(set) var pages = IndexSet()

    mutating func begin() { pages = [] }
    mutating func insert(_ page: Int) { if page > 0 { pages.insert(page) } }

    /// The pages sent with a print's settings, which name the range when it isn't every page.
    func sent(with info: NSPrintInfo?) -> IndexSet {
        guard let settings = info?.dictionary(), settings[NSPrintInfo.AttributeKey.allPages.rawValue] as? Bool == false,
              let first = settings[NSPrintInfo.AttributeKey.firstPage.rawValue] as? Int, let last = settings[NSPrintInfo.AttributeKey.lastPage.rawValue] as? Int,
              first >= 1, last >= first else { return pages }
        return pages.intersection(IndexSet(integersIn: first...last))
    }
}

/// The pages badges print on, one after another: each chosen person's front and then their back. The card renderer draws them
/// in millimeters straight into the print context, so text and shapes stay vectors. A page is the card, and the bleed all
/// round when it's included; the paper is the card's (see `CardPaper`), with the page centered on it.
///
/// Every page is the view's whole frame: which one is being drawn comes from the print operation. A person's record is merged
/// into the card as their page is drawn, so thousands of badges cost nothing until they print.
final class BadgePrintView: NSView, BadgePrinting {
    let run: BadgeRun
    let choices: BadgePrintChoices
    private var drawn = DrawnPages()
    /// The page last asked for.
    private var page = 1
    /// The badge last drawn, for its other side.
    private var merged: (record: RecordID, badge: BadgeDesign)?
    /// The chosen pages, until the choice changes.
    private var chosen: (badges: BadgeChoice, sides: [SideKind], pages: BadgePages)?
    /// The printer's resolution, looked up as drawing begins.
    private var dotsPerInch: Double?
    /// How many records have been merged, for the check that they aren't until they're drawn.
    private(set) var mergeCount = 0

    init(run: BadgeRun, choices: BadgePrintChoices) {
        self.run = run
        self.choices = choices
        super.init(frame: .zero)
        setFrameSize(pageSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var design: BadgeDesign { run.design }

    var pages: BadgePages {
        let sides = choices.sides.sides(of: design)
        if let chosen, chosen.badges == choices.badges, chosen.sides == sides { return chosen.pages }
        let pages = BadgePages(records: run.records(choices.badges), sides: sides)
        chosen = (choices.badges, sides, pages)
        return pages
    }

    /// How far the artwork runs past the card's edge, in millimeters.
    var bleed: Double { choices.includesBleed ? design.margins.bleed : 0 }

    /// A page's size in points: the card, and the bleed all round when it's included.
    var pageSize: CGSize {
        CGSize(width: Units.points(fromMillimeters: design.size.width + bleed * 2),
               height: Units.points(fromMillimeters: design.size.height + bleed * 2))
    }

    // MARK: Pages

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        // The print panel asks again after its options change: whose badges, the sides, the bleed or the printer.
        if let info = NSPrintOperation.current?.printInfo {
            CardPaper.refresh(cardSize: design.size, in: info)
            dotsPerInch = PrinterFacts.dotsPerInch(for: info)
            choices.printerChosen?(dotsPerInch)
        }
        setFrameSize(pageSize)
        range.pointee = NSRange(location: 1, length: pages.count)
        return true
    }

    override func beginDocument() {
        drawn.begin()
        dotsPerInch = NSPrintOperation.current.flatMap { PrinterFacts.dotsPerInch(for: $0.printInfo) }
        super.beginDocument()
    }

    override func rectForPage(_ page: Int) -> NSRect {
        self.page = page
        return bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let current = NSPrintOperation.current?.currentPage ?? 0, number = current > 0 ? current : page
        guard let page = pages.page(number) else { return }
        drawn.insert(number)
        var options = RenderOptions.print
        options.bleed = bleed
        options.dotsPerInch = dotsPerInch
        // The view is flipped, so y already runs down: millimeters from the card's top-left corner.
        context.saveGState()
        context.scaleBy(x: Units.pointsPerMillimeter, y: Units.pointsPerMillimeter)
        context.translateBy(x: bleed, y: bleed)
        CardRenderer.draw(page.side, of: badge(for: page.record), assets: run.assets, in: context, options: options)
        context.restoreGState()
    }

    private func badge(for record: BadgeRecord?) -> BadgeDesign {
        guard let record else { return design }
        if let merged, merged.record == record.id { return merged.badge }
        let badge = run.badge(for: record)
        merged = (record.id, badge)
        mergeCount += 1
        return badge
    }

    // MARK: History

    var sent: [SentBadges] { pages.sent(on: drawn.sent(with: printInfo)) }
    /// The settings the print ran with, for which pages were asked for.
    weak var operation: NSPrintOperation?
    private var printInfo: NSPrintInfo? { operation?.printInfo }
}
