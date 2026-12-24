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
