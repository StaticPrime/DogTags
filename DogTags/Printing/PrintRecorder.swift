import AppKit
import DogTagsKit

/// Runs prints of badges, and notes the ones that finish in the badge's history.
enum PrintRecorder {
    /// Runs a print, with its panel, as a sheet on `window`. `finished` is called once it's over, with whether it went through: not
    /// when it was canceled or failed.
    static func run(_ operation: NSPrintOperation, on window: NSWindow, finished: @escaping (Bool) -> Void) {
        #if DEBUG
        guard PrintRehearsal.allows(operation) else { return finished(false) }
        #endif
        let relay = PrintRelay(finished: finished)
        operation.runModal(for: window, delegate: relay, didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    /// Whether a finished print went to a printer. One saved as a PDF from the print panel, or opened in Preview, printed no cards.
    static func wasSentToPrinter(_ info: NSPrintInfo) -> Bool {
        #if DEBUG
        if PrintRehearsal.file != nil, PrintRehearsal.countsAsSent { return true }
        #endif
        return info.jobDisposition == .spool
    }

    /// Notes a finished print. The design on its own isn't anybody's badge, so it isn't kept. When a range of pages left out some
    /// people's backs or fronts, they're noted apart from the others, with the side that was sent.
    static func note(_ operation: NSPrintOperation, of view: any BadgePrinting, in document: BadgeDocument) {
        let info = operation.printInfo, sent = view.sent
        guard wasSentToPrinter(info), !sent.isEmpty else { return }
        let copies = info.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] as? Int ?? 1
        let date = Date(), jobs = sent.map {
            PrintJob(date: date, printer: info.printer.name, sides: $0.sides, copies: max(copies, 1), records: view.run.people($0.records))
        }
        // The people whose badges are whole are listed first, which is last here.
        document.editHistory { $0.jobs.append(contentsOf: jobs.reversed()) }
    }
}

/// Hears from AppKit when a print is over. It keeps itself until then, since a print operation doesn't keep its delegate.
final class PrintRelay: NSObject {
    private var finished: ((Bool) -> Void)?
    private var keeper: PrintRelay?

    init(finished: @escaping (Bool) -> Void) {
        self.finished = finished
        super.init()
        keeper = self
    }

    /// For `NSPrintOperation.runModal`, and with the document in place of the operation, for `NSDocument.runModalPrintOperation`.
    @objc func printOperationDidRun(_ sender: Any?, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let finished = finished
        self.finished = nil
        keeper = nil
        // Once the panel's sheet has gone.
        DispatchQueue.main.async { finished?(success) }
    }
}

#if DEBUG
/// Checks run the app's own print commands with this on: every print goes to a PDF file, with no panels, and one that wouldn't
/// isn't run. Nothing reaches a printer.
enum PrintRehearsal {
    /// Where the next print is saved; while it's set, no print can do anything else.
    static var file: URL?
    /// Whether a print saved to the file counts as sent, to check what's noted in the history.
    static var countsAsSent = false
    /// Changes a print's settings, as a person does in the print panel; returning false cancels it there.
    static var panel: ((NSPrintOperation) -> Bool)?
    /// The last print rehearsed.
    private(set) static var last: NSPrintOperation?
    private(set) static var count = 0

    static func allows(_ operation: NSPrintOperation) -> Bool {
        guard let file else { return true }
        count += 1
        last = operation
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard panel?(operation) ?? true else { return false }
        let info = operation.printInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = file
        guard info.jobDisposition == .save, info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] as? URL == file,
              !operation.showsPrintPanel else {
            print("PrintRehearsal: the print wasn't set to save to a file; it didn't run")
            return false
        }
        return true
    }
}
#endif
