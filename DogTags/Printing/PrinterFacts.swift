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
