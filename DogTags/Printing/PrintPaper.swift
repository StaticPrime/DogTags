import AppKit
import ApplicationServices
import DogTagsKit

/// Gives a print paper of an exact size, so nothing is left to a printer's default: its own paper of that size when it has one,
/// and otherwise a custom paper. The page has no margins and prints at its real size.
enum PrintPaper {
    /// How far a printer's paper may differ from the size wanted, in millimeters, along either edge, and still be it.
    static let tolerance = 1.0

    /// The paper a print was given.
    struct Choice: Equatable {
        /// The printer's name for the paper ("CR80", "iso-a4"…), or nil for a custom paper.
        var printerPaperID: String?
        /// The paper as the printer describes it, in points, before it's turned.
        var paperSize: CGSize
        /// True when the paper is turned (landscape) to match the page.
        var isTurned: Bool
    }

    /// A printer's paper, as the matcher sees it.
    struct Candidate {
        /// In points.
        var width: Double
        var height: Double
        /// The four unprintable margins added up, in points.
        var margins: Double
    }

    /// Which of a printer's papers of one size to use, when it has an ordinary one and a borderless twin.
    enum Preference {
        /// For cards, which print to their edges.
        case borderless
        /// For sheets: printing without borders, inkjets stretch the page a little past the paper, so badges would miss their places.
        case ordinary
    }

    /// Which of `papers` is `size` (in millimeters): within the tolerance along both edges, in either orientation. Of those, the
    /// preferred kind wins, then the one with the smallest margins, then the closest. Nil when none is.
    static func bestMatch(for size: CGSize, among papers: [Candidate], preferring preference: Preference) -> Int? {
        let width = Units.points(fromMillimeters: size.width), height = Units.points(fromMillimeters: size.height)
        let limit = Units.points(fromMillimeters: tolerance) + 0.001
        var best: (index: Int, isOrdinary: Bool, margins: Double, error: Double)?
        for (index, paper) in papers.enumerated() {
            let upright = max(abs(paper.width - width), abs(paper.height - height))
            let turned = max(abs(paper.width - height), abs(paper.height - width))
            let error = min(upright, turned), isOrdinary = paper.margins > 0.01
            guard error <= limit else { continue }
            if let current = best {
                if preference == .ordinary, isOrdinary != current.isOrdinary {
                    guard isOrdinary else { continue }
                } else {
                    let fewerMargins = paper.margins < current.margins - 0.01
                    let closer = abs(paper.margins - current.margins) <= 0.01 && error < current.error
                    guard fewerMargins || closer else { continue }
                }
            }
            best = (index, isOrdinary, paper.margins, error)
        }
        return best?.index
    }

    /// Whether a paper size, in points, is `size` in millimeters (within the tolerance, either way round).
    static func fits(_ paper: CGSize, _ size: CGSize) -> Bool {
        bestMatch(for: size, among: [Candidate(width: paper.width, height: paper.height, margins: 0)], preferring: .borderless) != nil
    }

    /// Gives `info` paper of `size`, in millimeters, on its current printer, turned to match the page, with no margins, the page
    /// centered and no scaling. `name` is what a custom paper is called, in its id (plain ASCII) and in the print panel. With `id`,
    /// it's the printer's paper of that name, if it still has it.
    @discardableResult
    static func apply(_ size: CGSize, preferring preference: Preference, name: (id: String, title: String), id: String? = nil, to info: NSPrintInfo) -> Choice {
        let session = OpaquePointer(info.pmPrintSession())
        let printer = PrinterFacts.printer(of: info)

        var paper: PMPaper?
        var customPaper: PMPaper?
        var paperID: String?
        if let printer, let match = id.flatMap({ printerPaper(id: $0, on: printer) }) ?? printerPaper(for: size, on: printer, preferring: preference) {
            paper = match.paper
            paperID = match.id
        } else {
            let width = Units.points(fromMillimeters: size.width), height = Units.points(fromMillimeters: size.height)
            let short = LengthUnit.millimeters.format(min(size.width, size.height), withSymbol: false)
            let long = LengthUnit.millimeters.format(max(size.width, size.height), withSymbol: false)
            var margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0)
            // Defined upright, short edge across, as printers define their papers; the page is turned below. The id is
            // plain ASCII, since a driver may see it; the name is what the print panel shows.
            if PMPaperCreateCustom(printer, "\(name.id)-\(short)x\(long)mm" as CFString, "\(name.title) (\(short) × \(long) mm)" as CFString,
                                   min(width, height), max(width, height), &margins, &customPaper) == noErr {
                paper = customPaper
            }
        }
        defer { if let customPaper { PMRelease(UnsafeRawPointer(customPaper)) } }

        let isWide = size.width > size.height
        var choice = Choice(printerPaperID: paperID, paperSize: .zero, isTurned: false)
        if let paper {
            var width = 0.0, height = 0.0
            PMPaperGetWidth(paper, &width)
            PMPaperGetHeight(paper, &height)
            choice.paperSize = CGSize(width: width, height: height)
            choice.isTurned = (width > height) != isWide && width != height
            var format: PMPageFormat?
            if PMCreatePageFormatWithPMPaper(&format, paper) == noErr, let format {
                PMSetOrientation(format, PMOrientation(choice.isTurned ? kPMLandscape : kPMPortrait), false)
                PMSessionValidatePageFormat(session, format, nil)
                PMCopyPageFormat(format, OpaquePointer(info.pmPageFormat()))
                PMRelease(UnsafeRawPointer(format))
                info.updateFromPMPageFormat()
            }
        } else {
            // No paper could be made (no printing system at all): the size alone, which AppKit turns into a paper.
            info.paperSize = NSSize(width: Units.points(fromMillimeters: size.width), height: Units.points(fromMillimeters: size.height))
        }
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        info.scalingFactor = 1
        info.dictionary()[matchedPrinterKey] = PrinterFacts.id(of: info) ?? ""
        return choice
    }

    /// Whether the person has picked another printer in the print panel since the paper was matched.
    static func hasNewPrinter(_ info: NSPrintInfo) -> Bool {
        info.dictionary()[matchedPrinterKey] as? String != PrinterFacts.id(of: info) ?? ""
    }

    /// Where `apply` notes which printer the paper was matched for.
    private static let matchedPrinterKey = "DogTagsCardPaperPrinter"

    /// The printer's own paper of a size, if it has one.
    static func printerPaper(for size: CGSize, on printer: PMPrinter, preferring preference: Preference) -> (paper: PMPaper, id: String?)? {
        let papers = papers(of: printer)
        guard let index = bestMatch(for: size, among: papers.map(candidate), preferring: preference) else { return nil }
        return (papers[index], id(of: papers[index]))
    }

    private static func printerPaper(id: String, on printer: PMPrinter) -> (paper: PMPaper, id: String?)? {
        papers(of: printer).first { self.id(of: $0) == id }.map { ($0, id) }
    }

    /// Every paper a printer lists. They're the printer's, and last as long as it does.
    static func papers(of printer: PMPrinter) -> [PMPaper] {
        var list: Unmanaged<CFArray>?
        guard PMPrinterGetPaperList(printer, &list) == noErr, let items = list?.takeUnretainedValue() as? [AnyObject] else { return [] }
        return items.map { OpaquePointer(Unmanaged.passUnretained($0).toOpaque()) as PMPaper }
    }

    static func id(of paper: PMPaper) -> String? {
        var id: Unmanaged<CFString>?
        return PMPaperGetID(paper, &id) == noErr ? id?.takeUnretainedValue() as String? : nil
    }

    static func candidate(_ paper: PMPaper) -> Candidate {
        var width = 0.0, height = 0.0
        var margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0)
        if PMPaperGetWidth(paper, &width) != noErr || PMPaperGetHeight(paper, &height) != noErr { width = 0; height = 0 }
        PMPaperGetMargins(paper, &margins)
        return Candidate(width: width, height: height, margins: margins.top + margins.left + margins.bottom + margins.right)
    }
}
