#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTPrintCheck YES` checks printing people's badges and laying them on sheets, on badges of its own: whose print, problems found
/// first, the print history, sheets and backs behind fronts, aligning a printer, sheets people measure, exports, what goes wrong or
/// changes along the way (`PrintTroubleCheck.swift`), card printers (`CardPrintCheck.swift`), and signed codes whose key goes (`SignedOutputCheck.swift`). It uses the app's own commands, screens and print operations, but every print is
/// saved to a PDF file with no panel (`PrintRehearsal`), and the pages are read back from it. It prints a line for anything wrong,
/// then `DTPrintCheck: n of m checks, passed`, and exits 1 if any failed. `-DTPrintCheckOnly sheets,history` runs only some sections.
enum PrintCheck {
    static func runIfRequested() {
        guard UserDefaults.standard.bool(forKey: "DTPrintCheck") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                await run()
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0
    private static var failed = 0

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTPrintCheck: FAILED \(name) \(detail())")
        }
    }

    private static func run() async {
        // A line at a time, so a check that never ends still says how far it came.
        setvbuf(stdout, nil, _IOLBF, 0)
        PrintBench.begin()
        let only = UserDefaults.standard.string(forKey: "DTPrintCheckOnly")?.components(separatedBy: ",")
        let sections: [(String, () async -> Void)] = [("choices", checkChoices), ("facts", checkFacts), ("printing", checkPrinting), ("many", checkMany), ("patterns", checkFinePatterns),
                                                      ("problems", checkProblems), ("sheets", checkSheets), ("alignment", checkAlignment),
                                                      ("measured", checkMeasuredSheets), ("history", checkHistory), ("export", checkExport), ("trouble", checkTrouble),
                                                      ("cards", checkCards), ("signed", checkSignedCodes)]
        for (name, section) in sections where only?.contains(name) ?? true {
            let start = Date(), before = failed
            await section()
            print(String(format: "DTPrintCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        PrintBench.end()
        check("macOS had nothing to say", PrintBench.alerts.isEmpty, PrintBench.alerts.joined(separator: "; "))
        print("DTPrintCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool { await PrintBench.wait(seconds, until: condition) }

    /// Chooses File ▸ Print Badges… for the window in front, and waits for the print to be over.
    @discardableResult
    static func printBadges(_ bench: (document: BadgeDocument, window: BadgeWindowController)) async -> PrintedPDF? {
        let before = PrintRehearsal.count
        try? FileManager.default.removeItem(at: PrintBench.file)
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: bench.document, from: nil)
        guard await wait(until: { PrintRehearsal.count > before }) else { return nil }
        await settle()
        return PrintedPDF()
    }

    /// Lets a print that's been allowed finish and be noted.
    static func settle() async {
        _ = await wait(20) { NSPrintOperation.current == nil && PrintRelay.underWay == 0 }
        try? await Task.sleep(for: .milliseconds(120))
    }

    // MARK: Whose badges

    private static func checkChoices() async {
        let design = PrintBench.design(people: 6), ids = design.data.records.map(\.id)
        let run = BadgeRun(design: design, assets: AssetStore(), selected: [ids[4], ids[1]], printed: [ids[0], ids[1]])
        check("the choices are counted", [.all, .selected, .unprinted].map(run.title) == ["All (6)", "Selected (2)", "Not Yet Printed (4)"], "\(run.choices.map(run.title))")
        check("they keep the list's order", run.records(.selected).map(\.id) == [ids[1], ids[4]] && run.records(.unprinted).map(\.id) == Array(ids[2...]))
        check("with several selected it starts with them", run.standardChoice == .selected)
        check("with one selected it starts with everyone", BadgeRun(design: design, assets: AssetStore(), selected: [ids[3]]).standardChoice == .all)
        let again = BadgeRun(design: design, assets: AssetStore(), selected: Set(ids), again: [ids[5], UUID()])
        check("people picked in the history come first", again.standardChoice == .again && again.count(.again) == 1 && again.choices.first == .again)
        let done = BadgeRun(design: design, assets: AssetStore(), printed: Set(ids))
        check("a choice of nobody can't be chosen", !done.isAvailable(.unprinted) && !done.isAvailable(.selected) && done.isAvailable(.design))
        let bare = BadgeRun(design: .blank(), assets: AssetStore())
        check("a badge with no people has only its design", bare.choices == [.design] && bare.standardChoice == .design)

        let pages = BadgePages(records: design.data.records, sides: [.front, .back])
        check("pages go person by person, front then back", pages.count == 12 && pages.page(3)?.record?.id == ids[1] && pages.page(3)?.side == .front
              && pages.page(4)?.record?.id == ids[1] && pages.page(4)?.side == .back && pages.page(13) == nil && pages.page(0) == nil)
        let sent = pages.sent(on: IndexSet([1, 2, 4, 5]))
        check("pages that printed name their people, by the sides sent", sent.map(\.sides) == [[.front, .back], [.front], [.back]]
              && sent.map { $0.records.map(\.id) } == [[ids[0]], [ids[2]], [ids[1]]], "\(sent.map { ($0.sides, $0.records.count) })")
        check("the design alone is a page a side", BadgePages(records: [], sides: [.front, .back]).count == 2)
    }

    /// What's worked out from numbers alone.
    private static func checkFacts() {
        // macOS prints on paper what it can't save, so a check's print isn't even started then.
        let missing = PrintBench.folder.appendingPathComponent("Missing/Printed.pdf")
        PrintRehearsal.file = missing
        let stray = BadgeDocument(design: PrintBench.design(people: 1)).makeBadgePrintOperation()
        stray.showsPrintPanel = false
        check("a print that can't be saved isn't run", !PrintRehearsal.allows(stray))
        PrintRehearsal.file = PrintBench.file
        check("a file can be saved in a folder that's there", [PrintBench.file, missing, PrintBench.folder].map(PrintRehearsal.canSave) == [true, false, false])

        typealias Paper = PrintPaper.Candidate
        let letter = CGSize(width: 215.9, height: 279.4)
        let twins = [Paper(width: 612, height: 792, margins: 0), Paper(width: 612, height: 792, margins: 34), Paper(width: 595, height: 842, margins: 34)]
        check("sheets take ordinary paper, not its borderless twin", PrintPaper.bestMatch(for: letter, among: twins, preferring: .ordinary) == 1)
        check("whichever is listed first", PrintPaper.bestMatch(for: letter, among: twins.reversed(), preferring: .ordinary) == 1)
        check("cards take the borderless one", PrintPaper.bestMatch(for: letter, among: twins, preferring: .borderless) == 0)
        check("the borderless one does when it's all there is", PrintPaper.bestMatch(for: letter, among: [twins[0], twins[2]], preferring: .ordinary) == 0)
        check("papers have the names people know", [letter, CGSize(width: 297, height: 210), CGSize(width: 100, height: 150)].map(SheetPaper.name)
              == ["Letter", "A4", "100 × 150 mm"])
        check("bars fit the resolution the print is set to", PrinterFacts.bestResolution(chosen: 600, offered: [300, 600, 1200]) == 600)
        check("or else the printer's coarsest good one", PrinterFacts.bestResolution(chosen: nil, offered: [1200, 72, 300, 600]) == 300)
        check("and not one made up", PrinterFacts.bestResolution(chosen: 72, offered: [72, .nan, 0]) == nil)
        let words = [SheetCalibration(offsetX: 1, offsetY: -0.5, scaleX: 1.002), SheetCalibration(offsetX: 1, backOffsetX: -1), SheetCalibration(backOffsetY: 0.25)]
            .map { AlignmentWords.describe($0) ?? "" }
        check("corrections are said in words", words == ["1 mm right and 0.5 mm up, 0.2% wider", "1 mm right on the front, not moved on the back",
                                                         "not moved on the front, 0.25 mm down on the back"], "\(words)")
        check("no correction has none", AlignmentWords.describe(.none) == nil)
        let edges = SheetTemplate(id: "x", name: "Edges", paperWidth: 210, paperHeight: 297, columns: 2, rows: 5, cellWidth: 105, cellHeight: 59.4, left: 0, top: 0, pitchX: 105, pitchY: 59.4)
        let label = CGSize(width: 105, height: 59.4), margins = PageMargins(left: 3, right: 5, top: 2, bottom: 6)
        check("badges at the paper's edges lose what the printer can't reach", abs(SheetLayout(template: edges, cardSize: label).cutOff(by: margins, on: [.front, .back]) - 6) < 1e-9
              && abs(SheetLayout(template: edges, cardSize: CGSize(width: 100, height: 50)).cutOff(by: margins, on: [.front]) - 2.5) < 1e-9)
        check("a back's edges are the other way round", {
            var sheet = edges
            sheet.columns = 1
            sheet.rows = 1
            sheet.top = 20
            let layout = SheetLayout(template: sheet, cardSize: label)
            return abs(layout.cutOff(by: margins, on: [.front]) - 3) < 1e-9 && abs(layout.cutOff(by: margins, on: [.back]) - 5) < 1e-9
        }())
        check("sheets with room around them lose nothing", SheetTemplate.standard.allSatisfy { SheetLayout(template: $0, cardSize: CGSize(width: 85.6, height: 53.98)).cutOff(by: margins, on: [.front, .back]) <= 0.25 })
        check("a page range counts only its own pages", {
            var drawn = DrawnPages()
            for page in 1...6 { drawn.insert(page) }
            let info = NSPrintInfo()
            info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 3,
                                                NSPrintInfo.AttributeKey.lastPage.rawValue: 4])
            return drawn.sent(with: info) == IndexSet([3, 4]) && drawn.sent(with: nil).count == 6
        }())
    }

    // MARK: Print Badges

    private static func checkPrinting() async {
        let bench = PrintBench.open(PrintBench.design(people: 5)), document = bench.document, controller = bench.window.controller!
        defer { PrintBench.close(document) }
        let ids = controller.data.records.map(\.id)
        PrintRehearsal.countsAsSent = true
        defer {
            PrintRehearsal.countsAsSent = false
            PrintRehearsal.panel = nil
        }
        let pdf = await printBadges(bench)
        check("everyone prints, a page a side", pdf?.count == 10, "\(pdf?.count ?? -1) pages")
        if let pdf {
            check("each page is the person's", (0..<5).allSatisfy { pdf.text($0 * 2 + 1).contains(PrintBench.name($0)) && pdf.text($0 * 2 + 2).contains("Back of \(PrintBench.name($0))") },
                  "\((1...pdf.count).map(pdf.text))")
            check("with no fields' names left on them", (1...pdf.count).allSatisfy { !pdf.text($0).contains("{") })
            let card = document.design.size
            check("pages are the card's size and way round", (1...pdf.count).allSatisfy { abs(pdf.size($0).width - card.width) < 1 && abs(pdf.size($0).height - card.height) < 1 },
                  "\(pdf.size(1))")
            check("fronts are the front's color and backs the back's", pdf.picture(3)?.kind(80, 45) == .front && pdf.picture(4)?.kind(80, 45) == .back)
            // The barcode's bars, seen at the printer's own dots.
            if let info = PrintRehearsal.last?.printInfo, let dpi = PrinterFacts.dotsPerInch(for: info), let page = pdf.picture(4, scale: dpi / 25.4) {
                let runs = page.darkRuns(alongRow: 34, from: 12, to: 62), narrow = runs.min() ?? 0
                check("bars are whole numbers of the printer's dots", runs.count > 8 && narrow > 0 && runs.allSatisfy { $0 % narrow == 0 }, "\(Int(dpi)) dpi: \(runs)")
            } else {
                print("DTPrintCheck: this Mac's printer doesn't say its resolution, so bars weren't measured")
            }
        }
        let job = document.history.jobs.last
        check("the print is noted, with everyone in it", document.history.jobs.count == 1 && job?.records.map(\.id) == ids && job?.records.first?.name == PrintBench.name(0)
              && job?.sides == [.front, .back] && job?.copies == 1 && job?.printer == PrintRehearsal.last?.printInfo.printer.name)
        check("and isn't an undo step", document.undoManager?.canUndo == false && document.isDocumentEdited)

        // As chosen in the panel.
        let view = PrintRehearsal.last?.view as? BadgePrintView, section = PrintRehearsal.last?.printPanel.accessoryControllers.first as? BadgePrintAccessory
        check("the panel has the section, and its preview follows it", section?.keyPathsForValuesAffectingPreview().contains("badgesIndex") == true)
        if let section, let view {
            _ = section.view
            section.badgesIndex = view.run.choices.firstIndex(of: .design) ?? 0
            var range = NSRange()
            _ = view.knowsPageRange(&range)
            check("choosing the design in the panel leaves its own pages", range.length == 2 && view.choices.badges == .design, "\(range)")
            check("and the summary says so", section.localizedSummaryItems().first?[.itemDescription] == "The Design Only")
        }

        controller.selectRecords([ids[3], ids[1]])
        let selected = await printBadges(bench)
        check("with several selected, just those print", selected?.count == 4 && selected?.text(1).contains(PrintBench.name(1)) == true
              && selected?.text(3).contains(PrintBench.name(3)) == true, "\(selected?.count ?? -1) pages")

        // Pages 3 to 4 of the ten, three times.
        controller.selectRecords([])
        PrintRehearsal.panel = { operation in
            operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 3,
                                                               NSPrintInfo.AttributeKey.lastPage.rawValue: 4, NSPrintInfo.AttributeKey.copies.rawValue: 3])
            return true
        }
        await printBadges(bench)
        let some = document.history.jobs.last
        check("of a range of pages, only the people on them are noted", some?.records.map(\.id) == [ids[1]] && some?.copies == 3,
              "\(some?.records.map(\.name) ?? []) × \(some?.copies ?? 0)")

        // Not printed after all.
        let count = document.history.jobs.count
        PrintRehearsal.panel = { _ in false }
        await printBadges(bench)
        check("canceling in the panel notes nothing", document.history.jobs.count == count)
        PrintRehearsal.panel = nil
        PrintRehearsal.countsAsSent = false
        let saved = await printBadges(bench)
        check("nor does saving a PDF from it", saved?.count == 10 && document.history.jobs.count == count)
        PrintRehearsal.countsAsSent = true
        let fronts = document.makeBadgePrintOperation(badges: .design, sides: .front)
        check("the design alone prints with its fields' names", PrintRehearsal.allows(fronts) && fronts.run() && PrintedPDF()?.text(1).contains("{Full Name}") == true)
        if let view = fronts.view as? BadgePrintView { PrintRecorder.note(fronts, of: view, in: document) }
        check("and is nobody's badge, so it isn't noted", document.history.jobs.count == count)
    }

    /// The finest patterns are megabytes of lines, and more of them than DogTags keeps between two drawings would be in a file again on every page.
    private static func checkFinePatterns() async {
        func design(people: Int) -> BadgeDesign {
            var design = PrintBench.design(people: people)
            design.front.layers = ["COPY", "VOID", "STOP", "FAKE"].map {
                Layer(name: $0, content: .pattern(PatternContent(kind: .copyMark, lineWidth: 0.1, spacing: 0.2, string: $0)), placement: Placement(x: 2, y: 2, width: 80, height: 50))
            }
            design.back = nil
            return design
        }
        /// How large a file is for one page's people, and for two pages'.
        func sizes(_ people: Int, _ write: (BadgeRun, URL) async -> Bool) async -> [Int] {
            var sizes: [Int] = []
            for pages in 1...2 {
                let file = PrintBench.folder.appendingPathComponent("Patterns \(pages).pdf")
                guard await write(BadgeRun(design: design(people: people * pages), assets: AssetStore()), file), let printed = PrintedPDF(file), printed.count == pages,
                      let bytes = try? Data(contentsOf: file).count else { return [] }
                sizes.append(bytes)
                try? FileManager.default.removeItem(at: file)
            }
            return sizes
        }
        func areShared(_ sizes: [Int]) -> Bool { sizes.count == 2 && sizes[0] > 500_000 && Double(sizes[1]) < Double(sizes[0]) * 1.1 }
        let exported = await sizes(1) { run, file in
            (try? await BadgeExporter(run: run, choice: .all, sides: [.front], format: .pdf(includesBleed: false), baseName: "Badge").writePDF(to: file, progress: WorkProgress(total: 2))) != nil
        }
        check("a PDF of badges has their patterns once", areShared(exported), "\(exported)")
        let sheet = SheetTemplate.standard[0]
        let laid = await sizes(sheet.columns * sheet.rows) { run, file in
            let job = SheetJob(run: run, choice: .all, copies: 0, layout: SheetLayout(template: sheet, cardSize: run.design.size), sides: [.front], includesBleed: false)
            return (try? await job.writePDF(to: file, progress: WorkProgress(total: 2))) != nil
        }
        check("so has one of sheets", areShared(laid), "\(laid)")
        let printed = await sizes(1) { run, file in
            let operation = BadgeDocument(design: run.design).makeBadgePrintOperation(run)
            guard PrintRehearsal.allows(operation), operation.run() else { return false }
            return (try? FileManager.default.copyItem(at: PrintBench.file, to: file)) != nil
        }
        check("and so has a print", areShared(printed), "\(printed)")
    }

    /// Thousands of people cost nothing until their pages are drawn.
    private static func checkMany() async {
        let run = BadgeRun(design: PrintBench.design(people: 5_000), assets: AssetStore())
        let document = BadgeDocument(design: run.design), start = Date()
        let operation = document.makeBadgePrintOperation(run)
        guard let view = operation.view as? BadgePrintView else { return check("there's a view to print", false) }
        var range = NSRange()
        _ = view.knowsPageRange(&range)
        let took = Date().timeIntervalSince(start)
        check("5,000 people are ready to print at once", range.length == 10_000 && took < 1, String(format: "%.2f s", took))
        check("with none of them merged", view.mergeCount == 0)
        operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 9_997,
                                                           NSPrintInfo.AttributeKey.lastPage.rawValue: 10_000])
        check("the last two print", PrintRehearsal.allows(operation) && operation.run())
        check("and only they are merged, once each", view.mergeCount == 2, "\(view.mergeCount)")
        check("their pages are theirs", PrintedPDF()?.text(3).contains(PrintBench.name(4_999)) == true, PrintedPDF()?.text(3) ?? "no page")
        check("and sheets are laid out quickly", {
            let start = Date(), job = SheetJob(run: run, choice: .all, copies: 0, layout: SheetLayout(template: SheetTemplate.standard[0], cardSize: run.design.size),
                                               sides: [.front, .back], includesBleed: false)
            return job.sheetCount == 834 && Date().timeIntervalSince(start) < 1
        }())
        try? await Task.sleep(for: .milliseconds(10))
    }

    // MARK: Problems

    private static func checkProblems() async {
        let bench = PrintBench.open(PrintBench.design(people: 5, spoiled: true)), document = bench.document, controller = bench.window.controller!
        defer { PrintBench.close(document) }
        let ids = controller.data.records.map(\.id), window = bench.window.window!
        func start() async -> NSWindow? {
            NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil)
            _ = await wait(10) { window.attachedSheet != nil }
            return window.attachedSheet
        }
        var before = PrintRehearsal.count, sheet = await start()
        check("problems are shown before anything prints", sheet != nil && PrintRehearsal.count == before)
        let words = PrintBench.words(in: sheet)
        check("the sheet says how many, and who", words.contains("2 of these 5 badges") && words.contains("Chidi Okafor’s Job Title is empty.")
              && words.contains("Dana Whitfield’s barcode can’t be made."), words)
        check("the menu's commands wait", bench.window.validateBatchItem(NSMenuItem(title: "", action: #selector(BadgeCommands.dtPrintSheets(_:)), keyEquivalent: "")) == false)
        if let sheet { PrintBench.press("\u{1B}", code: 53, in: sheet) }
        _ = await wait(5) { window.attachedSheet == nil }
        try? await Task.sleep(for: .milliseconds(200))
        check("Escape cancels", window.attachedSheet == nil && PrintRehearsal.count == before)

        sheet = await start()
        check("Print Anyway is there", await PrintBench.press("Print Anyway", in: sheet))
        _ = await wait(10) { PrintRehearsal.count > before }
        await settle()
        check("and prints them all", PrintRehearsal.count == before + 1 && PrintedPDF()?.count == 10)

        before = PrintRehearsal.count
        controller.selectRecords([])
        sheet = await start()
        check("Show Record is there", await PrintBench.press("Show Record", in: sheet))
        _ = await wait(5) { controller.shownRecord != nil }
        check("and shows the first of them, in the list, without printing", controller.shownRecord?.id == ids[2] && controller.state.selectedRecordIDs == [ids[2]]
              && controller.state.sidebarTab == .records && PrintRehearsal.count == before)

        // Bars wide enough for one printer are too fine for another.
        let fine = ProblemCheck(run: document.badgeRun(), printing: .init(dotsPerInch: 300)), ana = [controller.data.records[0]]
        fine.check(ana)
        _ = await wait(10) { fine.isDone(ana) }
        check("a barcode wide enough for the printer is fine", fine.problems(of: ana, on: [.back]).isEmpty)
        fine.printing = .init(dotsPerInch: 300, scale: 0.1)
        check("for another size, everyone's looked at again", !fine.isDone(ana))
        fine.check(ana)
        _ = await wait(10) { fine.isDone(ana) }
        check("and too small to scan is a problem", fine.problems(of: ana, on: [.back]).first?.problems.map(\.kind) == [.barcodeTooFine])

        // Only the side printed counts: the barcode is on the back.
        let problems = ProblemCheck(run: document.badgeRun()), everyone = controller.data.records
        check("nothing's said until they're looked at", BadgePrintAccessory.note(for: everyone, on: [.front], in: problems) == "Checking the badges…")
        problems.check(everyone)
        _ = await wait(10) { problems.isDone(everyone) }
        check("a problem on the back doesn't matter to fronts", problems.problems(of: everyone, on: [.front]).map(\.id) == [ids[2]]
              && problems.problems(of: everyone, on: [.back]).map(\.id) == [ids[3]])
        check("the print panel's note counts them", BadgePrintAccessory.note(for: everyone, on: [.front, .back], in: problems).hasPrefix("2 of these badges"))

        // The section itself, which looks for them as it opens.
        let run = document.badgeRun(), choices = BadgePrintChoices(from: document.printInfo, for: run)
        let section = BadgePrintAccessory(choices: choices, run: run, problems: ProblemCheck(run: run))
        func says(_ words: String) -> Bool { subviews(of: section.view).contains { ($0 as? NSTextField)?.stringValue.hasPrefix(words) == true } }
        check("the note's there once they've been looked at", await wait(5) { says("2 of these badges") })
        section.sidesIndex = OutputSides.allCases.firstIndex(of: .front) ?? 0
        check("and follows the sides", await wait(5) { says("1 of these badges") })

        // Slow work shows how far it is, and Cancel stops it.
        await PrintBench.wait(5) { window.attachedSheet == nil }
        let working = Task {
            try await OutputWork.run("Checking 1,000 badges…", total: 1_000, on: window) { progress in
                for _ in 0..<1_000 {
                    try await Task.sleep(for: .milliseconds(10))
                    progress.add()
                }
            }
        }
        _ = await wait(5) { window.attachedSheet != nil }
        check("work that takes a while has a sheet with Cancel", await PrintBench.press("Cancel", in: window.attachedSheet))
        let result = await working.result
        check("and Cancel stops it", { if case let .failure(error) = result { error is CancellationError } else { false } }())
        _ = await wait(5) { window.attachedSheet == nil }
        check("and takes its sheet away", window.attachedSheet == nil)
    }

    private static func subviews(of view: NSView) -> [NSView] { [view] + view.subviews.flatMap(subviews) }

    // MARK: Sheets

    /// The middle of a place on a page, clear of the card's text, in millimeters.
    private static func spot(_ cell: Int, on sheet: SheetTemplate, _ side: SideKind = .front) -> CGPoint {
        let frame = SheetLayout(template: sheet, cardSize: .zero).onPage(sheet.cellFrame(cell), side: side)
        return CGPoint(x: frame.midX + frame.width * 0.35, y: frame.midY + frame.height * 0.35)
    }

    private static func kinds(_ page: PagePicture?, _ sheet: SheetTemplate, _ side: SideKind = .front) -> [PagePicture.Kind] {
        (0..<sheet.capacity).map { cell in
            let point = spot(cell, on: sheet, side)
            return page?.kind(point.x, point.y) ?? .other
        }
    }

    /// Opens Print on Sheets… from the menu bar's command.
    static func openSheets(_ bench: (document: BadgeDocument, window: BadgeWindowController)) async -> SheetPrintFlow? {
        bench.window.dtPrintSheets(nil)
        _ = await wait(10) { bench.window.window?.attachedSheet != nil && SheetPrintFlow.latest?.sheet?.window === bench.window.window?.attachedSheet }
        return SheetPrintFlow.latest
    }

    static func printSheets(_ bench: (document: BadgeDocument, window: BadgeWindowController), _ flow: SheetPrintFlow) async -> PrintedPDF? {
        let before = PrintRehearsal.count
        try? FileManager.default.removeItem(at: PrintBench.file)
        check("Print… is there", await PrintBench.press("Print…", in: flow.sheet?.window))
        guard await wait(20, until: { PrintRehearsal.count > before }) else { return nil }
        await settle()
        return PrintedPDF()
    }

    private static func checkSheets() async {
        let bench = PrintBench.open(PrintBench.design(people: 5)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        PrintRehearsal.countsAsSent = true
        defer {
            PrintRehearsal.countsAsSent = false
            PrintRehearsal.panel = nil
        }
        guard let flow = await openSheets(bench) else { return check("Print on Sheets… opens", false) }
        let model = flow.model
        let plain = SheetTemplate.filling(CGSize(width: 215.9, height: 279.4), paperName: "Letter", cardSize: document.design.size)
        check("the sheets are grouped by paper, with their product numbers", model.library.groups.map(\.title) == ["US Letter", "A4"]
              && model.library.all.map(SheetLibrary.title).contains("Name Badges, 4 × 3 in, 6 per Sheet (5392)") && model.library.sheet(id: plain.id) == plain)
        check("cards begin on plain paper", model.sheet.id.hasPrefix("fit-"))
        check("it begins with a printer that has the paper", model.printer.map { PrinterFacts.offers(paper: model.sheet.paperSize, printer: $0) } == true
              || !model.printers.contains { PrinterFacts.offers(paper: model.sheet.paperSize, printer: $0) }, model.printer ?? "none")

        // Name badge stock with its first three places used, and the badges on both sides.
        model.sheetID = "letter-badge-4x3"
        let sheet = model.sheet
        await previewIsStill(in: flow.sheet?.window)
        if await takesClicks(flow.sheet?.window) {
            let clicked = clickPlace(3, model: model, in: flow.sheet?.window)
            // SwiftUI answers a click in its own time.
            _ = await wait(3) { model.start == 3 }
            check("clicking a place in the preview starts there", clicked && model.start == 3, "place \(model.start + 1)")
        }
        model.startCell = 3
        check("the summary counts them", model.summary == "5 badges on 2 sheets, printed on both sides" && model.pageTitle == "Sheet 1 of 2, front", model.summary)
        model.pageIndex = 1
        check("the preview goes on to the back", model.pageTitle == "Sheet 1 of 2, back" && model.showsFirstSheet)
        let preview = await SheetPreview.picture(of: model.job.pages[0], in: model.job, pixelsPerMillimeter: 2)
        check("the preview is drawn at the paper's shape", preview?.width == 432 && preview?.height == 559)

        // Canceled in the print panel, it goes back to the options.
        PrintRehearsal.panel = { _ in false }
        let screen = flow.sheet?.window
        check("Print… can be pressed", await PrintBench.press("Print…", in: screen))
        _ = await wait(10) { flow.sheet != nil && flow.sheet?.window !== screen && window.attachedSheet === flow.sheet?.window }
        check("canceling the panel goes back to the options, as they were", window.attachedSheet != nil && model.start == 3 && model.sheetID == "letter-badge-4x3"
              && document.history.isEmpty)
        PrintRehearsal.panel = nil

        let pdf = await printSheets(bench, flow)
        check("two sheets print, both sides", pdf?.count == 4, "\(pdf?.count ?? -1) pages")
        if let pdf {
            check("on the whole paper", (1...pdf.count).allSatisfy { abs(pdf.size($0).width - 215.9) < 0.2 && abs(pdf.size($0).height - 279.4) < 0.2 }, "\(pdf.size(1))")
            let first = kinds(pdf.picture(1, scale: 4), sheet), back = kinds(pdf.picture(2, scale: 4), sheet, .back)
            check("the places used up are left alone", first == [.blank, .blank, .blank, .front, .front, .front], "\(first)")
            check("the backs are behind the fronts", back == [.blank, .blank, .blank, .back, .back, .back], "\(back)")
            check("the second sheet begins at its first place", kinds(pdf.picture(3, scale: 4), sheet) == [.front, .front, .blank, .blank, .blank, .blank])
            check("everyone's there", pdf.text(1).contains(PrintBench.name(2)) && !pdf.text(1).contains(PrintBench.name(3)) && pdf.text(4).contains("Back of \(PrintBench.name(4))"),
                  pdf.text(1))
            // At its real size: a CR80 card in the middle of a 4 × 3 in place.
            if let page = pdf.picture(1), let left = page.firstInk(alongRow: 25.4 + 76.2 * 1.5) {
                let expected = 6.35 + 101.6 + (101.6 - 85.6) / 2
                check("cards are where they belong, at their real size", abs(left - expected) < 0.11, String(format: "%.2f mm, not %.2f", left, expected))
            }
        }
        let info = PrintRehearsal.last?.printInfo
        check("at 100%, with no margins, and no paper or scaling offered", info?.scalingFactor == 1 && info?.leftMargin == 0 && info?.topMargin == 0
              && PrintRehearsal.last?.printPanel.options.isDisjoint(with: [.showsPaperSize, .showsScaling, .showsOrientation]) == true)
        check("the print is noted like any other", document.history.jobs.count == 1 && document.history.jobs[0].records.count == 5 && document.history.jobs[0].sides == [.front, .back])
        check("and nothing's left on the window", window.attachedSheet == nil && flow.sheet == nil)
        check("the sheet is remembered for next time", SheetPreferences.templateID == "letter-badge-4x3")

        // The design alone fills a sheet from a place on.
        let bare = PrintBench.open(PrintBench.design(people: 0))
        defer { PrintBench.close(bare.document) }
        guard let second = await openSheets(bare) else { return check("Print on Sheets… opens with nobody in the badge", false) }
        second.model.startCell = 2
        second.model.sides = .front
        check("copies of the design fill what's left of the sheet", second.model.choice == .design && second.model.badgeCount == 4)
        second.model.showsCropMarks = true
        let copies = await printSheets(bare, second)
        check("and print there", copies?.count == 1 && kinds(copies?.picture(1, scale: 4), sheet) == [.blank, .blank, .front, .front, .front, .front])
        check("with nobody noted", bare.document.history.isEmpty)

        // As a PDF.
        let file = PrintBench.folder.appendingPathComponent("Sheets.pdf")
        second.model.fillsSheet = false
        second.model.copies = 13
        await second.writePDF(to: file)
        check("sheets are saved as a PDF at their real size", PrintedPDF(file)?.count == 3 && abs((PrintedPDF(file)?.size(1).width ?? 0) - 215.9) < 0.01, "\(PrintedPDF(file)?.count ?? -1) pages")
    }

    /// Where the preview is on the screen.
    static func previewFrame(in window: NSWindow?) -> CGRect? {
        window.flatMap { PrintBench.controls(in: $0).first { $0.label.hasPrefix("Preview. ") }?.frame }
    }

    /// Waits for the sheet to have slid in and been laid out, however busy the Mac is.
    static func previewIsStill(in window: NSWindow?) async {
        var last: CGRect?, still = 0
        for _ in 0..<100 where still < 3 {
            try? await Task.sleep(for: .milliseconds(100))
            let frame = previewFrame(in: window)
            still = frame != nil && frame == last ? still + 1 : 0
            last = frame
        }
    }

    /// Whether a click in a window would reach what's in it. macOS keeps back the click that brings an app forward, so with another
    /// app in front there's nothing to check, and this says so.
    static func takesClicks(_ window: NSWindow?) async -> Bool {
        if !NSApp.isActive { NSApp.activate() }
        if await wait(3, until: { NSApp.isActive && window?.isKeyWindow == true }) { return true }
        print("DTPrintCheck: another app is in front, so clicks weren't checked")
        return false
    }

    /// Clicks the middle of a place in the preview.
    static func clickPlace(_ cell: Int, model: PrintSheetsModel, in window: NSWindow?) -> Bool {
        guard let window, let content = window.contentView,
              let preview = previewFrame(in: window) else { return false }
        let page = window.convertFromScreen(preview), frame = model.sheet.cellFrame(cell)
        guard page.width > 50, content.bounds.width > page.width else { return false }
        let scale = page.width / model.sheet.paperWidth
        PrintBench.click(at: CGPoint(x: page.minX + frame.midX * scale, y: page.maxY - frame.midY * scale), in: window)
        return true
    }

    // MARK: Alignment

    private static func checkAlignment() async {
        let bench = PrintBench.open(PrintBench.design(people: 1)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        guard let flow = await openSheets(bench), let printer = flow.model.printer, let id = PrinterFacts.id(ofPrinter: printer) else {
            return print("DTPrintCheck: this Mac has no printer, so alignment wasn't checked")
        }
        let model = flow.model
        model.sheetID = "letter-card-3.5x2"
        let paper = model.sheet.paperSize
        func corner(_ page: Int = 1) async -> CGPoint? {
            // Printed as the flow does it.
            let view = SheetPrintView(job: model.job), operation = view.makeOperation(printer: printer, title: "Check")
            guard PrintRehearsal.allows(operation), operation.run(), let picture = PrintedPDF()?.picture(page, scale: 20) else { return nil }
            let frame = model.job.pages[page - 1].places[0].frame
            guard let x = picture.firstInk(alongRow: frame.midY), let y = picture.firstInk(downColumn: frame.midX) else { return nil }
            return CGPoint(x: x, y: y)
        }
        guard let before = await corner(), let backBefore = await corner(2) else { return check("a sheet prints to measure", false) }

        flow.align()
        _ = await wait(5) { flow.alignment != nil && window.attachedSheet === flow.sheet?.window }
        guard let aligning = flow.alignment else { return check("Align… opens", false) }
        let words = PrintBench.words(in: flow.sheet?.window)
        check("it says which printer and paper it's for", words.contains("For “\(printer)” with Letter paper"), words)

        // The test page, front and back.
        let count = PrintRehearsal.count
        check("Print Test Page… is there", await PrintBench.press("Print Test Page…", in: flow.sheet?.window))
        _ = await wait(10) { PrintRehearsal.count > count && flow.alignment === aligning && window.attachedSheet === flow.sheet?.window }
        let test = PrintedPDF()
        check("the test page has a front and a back, on the paper", test?.count == 2 && abs((test?.size(1).height ?? 0) - 279.4) < 0.2
              && test?.text(1).contains("Front, This Way Up") == true && test?.text(2).contains("Back, This Way Up") == true)
        check("and its screen comes back", flow.alignment === aligning && aligning.hasPrinted && document.history.isEmpty)

        // The printer is 1 mm to the left and half a millimeter low.
        aligning.front = ["1", "−0.5", "+1", "-0.5"]
        check("the correction is said first", aligning.result == "Badges will print 1 mm right and 0.5 mm up.", aligning.result)
        aligning.front[2] = "one"
        check("a reading that isn't a number is turned down", aligning.corrected == nil)
        aligning.front[2] = "1"
        check("Save Correction is there", await PrintBench.press("Save Correction", in: flow.sheet?.window))
        _ = await wait(5) { flow.alignment == nil && window.attachedSheet === flow.sheet?.window }
        check("the options come back and say it", model.alignmentNote == "1 mm right and 0.5 mm up", model.alignmentNote)
        if let after = await corner(), let backAfter = await corner(2) {
            check("badges print 1 mm right and 0.5 mm up", abs(after.x - before.x - 1) < 0.06 && abs(after.y - before.y + 0.5) < 0.06, "\(before) → \(after)")
            check("and their backs too", abs(backAfter.x - backBefore.x - 1) < 0.06 && abs(backAfter.y - backBefore.y + 0.5) < 0.06, "\(backBefore) → \(backAfter)")
        }
        check("another paper keeps its own", SheetPreferences.alignment(printer: id, paper: CGSize(width: 210, height: 297)) == .none
              && SheetPreferences.alignment(printer: id + "2", paper: paper) == .none && SheetPreferences.alignment(printer: id, paper: paper).offsetX == 1)

        // A second reading adds to the first: a little more to the right, and backs of their own.
        let second = AlignmentModel(printer: printer, layout: model.layout)
        check("nothing read changes nothing", second.corrected == second.current && second.current.offsetX == 1)
        second.front = ["0.2", "0", "0.2", "0"]
        second.readsBack = true
        second.back = ["0.5", "0", "0.5", "0"]
        second.save()
        let saved = SheetPreferences.alignment(printer: id, paper: paper)
        check("a second test page corrects what was left", abs(saved.offsetX - 1.2) < 1e-6 && abs(saved.offsetY + 0.5) < 1e-6 && abs(saved.backOffsetX - 0.3) < 1e-6, "\(saved)")
        second.reset()
        check("Remove Correction takes it away", SheetPreferences.alignment(printer: id, paper: paper) == .none && second.current == .none && second.note != nil)
        model.alignmentChanged()
        if let reset = await corner() { check("and badges print where they did", abs(reset.x - before.x) < 0.06 && abs(reset.y - before.y) < 0.06) }
        flow.cancel()
        _ = await wait(5) { window.attachedSheet == nil }
    }

    // MARK: Sheets people measure

    private static func checkMeasuredSheets() async {
        let bench = PrintBench.open(PrintBench.design(people: 3)), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        guard let flow = await openSheets(bench) else { return check("Print on Sheets… opens", false) }
        flow.model.sheetID = "letter-badge-4x3"
        flow.editSheet(isNew: true)
        _ = await wait(5) { flow.editor != nil && window.attachedSheet === flow.sheet?.window }
        guard let editor = flow.editor else { return check("New Sheet… opens", false) }
        check("a new sheet begins with the one chosen's measurements", editor.columns == 2 && editor.rows == 3 && editor.name == "My Sheet" && editor.checked.problem == nil
              && abs((editor.checked.sheet?.cellWidth ?? 0) - 101.6) < 1e-9)
        editor.rows = 5
        check("one that runs off the paper says so", editor.checked.problem?.contains("off the end of the paper") == true, editor.checked.problem ?? "none")
        editor.rows = 2
        editor.lengths[.cellHeight] = "abc"
        check("so does a length that isn't one", editor.checked.problem == "Type a number for the badges’ height." && editor.checked.sheet == nil)
        editor.lengths[.cellHeight] = CustomCardSizeSheet.text(60, in: editor.unit)
        editor.lengths[.gapY] = CustomCardSizeSheet.text(10, in: editor.unit)
        editor.name = " "
        check("and one with no name", editor.checked.problem == "Give the sheet a name.")
        editor.name = "Door Passes"
        check("Save Sheet is there", await PrintBench.press("Save Sheet", in: flow.sheet?.window))
        _ = await wait(5) { flow.editor == nil && window.attachedSheet === flow.sheet?.window }
        let model = flow.model
        check("it's saved, listed on its own, and chosen", model.sheet.name == "Door Passes" && model.sheet.capacity == 4 && model.library.groups.last?.title == "My Sheets"
              && model.isCustomSheet && abs(model.sheet.pitchY - 70) < 0.05, "\(model.sheet) in \(model.library.groups.map(\.title))")
        check("and kept for next time", SheetLibrary(cardSize: model.cardSize, custom: SheetPreferences.customSheets).sheet(id: model.sheetID) == model.sheet)
        flow.editSheet(isNew: false)
        _ = await wait(5) { flow.editor != nil }
        flow.editor?.name = "Gate Passes"
        if let sheet = flow.editor?.checked.sheet { model.keep(sheet) }
        check("editing it doesn't make another", SheetPreferences.customSheets.map(\.name) == ["Gate Passes"])
        flow.showOptions()
        model.deleteSheet()
        check("deleted, another sheet is chosen", SheetPreferences.customSheets.isEmpty && !model.isCustomSheet && model.sheet.isUsable)
        SheetPreferences.store.set(Data("[{\"id\":\"x\",\"columns\":1e99}]".utf8), forKey: "SheetsMeasured")
        check("damaged preferences are left out", SheetPreferences.customSheets.isEmpty)
        flow.cancel()
        _ = await wait(5) { window.attachedSheet == nil }
    }

    // MARK: History

    private static func checkHistory() async {
        let bench = PrintBench.open(PrintBench.design(people: 6)), document = bench.document, window = bench.window.window!, controller = bench.window.controller!
        defer { PrintBench.close(document) }
        let records = controller.data.records, people = document.badgeRun().people(records)
        let old = Date(timeIntervalSinceNow: -86_400 * 3), recent = Date(timeIntervalSinceNow: -3_600)
        document.editHistory { history in
            history.jobs = [PrintJob(date: old, printer: "Card Printer", sides: [.front, .back], records: Array(people[0..<4])),
                            PrintJob(date: recent, printer: "Office Printer", sides: [.front], copies: 2, records: Array(people[2..<6]))]
        }
        controller.deleteRecords([records[5].id])
        let model = PrintHistoryModel(document: document)
        check("prints are listed newest first", model.jobs.map(\.printer) == ["Office Printer", "Card Printer"])
        check("each says what it was", PrintHistoryModel.detail(of: model.jobs[0]) == "4 badges · 2 copies · Office Printer", PrintHistoryModel.detail(of: model.jobs[0]))
        check("everyone is listed once, with their last print", model.people.count == 6 && model.people.first { $0.id == records[2].id }?.date == recent
              && model.people.first { $0.id == records[0].id }?.date == old)
        check("someone deleted since is listed as gone", model.people.filter(\.isGone).map(\.id) == [records[5].id])
        check("with every print shown, someone has to be chosen", model.printable.isEmpty)
        model.search = "chidi"
        check("a name finds a person", model.people.map(\.id) == [records[2].id])
        model.search = ""
        model.shownJob = model.jobs[0].id
        check("a print is everyone in it who's still there", model.chosen.count == 4 && model.printable.count == 3 && model.note == "4 people, 1 no longer in this badge", model.note)

        // Reprinting one lost badge, from the menu to the page.
        PrintRehearsal.countsAsSent = true
        defer { PrintRehearsal.countsAsSent = false }
        bench.window.dtShowPrintHistory(nil)
        _ = await wait(5) { window.attachedSheet != nil }
        let words = PrintBench.words(in: window.attachedSheet)
        check("Print History opens, and says what it can't know", words.contains("macOS can’t tell whether each card came out right."), words)
        if let sheet = window.attachedSheet { PrintBench.press("\r", code: 36, in: sheet) }
        _ = await wait(5) { window.attachedSheet == nil }
        check("Return closes it", window.attachedSheet == nil)
        let count = PrintRehearsal.count
        let shown = PrintHistoryModel(document: document)
        shown.shownJob = shown.jobs.last?.id
        shown.selection = [records[1].id]
        let request = shown.request(.badges)
        check("Print Again names the person and the print's sides", request.people == [records[1].id] && request.sides == .both)
        bench.window.printAgain(request)
        _ = await wait(10) { PrintRehearsal.count > count }
        await settle()
        let pdf = PrintedPDF()
        check("just that badge prints, front and back", pdf?.count == 2 && pdf?.text(1).contains(PrintBench.name(1)) == true && pdf?.text(2).contains("Back of") == true, "\(pdf?.count ?? -1) pages")
        check("and the history has it", document.history.jobs.last?.records.map(\.id) == [records[1].id] && (document.history.lastPrinted(records[1].id) ?? old) > recent)

        // Marked as not printed.
        let marking = PrintHistoryModel(document: document)
        marking.selection = [records[0].id, records[1].id]
        check("it asks first, since there's no undo", marking.markQuestion.title == "Mark 2 people as not printed?" && marking.markQuestion.detail.contains("can’t undo"))
        marking.markChosenAsNotPrinted()
        check("they count as not yet printed again", document.badgeRun().records(.unprinted).map(\.id) == [records[0].id, records[1].id]
              && !marking.people.contains { $0.id == records[0].id })
        check("a print left with nobody goes", document.history.jobs.count == 2)

        // Kept in the file.
        let file = PrintBench.folder.appendingPathComponent("History.dogtags")
        try? document.data(ofType: BadgeFile.typeIdentifier).write(to: file)
        let read = (try? Data(contentsOf: file)).flatMap { try? BadgeFile.read($0) }
        check("the history is saved in the badge", read?.history.jobs.map(\.records.count) == document.history.jobs.map(\.records.count))
        let empty = PrintBench.open(.blank())
        check("an empty history says so", PrintHistoryModel(document: empty.document).isEmpty)
        PrintBench.close(empty.document)
    }

    // MARK: Exports

    private static func checkExport() async {
        var design = PrintBench.design(people: 24)
        let name = design.data.fields[0].id
        // Names that can't be files' names as they are, and two people with one name.
        design.data.records[1][name] = "../Bo/Chen:1"
        design.data.records[2][name] = "Ana Silva"
        design.data.records[3][name] = ""
        let bench = PrintBench.open(design), window = bench.window.window!, run = bench.document.badgeRun()
        defer { PrintBench.close(bench.document) }
        let folder = PrintBench.folder.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

        let options = BadgeExportOptions(run: run, kind: .pdf)
        check("exports offer the same badges", options.choice == .all && options.makesOneFile)
        let whole = PrintBench.folder.appendingPathComponent("Everyone.pdf")
        bench.window.exportOneFile(options.exporter(baseName: "Badge"), to: whole)
        _ = await wait(20) { PrintedPDF(whole)?.count == 48 }
        let pdf = PrintedPDF(whole)
        check("one PDF has everyone, a page a side", pdf?.count == 48 && pdf?.text(47).contains(PrintBench.name(23)) == true && abs((pdf?.size(1).width ?? 0) - 85.6) < 0.01)

        options.makesFileEach = true
        let each = options.exporter(baseName: "Badge")
        check("files are named after people, safely, and no two the same", !options.makesOneFile && Array(each.files.map(\.name)[0..<3]) == ["Ana Silva.pdf", "-Bo-Chen-1.pdf", "Ana Silva 2.pdf"]
              && Set(each.files.map(\.name)).count == 24, "\(each.files.map(\.name)[0..<4])")
        bench.window.exportFiles(each, to: folder)
        _ = await wait(20) { files().count == 24 }
        check("a PDF each is written", files().count == 24 && PrintedPDF(folder.appendingPathComponent("Ana Silva 2.pdf"))?.count == 2)
        try? await Task.sleep(for: .milliseconds(200))
        bench.window.exportFiles(each, to: folder)
        _ = await wait(5) { window.attachedSheet != nil }
        check("files already there are asked about", window.attachedSheet != nil && each.existing(in: folder).count == 24)
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
        _ = await wait(5) { window.attachedSheet == nil }
        // A drop box: files can be put in it, and it doesn't say what's there.
        try? FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.path)
        let unlisted = each.existing(in: folder).count
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        check("in a folder that can't be looked into too", unlisted == 24, "\(unlisted)")

        // Pictures, one of them asked for again after the folder's emptied.
        for file in files() { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
        let pictures = BadgeExporter(run: run, choice: .all, sides: [.front, .back], format: .png(dpi: 300), baseName: "Badge")
        check("pictures say which side they are", pictures.files.count == 48 && pictures.files[1].name == "Ana Silva – Back.png")
        bench.window.exportFiles(pictures, to: folder)
        _ = await wait(20) { files().count == 48 }
        let front = NSImage(contentsOf: folder.appendingPathComponent("Ana Silva 2 – Front.png"))
        check("a picture a side is written", files().count == 48 && front?.representations.first?.pixelsWide == 1011, "\(files().count)")
        check("the design alone is named after the badge", BadgeExporter(run: run, choice: .design, sides: [.front], format: .png(dpi: 300), baseName: "Badge").files.map(\.name) == ["Badge – Front.png"])

        // Stopped part of the way.
        try? await Task.sleep(for: .milliseconds(200))
        for file in files() { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
        let large = BadgeExporter(run: BadgeRun(design: PrintBench.design(people: 2_000), assets: AssetStore()), choice: .all, sides: [.front, .back], format: .png(dpi: 600),
                                  baseName: "Badge")
        bench.window.exportFiles(large, to: folder)
        _ = await wait(10) { PrintBench.button("Cancel", in: window.attachedSheet) != nil && files().count > 5 }
        check("a long export can be canceled", await PrintBench.press("Cancel", in: window.attachedSheet))
        _ = await wait(10) { PrintBench.button("OK", in: window.attachedSheet) != nil }
        let said = PrintBench.words(in: window.attachedSheet), left = files().count
        check("and says how many files there are", said.contains("The export was stopped.") && said.contains("\(left) of 4,000 files are in “Exports”."), "\(left): \(said)")
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        _ = await wait(5) { window.attachedSheet == nil }
        let half = PrintBench.folder.appendingPathComponent("Half.pdf"), progress = WorkProgress(total: 2_000)
        let many = BadgeExporter(run: large.run, choice: .all, sides: [.front], format: .pdf(includesBleed: true), baseName: "Badge")
        let writing = Task.detached { try await many.writePDF(to: half, progress: progress) }
        _ = await wait(10) { progress.done > 20 }
        writing.cancel()
        let result = await writing.result
        check("a PDF that's canceled leaves nothing", { if case .failure = result { true } else { false } }() && !FileManager.default.fileExists(atPath: half.path)
              && (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.contains { $0.hasPrefix("DogTags-") } == false)
    }
}
#endif
