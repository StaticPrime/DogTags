#if DEBUG
import AppKit
import DogTagsKit
import PDFKit

/// The part of `PrintCheck` about signed codes whose key goes while a panel is up, or while cards are turned over: nothing is printed or
/// written without its codes until somebody has said so. The keys are made up, and kept in memory.
extension PrintCheck {
    static func checkSignedCodes() async {
        SigningKeys.shared.forget()
        PrintRehearsal.countsAsSent = true
        defer {
            PrintRehearsal.countsAsSent = false
            PrintRehearsal.panel = nil
            CardPrinters.standIn = { _ in nil }
            SigningKeys.shared.forget()
        }
        guard let key = try? await SigningKeys.shared.makeKey(named: "Front Desk"), let spare = Spare(key.id) else { return check("a key", false) }
        await checkSignedPrint(spare)
        await checkSignedBacks(spare)
        await checkSignedSheets(spare)
        await checkSignedExports(spare)
        await checkSignedPictures(spare)
    }

    /// A key that can go and come back.
    private struct Spare {
        let id: SigningKeyID
        private let privateKey: Data

        init?(_ id: SigningKeyID) {
            guard let privateKey = SigningKeyring.shared.privateKey(id) else { return nil }
            (self.id, self.privateKey) = (id, privateKey)
        }

        func lose() { SigningKeyring.shared.remove(id) }
        func comeBack() { _ = try? SigningKeyring.shared.add(privateKey: privateKey, name: "Front Desk") }
        var signing: CodeSigning { CodeSigning(key: id, keyName: "Front Desk") }
    }

    /// How many pages have a genuine code on them.
    private static func genuine(_ pdf: PrintedPDF?) async -> Int {
        var count = 0
        for number in 0..<(pdf?.count ?? 0) {
            guard let page = pdf?.document.page(at: number) else { continue }
            let box = page.bounds(for: .mediaBox).size
            guard let image = page.thumbnail(of: NSSize(width: box.width * 5, height: box.height * 5), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            if await isGenuine(image) { count += 1 }
        }
        return count
    }

    private static func isGenuine(_ image: CGImage) async -> Bool {
        await Task.detached { CodeReader.texts(inPicture: image) }.value.contains { if case .genuine = SigningKeyring.shared.check($0) { true } else { false } }
    }

    private static func isGenuine(_ file: URL) async -> Bool {
        guard let data = try? Data(contentsOf: file), let image = NSBitmapImageRep(data: data)?.cgImage else { return false }
        return await isGenuine(image)
    }

    /// Answers the question about codes that can't be signed. False when it isn't asked.
    private static func answer(_ title: String, on window: NSWindow) async -> Bool {
        guard await wait(8, until: { window.attachedSheet != nil && PrintBench.words(in: window.attachedSheet).contains("can’t be signed") }) else { return false }
        let sheet = window.attachedSheet
        guard await PrintBench.press(title, in: sheet) else { return false }
        return await wait(5) { window.attachedSheet !== sheet }
    }

    private static func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    // MARK: Badges

    private static func checkSignedPrint(_ key: Spare) async {
        let bench = PrintBench.open(KeysCheck.badge(signed: key.signing, people: 2)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        var pdf = await printBadges(bench)
        check("signed badges print as they are while the key is here", await genuine(pdf) == 2 && window.attachedSheet == nil && document.history.jobs.count == 1, "\(pdf?.count ?? -1) pages")

        // The key goes while the panel is up.
        func loseInPanel(_ change: @escaping (NSPrintOperation) -> Void = { _ in }) {
            PrintRehearsal.panel = { operation in
                PrintRehearsal.panel = nil
                change(operation)
                key.lose()
                return true
            }
        }
        document.editHistory { $0.jobs = [] }
        loseInPanel()
        pdf = await printBadges(bench)
        check("nothing prints when the key goes while the panel is up", pdf == nil && document.history.isEmpty)
        check("before it's been asked about", await answer("Cancel", on: window))
        await settle()
        check("and canceled, nothing does", !isThere(PrintBench.file) && document.history.isEmpty && window.attachedSheet == nil)

        key.comeBack()
        loseInPanel { operation in
            operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 2,
                                                               NSPrintInfo.AttributeKey.lastPage.rawValue: 2, NSPrintInfo.AttributeKey.copies.rawValue: 3])
        }
        pdf = await printBadges(bench)
        let count = PrintRehearsal.count
        check("it can go on without the codes", await answer("Print Anyway", on: window) && pdf == nil)
        _ = await wait(10) { PrintRehearsal.count > count }
        await settle()
        pdf = PrintedPDF()
        let job = document.history.jobs.last
        check("as it was set in the panel, without another", PrintRehearsal.count == count + 1 && pdf?.count == 1 && pdf?.text(1).contains("Bo Chen") == true && PrintRehearsal.last?.showsPrintPanel == false,
              "\(PrintRehearsal.count - count) prints, \(pdf?.count ?? -1) pages, \(pdf?.text(1) ?? "")")
        check("and it's noted once", document.history.jobs.count == 1 && job?.records.map(\.name) == ["Bo Chen"] && job?.copies == 3, "\(document.history.jobs)")
        check("with nothing left on the window", window.attachedSheet == nil)

        // What was canceled isn't asked about.
        key.comeBack()
        PrintRehearsal.panel = { _ in
            key.lose()
            return false
        }
        _ = await printBadges(bench)
        check("a print that's canceled in the panel has nothing to ask", window.attachedSheet == nil)
        PrintRehearsal.panel = nil
        key.comeBack()
    }

    /// On a printer that doesn't turn cards over, the backs wait for somebody to do it.
    private static func checkSignedBacks(_ key: Spare) async {
        var design = KeysCheck.badge(signed: key.signing, people: 2)
        design.back = design.front
        let bench = PrintBench.open(design), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        BadgePrintChoices(badges: .all, sides: .both, includesBleed: false).store(in: document.printInfo)
        use(CardPrintSamples.printer { ($0.sides, $0.hasRule) = (1, false) })
        for goesOn in [false, true] {
            document.editHistory { $0.jobs = [] }
            let jobs = Jobs()
            NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil)
            let turning = await sheet(on: window, saying: "Turn the Cards Over")
            check("the fronts are signed", await genuine(jobs.sent.first?.pdf) == 2, "\(jobs.sent.count) jobs")
            key.lose()
            _ = await PrintBench.press("Print Backs", in: turning)
            check("backs whose key went while the cards were turned are asked about", await answer(goesOn ? "Print Anyway" : "Cancel", on: window) && jobs.sent.count == 1, "\(jobs.sent.count) jobs")
            if goesOn {
                check("and print if they're to", await wait(10) { jobs.sent.count == 2 })
                await gone(from: window)
                check("which is noted", document.history.jobs.map(\.sides) == [[.front, .back]], "\(document.history.jobs)")
            } else {
                check("canceled, it says what was sent", await wait(8) { PrintBench.words(in: window.attachedSheet).contains("Some of those cards have only their fronts.") }, PrintBench.words(in: window.attachedSheet))
                _ = await PrintBench.press("OK", in: window.attachedSheet)
                await gone(from: window)
                check("and no backs are", jobs.sent.count == 1 && document.history.jobs.map(\.sides) == [[.front]])
            }
            jobs.end()
            key.comeBack()
        }
        use(nil)
    }

    // MARK: Sheets

    private static func checkSignedSheets(_ key: Spare) async {
        let bench = PrintBench.open(KeysCheck.badge(signed: key.signing, people: 2)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        guard let flow = await openSheets(bench) else { return check("Print on Sheets… opens", false) }
        flow.model.sheetID = "letter-badge-4x3"
        _ = await wait(10) { flow.model.peopleWithProblems != nil }
        check("nobody's code is missing at first", flow.model.peopleWithProblems?.isEmpty == true)

        // While the options are up, once everybody has been looked at.
        key.lose()
        let before = PrintRehearsal.count
        try? FileManager.default.removeItem(at: PrintBench.file)
        _ = await PrintBench.press("Print…", in: flow.sheet?.window)
        check("sheets ask about a key that went while their options were up", await answer("Cancel", on: window))
        check("and go back to them", await wait(5) { flow.sheet != nil } && PrintRehearsal.count == before)
        key.comeBack()

        // While the panel is up.
        PrintRehearsal.panel = { _ in
            PrintRehearsal.panel = nil
            key.lose()
            return true
        }
        _ = await PrintBench.press("Print…", in: flow.sheet?.window)
        check("and about one that went while the panel was", await answer("Print Anyway", on: window) && !isThere(PrintBench.file))
        _ = await wait(10) { PrintRehearsal.count == before + 2 }
        await settle()
        check("then they print, with no other panel", PrintedPDF()?.count == 1 && PrintRehearsal.count == before + 2 && PrintRehearsal.last?.showsPrintPanel == false && document.history.jobs.count == 1
              && window.attachedSheet == nil, "\(PrintedPDF()?.count ?? -1) pages, \(PrintRehearsal.count - before) prints, \(document.history.jobs.count) noted")
        key.comeBack()

        // As a PDF.
        let file = PrintBench.folder.appendingPathComponent("Signed Sheets.pdf")
        func save(_ title: String) async -> Bool {
            let run = flow.model.run, codes = bench.window.watchSignedCodes(in: run) { (run.records(.all), [.front]) }
            key.lose()
            let saving = Task { await flow.writePDF(to: file, codes: codes) }
            let isAsked = await answer(title, on: window)
            await saving.value
            key.comeBack()
            return isAsked
        }
        check("a PDF of sheets isn't saved without asking either", await save("Cancel") && !isThere(file))
        check("and going back is to the options", await wait(5) { flow.sheet != nil })
        flow.cancel()
        _ = await wait(5) { window.attachedSheet == nil }
        check("unless it's to be", await save("Export Anyway") && PrintedPDF(file)?.count == 1)
    }

    // MARK: Exports

    private static func checkSignedExports(_ key: Spare) async {
        let bench = PrintBench.open(KeysCheck.badge(signed: key.signing, people: 3)), window = bench.window.window!, run = bench.document.badgeRun()
        defer { PrintBench.close(bench.document) }
        let folder = PrintBench.folder.appendingPathComponent("Signed", isDirectory: true), whole = PrintBench.folder.appendingPathComponent("Signed.pdf")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? 0 }
        let one = BadgeExporter(run: run, choice: .all, sides: [.front], format: .pdf(includesBleed: false), baseName: "Badge")
        let each = BadgeExporter(run: run, choice: .all, sides: [.front], format: .png(dpi: 600), baseName: "Badge")
        func codes() -> SignedCodeWatch { bench.window.watchSignedCodes(in: run) { (one.records, one.sides) } }

        var watch = codes()
        key.lose()
        bench.window.exportOneFile(one, to: whole, codes: watch)
        check("an export asks when the key went while its place was chosen", await answer("Cancel", on: window))
        try? await Task.sleep(for: .milliseconds(300))
        check("and canceled, writes nothing", !isThere(whole))
        watch = codes()
        bench.window.exportOneFile(one, to: whole, codes: watch)
        check("what's been answered isn't asked again", await wait(10) { isThere(whole) } && window.attachedSheet == nil)
        check("and those have no codes", await genuine(PrintedPDF(whole)) == 0 && PrintedPDF(whole)?.count == 3)
        key.comeBack()
        try? FileManager.default.removeItem(at: whole)
        bench.window.exportOneFile(one, to: whole, codes: codes())
        _ = await wait(10) { isThere(whole) }
        check("with the key here, all have", await genuine(PrintedPDF(whole)) == 3 && window.attachedSheet == nil)

        watch = codes()
        key.lose()
        bench.window.exportFiles(each, to: folder, codes: watch)
        check("so does one of many files", await answer("Cancel", on: window))
        try? await Task.sleep(for: .milliseconds(300))
        check("which writes none", files() == 0)
        key.comeBack()
        watch = codes()
        key.lose()
        bench.window.exportFiles(each, to: folder, codes: watch)
        check("unless it's to go on", await answer("Export Anyway", on: window))
        check("and then it writes them all", await wait(10) { files() == 3 }, "\(files())")
        await settle()
        key.comeBack()
    }

    /// The design by itself, as pictures.
    private static func checkSignedPictures(_ key: Spare) async {
        var design = KeysCheck.badge(signed: key.signing, people: 0)
        if case var .barcode(code) = design.front.layers[1].content {
            code.value = "Visitor"
            design.front.layers[1].content = .barcode(code)
        }
        design.back = design.front
        let bench = PrintBench.open(design), window = bench.window.window!, run = BadgeRun(design: design, assets: AssetStore())
        defer { PrintBench.close(bench.document) }
        let folder = PrintBench.folder.appendingPathComponent("Signed Design", isDirectory: true), file = PrintBench.folder.appendingPathComponent("Front.png"), names = ["A.png", "B.png"]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? 0 }
        func codes(_ sides: [SideKind]) -> SignedCodeWatch { bench.window.watchSignedCodes(in: run) { ([], sides) } }
        func write(_ codes: SignedCodeWatch) { bench.window.writePNG(of: .front, design: design, assets: AssetStore(), dpi: 600, codes: codes, to: file) }
        func writeBoth(_ codes: SignedCodeWatch) { bench.window.writePNGs(design: design, assets: AssetStore(), dpi: 600, codes: codes, named: names, in: folder) }

        write(codes([.front]))
        check("a picture of the design is signed while the key is here", await isGenuine(file) && window.attachedSheet == nil)
        try? FileManager.default.removeItem(at: file)
        for goesOn in [false, true] {
            for (name, start) in [("a picture", { write($0) }), ("two in a folder", { writeBoth($0) })] as [(String, (SignedCodeWatch) -> Void)] {
                let watch = codes(name == "a picture" ? [.front] : [.front, .back])
                key.lose()
                start(watch)
                check("\(name) of the design asks when the key has gone", await answer(goesOn ? "Export Anyway" : "Cancel", on: window))
                try? await Task.sleep(for: .milliseconds(300))
                let isWritten = name == "a picture" ? isThere(file) : files() == 2, isPartWritten = name == "a picture" ? isThere(file) : files() > 0
                check("and is \(goesOn ? "" : "not ")written", goesOn ? isWritten : !isPartWritten)
                key.comeBack()
            }
        }
    }
}
#endif
