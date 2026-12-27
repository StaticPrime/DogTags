import CoreGraphics
import DogTagsKit
import Foundation

/// Badges laid out on sheets, ready to draw from any thread: in the preview, to a printer or into a PDF.
nonisolated struct SheetJob: Sendable {
    let run: BadgeRun
    let layout: SheetLayout
    /// The people on the sheets, in order; nobody for copies of the design.
    let records: [BadgeRecord]
    let sides: [SideKind]
    /// How far artwork runs past the cards' edges, in millimeters.
    let bleed: Double
    let pages: [SheetLayout.Page]

    /// - Parameter copies: How many of the design there are, when it's the design that's laid out.
    init(run: BadgeRun, choice: BadgeChoice, copies: Int, layout: SheetLayout, sides: [SideKind], includesBleed: Bool) {
        self.run = run
        self.layout = layout
        self.sides = sides
        records = run.records(choice)
        bleed = includesBleed ? run.design.margins.bleed : 0
        pages = layout.pages(count: choice == .design ? copies : records.count, sides: sides)
    }

    /// How many sheets of paper it takes.
    var sheetCount: Int { sides.isEmpty ? 0 : pages.count / sides.count }

    /// Draws a page, in millimeters from its top-left corner. Its badges are merged here, as they're drawn.
    ///
    /// - Parameter calibration: How the printer is corrected; none for the screen and for PDFs, which show the sheet as it's meant to be.
    func draw(_ page: SheetLayout.Page, in context: CGContext, options: RenderOptions = .print, calibration: SheetCalibration = .none) {
        var layout = layout, options = options
        layout.calibration = calibration
        options.bleed = bleed
        SheetRenderer.draw(page, layout: layout, assets: run.assets, in: context, options: options) { number in
            if records.isEmpty { return run.design }
            return records.indices.contains(number) ? run.badge(for: records[number]) : nil
        }
    }

    /// The people on some of the pages, counting pages from 1, with the sides of theirs that are on them.
    func sent(on numbers: IndexSet) -> [SentBadges] {
        guard !records.isEmpty else { return [] }
        return SentBadges.grouped(numbers.filter { pages.indices.contains($0 - 1) }.map { (pages[$0 - 1].side, pages[$0 - 1].places.map(\.badge)) }, of: records)
    }

    /// Writes the pages to a PDF file at their real size. Throws when it's canceled or can't be written.
    @concurrent func writePDF(to url: URL, progress: WorkProgress) async throws {
        guard let pdf = PDFPages(url: url) else { throw ExportProblem.cannotWrite }
        var options = RenderOptions.print
        options.document = RenderDocument()
        for page in pages {
            try Task.checkCancellation()
            pdf.addPage(size: layout.template.paperSize) { draw(page, in: $0, options: options) }
            progress.add()
        }
        guard pdf.finish() else { throw ExportProblem.cannotWrite }
    }
}
