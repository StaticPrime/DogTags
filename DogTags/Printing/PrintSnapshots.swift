#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of the printing screens, each as a sheet on a badge window of invented people.
///
/// `-DTPrintSnapshots YES` pictures every screen in light and dark, at a usual window size and the smallest, printing each PNG as
/// base64 after `DTPrintSnapshotData <name>: `, and then the PDFs of some sheets and a test page the same way. `-DTPrintSnapshotsOnly
/// history,align` pictures only some. It uses preferences of its own and prints only to files.
///
/// `-DTPrintScreen sheets` (or `history`) opens that screen on the badge at launch, for use with `-DTSnapshot`.
enum PrintSnapshots {
    static func runIfRequested() {
        let defaults = UserDefaults.standard
        if let screen = defaults.string(forKey: "DTPrintScreen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                guard let window = NSApp.windows.lazy.compactMap({ $0.windowController as? BadgeWindowController }).first else { return }
                screen == "history" ? window.dtShowPrintHistory(nil) : window.dtPrintSheets(nil)
            }
        }
        guard defaults.bool(forKey: "DTPrintSnapshots") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                await run()
                fflush(stdout)
                exit(0)
            }
        }
    }

    private enum Screen: String, CaseIterable { case sheets, design, problems, editor, align, history, everyone, empty, progress, exportPDF, exportPNG, panel }

    private static func run() async {
        PrintBench.begin()
        let only = UserDefaults.standard.string(forKey: "DTPrintSnapshotsOnly")?.components(separatedBy: ",")
        for screen in Screen.allCases where only?.contains(screen.rawValue) ?? true {
            for (isDark, size, name) in [(false, NSSize(width: 1280, height: 800), "light"), (true, NSSize(width: 1280, height: 800), "dark"),
                                         (false, NSSize(width: 820, height: 480), "small")] {
                NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                await show(screen, size: size, name: "\(screen.rawValue)-\(name)")
            }
        }
        if only?.contains("pdf") ?? true { writePDFs() }
        PrintBench.end()
    }

    private static func show(_ screen: Screen, size: NSSize, name: String) async {
        let design = screen == .design ? PrintBench.design(people: 0) : PrintBench.design(people: 34, spoiled: [.problems, .sheets, .panel].contains(screen))
        let bench = PrintBench.open(design), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        window.setFrame(NSRect(x: 60, y: 60, width: size.width, height: size.height), display: true)
        var work: Task<Void, any Error>?
        switch screen {
        case .sheets, .design, .editor, .align:
            SheetPreferences.templateID = "letter-badge-4x3"
            bench.window.dtPrintSheets(nil)
            _ = await PrintBench.wait(5) { window.attachedSheet != nil }
            if screen == .sheets { SheetPrintFlow.latest?.model.startCell = 2 }
            if screen == .editor { SheetPrintFlow.latest?.editSheet(isNew: true) }
            if screen == .align {
                SheetPrintFlow.latest?.align()
                SheetPrintFlow.latest?.alignment?.readsBack = true
                SheetPrintFlow.latest?.alignment?.front = ["1", "-0.5", "1", "-0.5"]
            }
        case .problems:
            bench.window.printBadges()
        case .history, .everyone, .empty:
            if screen != .empty { print(on: bench.document) }
            if screen == .history {
                let (_, model) = PrintHistorySheet.present(on: window, document: bench.document) { _ in }
                model.shownJob = model.jobs.last?.id
                model.selection = Set(model.people.prefix(2).map(\.id))
            } else {
                bench.window.dtShowPrintHistory(nil)
            }
        case .exportPDF, .exportPNG:
            let options = BadgeExportOptions(run: bench.document.badgeRun(), kind: screen == .exportPDF ? .pdf : .png)
            BadgeWindowController.exportQuestion(options).beginSheetModal(for: window) { _ in }
        case .panel:
            // The print panel's section, on a sheet of its own: a check never opens the panel.
            let run = bench.document.badgeRun()
            let section = BadgePrintAccessory(choices: BadgePrintChoices(from: NSPrintInfo(), for: run), run: run, problems: ProblemCheck(run: run))
            let sheet = NSWindow(contentViewController: section)
            sheet.styleMask = [.titled]
            window.beginSheet(sheet) { _ in }
        case .progress:
            work = Task {
                try await OutputWork.run("Exporting 5,000 files…", total: 5_000, on: window) { progress in
                    for _ in 0..<1_800 { progress.add() }
                    try await Task.sleep(for: .seconds(60))
                }
            }
        }
        _ = await PrintBench.wait(5) { window.attachedSheet != nil }
        // Let the preview draw and the list fill.
        try? await Task.sleep(for: .milliseconds(900))
        picture(window, name)
        work?.cancel()
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        try? await Task.sleep(for: .milliseconds(100))
    }

    /// Two made-up prints of the badge's people.
    private static func print(on document: BadgeDocument) {
        let people = document.badgeRun().people(document.design.data.records)
        document.editHistory { history in
            history.jobs = [PrintJob(date: Date(timeIntervalSince1970: 1_790_000_000), printer: "Card Printer", sides: [.front, .back], records: Array(people[0..<20])),
                            PrintJob(date: Date(timeIntervalSince1970: 1_790_400_000), printer: "Office Printer", sides: [.front], copies: 2, records: Array(people[12..<30]))]
        }
        (document.windowControllers.first as? BadgeWindowController)?.controller.deleteRecords([people[3].id])
    }

    /// Prints a PNG of a window with its sheet over it, as the window server draws them.
    private static func picture(_ window: NSWindow, _ name: String) {
        // An alert's sheet can be more than one window, so it's everything of ours down to the badge's window.
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == getpid() }.compactMap { $0[kCGWindowNumber as String] as? Int }
        var numbers = mine.prefix((mine.firstIndex(of: window.windowNumber) ?? -1) + 1).map { UnsafeRawPointer(bitPattern: UInt($0)) }
        typealias Create = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let array = numbers.withUnsafeMutableBufferPointer({ CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }),
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let image = unsafeBitCast(symbol, to: Create.self)(.null, array, 1 << 0 | 1 << 4)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return Swift.print("DTPrintSnapshots: no picture of \(name)")
        }
        Swift.print("DTPrintSnapshots: \(name) window=\(window.frame.size) sheet=\(window.attachedSheet?.frame.size ?? .zero)")
        Swift.print("DTPrintSnapshotData \(name).png: " + png.base64EncodedString())
    }

    /// Some sheets with crop marks, and the test page, as they'd print.
    private static func writePDFs() {
        let run = BadgeRun(design: PrintBench.design(people: 9), assets: AssetStore())
        for (name, id, flip) in [("sheets", "letter-badge-4x3", SheetFlip.longEdge), ("cards", "a4-label-99x68", .shortEdge)] {
            let sheet = SheetTemplate.standard.first { $0.id == id } ?? SheetTemplate.standard[0]
            let layout = SheetLayout(template: sheet, cardSize: run.design.size, startCell: 1, flip: flip, showsCropMarks: true)
            save(SheetPrintView(job: SheetJob(run: run, choice: .all, copies: 0, layout: layout, sides: [.front, .back], includesBleed: true)), name)
        }
        let layout = SheetLayout(template: SheetTemplate.standard.first { $0.id == "letter-badge-4x3" } ?? SheetTemplate.standard[0], cardSize: run.design.size)
        save(AlignmentPrintView(layout: layout, sides: [.front, .back]), "test-page")
    }

    private static func save(_ view: PaperPrintView, _ name: String) {
        let operation = view.makeOperation(printer: nil, title: name)
        guard PrintRehearsal.allows(operation), operation.run(), let data = try? Data(contentsOf: PrintBench.file) else {
            return Swift.print("DTPrintSnapshots: no PDF of \(name)")
        }
        Swift.print("DTPrintSnapshotData \(name).pdf: " + data.base64EncodedString())
    }
}
#endif
