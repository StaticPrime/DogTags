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

    /// Notes what a print of badges has sent, in place of `earlier`, what was noted of the same print before. The design on its own
    /// isn't anybody's badge, so it isn't kept. Gives back the jobs noted.
    static func note(_ print: SentPrint, of run: BadgeRun, in document: BadgeDocument, at date: Date? = nil, inPlaceOf earlier: [PrintJob] = []) -> [PrintJob] {
        let date = date ?? earlier.first?.date ?? Date()
        // The people whose badges are whole are listed first, which is last here.
        let jobs: [PrintJob] = print.badges.reversed().map {
            PrintJob(date: date, printer: print.printer, sides: $0.sides, copies: print.copies, records: run.people($0.records))
        }
        guard !jobs.isEmpty || !earlier.isEmpty else { return [] }
        document.editHistory { history in
            history.jobs.removeAll { job in earlier.contains { $0.id == job.id } }
            history.jobs.append(contentsOf: jobs)
        }
        return jobs
    }

    /// Notes a finished print. The design on its own isn't anybody's badge, so it isn't kept. When a range of pages left out some
    /// people's backs or fronts, they're noted apart from the others, with the side that was sent.
    static func note(_ operation: NSPrintOperation, of view: any BadgePrinting, in document: BadgeDocument) {
        _ = note(SentPrint(view.sent, with: operation.printInfo), of: view.run, in: document)
    }
}

/// Hears from AppKit when a print is over. It keeps itself until then, since a print operation doesn't keep its delegate.
final class PrintRelay: NSObject {
    private var finished: ((Bool) -> Void)?
    private var keeper: PrintRelay?
    #if DEBUG
    /// How many prints aren't over, for checks to wait for.
    private(set) static var underWay = 0
    #endif

    init(finished: @escaping (Bool) -> Void) {
        self.finished = finished
        super.init()
        keeper = self
        #if DEBUG
        Self.underWay += 1
        #endif
    }

    /// For `NSPrintOperation.runModal`, and with the document in place of the operation, for `NSDocument.runModalPrintOperation`.
    @objc func printOperationDidRun(_ sender: Any?, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let finished = finished
        self.finished = nil
        keeper = nil
        // Once the panel's sheet has gone.
        DispatchQueue.main.async {
            finished?(success)
            #if DEBUG
            if finished != nil { Self.underWay -= 1 }
            #endif
        }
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
    /// Where each job is saved, of a print that's sent in several: nil fails it.
    static var jobFile: ((NSPrintOperation) -> URL?)?
    /// Called as each page is drawn.
    static var drawing: ((NSPrintOperation) -> Void)?
    /// The last print rehearsed.
    private(set) static var last: NSPrintOperation?
    private(set) static var count = 0

    static func allows(_ operation: NSPrintOperation) -> Bool {
        guard var file else { return true }
        count += 1
        last = operation
        operation.showsProgressPanel = false
        let info = operation.printInfo
        if operation.showsPrintPanel, operation.printPanel is CardPrintPanel {
            // This one answers by itself, without being shown (see `answer`), so the way through it is the app's own.
            asked = operation
        } else if (operation.view as? BadgePrintView)?.job != nil {
            // One of several jobs, after the panel: nothing's chosen for it any more.
            operation.showsPrintPanel = false
            if let jobFile {
                guard let own = jobFile(operation) else { return false }
                file = own
            }
        } else {
            operation.showsPrintPanel = false
            guard panel?(operation) ?? true else { return false }
        }
        return save(info, to: file, of: operation)
    }

    /// The print whose panel is to answer by itself.
    private static weak var asked: NSPrintOperation?

    /// What someone would have done in the panel, which isn't shown: true for Print.
    static func answer(for info: NSPrintInfo) -> Bool {
        guard let file, let operation = asked, operation.printInfo === info else {
            print("PrintRehearsal: a print panel wasn't expected; it's canceled")
            return false
        }
        asked = nil
        guard panel?(operation) ?? true else { return false }
        return save(info, to: file, of: operation)
    }

    /// Whether a print can be saved at a place. macOS sends one that can't be to the printer instead, and says it went well.
    static func canSave(to file: URL) -> Bool {
        let files = FileManager.default, trial = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        guard file.isFileURL, (try? Data([0]).write(to: trial)) != nil else { return false }
        try? files.removeItem(at: trial)
        var isFolder: ObjCBool = false
        return !files.fileExists(atPath: file.path, isDirectory: &isFolder) || !isFolder.boolValue && files.isWritableFile(atPath: file.path)
    }

    /// Makes sure a print can only go to a file.
    private static func save(_ info: NSPrintInfo, to file: URL, of operation: NSPrintOperation) -> Bool {
        guard canSave(to: file) else {
            print("PrintRehearsal: the print can't be saved to its file; it didn't run")
            return false
        }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = file
        guard info.jobDisposition == .save, info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] as? URL == file,
              !operation.showsPrintPanel || operation.printPanel is CardPrintPanel else {
            print("PrintRehearsal: the print wasn't set to save to a file; it didn't run")
            return false
        }
        return true
    }
}
#endif
