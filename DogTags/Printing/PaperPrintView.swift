import AppKit
import DogTagsKit

/// Whole sheets of paper on their way to a printer, at their real size: a page is the paper, drawn in millimeters from its
/// top-left corner. The correction is the one kept for whichever printer the print goes to, even when another is picked in
/// the print panel.
class PaperPrintView: NSView {
    /// The paper's size, in millimeters.
    let paper: CGSize
    fileprivate(set) var drawn = DrawnPages()
    private var page = 1
    /// The printer's correction and resolution, looked up as drawing begins.
    private(set) var calibration = SheetCalibration.none
    private(set) var dotsPerInch: Double?
    /// The settings the print ran with, for which pages were asked for.
    fileprivate weak var operation: NSPrintOperation?

    init(paper: CGSize) {
        self.paper = paper
        super.init(frame: NSRect(x: 0, y: 0, width: Units.points(fromMillimeters: paper.width), height: Units.points(fromMillimeters: paper.height)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// Overridden to say how many pages there are, and to draw one, counting from 1.
    var pageCount: Int { 0 }
    func drawPage(_ number: Int, in context: CGContext) {}

    private func lookUpPrinter() {
        guard let info = NSPrintOperation.current?.printInfo ?? operation?.printInfo else { return }
        SheetPaper.refresh(paper, in: info)
        calibration = SheetPreferences.alignment(printer: PrinterFacts.id(of: info), paper: paper)
        dotsPerInch = PrinterFacts.dotsPerInch(for: info)
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        lookUpPrinter()
        range.pointee = NSRange(location: 1, length: max(pageCount, 1))
        return true
    }

    override func beginDocument() {
        drawn.begin()
        lookUpPrinter()
        super.beginDocument()
    }

    override func rectForPage(_ page: Int) -> NSRect {
        self.page = page
        return bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let current = NSPrintOperation.current?.currentPage ?? 0, number = current > 0 ? current : page
        guard (1...max(pageCount, 1)).contains(number) else { return }
        drawn.insert(number)
        context.saveGState()
        context.scaleBy(x: Units.pointsPerMillimeter, y: Units.pointsPerMillimeter)
        drawPage(number, in: context)
        context.restoreGState()
    }

    /// A print of this view on a printer: its own paper of the right size, at 100% and with no margins. The panel doesn't offer
    /// another paper, or scaling, since either would put the badges in the wrong places.
    func makeOperation(printer: String?, title: String) -> NSPrintOperation {
        let info = PrinterFacts.info(forPrinter: printer)
        SheetPaper.apply(paper, to: info)
        let operation = NSPrintOperation(view: self, printInfo: info)
        operation.jobTitle = title
        operation.printPanel.options = [.showsCopies, .showsPageRange, .showsPreview]
        self.operation = operation
        return operation
    }
}

/// Sheets of badges.
final class SheetPrintView: PaperPrintView, BadgePrinting {
    let job: SheetJob
    private let document = RenderDocument()

    init(job: SheetJob) {
        self.job = job
        super.init(paper: job.layout.template.paperSize)
    }

    override var pageCount: Int { job.pages.count }

    override func drawPage(_ number: Int, in context: CGContext) {
        guard job.pages.indices.contains(number - 1) else { return }
        var options = RenderOptions.print
        options.dotsPerInch = dotsPerInch
        options.document = document
        job.draw(job.pages[number - 1], in: context, options: options, calibration: calibration)
    }

    var run: BadgeRun { job.run }
    var sent: [SentBadges] { job.sent(on: drawn.sent(with: operation?.printInfo)) }
}

/// The test page a printer is aligned with, for the front of a sheet and perhaps its back. It's printed with the correction the
/// printer has already, so what's read off it is what's left to correct.
final class AlignmentPrintView: PaperPrintView {
    let layout: SheetLayout
    let sides: [SideKind]

    init(layout: SheetLayout, sides: [SideKind]) {
        self.layout = layout
        self.sides = sides
        super.init(paper: layout.template.paperSize)
    }

    override var pageCount: Int { sides.count }

    override func drawPage(_ number: Int, in context: CGContext) {
        guard sides.indices.contains(number - 1) else { return }
        var layout = layout
        layout.calibration = calibration
        SheetRenderer.drawCalibrationPage(layout, side: sides[number - 1], in: context)
    }
}
