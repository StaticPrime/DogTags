#if DEBUG
import AppKit
import ApplicationServices
import DogTagsKit

/// The part of the print check's `cards` section about what would spoil cards without anyone noticing: pages turned round or picked out
/// in the panel, settings meant for the other side, a stripe on the wrong side, and a window that's put away in the middle of it.
extension PrintCheck {
    static func checkCardMishaps() async {
        await checkOrder()
        await checkUnknownSides()
        await checkSettingsPerSide()
        await checkStripeSide()
        await checkPickedPages()
        await checkSkippedPages()
        await checkWhoIsLeft()
        await checkSameNames()
        checkPresets()
        checkCoatOfBackAlone()
        checkPaperOfNewPrinter()
        await checkPutAway()
    }

    /// Prints a badge's cards the way its window does, with the panel's settings changed as somebody would. Gives back the cards as pages
    /// that go through the printer together, "Ana Silva front", by job.
    private static func pages(_ bench: (document: BadgeDocument, window: BadgeWindowController), _ change: @escaping (NSPrintInfo) -> Void) async -> (jobs: [[String]], sent: [SentJob], options: [String: String]) {
        let jobs = Jobs(), document = bench.document
        document.editHistory { $0.jobs = [] }
        PrintRehearsal.panel = { operation in
            change(operation.printInfo)
            return true
        }
        defer {
            PrintRehearsal.panel = nil
            jobs.end()
        }
        try? FileManager.default.removeItem(at: PrintBench.file)
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil)
        _ = await wait(20) { !document.history.jobs.isEmpty || bench.window.window?.attachedSheet.map { PrintBench.words(in: $0).contains("Turn the Cards Over") } == true }
        await settle()
        func read(_ pdf: PrintedPDF?) -> [String] { pdf.map { pdf in (0..<pdf.count).map { who(pdf.text($0 + 1)) } } ?? [] }
        if jobs.sent.isEmpty { return ([read(PrintedPDF())], [], PrintRehearsal.last.map { jobOptions($0.printInfo) } ?? [:]) }
        return (jobs.sent.map { read($0.pdf) }, jobs.sent, jobs.sent[0].options)
    }

    private static func setRange(_ first: Int, _ last: Int, in info: NSPrintInfo) {
        info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: first, NSPrintInfo.AttributeKey.lastPage.rawValue: last])
    }

    /// The pages of each job, two to a card: the front has to go in first.
    private static func areWhole(_ jobs: [[String]]) -> Bool {
        jobs.allSatisfy { pages in
            pages.count == 1 || pages.count.isMultiple(of: 2) && stride(from: 0, to: pages.count, by: 2).allSatisfy { index in
                pages[index].hasSuffix(" front") && pages[index + 1] == pages[index].replacingOccurrences(of: " front", with: " back")
            }
        }
    }

    // MARK: Order

    private static func checkOrder() async {
        let bench = PrintBench.open(PrintBench.design(people: 3)), names = (0..<3).map(PrintBench.name)
        defer { PrintBench.close(bench.document) }
        use(CardPrintSamples.printer { $0.hasRule = false })
        let turned = await pages(bench) { $0.printSettings[kPMOutputOrderStr] = "Reverse" }
        check("printed from the last card, each front still goes in before its back", areWhole(turned.jobs) && turned.jobs.flatMap(\.self).map { $0.hasPrefix(names[2]) }.prefix(2) == [true, true], "\(turned.jobs)")
        check("and nothing turns them round again", turned.options["OutputOrder"] == "Normal", "\(turned.options)")
        check("it's still noted as whole badges", bench.document.history.jobs.map(\.sides) == [[.front, .back]] && bench.document.history.jobs[0].records.count == 3)
        let usual = await pages(bench) { _ in }
        check("a driver that prints from the last page by itself is told not to", usual.jobs.count == 1 && areWhole(usual.jobs) && usual.options["OutputOrder"] == "Normal", "\(usual)")
        BadgePrintChoices(badges: .all, sides: .front, includesBleed: false).store(in: bench.document.printInfo)
        let fronts = await pages(bench) { $0.printSettings[kPMOutputOrderStr] = "Reverse" }
        check("one side is the printing system's to turn round", fronts.sent.isEmpty && fronts.options["OutputOrder"] == "Reverse" && fronts.jobs == [names.reversed().map { "\($0) front" }], "\(fronts.jobs) \(fronts.options)")
        BadgePrintChoices(badges: .all, sides: .both, includesBleed: false).store(in: bench.document.printInfo)
    }

    /// Most card printers DogTags knows turn cards over when their own settings say so, which it can't see.
    private static func checkUnknownSides() async {
        let bench = PrintBench.open(PrintBench.design(people: 3))
        defer { PrintBench.close(bench.document) }
        use(CardPrintSamples.printer { ($0.knowsSides, $0.hasRule) = (false, false) })
        let some = await pages(bench) {
            $0.printSettings["BadgeSides"] = "Both"
            setRange(2, 5, in: $0)
        }
        check("a range that starts on a back keeps it off the next card, on a printer that may turn them over", areWhole(some.jobs) && some.jobs.count == 3 && some.sent.allSatisfy { $0.options["BadgeSides"] == "Both" }, "\(some.jobs)")
        let turned = await pages(bench) { $0.printSettings[kPMOutputOrderStr] = "Reverse" }
        check("and so does printing from the last card", areWhole(turned.jobs), "\(turned.jobs)")
        let copies = await pages(bench) {
            $0.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] = 2
            PMSetCollate(OpaquePointer($0.pmPrintSettings()), false)
        }
        check("and copies go a whole set at a time", copies.options["collate"]?.lowercased() == "true" && copies.options["copies"] == "2", "\(copies.options)")
        // Another printer altogether prints as it always has.
        use(nil)
        let plain = await pages(bench) { setRange(2, 5, in: $0) }
        check("a printer that isn't known gets one job", plain.sent.isEmpty && plain.jobs.first?.count == 4)
    }

    // MARK: Settings

    /// What the front was set to has no business with the back, when each is a job of its own.
    private static func checkSettingsPerSide() async {
        let bench = PrintBench.open(PrintBench.design(people: 2)), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        func setCoat() { (PrintRehearsal.last?.view as? BadgePrintView)?.printer?.choose("NoStripe", for: .frontCoat) }

        use(CardPrintSamples.printer { $0.hasRule = false })
        let some = await pages(bench) {
            setCoat()
            setRange(2, 4, in: $0)
        }
        check("a back by itself isn't coated like the front", some.sent.map { $0.options["BadgeCoat"] } == [nil, "NoStripe"] && some.sent.map { $0.options["BadgeSides"] } == ["Front", "Both"], "\(some.sent.map(\.options))")
        check("and DogTags' own notes aren't sent", some.sent.allSatisfy { job in !job.options.keys.contains { $0.contains("DriverOptions") } })

        use(CardPrintSamples.printer { ($0.sides, $0.hasRule) = (1, false) })
        PrinterRegistry.shared.choose(PrinterChoices(), forQueue: "Badger")
        let jobs = Jobs()
        PrintRehearsal.panel = { _ in
            setCoat()
            return true
        }
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: bench.document, from: nil)
        _ = await PrintBench.press("Print Backs", in: await sheet(on: window, saying: "Turn the Cards Over"))
        _ = await wait(10) { jobs.sent.count == 2 }
        await gone(from: window)
        PrintRehearsal.panel = nil
        jobs.end()
        check("nor are backs that print after their fronts", jobs.sent.map { $0.options["BadgeCoat"] } == ["NoStripe", nil], "\(jobs.sent.map(\.options))")

        let backs = await pages(bench) {
            setCoat()
            $0.printSettings[kPMPageSetStr] = "even"
        }
        check("nor are backs picked out in the panel", backs.jobs.flatMap(\.self) == (0..<2).map { "\(PrintBench.name($0)) back" } && backs.options["BadgeCoat"] == nil, "\(backs.jobs) \(backs.options)")
        PrinterRegistry.shared.choose(PrinterChoices(), forQueue: "Badger")
    }

    /// A preset saved while DogTags had options in the settings has its notes of them too, and is still taken up.
    private static func checkPresets() {
        use(CardPrintSamples.printer())
        let run = BadgeRun(design: PrintBench.design(people: 1), assets: AssetStore())
        func model(_ info: NSPrintInfo) -> CardPrinterModel {
            let model = CardPrinterModel(run: run, pages: BadgePrintChoices(from: info, for: run))
            for _ in 0..<2 { model.refresh(info) }
            return model
        }
        let saved = NSPrintInfo(), info = NSPrintInfo(), before = model(saved), now = model(info)
        before.choose("KO", for: .ribbon)
        now.choose("YMCKOK", for: .ribbon)
        now.choose("NoStripe", for: .frontCoat)
        now.refresh(info)
        // What macOS does when a preset is picked: the settings are the ones saved.
        info.printSettings.setDictionary(saved.printSettings as! [AnyHashable: Any])
        now.refresh(info)
        check("a preset's ribbon is taken up", now.choices[.ribbon] == "KO" && DriverOptions.read(info)["BadgeRibbon"] == "KO", "\(now.choices) \(DriverOptions.read(info))")
        check("and what it leaves alone is the driver's own", now.choices[.frontCoat] == nil && DriverOptions.read(info)["BadgeCoat"] == nil, "\(now.choices)")
        now.choose("YMCKO", for: .ribbon)
        check("and then changed as ever", DriverOptions.read(info)["BadgeRibbon"] == "YMCKO")
    }

    /// A back by itself goes through as a front, so its clear coat is set in the driver's pane as the front's. Coats for a wide stripe and a
    /// narrow one leave the same thing bare.
    private static func checkCoatOfBackAlone() {
        let run = BadgeRun(design: CardPrintSamples.striped(people: 1), assets: AssetStore())
        for (coat, back, chosen) in [("NoWideStripe", "BackNoWideStripe", nil), ("NoWideStripe", "BackNoWideStripe", "BackNoStripe"), ("NoStripe", "BackNoStripe", nil), ("All", "BackAll", nil)] {
            use(CardPrintSamples.printer { $0.hasWideStripe = true })
            let info = NSPrintInfo()
            BadgePrintChoices(badges: .all, sides: .back, includesBleed: false).store(in: info)
            let model = CardPrinterModel(run: run, pages: BadgePrintChoices(from: info, for: run))
            for _ in 0..<2 { model.refresh(info) }
            if let chosen { model.choose(chosen, for: .backCoat) }
            // What the driver's own pane does.
            info.printSettings["BadgeCoat"] = coat
            for _ in 0..<2 { model.refresh(info) }
            let shown = model.printer?.profile.setting(.backCoat).flatMap(model.choice), sent = DriverOptions.read(info)["BadgeCoat"]
            check("a back's \(coat) coat, set in the driver's pane\(chosen == nil ? "" : " over the narrow one"), is sent as it is", (sent ?? "All") == coat, "sent \(sent ?? "nothing")")
            check("and isn't shown as another", shown == back || shown == nil && model.setElsewhere[.backCoat] != nil, "shown \(shown ?? "nothing"), \(model.setElsewhere)")
        }
    }

    /// Picked in the panel, a printer gets its own card, not one made up for the printer before.
    private static func checkPaperOfNewPrinter() {
        let info = NSPrintInfo()
        guard let printer = PrinterFacts.printer(of: info), let own = PrintPaper.papers(of: printer).first(where: { PrintPaper.candidate($0).width > 0 && PrintPaper.candidate($0).margins < 0.01 }) ?? PrintPaper.papers(of: printer).first else {
            return print("DTPrintCheck: there's no printer to look at papers with")
        }
        let paper = PrintPaper.candidate(own), size = CGSize(width: Units.millimeters(fromPoints: paper.width), height: Units.millimeters(fromPoints: paper.height))
        guard let usual = PrintPaper.printerPaper(for: size, on: printer, preferring: .borderless)?.id else { return check("a printer has its own paper", false) }
        CardPaper.apply(cardSize: size, to: info)
        // As the last printer left it: a paper of its own making, a little off this one's.
        var made: PMPaper?, format: PMPageFormat?, margins = PMPaperMargins(top: 0, left: 0, bottom: 0, right: 0)
        PMPaperCreateCustom(printer, "Made-Up" as CFString, "Made Up" as CFString, paper.width + 0.5, paper.height - 0.3, &margins, &made)
        guard let made, PMCreatePageFormatWithPMPaper(&format, made) == noErr, let format else { return check("paper can be made", false) }
        defer { [made, format].forEach { PMRelease(UnsafeRawPointer($0)) } }
        PMCopyPageFormat(format, OpaquePointer(info.pmPageFormat()))
        info.updateFromPMPageFormat()
        CardPaper.refresh(cardSize: size, in: info)
        check("paper that was picked stays while the printer does", CardPaper.paper(of: info) == "Made-Up", CardPaper.paper(of: info) ?? "none")
        info.dictionary()["DogTagsCardPaperPrinter"] = "another printer"
        CardPaper.refresh(cardSize: size, in: info)
        check("a printer that's picked in the panel gets its own paper for the card", CardPaper.paper(of: info) == usual, "\(CardPaper.paper(of: info) ?? "none"), not \(usual)")
    }

    // MARK: The stripe

    private static func checkStripeSide() async {
        let bench = PrintBench.open(CardPrintSamples.striped(people: 2)), document = bench.document
        defer { PrintBench.close(document) }
        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule) = ([.track1], false) })
        func tracks(_ jobs: [SentJob]) -> [Bool] { jobs.map { $0.options["BadgeTrack1"] != nil } }
        let some = await pages(bench) { setRange(2, 5, in: $0) }
        check("a back by itself has the encoder behind its front, so nothing's written there", some.jobs.map(\.count) == [1, 2] && tracks(some.sent) == [false, true], "\(some.jobs) \(tracks(some.sent))")
        BadgePrintChoices(badges: .all, sides: .back, includesBleed: false).store(in: document.printInfo)
        let backs = await pages(bench) { _ in }
        let section = document.makeBadgePrintOperation().view as? BadgePrintView
        check("nor with backs alone, which are one job again", backs.jobs.count == 1 && backs.options["BadgeTrack1"] == nil && section?.printer?.writesStripe == false, "\(backs.jobs) \(backs.options)")
        BadgePrintChoices(badges: .all, sides: .front, includesBleed: false).store(in: document.printInfo)
        let fronts = await pages(bench) { _ in }
        check("fronts alone have it written on the back", tracks(fronts.sent) == [true, true], "\(fronts.jobs)")
        BadgePrintChoices(badges: .all, sides: .both, includesBleed: false).store(in: document.printInfo)
    }

    // MARK: Who was printed

    /// Paper Handling's odd or even pages: only those people were printed.
    private static func checkPickedPages() async {
        let bench = PrintBench.open(PrintBench.design(people: 4)), document = bench.document, names = (0..<4).map(PrintBench.name)
        defer { PrintBench.close(document) }
        func noted() -> [String] { document.history.jobs.flatMap(\.records).map(\.name) }
        BadgePrintChoices(badges: .all, sides: .front, includesBleed: false).store(in: document.printInfo)
        for (kind, printer) in [("a card printer", CardPrintSamples.printer { $0.hasRule = false }), ("any printer", nil)] {
            use(printer)
            let odd = await pages(bench) { $0.printSettings[kPMPageSetStr] = "odd" }
            check("odd pages on \(kind) are noted for the people on them", odd.jobs == [[0, 2].map { "\(names[$0]) front" }] && noted() == [names[0], names[2]], "\(odd.jobs), noted \(noted())")
            let some = await pages(bench) {
                $0.printSettings[kPMPageSetStr] = "odd"
                setRange(2, 4, in: $0)
            }
            check("and of a range", some.jobs == [[1, 3].map { "\(names[$0]) front" }] && noted() == [names[1], names[3]], "\(some.jobs), noted \(noted())")
        }
        // Cut into jobs, it's the same pages macOS would have printed.
        BadgePrintChoices(badges: .all, sides: .both, includesBleed: false).store(in: document.printInfo)
        use(CardPrintSamples.printer { $0.hasRule = false })
        let some = await pages(bench) {
            $0.printSettings[kPMPageSetStr] = "odd"
            setRange(2, 5, in: $0)
        }
        check("the first page of a range is odd, whatever its number", some.jobs.flatMap(\.self) == [0, 1].map { "\(names[$0]) back" } && document.history.jobs.map(\.sides) == [[.back]], "\(some.jobs)")
    }

    /// Pages can be skipped one by one in the panel's list of them, by Control-clicking them.
    private static func checkSkippedPages() async {
        let bench = PrintBench.open(CardPrintSamples.striped(people: 4)), document = bench.document, window = bench.window.window!, names = (0..<4).map(PrintBench.name)
        defer { PrintBench.close(document) }
        func whole(_ people: Int...) -> [String] { people.flatMap { ["\(names[$0]) front", "\(names[$0]) back"] } }
        func noted() -> [String] { document.history.jobs.flatMap(\.records).map(\.name) }
        /// Leaves the pages in the settings that aren't skipped, the way macOS's panel does.
        func keep(_ pages: [ClosedRange<Int>], in info: NSPrintInfo) {
            info.dictionary()["PMPageRangesKey"] = pages.map { NSValue(range: NSRange(location: $0.lowerBound - 1, length: $0.count)) }
        }

        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule) = ([.track1], false) })
        let striped = await pages(bench) { keep([1...2, 5...8], in: $0) }
        check("someone skipped in the panel gets no card, when each card is a job", striped.jobs == [whole(0), whole(2), whole(3)] && noted() == [names[0], names[2], names[3]], "\(striped.jobs), noted \(noted())")
        check("and everyone else has their own stripe", Set(striped.sent.compactMap { $0.options["BadgeTrack1"] }).count == 3, "\(striped.sent.map { $0.options["BadgeTrack1"] })")
        let some = await pages(bench) {
            keep([1...2, 5...8], in: $0)
            setRange(1, 6, in: $0)
        }
        check("and in a range", some.jobs == [whole(0), whole(2)], "\(some.jobs)")

        use(CardPrintSamples.printer { $0.hasRule = false })
        let back = await pages(bench) { keep([1...1, 3...8], in: $0) }
        check("skipping one back leaves the others on their own cards", areWhole(back.jobs) && back.jobs.flatMap(\.self) == ["\(names[0]) front"] + whole(1, 2, 3), "\(back.jobs)")
        let one = await pages(bench) { keep([1...2, 7...8], in: $0) }
        check("whole cards are skipped by macOS itself", one.sent.isEmpty && one.jobs == [whole(0, 3)] && noted() == [names[0], names[3]], "\(one.jobs), noted \(noted())")

        use(CardPrintSamples.printer { ($0.sides, $0.hasRule) = (1, false) })
        let jobs = Jobs()
        document.editHistory { $0.jobs = [] }
        PrintRehearsal.panel = { operation in
            keep([1...2, 5...8], in: operation.printInfo)
            return true
        }
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil)
        _ = await PrintBench.press("Print Backs", in: await sheet(on: window, saying: "Turn the Cards Over"))
        _ = await wait(10) { jobs.sent.count == 2 }
        await gone(from: window)
        PrintRehearsal.panel = nil
        jobs.end()
        let stacks = jobs.sent.map { job in job.pdf.map { pdf in (1...max(pdf.count, 1)).map { who(pdf.text($0)) } } ?? [] }
        check("nor is there a front or a back for them in the stack", stacks == [[0, 2, 3].map { "\(names[$0]) front" }, [3, 2, 0].map { "\(names[$0]) back" }] && noted() == [names[0], names[2], names[3]], "\(stacks), noted \(noted())")
    }

    /// Not Yet Printed isn't always who a stopped print left out.
    private static func checkWhoIsLeft() async {
        let bench = PrintBench.open(CardPrintSamples.striped(people: 4)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        let ids = document.design.data.records.map(\.id), names = (0..<4).map(PrintBench.name)
        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule) = ([.track1], false) })
        func stop(after count: Int) async -> String {
            let jobs = Jobs()
            jobs.failing = count + 1
            defer { jobs.end() }
            NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil)
            let sheet = await sheet(on: window, saying: "already sent"), words = PrintBench.words(in: sheet)
            _ = await PrintBench.press("OK", in: sheet)
            await gone(from: window)
            return words
        }
        bench.window.controller.selectRecords(Set(ids.prefix(3)))
        var words = await stop(after: 1)
        check("somebody who wasn't chosen isn't called left over", !words.contains("Not Yet Printed") && words.contains("\(names[1]) and \(names[2])"), words)
        bench.window.controller.selectRecords([])
        words = await stop(after: 1)
        // Ana was printed before this one, and is again.
        check("everybody else is", words.contains("the other 3 badges") && words.contains("Not Yet Printed") && document.badgeRun().count(.unprinted) == 3, words)
        document.editHistory { $0.jobs = [PrintJob(printer: "Badger", sides: [.front, .back], records: [PrintedRecord(id: ids[3], name: names[3])])] }
        words = await stop(after: 2)
        check("nor is somebody printed before said to be not yet printed", !words.contains("Not Yet Printed") && words.contains("\(names[2]) and \(names[3])"), words)
    }

    // MARK: Turning cards over

    /// Visitors' badges, say, which only a number tells apart.
    private static func checkSameNames() async {
        var design = PrintBench.design(people: 3)
        for index in design.data.records.indices { design.data.records[index].values[design.data.fields[0].id] = "Visitor" }
        let bench = PrintBench.open(design), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        use(CardPrintSamples.printer { ($0.sides, $0.hasRule) = (1, false) })
        let jobs = Jobs()
        defer { jobs.end() }
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: bench.document, from: nil)
        let sheet = await sheet(on: window, saying: "like the page of a book"), words = PrintBench.words(in: sheet)
        check("cards with one name can still be printed in the other order", PrintBench.controls(in: sheet).count { $0.role == "AXRadioButton" } == 2 && words.contains("the last card printed"), words)
        check("and it's said to look at the first", words.contains("stop the printer"), words)
        _ = await PrintBench.press("Cancel", in: sheet)
        await gone(from: window)
    }

    /// The window's in the Dock, or DogTags is hidden, by the time the fronts are done.
    private static func checkPutAway() async {
        let bench = PrintBench.open(CardPrintSamples.striped(people: 4)), window = bench.window.window!
        defer { PrintBench.close(bench.document) }
        // A job a card, so there's time to put the window away.
        use(CardPrintSamples.printer { ($0.sides, $0.hasRule, $0.tracks) = (1, false, [.track1]) })
        for (name, putAway, bringBack) in [("hidden", { NSApp.hide(nil) }, { NSApp.unhideWithoutActivation() }), ("in the Dock", { window.miniaturize(nil) }, {})] {
            let jobs = Jobs()
            NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: bench.document, from: nil)
            jobs.taken = { count in if count == 1 { DispatchQueue.main.async { putAway() } } }
            _ = await wait(10) { jobs.sent.count == 4 && !window.isVisible }
            check("\(name): the window is put away", !window.isVisible && jobs.sent.count == 4, "\(window.isMiniaturized) \(jobs.sent.count)")
            try? await Task.sleep(for: .milliseconds(700))
            bringBack()
            let asked = await sheet(on: window, saying: "Turn the Cards Over")
            check("\(name): the backs are asked about once the window's there", asked != nil && window.isVisible)
            _ = await PrintBench.press("Cancel", in: asked)
            await gone(from: window)
            if window.isMiniaturized { window.deminiaturize(nil) }
            _ = await wait(5) { window.isVisible }
            jobs.end()
        }
        // A job that fails is said then too.
        let jobs = Jobs()
        jobs.failing = 3
        jobs.taken = { count in if count == 1 { DispatchQueue.main.async { NSApp.hide(nil) } } }
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: bench.document, from: nil)
        _ = await wait(10) { jobs.sent.count == 2 && !window.isVisible }
        try? await Task.sleep(for: .milliseconds(700))
        NSApp.unhideWithoutActivation()
        let said = await sheet(on: window, saying: "already sent")
        check("a print that fails meanwhile is said", PrintBench.words(in: said).contains("The print stopped at \(PrintBench.name(2))’s badge."), PrintBench.words(in: said))
        _ = await PrintBench.press("OK", in: said)
        await gone(from: window)
        jobs.end()
    }
}
#endif
