import AppKit
import DogTagsKit

/// Everything Printer Doctor does besides looking, in one place, so a check can put its own here and nothing is opened, copied or
/// printed. There's nothing here that runs a command or changes a printer.
struct DoctorActions {
    /// Printers & Scanners in System Settings.
    static let printerSettings = URL(string: "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension")!

    var open: (URL) -> Void = { url in
        if !NSWorkspace.shared.open(url) { NSSound.beep() }
    }
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var printTestCard: (PrinterRegistry.Printer, NSWindow?) -> Void = { TestCardPrinting.print(on: $0, from: $1) }
    var saveTestCard: (DoctorPrinter, NSWindow?) -> Void = { TestCardFile.save(for: $0, on: $1) }
    /// Whether there's a badge open to print, and Print Directly for the one in front.
    var hasBadge: () -> Bool = { frontBadge != nil }
    var printDirectly: (DirectPrinter) -> Void = { printer in
        guard let badge = frontBadge else { return NSSound.beep() }
        badge.window?.makeKeyAndOrderFront(nil)
        badge.printDirectly(on: printer)
    }
    var printTestCardDirectly: (DirectPrinter, NSWindow?) -> Void = { printer, window in
        guard let window, window.attachedSheet == nil, !PrintDirectlyFlow.isOpen(on: window) else { return NSSound.beep() }
        PrintDirectlyFlow(testCardFor: printer, on: window).showOptions()
    }

    /// The badge that was in front last, if it's free to print.
    private static var frontBadge: BadgeWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? BadgeWindowController }.first { $0.isBadgeOpen && $0.isFreeToPrint }
    }

    /// Does what a finding's button says. A maker's page opens only if it's a web page: the address comes from a file.
    func carryOut(_ remedy: PrinterFinding.Remedy) {
        switch remedy {
        case let .openPage(url):
            guard ["https", "http"].contains(url.scheme?.lowercased()) else { return NSSound.beep() }
            open(url)
        case .openPrinterSettings: open(Self.printerSettings)
        case let .copyCommand(command): copy(command)
        }
    }
}
