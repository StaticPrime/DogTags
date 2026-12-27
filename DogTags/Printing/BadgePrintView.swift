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

    /// The pages sent with a print's settings, which name the range when it isn't every page. All of them are drawn when only the odd
    /// or even ones print: the printing system leaves the others out.
    func sent(with info: NSPrintInfo?) -> IndexSet {
        guard let info else { return pages }
        var pages = pages
        let settings = info.dictionary()
        if settings[NSPrintInfo.AttributeKey.allPages.rawValue] as? Bool == false,
           let first = settings[NSPrintInfo.AttributeKey.firstPage.rawValue] as? Int, let last = settings[NSPrintInfo.AttributeKey.lastPage.rawValue] as? Int,
           first >= 1, last >= first { pages = pages.intersection(IndexSet(integersIn: first...last)) }
        return IndexSet(ChosenPages.picked(from: Array(pages), in: info))
    }
}

/// The pages badges print on, one after another: each chosen person's front and then their back. How they're drawn follows the
/// printer, when another is picked in the panel:
///
/// - The card renderer draws them in millimeters straight into the print context, so text and shapes stay vectors. A page is the
///   card, and the bleed all round when it's included; the paper is the card's (see `CardPaper`), with the page centered on it.
/// - For a card printer whose driver is known to pick its blacks from the page (`CardPlan.resin`), a page is the whole paper, as one
///   picture of the printer's own dots (see `CardPagePlace`).
/// - On paper without borders, a page is the whole paper too, with the card in the middle of it and its artwork running past the edge.
///
/// Every page is the view's whole frame: which one is being drawn comes from the print operation. A person's record is merged
/// into the card as their page is drawn, so thousands of badges cost nothing until they print.
final class BadgePrintView: NSView, BadgePrinting {
    var run: BadgeRun { printer?.run ?? givenRun }
    private let givenRun: BadgeRun
    let choices: BadgePrintChoices
    /// The card printer the print is set to, on a Mac that has one.
    let printer: CardPrinterModel?
    /// The paper the card is on, for the panel to choose; nil for one job of a print.
    let paper: CardPaperChoice?
    /// The part of the print this view is for; nil for all of it.
    let job: CardJobs.Job?
    /// Makes the pages that are pictures.
    private let maker: CardPageMaker
    /// Where those go on the paper; nil while pages are drawn as text and shapes.
    private(set) var place: (plan: CardPlan, page: CardPagePlace)?
    /// Whether Print has been pressed, so nothing more is chosen and the settings stay as they're sent.
    var isOnItsWay = false
    /// Whether the page is the whole of a paper without borders.
    private var fillsPaper = false
    /// What its pages share, for as long as it prints.
    private let document = RenderDocument()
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

    init(run: BadgeRun, choices: BadgePrintChoices, printer: CardPrinterModel? = nil, paper: CardPaperChoice? = nil) {
        givenRun = run
        self.choices = choices
        self.printer = printer
        self.paper = paper
        job = nil
        maker = CardPageMaker(run: run)
        super.init(frame: .zero)
        setFrameSize(pageSize)
    }

    /// One job of a print that's sent in several.
    init(_ job: CardJobs.Job, of whole: BadgePrintView) {
        givenRun = whole.run
        choices = whole.choices
        printer = whole.printer
        paper = nil
        self.job = job
        maker = whole.maker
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
        let pages = BadgePages(records: run.records(choices.badges), sides: sides, order: job?.pages)
        chosen = (choices.badges, sides, pages)
        return pages
    }

    /// How far the artwork runs past the card's edge, in millimeters.
    var bleed: Double { choices.includesBleed || fillsPaper ? design.margins.bleed : 0 }

    /// A page's size in points: the card, and the bleed all round when it's included.
    var pageSize: CGSize {
        CGSize(width: Units.points(fromMillimeters: design.size.width + bleed * 2),
               height: Units.points(fromMillimeters: design.size.height + bleed * 2))
    }

    // MARK: Pages

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        // The print panel asks again after its options change: whose badges, the sides, the bleed or the printer.
        if let info = NSPrintOperation.current?.printInfo { follow(info) }
        range.pointee = NSRange(location: 1, length: pages.count)
        return true
    }

    /// Lays the pages out for the printer and the paper a print is set to.
    func follow(_ info: NSPrintInfo) {
        CardPaper.refresh(cardSize: design.size, in: info)
        // A job's settings are its own, and were made ready before it began.
        if job == nil, !isOnItsWay {
            printer?.refresh(info)
            if let printer, printer.redesign != nil, printer.run.design != maker.run.design {
                maker.run = printer.run
                (chosen, merged) = (nil, nil)
            }
            if let paper, paper.refresh(info, isCardPrinter: isCardPrinter) { choices.paperChanged?() }
        }
        layOut(on: info)
        dotsPerInch = place?.plan.dotsPerInch ?? PrinterFacts.dotsPerInch(for: info)
        if job == nil { choices.printerChosen?(dotsPerInch) }
    }

    private var isCardPrinter: Bool { printer?.printer?.profile.isCardPrinter ?? false }

    private func layOut(on info: NSPrintInfo) {
        let plan = job.map { printer?.plan(for: $0.sides) } ?? printer?.plan
        place = plan.flatMap { plan in CardPagePlace(card: design.size, paper: info.paperSize, dotsPerInch: plan.dotsPerInch).map { (plan, $0) } }
        fillsPaper = place == nil && paper?.isBorderless == true
        // The whole paper is the page's, so there's nothing for macOS to center.
        let isWhole = place != nil || fillsPaper
        info.isHorizontallyCentered = !isWhole
        info.isVerticallyCentered = !isWhole
        if isWhole {
            for margin in [\NSPrintInfo.topMargin, \.bottomMargin, \.leftMargin, \.rightMargin] where info[keyPath: margin] != 0 { info[keyPath: margin] = 0 }
        }
        setFrameSize(isWhole ? info.paperSize : pageSize)
    }

    override func beginDocument() {
        drawn.begin()
        dotsPerInch = place?.plan.dotsPerInch ?? NSPrintOperation.current.flatMap { PrinterFacts.dotsPerInch(for: $0.printInfo) }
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
        #if DEBUG
        if let operation = NSPrintOperation.current { PrintRehearsal.drawing?(operation) }
        #endif
        if let place {
            let next = pages.page(number + 1).map(picture)
            if let image = maker.image(of: picture(page), next: next) { return place.page.draw(image, in: context) }
        }
        var options = RenderOptions.print
        options.bleed = bleed
        options.dotsPerInch = dotsPerInch
        options.drawsResinAsBlack = true
        options.document = document
        if let place {
            // There was no room for the picture. A page that's a little less sharp is better than a blank card.
            let size = place.page.raster.pointSize, origin = place.page.raster.origin
            context.saveGState()
            context.concatenate(place.page.transform.scaledBy(x: 1, y: -1).translatedBy(x: 0, y: -size.height))
            context.scaleBy(x: Units.pointsPerMillimeter, y: Units.pointsPerMillimeter)
            context.translateBy(x: origin.x, y: origin.y)
            CardRenderer.draw(page.side, of: badge(for: page.record), assets: run.assets, in: context, options: options)
            context.restoreGState()
            return
        }
        // The view is flipped, so y already runs down: millimeters from the card's top-left corner.
        context.saveGState()
        context.scaleBy(x: Units.pointsPerMillimeter, y: Units.pointsPerMillimeter)
        if fillsPaper {
            let card = design.size
            context.translateBy(x: (Units.millimeters(fromPoints: bounds.width) - card.width) / 2, y: (Units.millimeters(fromPoints: bounds.height) - card.height) / 2)
        } else {
            context.translateBy(x: bleed, y: bleed)
        }
        CardRenderer.draw(page.side, of: badge(for: page.record), assets: run.assets, in: context, options: options)
        context.restoreGState()
    }

    private func picture(_ page: (record: BadgeRecord?, side: SideKind)) -> CardPageMaker.Page {
        let plan = place?.plan ?? CardPlan(), raster = place?.page.raster ?? CardRaster(card: design.size, dotsPerInch: plan.dotsPerInch)
        return CardPageMaker.Page(record: page.record, side: page.side, plan: plan, raster: raster, bleed: bleed)
    }

    /// Makes the first page of a job before it's asked for, so the main thread doesn't wait for it.
    func prepare(with info: NSPrintInfo) async {
        layOut(on: info)
        guard place != nil, let first = pages.page(1) else { return }
        await maker.prepare(picture(first))
    }

    /// How many pages were made as pictures, for checks.
    var pictureCount: Int { maker.count }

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
