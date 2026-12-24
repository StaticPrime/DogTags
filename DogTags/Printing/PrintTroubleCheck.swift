#if DEBUG
import AppKit
import DogTagsKit

/// The part of `PrintCheck` about things that go wrong or change along the way: people deleted before they're printed again, ranges of
/// pages, badges closed while they're looked at, exports that fail, and clicks that aren't quite clicks.
extension PrintCheck {
    static func checkTrouble() async {
        await checkPeopleGone()
        await checkPageRanges()
        await checkUndoAfterPrint()
        await checkFailedExport()
        await checkPrintFromProblems()
        await checkClosedBadge()
        await checkClicks()
    }

    private static func close(_ sheet: NSWindow?, on window: NSWindow) async {
        if let sheet { window.endSheet(sheet) }
        _ = await wait(5) { window.attachedSheet == nil }
    }

    /// Printing again someone who's been deleted since.
    private static func checkPeopleGone() async {
        let bench = PrintBench.open(PrintBench.design(people: 4)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        let ids = document.design.data.records.map(\.id), count = PrintRehearsal.count
        for (name, start) in [("Print Badges…", { bench.window.printBadges(again: [UUID()]) }), ("Print on Sheets…", { bench.window.printOnSheets(again: [UUID()]) })] {
            start()
            _ = await wait(3) { PrintBench.button("OK", in: window.attachedSheet) != nil || PrintRehearsal.count > count }
            check("\(name) says so when the people chosen are gone, and prints nobody else", PrintRehearsal.count == count
                  && PrintBench.words(in: window.attachedSheet).contains("The people you chose are no longer in this badge."), PrintBench.words(in: window.attachedSheet))
            await close(window.attachedSheet, on: window)
        }
        check("those still there can be printed", document.badgeRun(again: [ids[2], UUID()]).records(.again).map(\.id) == [ids[2]])
    }

    /// A range of pages that stops between someone's front and back.
    private static func checkPageRanges() async {
        let bench = PrintBench.open(PrintBench.design(people: 4)), document = bench.document, ids = document.design.data.records.map(\.id)
        defer { PrintBench.close(document) }
        PrintRehearsal.countsAsSent = true
        defer {
            PrintRehearsal.countsAsSent = false
            PrintRehearsal.panel = nil
        }
        func ask(for pages: ClosedRange<Int>) {
            PrintRehearsal.panel = { operation in
                operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: pages.lowerBound,
                                                                   NSPrintInfo.AttributeKey.lastPage.rawValue: pages.upperBound])
                return true
            }
        }
        ask(for: 1...3)
        let pdf = await printBadges(bench)
        let model = PrintHistoryModel(document: document)
        check("someone whose back was left out is noted with their front alone", pdf?.count == 3 && model.jobs.map(\.sides) == [[.front, .back], [.front]]
              && model.jobs.map { $0.records.map(\.id) } == [[ids[0]], [ids[1]]], "\(model.jobs.map { ($0.sides, $0.records.map(\.name)) })")
        check("and the history says so", model.jobs.last.map { model.detail(of: $0).hasPrefix("1 badge · fronts only") } == true, model.jobs.map { model.detail(of: $0) }.joined(separator: ", "))
        check("printing them again prints that side", { model.shownJob = model.jobs.last?.id; return model.request(.badges).sides == .front }())

        document.editHistory { $0.jobs = [] }
        guard let flow = await openSheets(bench) else { return check("Print on Sheets… opens", false) }
        flow.model.sheetID = "letter-badge-4x3"
        ask(for: 1...1)
        _ = await printSheets(bench, flow)
        check("a sheet whose back was left out is noted as fronts", document.history.jobs.map(\.sides) == [[.front]] && document.history.jobs.first?.records.map(\.id) == ids,
              "\(document.history.jobs.map { ($0.sides, $0.records.count) })")
    }

    /// Undoing an edit from before the last save takes away one change, and a print adds one: together they mustn't look like none.
    private static func checkUndoAfterPrint() async {
        for undoesFirst in [false, true] {
            let bench = PrintBench.open(PrintBench.design(people: 2)), document = bench.document, controller = bench.window.controller!, window = bench.window.window!
            let file = PrintBench.folder.appendingPathComponent("Undone \(undoesFirst).dogtags"), person = controller.data.records[0], field = controller.data.fields[0].id
            let order = undoesFirst ? "undoing, then printing" : "printing, then undoing"
            // Undo steps end with the event they're made in, and with nobody at the Mac there may be none: a step still open when the save
            // begins would count as a change after it.
            func rest() async {
                NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
                    .map { NSApp.postEvent($0, atStart: false) }
                try? await Task.sleep(for: .milliseconds(150))
            }
            controller.setValue("Zoe Lind", for: field, in: person.id)
            await rest()
            let isSaved = await withCheckedContinuation { saved in
                document.save(to: file, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { saved.resume(returning: $0 == nil) }
            }
            await rest()
            check("a badge that's saved has nothing to save", isSaved && !document.isDocumentEdited && !document.hasUnautosavedChanges,
                  "\(isSaved), \(document.isDocumentEdited), \(document.hasUnautosavedChanges)")
            if undoesFirst { document.undoManager?.undo() }
            await rest()
            document.editHistory { $0.jobs.append(PrintJob(printer: "Card Printer", sides: [.front], records: [PrintedRecord(id: person.id, name: "Zoe Lind")])) }
            await rest()
            if !undoesFirst { document.undoManager?.undo() }
            await rest()
            check("\(order) leaves something to save", controller.data.records[0][field] == PrintBench.name(0) && document.isDocumentEdited && document.hasUnautosavedChanges,
                  "\(document.isDocumentEdited), \(document.hasUnautosavedChanges), \(controller.data.records[0][field])")
            // As a person would close it, which saves it.
            window.performClose(nil)
            let isClosed = await wait(10) { !window.isVisible }
            let read = (try? Data(contentsOf: file)).flatMap { try? BadgeFile.read($0) }
            check("and closing the badge saves it", isClosed && read?.history.jobs.count == 1 && read?.design.data.records.first?[field] == PrintBench.name(0),
                  "closed: \(isClosed), \(read?.history.jobs.count ?? -1) prints, \(read?.design.data.records.first?[field] ?? "nobody")")
            if !isClosed { PrintBench.close(document) }
        }
    }

    /// An export that fails after its progress has shown.
    private static func checkFailedExport() async {
        let bench = PrintBench.open(PrintBench.design(people: 1)), window = bench.window.window!, patience = OutputWork.patience
        defer {
            OutputWork.patience = patience
            PrintBench.close(bench.document)
        }
        OutputWork.patience = .zero
        let gone = PrintBench.folder.appendingPathComponent("Gone", isDirectory: true)
        let run = BadgeRun(design: PrintBench.design(people: 400), assets: AssetStore())
        bench.window.exportOneFile(BadgeExporter(run: run, choice: .all, sides: [.front, .back], format: .pdf(includesBleed: false), baseName: "Badge"), to: gone.appendingPathComponent("All.pdf"))
        check("a long export shows how far it is", await wait(10) { PrintBench.button("Cancel", in: window.attachedSheet) != nil })
        _ = await wait(30) { PrintBench.button("OK", in: window.attachedSheet) != nil }
        check("and says when it fails", PrintBench.words(in: window.attachedSheet).contains("The badge couldn’t be exported."), PrintBench.words(in: window.attachedSheet))
        await close(window.attachedSheet, on: window)
        bench.window.exportFiles(BadgeExporter(run: run, choice: .all, sides: [.front], format: .pdf(includesBleed: false), baseName: "Badge"), to: gone)
        _ = await wait(30) { PrintBench.button("OK", in: window.attachedSheet) != nil }
        check("so does one of many files", PrintBench.words(in: window.attachedSheet).contains("No files were saved."), PrintBench.words(in: window.attachedSheet))
        await close(window.attachedSheet, on: window)
    }

    /// Print Anyway, from the problems shown by the note in Print on Sheets….
    private static func checkPrintFromProblems() async {
        let bench = PrintBench.open(PrintBench.design(people: 5, spoiled: true)), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        SheetPreferences.templateID = nil
        guard let flow = await openSheets(bench) else { return check("Print on Sheets… opens", false) }
        flow.model.sheetID = "letter-card-3.5x2"
        _ = await wait(5) { flow.model.peopleWithProblems != nil }
        let count = PrintRehearsal.count
        flow.showProblems()
        _ = await wait(5) { PrintBench.button("Print Anyway", in: window.attachedSheet) != nil }
        check("the problems can be printed anyway", await PrintBench.press("Print Anyway", in: window.attachedSheet))
        _ = await wait(10) { PrintRehearsal.count > count }
        await settle()
        check("and the sheet is remembered as after any print", PrintRehearsal.count == count + 1 && SheetPreferences.templateID == "letter-card-3.5x2", SheetPreferences.templateID ?? "none")
    }

    /// A badge closed in the moment its people are being looked at, before there's a sheet to stop it.
    private static func checkClosedBadge() async {
        let bench = PrintBench.open(PrintBench.design(people: 4_000)), window = bench.window.window!, count = PrintRehearsal.count
        bench.window.printBadges()
        try? await Task.sleep(for: .milliseconds(50))
        PrintBench.close(bench.document)
        let cameBack = await wait(4) { PrintRehearsal.count > count || window.isVisible || window.attachedSheet != nil }
        check("a badge closed while it's being checked doesn't print or come back", !cameBack, "\(PrintRehearsal.count - count) prints, visible: \(window.isVisible)")
        if cameBack { await close(window.attachedSheet, on: window) }
        window.orderOut(nil)
    }

    // MARK: Clicks

    private static func checkClicks() async {
        let bench = PrintBench.open(PrintBench.design(people: 5)), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        SheetPreferences.templateID = "letter-badge-4x3"
        guard let flow = await openSheets(bench), let sheet = flow.sheet?.window else { return check("Print on Sheets… opens", false) }
        await previewIsStill(in: sheet)
        guard await takesClicks(sheet) else { return flow.cancel() }
        guard let preview = previewFrame(in: sheet) else { return check("there's a preview", false) }
        let page = sheet.convertFromScreen(preview), scale = page.width / flow.model.sheet.paperWidth
        /// The middle of a place, in the sheet's window, which it opens at the same size every time.
        func middle(_ cell: Int) -> CGPoint {
            let place = flow.model.sheet.cellFrame(cell)
            return CGPoint(x: page.minX + place.midX * scale, y: page.maxY - place.midY * scale)
        }
        func press(_ start: CGPoint, to end: CGPoint, for time: Duration, in sheet: NSWindow) async {
            PrintBench.mouse(.leftMouseDown, at: start, in: sheet)
            if end != start {
                try? await Task.sleep(for: .milliseconds(20))
                PrintBench.mouse(.leftMouseDragged, at: end, in: sheet)
            }
            try? await Task.sleep(for: time)
            PrintBench.mouse(.leftMouseUp, at: end, in: sheet)
        }
        let start = middle(4)
        for (name, end, time) in [("quick", start, Duration.zero), ("slow", start, .milliseconds(1_300)), ("shaky", CGPoint(x: start.x + 9, y: start.y - 5), .milliseconds(60))] {
            flow.model.startCell = 0
            await press(start, to: end, for: time, in: sheet)
            check("a \(name) click chooses its place", await wait(3) { flow.model.start == 4 }, "place \(flow.model.start + 1)")
        }
        await press(middle(1), to: middle(5), for: .zero, in: sheet)
        let moved = await wait(0.4) { flow.model.start != 4 }
        check("letting go somewhere else chooses nothing", !moved, "place \(flow.model.start + 1)")
        flow.cancel()
        _ = await wait(5) { window.attachedSheet == nil }

        // Someone who knows where to click, as the sheet comes up.
        guard let next = await openSheets(bench), let opened = next.sheet?.window else { return check("Print on Sheets… opens again", false) }
        await press(middle(3), to: middle(3), for: .zero, in: opened)
        check("the first click counts, as soon as the sheet's there", await wait(3) { next.model.start == 3 }, "place \(next.model.start + 1)")
        next.cancel()
        _ = await wait(5) { window.attachedSheet == nil }
    }
}
#endif
