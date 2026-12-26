import AppKit
import DogTagsKit

// File ▸ Print Badges…, Print Directly…, Print on Sheets… and Print History. Prints are the document's (`BadgeDocument+Printing`), DogTags'
// own (`PrintDirectlyFlow`) or a sheet's (`SheetPrintFlow`); this is what comes before them.

extension BadgeWindowController {
    /// Checks these commands' items; nil for items that aren't theirs.
    func validateBatchItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(BadgeCommands.dtPrintDirectly(_:)), #selector(BadgeCommands.dtPrintSheets(_:)), #selector(BadgeCommands.dtShowPrintHistory(_:)):
            return badgeDocument != nil && isFreeToPrint
        default:
            return nil
        }
    }

    /// Prints badges with DogTags' own driver, and no print panel.
    @objc func dtPrintDirectly(_ sender: Any?) { printDirectly() }

    /// Lays badges out on sheets of labels or badge stock.
    @objc func dtPrintSheets(_ sender: Any?) { printOnSheets() }

    /// What's been sent to a printer from this badge, to print some of it again.
    @objc func dtShowPrintHistory(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, let badgeDocument, window.attachedSheet == nil else { return NSSound.beep() }
        PrintHistorySheet.present(on: window, document: badgeDocument) { [weak self] in self?.printAgain($0) }
    }

    /// Prints people chosen in the history again, once its sheet has gone.
    func printAgain(_ request: PrintAgainRequest) {
        Task {
            await printWaitForSheets()
            switch request.way {
            case .badges: printBadges(again: request.people, sides: request.sides)
            case .directly: printDirectly(again: request.people, sides: request.sides)
            case .sheets: printOnSheets(again: request.people, sides: request.sides)
            }
        }
    }

    // MARK: Printing

    /// Prints badges, a page a side: the ones selected in the list, everyone, or `again`. Whatever would print wrong is shown
    /// first, before the print panel opens.
    func printBadges(again: Set<RecordID> = [], sides: OutputSides? = nil) {
        commandsFinishTyping()
        guard let window, badgeDocument != nil, window.attachedSheet == nil else { return NSSound.beep() }
        whenKeysAreReady { [weak self] in self?.startPrintingBadges(again: again, sides: sides) }
    }

    private func startPrintingBadges(again: Set<RecordID>, sides: OutputSides?) {
        guard let window, let document = badgeDocument else { return }
        let run = document.badgeRun(again: again), problems = ProblemCheck(run: run, printing: .init(dotsPerInch: PrinterFacts.dotsPerInch(for: document.printInfo)))
        let starting = BadgePrintChoices(from: document.printInfo, for: run)
        if let sides, sides.isAvailable(in: run.design) { starting.sides = sides }
        guard again.isEmpty || run.count(.again) > 0 else { return sayNobodyIsLeft() }
        let codes = watchSignedCodes(in: run, for: .printing) { (run.records(starting.badges), starting.sides.sides(of: run.design)) }
        Task {
            guard await askAboutProblems(of: run.records(starting.badges), on: starting.sides.sides(of: run.design), found: problems) == .goOn else { return }
            await printWaitForSheets()
            guard await codes.check() == .goOn else { return }
            // The badge was closed in the meantime, or another sheet came up.
            guard isBadgeOpen else { return }
            guard window.attachedSheet == nil else { return NSSound.beep() }
            let operation = document.makeBadgePrintOperation(run, sides: starting.sides, problems: problems)
            document.runModalPrintOperation(operation, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }

    /// Whether nothing is up on the window, and no direct print is between two of its sheets.
    var isFreeToPrint: Bool { window.map { $0.attachedSheet == nil && !PrintDirectlyFlow.isOpen(on: $0) } ?? false }

    /// Opens Print Directly…, with the same badges chosen as Print Badges… would have, and with `printer` picked when there is one.
    func printDirectly(again: Set<RecordID> = [], sides: OutputSides? = nil, on printer: DirectPrinter? = nil) {
        commandsFinishTyping()
        guard badgeDocument != nil, isFreeToPrint else { return NSSound.beep() }
        whenKeysAreReady { [weak self] in
            guard let self, let document = badgeDocument else { return }
            // It can have been chosen twice while the keys were read.
            guard isFreeToPrint else { return NSSound.beep() }
            let run = document.badgeRun(again: again)
            guard again.isEmpty || run.count(.again) > 0 else { return sayNobodyIsLeft() }
            PrintDirectlyFlow(window: self, run: run, sides: sides, printer: printer).showOptions()
        }
    }

    /// Opens Print on Sheets…, with the same badges chosen as Print Badges… would have.
    func printOnSheets(again: Set<RecordID> = [], sides: OutputSides? = nil) {
        commandsFinishTyping()
        guard let window, badgeDocument != nil, window.attachedSheet == nil else { return NSSound.beep() }
        whenKeysAreReady { [weak self] in
            guard let self, let document = badgeDocument else { return }
            let run = document.badgeRun(again: again)
            guard again.isEmpty || run.count(.again) > 0 else { return sayNobodyIsLeft() }
            SheetPrintFlow(window: self, run: run, sides: sides).showOptions()
        }
    }

    /// Everyone picked in Print History has been deleted since: nobody prints, rather than everybody else.
    private func sayNobodyIsLeft() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "The people you chose are no longer in this badge."
        alert.informativeText = "Nothing was printed."
        alert.beginSheetModal(for: window)
    }

    /// Whether the window still has its badge. A closed one mustn't be shown a sheet: that would bring it back.
    var isBadgeOpen: Bool { window != nil && badgeDocument != nil }

    /// Looks for badges that would print wrong, and asks what to do about them. Unless it answers to go on, they aren't to be
    /// printed after all: it was canceled, or the record chosen is being shown instead.
    func askAboutProblems(of records: [BadgeRecord], on sides: [SideKind], found problems: ProblemCheck) async -> ProblemAnswer {
        guard let window else { return .cancel }
        if records.isEmpty { return await askAboutUnsignedCodes(problems.run.design.unsignedCodes(on: sides), on: window, for: .printing) }
        let left = problems.remaining(records), run = problems.run, printing = problems.printing
        if !left.isEmpty {
            do {
                let count = left.count
                problems.keep(try await OutputWork.run(count == 1 ? "Checking the badge…" : "Checking \(count.formatted()) badges…", total: count, on: window) {
                    try await ProblemCheck.find(in: run, records: left, printing: printing, progress: $0)
                }, for: printing)
            } catch {
                return .cancel
            }
        }
        let people = problems.problems(of: records, on: sides)
        guard !people.isEmpty else { return .goOn }
        await printWaitForSheets()
        guard isBadgeOpen, window.attachedSheet == nil else { return .cancel }
        let answer = await ProblemsSheet.ask(on: window, people: people, total: records.count)
        if case let .show(person) = answer { showProblems(of: person) }
        return answer
    }

    /// Asks before the design is printed or exported by itself with a place left empty for a code that can't be signed.
    func askAboutUnsignedCodes(_ codes: [PrintAdvice], on window: NSWindow, for use: ProblemsSheet.Use) async -> ProblemAnswer {
        guard !codes.isEmpty else { return .goOn }
        await printWaitForSheets()
        guard isBadgeOpen, window.attachedSheet == nil else { return .cancel }
        return await Self.unsignedQuestion(codes, for: use).beginSheetModal(for: window) == .alertFirstButtonReturn ? .cancel : .goOn
    }

    static func unsignedQuestion(_ codes: [PrintAdvice], for use: ProblemsSheet.Use = .printing) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = codes.count == 1 ? "A signed code on this badge can’t be made." : "\(codes.count.formatted()) signed codes on this badge can’t be made."
        alert.informativeText = codes.map(\.message).joined(separator: "\n\n")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: use.goOn)
        return alert
    }

    /// Shows someone's badge, on the side with the problem, and their record in the list, ready to be put right.
    func showProblems(of person: PersonProblems) {
        if let side = person.problems.first?.side { controller.showSide(side) }
        controller.select([])
        controller.showRecord(person.id)
        controller.selectRecords([person.id])
        state.sidebarTab = .records
        if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false }
    }

    /// Waits for a sheet that's closing to go, so the window can take the next one.
    func printWaitForSheets() async {
        for _ in 0..<100 where window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
