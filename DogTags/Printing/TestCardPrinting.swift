import AppKit
import DogTagsKit

/// Prints Printer Doctor's test card, through the same panel and the same pages as any badge. It's nobody's badge, so it's in no
/// badge's history.
enum TestCardPrinting {
    static func print(on printer: PrinterRegistry.Printer, from window: NSWindow?) {
        // Its sheet can be on its way out still.
        guard window?.attachedSheet == nil, let found = NSPrinter(name: printer.name) else { return NSSound.beep() }
        let info = NSPrintInfo()
        info.printer = found
        run(operation(for: printer, info: info), on: window)
    }

    /// The print, ready to run.
    static func operation(for printer: PrinterRegistry.Printer, info: NSPrintInfo) -> NSPrintOperation {
        let choices = printer.report.queue.map { PrinterRegistry.shared.choices(forQueue: $0) } ?? PrinterChoices()
        let run = BadgeRun(design: design(for: printer.profile, choices: choices), assets: AssetStore())
        let sides = BadgePrintChoices(badges: .design, sides: .standard(for: run.design), includesBleed: false)
        // The card says what it's printed with, so it's laid out again when that changes in the panel.
        return BadgePrint.operation(for: run, choices: sides, info: info, title: "Test Card", problems: ProblemCheck(run: run)) { design(for: $0.profile, choices: $1) }
    }

    static func run(_ operation: NSPrintOperation, on window: NSWindow?, finished: @escaping (Bool) -> Void = { _ in }) {
        guard let view = operation.view as? BadgePrintView else { return }
        #if DEBUG
        guard PrintRehearsal.allows(operation) else { return finished(false) }
        #endif
        BadgePrint.run(operation, of: view, on: window, begin: { relay in
            guard let window else { return relay.printOperationDidRun(operation, success: operation.run(), contextInfo: nil) }
            operation.runModal(for: window, delegate: relay, didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }, note: nil, finished: finished)
    }

    /// The card for a printer, on the first size of card it takes.
    static func design(for profile: PrinterProfile, choices: PrinterChoices) -> BadgeDesign {
        let stock = profile.match?.model?.cards.lazy.compactMap { CardStock.standard(id: $0) }.first ?? .cr80
        return TestCard.design(for: profile, choices: choices, stock: stock)
    }
}
