import AppKit
import DogTagsKit

/// File ▸ Print Badges: each chosen person's badge prints as a page a side, the size of the card, on the card's own paper.
extension BadgeDocument {
    /// Looks for badges that would print wrong, says which, and then opens the print panel.
    override func printDocument(_ sender: Any?) {
        guard let window = windowControllers.lazy.compactMap({ $0 as? BadgeWindowController }).first else { return super.printDocument(sender) }
        window.printBadges()
    }

    /// Called when a print is asked for some other way: from the Finder, say.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        makeBadgePrintOperation(settings: printSettings)
    }

    /// Every print of the badge comes through here, whoever asked for it, so each one that finishes is noted.
    override func runModalPrintOperation(_ printOperation: NSPrintOperation, delegate: Any?, didRun didRunSelector: Selector?,
                                         contextInfo: UnsafeMutableRawPointer?) {
        let view = printOperation.view as? BadgePrintView
        func finish(_ success: Bool) {
            if success, let view { PrintRecorder.note(printOperation, of: view, in: self) }
            // Tell whoever asked, as AppKit would have.
            guard let delegate = delegate as? NSObject, let didRunSelector, delegate.responds(to: didRunSelector) else { return }
            typealias DidRun = @convention(c) (NSObject, Selector, NSDocument, ObjCBool, UnsafeMutableRawPointer?) -> Void
            unsafeBitCast(delegate.method(for: didRunSelector), to: DidRun.self)(delegate, didRunSelector, self, ObjCBool(success), contextInfo)
        }
        #if DEBUG
        guard PrintRehearsal.allows(printOperation) else { return finish(false) }
        #endif
        super.runModalPrintOperation(printOperation, delegate: PrintRelay(finished: finish),
                                     didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    /// A print operation for the badge's people. The sides and the bleed come from `sides` and `includesBleed` when they're
    /// given, and otherwise from the last print (both sides of a two-sided card, and no bleed, the first time).
    func makeBadgePrintOperation(_ run: BadgeRun? = nil, badges: BadgeChoice? = nil, settings: [NSPrintInfo.AttributeKey: Any] = [:],
                                 sides: OutputSides? = nil, includesBleed: Bool? = nil, problems: ProblemCheck? = nil) -> NSPrintOperation {
        // Text being typed on the card prints as it's been typed so far.
        for case let window as BadgeWindowController in windowControllers { window.canvas.endTextEditing(commit: true) }
        let run = run ?? badgeRun()
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        for (key, value) in settings { info.dictionary()[key.rawValue] = value }

        let choices = BadgePrintChoices(from: info, for: run)
        if let badges, run.isAvailable(badges) { choices.badges = badges }
        if let sides, sides.isAvailable(in: run.design) { choices.sides = sides }
        if let includesBleed { choices.includesBleed = includesBleed }
        choices.store(in: info)
        // The next print starts from this one's sides and bleed.
        choices.onChange = { [weak self] choices in
            if let info = self?.printInfo { choices.store(in: info) }
        }
        CardPaper.apply(cardSize: run.design.size, to: info)

        let view = BadgePrintView(run: run, choices: choices)
        let operation = NSPrintOperation(view: view, printInfo: info)
        view.operation = operation
        operation.jobTitle = BadgeExport.baseName(of: self)
        operation.printPanel.options.formUnion([.showsPaperSize, .showsPreview])
        operation.printPanel.addAccessoryController(BadgePrintAccessory(choices: choices, run: run, problems: problems ?? ProblemCheck(run: run)))
        return operation
    }

    #if DEBUG
    /// Prints `sides` to a PDF file at `url` through the real print operation, with no panels: for the self-test. The
    /// job is only ever saved (`jobDisposition` save), never sent to a printer. Returns whether it printed.
    func debugPrint(to url: URL, sides: [SideKind], includesBleed: Bool = false, badges: BadgeChoice = .design) -> Bool {
        let operation = makeBadgePrintOperation(badges: badges, settings: [.jobDisposition: NSPrintInfo.JobDisposition.save.rawValue, .jobSavingURL: url],
                                                sides: OutputSides(covering: sides), includesBleed: includesBleed)
        // Belt and braces: a job that isn't going to the file doesn't run.
        let info = operation.printInfo
        guard info.jobDisposition == .save, info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] as? URL == url else {
            Swift.print("debugPrint: the job wasn't set to save to \(url.path); nothing printed")
            return false
        }
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        return operation.run()
    }
    #endif
}
