import AppKit
import ApplicationServices
import DogTagsKit

/// Sets a print's paper to the card. Card printers sent their default paper print the card at the wrong size (a quarter
/// of it, say), so the paper is never left to chance: it's the printer's own paper of the card's size when it has one,
/// and otherwise a custom paper the size of the card with no margins. The page is turned to match the card and
/// centered, with no margins of its own.
enum CardPaper {
    typealias Candidate = PrintPaper.Candidate

    /// Which of `papers` is the card's (see `PrintPaper.bestMatch`): a printer's borderless twin of a size wins.
    static func bestMatch(forCard size: CGSize, among papers: [Candidate]) -> Int? {
        PrintPaper.bestMatch(for: size, among: papers, preferring: .borderless)
    }

    /// Whether a paper size, in points, is the card's (within the tolerance, either way round).
    static func fits(_ paper: CGSize, card size: CGSize) -> Bool { PrintPaper.fits(paper, size) }

    /// Gives `info` the card's paper on its current printer. `size` is the card's, in millimeters.
    @discardableResult
    static func apply(cardSize size: CGSize, to info: NSPrintInfo) -> PrintPaper.Choice {
        PrintPaper.apply(size, preferring: .borderless, name: ("DogTagsCard", "Card"), to: info)
    }

    /// Gives `info` one of the papers a printer offers for cards, turned the way the card is. `size` is the card's, in millimeters.
    @discardableResult
    static func apply(_ paper: CardPaperOption, cardSize size: CGSize, to info: NSPrintInfo) -> PrintPaper.Choice {
        let short = Units.millimeters(fromPoints: min(paper.size.width, paper.size.height)), long = Units.millimeters(fromPoints: max(paper.size.width, paper.size.height))
        let isWide = size.width > size.height
        return PrintPaper.apply(CGSize(width: isWide ? long : short, height: isWide ? short : long), preferring: .borderless, name: ("DogTagsCard", "Card"),
                                id: paper.id, to: info)
    }

    /// The paper a print is on, as its printer calls it, and as its driver does.
    static func paper(of info: NSPrintInfo) -> String? {
        var paper: PMPaper?, id: Unmanaged<CFString>?
        guard PMGetPageFormatPaper(OpaquePointer(info.pmPageFormat()), &paper) == noErr, let paper, PMPaperGetID(paper, &id) == noErr else { return nil }
        return id?.takeUnretainedValue() as String?
    }

    static func driverPaper(of info: NSPrintInfo) -> String? {
        var paper: PMPaper?, name: Unmanaged<CFString>?
        guard PMGetPageFormatPaper(OpaquePointer(info.pmPageFormat()), &paper) == noErr, let paper, PMPaperGetPPDPaperName(paper, &name) == noErr else { return nil }
        return name?.takeUnretainedValue() as String?
    }

    /// Matches the paper again after the person picks another printer in the print panel, even when what it was left with is about
    /// the card's size: that's the last printer's, and a dot off this one's. A paper they chose themselves on the same printer stands.
    static func refresh(cardSize size: CGSize, in info: NSPrintInfo) {
        guard PrintPaper.hasNewPrinter(info) else { return }
        apply(cardSize: size, to: info)
    }
}

/// Sets a print's paper to a sheet of badges, at its real size.
enum SheetPaper {
    /// Gives `info` the sheet's paper on its current printer: its ordinary paper, not a borderless twin that stretches the page.
    @discardableResult
    static func apply(_ size: CGSize, to info: NSPrintInfo) -> PrintPaper.Choice {
        PrintPaper.apply(size, preferring: .ordinary, name: ("DogTagsSheet", "Sheet"), to: info)
    }

    /// Matches the paper again after another printer is picked in the print panel, which doesn't offer papers for a sheet.
    static func refresh(_ size: CGSize, in info: NSPrintInfo) {
        if PrintPaper.hasNewPrinter(info) || !PrintPaper.fits(info.paperSize, size) { apply(size, to: info) }
    }

    /// A paper's name, for the sizes people know by one, and otherwise its size: "Letter", "210 × 100 mm".
    static func name(of size: CGSize) -> String {
        func isAbout(_ width: Double, _ height: Double) -> Bool {
            abs(min(size.width, size.height) - width) < 1 && abs(max(size.width, size.height) - height) < 1
        }
        if isAbout(215.9, 279.4) { return "Letter" }
        if isAbout(210, 297) { return "A4" }
        let millimeters = LengthUnit.millimeters
        return "\(millimeters.format(size.width, withSymbol: false)) × \(millimeters.format(size.height))"
    }
}
