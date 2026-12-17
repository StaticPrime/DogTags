import AppKit
import ApplicationServices
import DogTagsKit

/// Sets a print's paper to the card. Card printers sent their default paper print the card at the wrong size (a quarter
/// of it, say), so the paper is never left to chance: it's the printer's own paper of the card's size when it has one,
/// and otherwise a custom paper the size of the card with no margins. The page is turned to match the card and
/// centered, with no margins of its own.
enum CardPaper {
    /// How far a printer's paper may differ from the card, in millimeters, along either edge, and still be the card's.
    static let tolerance = 1.0

    /// The paper a print was given.
    struct Choice: Equatable {
        /// The printer's name for the paper ("CR80", "iso-a4"…), or nil for a custom paper.
        var printerPaperID: String?
        /// The paper as the printer describes it, in points, before it's turned.
        var paperSize: CGSize
        /// True when the paper is turned (landscape) to match the card.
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

    /// Which of `papers` is the card's: within the tolerance along both edges, in either orientation. Of those, the
    /// one with the smallest margins wins (a printer's borderless twin of a size), then the closest. Nil when none is.
    static func bestMatch(forCard size: CGSize, among papers: [Candidate]) -> Int? {
        let width = Units.points(fromMillimeters: size.width), height = Units.points(fromMillimeters: size.height)
        let limit = Units.points(fromMillimeters: tolerance) + 0.001
        var best: (index: Int, margins: Double, error: Double)?
        for (index, paper) in papers.enumerated() {
            let upright = max(abs(paper.width - width), abs(paper.height - height))
            let turned = max(abs(paper.width - height), abs(paper.height - width))
            let error = min(upright, turned)
            guard error <= limit else { continue }
            if let current = best {
                let fewerMargins = paper.margins < current.margins - 0.01
                let closer = abs(paper.margins - current.margins) <= 0.01 && error < current.error
                guard fewerMargins || closer else { continue }
            }
            best = (index, paper.margins, error)
        }
        return best?.index
    }

    /// Whether a paper size, in points, is the card's (within the tolerance, either way round).
    static func fits(_ paper: CGSize, card size: CGSize) -> Bool {
        bestMatch(forCard: size, among: [Candidate(width: paper.width, height: paper.height, margins: 0)]) != nil
    }

    /// Gives `info` the card's paper on its current printer, turned to match the card, with no margins and the page
    /// centered. `size` is the card's, in millimeters.
    @discardableResult
    static func apply(cardSize size: CGSize, to info: NSPrintInfo) -> Choice {
        let session = OpaquePointer(info.pmPrintSession())
        var printer: PMPrinter?
        if PMSessionGetCurrentPrinter(session, &printer) != noErr { printer = nil }

        var paper: PMPaper?
        var customPaper: PMPaper?
        var paperID: String?
        if let printer, let match = printerPaper(forCard: size, on: printer) {
            paper = match.paper
            paperID = match.id
        } else {
            let width = Units.points(fromMillimeters: size.width), height = Units.points(fromMillimeters: size.height)
            let short = LengthUnit.millimeters.format(min(size.width, size.height), withSymbol: false)
            let long = LengthUnit.millimeters.format(max(size.width, size.height), withSymbol: false)
            var margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0)
            // Defined upright, short edge across, as printers define their papers; the page is turned below. The id is
            // plain ASCII, since a driver may see it; the name is what the print panel shows.
            if PMPaperCreateCustom(printer, "DogTagsCard-\(short)x\(long)mm" as CFString, "Card (\(short) × \(long) mm)" as CFString,
                                   min(width, height), max(width, height), &margins, &customPaper) == noErr {
                paper = customPaper
            }
        }
        defer { if let customPaper { PMRelease(UnsafeRawPointer(customPaper)) } }

        let cardIsWide = size.width > size.height
        var choice = Choice(printerPaperID: paperID, paperSize: .zero, isTurned: false)
        if let paper {
            var width = 0.0, height = 0.0
            PMPaperGetWidth(paper, &width)
            PMPaperGetHeight(paper, &height)
            choice.paperSize = CGSize(width: width, height: height)
            choice.isTurned = (width > height) != cardIsWide && width != height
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
        info.dictionary()[matchedPrinterKey] = currentPrinterID(of: info) ?? ""
        return choice
    }

    /// Matches the paper again after the person picks another printer in the print panel, when the paper it was left
    /// with isn't the card's. A paper they chose themselves on the same printer stands.
    static func refresh(cardSize size: CGSize, in info: NSPrintInfo) {
        let printer = currentPrinterID(of: info) ?? ""
        guard info.dictionary()[matchedPrinterKey] as? String != printer, !fits(info.paperSize, card: size) else { return }
        apply(cardSize: size, to: info)
    }

    // MARK: The printer's papers

    /// Where `apply` notes which printer the paper was matched for.
    private static let matchedPrinterKey = "DogTagsCardPaperPrinter"

    private static func currentPrinterID(of info: NSPrintInfo) -> String? {
        var printer: PMPrinter?
        guard PMSessionGetCurrentPrinter(OpaquePointer(info.pmPrintSession()), &printer) == noErr, let printer else { return nil }
        return PMPrinterGetID(printer) as String?
    }

    /// The printer's own paper for the card, if it has one.
    private static func printerPaper(forCard size: CGSize, on printer: PMPrinter) -> (paper: PMPaper, id: String?)? {
        var list: Unmanaged<CFArray>?
        guard PMPrinterGetPaperList(printer, &list) == noErr, let items = list?.takeUnretainedValue() as? [AnyObject] else { return nil }
        let papers = items.map { OpaquePointer(Unmanaged.passUnretained($0).toOpaque()) as PMPaper }
        let candidates = papers.map { paper -> Candidate in
            var width = 0.0, height = 0.0
            var margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0)
            if PMPaperGetWidth(paper, &width) != noErr || PMPaperGetHeight(paper, &height) != noErr { width = 0; height = 0 }
            PMPaperGetMargins(paper, &margins)
            return Candidate(width: width, height: height, margins: margins.top + margins.left + margins.bottom + margins.right)
        }
        guard let index = bestMatch(forCard: size, among: candidates) else { return nil }
        var id: Unmanaged<CFString>?
        PMPaperGetID(papers[index], &id)
        return (papers[index], id?.takeUnretainedValue() as String?)
    }
}
