import AppKit
import DogTagsKit

/// File ▸ Print Badges: each chosen person's badge prints as a page a side, the size of the card, on the card's own paper.
extension BadgeDocument {
    /// Looks for badges that would print wrong, says which, and then opens the print panel.
    override func printDocument(_ sender: Any?) {
        guard let window = windowControllers.lazy.compactMap({ $0 as? BadgeWindowController }).first else { return super.printDocument(sender) }
        window.printBadges()
    }

    /// A print asked for some other way, from the Finder, say, waits for the keys that sign its codes.
    override func print(withSettings printSettings: [NSPrintInfo.AttributeKey: Any], showPrintPanel: Bool, delegate: Any?, didPrint didPrintSelector: Selector?,
                        contextInfo: UnsafeMutableRawPointer?) {
        func begin() {
            // One that leaves a code out never prints quietly: the panel says so, even when nobody asked to see it.
            super.print(withSettings: printSettings, showPrintPanel: showPrintPanel || design.leavesOutACode, delegate: delegate, didPrint: didPrintSelector,
                        contextInfo: contextInfo)
        }
        guard design.hasSignedCodes, !SigningKeys.shared.isReady else { return begin() }
        Task {
            await SigningKeys.shared.load()
            begin()
        }
    }

    /// Called when a print is asked for some other way: from the Finder, say.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        makeBadgePrintOperation(settings: printSettings)
    }

    /// Every print of the badge comes through here, whoever asked for it, so each one that finishes is noted.
    override func runModalPrintOperation(_ printOperation: NSPrintOperation, delegate: Any?, didRun didRunSelector: Selector?,
                                         contextInfo: UnsafeMutableRawPointer?) {
        func finish(_ success: Bool) {
            // Tell whoever asked, as AppKit would have.
            guard let delegate = delegate as? NSObject, let didRunSelector, delegate.responds(to: didRunSelector) else { return }
            typealias DidRun = @convention(c) (NSObject, Selector, NSDocument, ObjCBool, UnsafeMutableRawPointer?) -> Void
            unsafeBitCast(delegate.method(for: didRunSelector), to: DidRun.self)(delegate, didRunSelector, self, ObjCBool(success), contextInfo)
        }
        // A key can be deleted while the panel is up, or between one job and the next.
        let codes = (printOperation.view as? BadgePrintView).flatMap { view in
            windowControllers.lazy.compactMap { $0 as? BadgeWindowController }.first?.watchSignedCodes(in: view.run, for: .printing) { (view.pages.records, view.pages.sides) }
        }
        var noted: [PrintJob] = []
        func run(_ operation: NSPrintOperation) {
            #if DEBUG
            guard PrintRehearsal.allows(operation) else { return finish(false) }
            #endif
            func begin(_ relay: PrintRelay) {
                super.runModalPrintOperation(operation, delegate: relay, didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
            }
            guard let view = operation.view as? BadgePrintView else { return begin(PrintRelay(finished: finish)) }
            BadgePrint.run(operation, of: view, on: windowForSheet, codes: codes, begin: begin, note: { [weak self] in
                guard let self else { return }
                noted = PrintRecorder.note($0, of: view.run, in: self, inPlaceOf: noted)
            }, finished: { success in
                guard let codes, let held = codes.takeHeld() else { return finish(success) }
                Task {
                    guard await codes.check() == .goOn else { return finish(false) }
                    run(BadgePrint.goingOn(operation, of: view, with: held))
                }
            })
        }
        run(printOperation)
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
        return BadgePrint.operation(for: run, choices: choices, info: info, title: BadgeExport.baseName(of: self), problems: problems ?? ProblemCheck(run: run))
    }

    #if DEBUG
    /// Prints `sides` to a PDF file at `url` through the real print operation, with no panels: for the self-test. The
    /// job is only ever saved (`jobDisposition` save), never sent to a printer. Returns whether it printed.
    func debugPrint(to url: URL, sides: [SideKind], includesBleed: Bool = false, badges: BadgeChoice = .design) -> Bool {
        // The same pages come out whatever printer this Mac has.
        let standIn = CardPrinters.standIn
        CardPrinters.standIn = standIn ?? { _ in nil }
        defer { CardPrinters.standIn = standIn }
        let operation = makeBadgePrintOperation(badges: badges, settings: [.jobDisposition: NSPrintInfo.JobDisposition.save.rawValue, .jobSavingURL: url],
                                                sides: OutputSides(covering: sides), includesBleed: includesBleed)
        // Belt and braces: a job that isn't going to the file doesn't run.
        let info = operation.printInfo
        guard info.jobDisposition == .save, info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] as? URL == url, PrintRehearsal.canSave(to: url) else {
            Swift.print("debugPrint: the job wasn't set to save to \(url.path); nothing printed")
            return false
        }
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        return operation.run()
    }
    #endif
}
