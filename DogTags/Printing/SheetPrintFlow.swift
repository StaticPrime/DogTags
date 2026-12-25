import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

/// Print on Sheets…, from its options to the print. Its screens are sheets on the badge's window, one at a time: another one
/// takes the place of the options, which come back afterwards as they were. That includes the print panel, so canceling it
/// goes back to the options.
final class SheetPrintFlow {
    private let badgeWindow: BadgeWindowController
    let model: PrintSheetsModel
    /// Looks at the signed codes again before the sheets are printed or saved.
    private let codes: SignedCodeWatch
    /// The screen showing, unless it's one of macOS's panels.
    private(set) var sheet: PhotoSheet?
    /// What the screen showing works on.
    private(set) var editor: SheetEditorModel?
    private(set) var alignment: AlignmentModel?
    #if DEBUG
    /// The last one opened, for checks.
    private(set) static weak var latest: SheetPrintFlow?
    #endif

    init(window: BadgeWindowController, run: BadgeRun, sides: OutputSides? = nil) {
        badgeWindow = window
        let model = PrintSheetsModel(run: run, sides: sides, unit: window.state.units)
        self.model = model
        codes = window.watchSignedCodes(in: run, for: .printing) { (run.records(model.choice), model.sides.sides(of: run.design)) }
        #if DEBUG
        Self.latest = self
        #endif
    }

    private var window: NSWindow? { badgeWindow.window }

    private func show(_ title: String, isResizable: Bool = false, @ViewBuilder _ content: @escaping () -> some View) {
        guard let window, badgeWindow.isBadgeOpen else { return }
        // Let go of the sheet however it closes, even when the badge's window does first.
        let shown = PhotoSheet.present(on: window, title: title, cleanUp: { [weak self] in self?.sheet = nil }) { _ in content() }
        if isResizable { shown.window.styleMask.insert(.resizable) }
        sheet = shown
    }

    private func closeSheet() {
        sheet?.close()
        sheet = nil
        editor = nil
        alignment = nil
    }

    // MARK: Screens

    func showOptions() {
        closeSheet()
        // On a small window, no taller than it is.
        show("Print on Sheets", isResizable: true) { [self] in PrintSheetsSheet(model: model, flow: self) }
        guard let window, let sheet = sheet?.window, let content = sheet.contentView else { return }
        let room = window.contentLayoutRect.height - 20, size = content.frame.size
        if size.height > room { sheet.setContentSize(NSSize(width: size.width, height: max(room, 400))) }
    }

    func cancel() {
        model.problems.stop()
        model.remember()
        closeSheet()
    }

    func editSheet(isNew: Bool) {
        let taken = model.library.all.map(\.name), editor = SheetEditorModel(from: model.sheet, isNew: isNew, unit: model.unit, takenNames: taken)
        closeSheet()
        self.editor = editor
        show(isNew ? "New Sheet" : "Edit Sheet") { [self] in
            SheetEditor(model: editor, save: { sheet in
                self.model.keep(sheet)
                self.showOptions()
            }, cancel: showOptions)
        }
    }

    func align() {
        guard let printer = model.printer else { return }
        show(AlignmentModel(printer: printer, layout: model.layout))
    }

    private func show(_ alignment: AlignmentModel) {
        closeSheet()
        self.alignment = alignment
        show("Align Printer") { [self] in
            AlignPrinterSheet(model: alignment, printTestPage: { self.printTestPage(for: alignment) }, done: {
                self.model.alignmentChanged()
                self.showOptions()
            })
        }
    }

    /// Prints a test page, and comes back to what's read off it. The back is there when the badges print on both sides.
    func printTestPage(for alignment: AlignmentModel) {
        closeSheet()
        let sides = alignment.readsBack ? [.front, .back] : model.sides.sides(of: model.run.design)
        let view = AlignmentPrintView(layout: alignment.layout, sides: sides)
        run(view.makeOperation(printer: alignment.printer, title: "Test Page")) { operation, isDone in
            if isDone { alignment.testPagePrinted(on: operation.printInfo.printer.name) }
            self.show(alignment)
        }
    }

    // MARK: Problems

    /// Shows who would print wrong, from the note in the options.
    func showProblems() {
        // They can be printed from there, or one of them shown.
        model.remember()
        Task {
            closeSheet()
            await badgeWindow.printWaitForSheets()
            guard let window, let people = model.peopleWithProblems, !people.isEmpty else { return showOptions() }
            switch await ProblemsSheet.ask(on: window, people: people, total: model.badgeCount) {
            case .goOn: printPages()
            case .cancel: showOptions()
            case let .show(person): badgeWindow.showProblems(of: person)
            }
        }
    }

    // MARK: Printing

    func print() {
        model.remember()
        closeSheet()
        Task {
            await badgeWindow.printWaitForSheets()
            let sides = model.sides.sides(of: model.run.design)
            // What was found while the options were up can be from before a key went.
            let problems = codes.hasLostAKey ? ProblemCheck(run: model.run, printing: model.problems.printing) : model.problems
            codes.startAgain()
            switch await badgeWindow.askAboutProblems(of: model.run.records(model.choice), on: sides, found: problems) {
            case .goOn: printPages()
            case .cancel: showOptions()
            case .show: break
            }
        }
    }

    /// Prints the sheets, unless a key has gone since their codes were looked at and they're not to print without it. With the settings a
    /// print was `held` with as Print was pressed, it goes on without the panel.
    private func printPages(as held: NSPrintInfo? = nil) {
        Task {
            await badgeWindow.printWaitForSheets()
            switch await codes.check() {
            case .goOn: startPrinting(as: held)
            case .cancel: showOptions()
            case .show: break
            }
        }
    }

    private func startPrinting(as held: NSPrintInfo?) {
        guard let document = badgeWindow.badgeDocument else { return }
        let view = SheetPrintView(job: model.job), operation = view.makeOperation(printer: model.printer, title: BadgeExport.baseName(of: document))
        if let held {
            operation.printInfo = held
            operation.showsPrintPanel = false
        } else if model.run.design.hasSignedCodes {
            let panel = CardPrintPanel()
            panel.options = operation.printPanel.options
            panel.takeOver = { [codes] in codes.holds($0) }
            operation.printPanel = panel
        }
        run(operation) { operation, isDone in
            if let held = self.codes.takeHeld() { return self.printPages(as: held) }
            guard isDone else { return self.showOptions() }
            PrintRecorder.note(operation, of: view, in: document)
        }
    }

    /// Runs a print on the window once the screen before it has gone.
    private func run(_ operation: NSPrintOperation, finished: @escaping (NSPrintOperation, Bool) -> Void) {
        Task {
            await badgeWindow.printWaitForSheets()
            guard let window, badgeWindow.isBadgeOpen else { return }
            PrintRecorder.run(operation, on: window) { finished(operation, $0) }
        }
    }

    // MARK: PDF

    func savePDF() {
        model.remember()
        closeSheet()
        Task {
            await badgeWindow.printWaitForSheets()
            let run = model.run, records = run.records(model.choice), sides = model.sides.sides(of: run.design)
            let codes = badgeWindow.watchSignedCodes(in: run) { (records, sides) }
            // Canceled, it goes back to the options.
            switch await badgeWindow.askAboutSignedCodes(in: run, of: records, on: sides) {
            case .goOn: break
            case .cancel: return showOptions()
            case .show: return
            }
            await badgeWindow.printWaitForSheets()
            guard let window, let document = badgeWindow.badgeDocument else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = BadgeExport.baseName(of: document) + " – Sheets.pdf"
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return showOptions() }
            await badgeWindow.printWaitForSheets()
            await writePDF(to: url, codes: codes)
        }
    }

    /// Writes the sheets to a PDF, where the save panel said. Canceled, it goes back to the options, and so it does when a key has gone
    /// since `codes` were looked at and that's not to be.
    func writePDF(to url: URL, codes: SignedCodeWatch? = nil) async {
        guard let window else { return }
        switch await codes?.check() ?? .goOn {
        case .goOn: break
        case .cancel: return showOptions()
        case .show: return
        }
        let job = model.job
        do {
            try await OutputWork.run("Saving \(job.pages.count.formatted()) pages…", total: job.pages.count, on: window) { progress in
                try await FinishedFile.write(to: url) { try await job.writePDF(to: $0, progress: progress) }
            }
        } catch is CancellationError {
            showOptions()
        } catch {
            badgeWindow.showExportProblem(error.localizedDescription)
        }
    }
}
