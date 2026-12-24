import AppKit
import ApplicationServices
import DogTagsKit

/// What printers say about themselves: their ids, papers and resolutions. Nothing here prints, or changes a printer or its queue.
enum PrinterFacts {
    static func printer(of info: NSPrintInfo) -> PMPrinter? {
        var printer: PMPrinter?
        return PMSessionGetCurrentPrinter(OpaquePointer(info.pmPrintSession()), &printer) == noErr ? printer : nil
    }

    /// The id macOS knows a printer by, which stays when it's renamed.
    static func id(of info: NSPrintInfo) -> String? { printer(of: info).flatMap { PMPrinterGetID($0) as String? } }

    // MARK: By name

    /// The printers this Mac has, by the names macOS shows.
    static var names: [String] { NSPrinter.printerNames }

    /// A print info for a printer; the default printer's when there's none with that name.
    static func info(forPrinter name: String?) -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        if let name, let printer = NSPrinter(name: name) { info.printer = printer }
        return info
    }

    static func id(ofPrinter name: String) -> String? { NSPrinter(name: name) == nil ? nil : id(of: info(forPrinter: name)) }

    /// Whether a printer lists paper of a size, in millimeters: a card printer has no Letter paper.
    static func offers(paper size: CGSize, printer name: String) -> Bool {
        guard NSPrinter(name: name) != nil, let printer = printer(of: info(forPrinter: name)) else { return false }
        return PrintPaper.printerPaper(for: size, on: printer, preferring: .ordinary) != nil
    }

    /// How much of each edge of a page a printer can't print on, in millimeters, on its paper of the page's size: nothing when it
    /// has none, or doesn't say.
    static func margins(paper size: CGSize, printer name: String) -> PageMargins {
        guard NSPrinter(name: name) != nil, let printer = printer(of: info(forPrinter: name)),
              let paper = PrintPaper.printerPaper(for: size, on: printer, preferring: .ordinary)?.paper else { return PageMargins() }
        var margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0), width = 0.0, height = 0.0
        guard PMPaperGetMargins(paper, &margins) == noErr, PMPaperGetWidth(paper, &width) == noErr, PMPaperGetHeight(paper, &height) == noErr else { return PageMargins() }
        func length(_ points: Double) -> Double { points.isFinite ? max(Units.millimeters(fromPoints: points), 0) : 0 }
        if (width > height) == (size.width > size.height) || width == height {
            return PageMargins(left: length(margins.left), right: length(margins.right), top: length(margins.top), bottom: length(margins.bottom))
        }
        // The page is turned to the paper, one way or the other: each edge may be either of two.
        let ends = length(max(margins.top, margins.bottom)), sides = length(max(margins.left, margins.right))
        return PageMargins(left: ends, right: ends, top: sides, bottom: sides)
    }

    // MARK: Resolution

    /// The dots per inch a print's barcodes are fitted to, so their bars are whole numbers of dots; nil when the printer doesn't
    /// say.
    static func dotsPerInch(for info: NSPrintInfo) -> Double? {
        guard let printer = printer(of: info) else { return nil }
        var resolution = PMResolution(hRes: 0, vRes: 0)
        let chosen = PMPrinterGetOutputResolution(printer, OpaquePointer(info.pmPrintSettings()), &resolution) == noErr ? resolution.hRes : nil
        var count: UInt32 = 0, offered: [Double] = []
        if PMPrinterGetPrinterResolutionCount(printer, &count) == noErr {
            for index in 0..<min(count, 100) where PMPrinterGetIndexedPrinterResolution(printer, index + 1, &resolution) == noErr {
                offered.append(resolution.hRes)
            }
        }
        return bestResolution(chosen: chosen, offered: offered)
    }

    /// The resolution to fit bars to: the one the print is set to, when the printer says. Otherwise the coarsest it has for good
    /// work, since bars that are whole dots at 300 to the inch are at 600 too.
    static func bestResolution(chosen: Double?, offered: [Double]) -> Double? {
        // Below this is a draft, or a number standing in for one that isn't known (72).
        let least = 150.0
        func isUsable(_ value: Double) -> Bool { value.isFinite && value >= least && value <= 10_000 }
        if let chosen, isUsable(chosen) { return chosen }
        return offered.filter { isUsable($0) && $0 >= 200 }.min() ?? offered.filter(isUsable).max()
    }
}

/// The edges of a page that a printer leaves blank, in millimeters.
nonisolated struct PageMargins: Hashable, Sendable {
    var left = 0.0, right = 0.0, top = 0.0, bottom = 0.0

    var largest: Double { max(left, right, top, bottom) }
}

extension SheetLayout {
    /// How much of the badges at the paper's edges a printer with these margins cuts off, in millimeters, at the worst edge; 0 when
    /// they're all clear of them.
    nonisolated func cutOff(by margins: PageMargins, on sides: [SideKind]) -> Double {
        var layout = self
        layout.startCell = 0
        guard let card = layout.pages(count: 1, sides: [.front]).first?.places.first?.frame else { return 0 }
        let last = card.offsetBy(dx: Double(template.columns - 1) * template.pitchX, dy: Double(template.rows - 1) * template.pitchY)
        return sides.map { side in
            let badges = onPage(card.union(last), side: side)
            return max(margins.left - badges.minX, margins.top - badges.minY, badges.maxX - (template.paperWidth - margins.right),
                       badges.maxY - (template.paperHeight - margins.bottom), 0)
        }.max() ?? 0
    }
}
