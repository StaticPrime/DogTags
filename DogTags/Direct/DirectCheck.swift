#if DEBUG
import AppKit
import DogTagsKit

/// `-DTDirectCheck YES` checks Print Directly on invented printers (`DirectSamples`): what's chosen and remembered, that a card's panels
/// are `CardComposer.panels`' own dots, the flow from the menu's command to the history, everything a printer can do in the middle of it,
/// cards turned over, signed codes, Add by Address…, the keyboard and VoiceOver, five thousand people, and what Printer Doctor and the
/// previews say (`DirectCheck+Places.swift`). DogTags' real drivers print whole batches too, which are read back and compared with what was
/// drawn for each person, and no stripe gets on the wrong card (`DirectCheck+Makers.swift`), nor a chip (`DirectCheck+Station.swift`). With `Tools/check-direct.sh`, all of it's done
/// over real connections as well, to virtual printers (`DirectCheck+Wire.swift`).
///
/// No real printer is looked for, opened or sent to. It prints a line for anything wrong, then `DTDirectCheck: n of m checks, passed`, and exits
/// 1 if any failed. `-DTDirectCheckOnly flow,trouble` runs only some sections.
enum DirectCheck {
    static func runIfRequested() {
        DirectDemo.runIfRequested()
        guard UserDefaults.standard.bool(forKey: "DTDirectCheck") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                await run()
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0, failed = 0

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTDirectCheck: FAILED \(name) \(detail().replacingOccurrences(of: "\n", with: " | "))")
        }
    }

    /// Changed for a check, and put back after.
    static func prepare() {
        PrintBench.begin()
        forgetChoices()
        DirectPrinting.pace = .init(busy: .milliseconds(10), stopped: .milliseconds(20), stalled: .milliseconds(400), goingOn: .milliseconds(500), lettingGo: .milliseconds(300))
        DirectWatch.pause = .milliseconds(50)
        DirectStation.pace = .init(coming: .seconds(3), longest: .seconds(6), leaving: .seconds(2), puttingOut: .seconds(2), settling: .milliseconds(40), reading: .milliseconds(400), asking: .milliseconds(30))
    }

    /// Starts with nothing remembered of any printer.
    private static func forgetChoices() {
        let suite = "DTDirectCheck"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        PrinterRegistry.shared.store = UserDefaults(suiteName: suite)!
    }

    private static func run() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        prepare()
        let only = UserDefaults.standard.string(forKey: "DTDirectCheckOnly")?.components(separatedBy: ",")
        let sections: [(String, () async -> Void)] = [("choices", checkChoices), ("cards", checkCards), ("sheet", checkSheet), ("flow", checkFlow), ("trouble", checkTrouble), ("inside", checkLeftInside), ("stopping", checkStopping), ("who", checkWho),
                                                      ("backs", checkBacks), ("questions", checkQuestions), ("adding", checkAdding), ("keyboard", checkKeyboard), ("many", checkMany), ("doctor", checkDoctor),
                                                      ("test card", checkTestCard), ("previews", checkPreviews), ("magicard", checkMagicard), ("evolis", checkEvolis), ("stripes", checkStripes), ("drivers", checkDrivers),
                                                      ("station", checkStation), ("wire", checkWire)]
        for (name, section) in sections where only?.contains(name) ?? true {
            let start = Date(), before = failed
            // What one section leaves chosen isn't the next one's.
            forgetChoices()
            await section()
            DirectSamples.end()
            print(String(format: "DTDirectCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
        }
        PrintBench.end()
        UserDefaults.standard.removePersistentDomain(forName: "DTDirectCheck")
        check("macOS had nothing to say", PrintBench.alerts.isEmpty, PrintBench.alerts.joined(separator: "; "))
        check("nothing was printed any other way", PrintRehearsal.count == 0)
        print("DTDirectCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    /// Whether every step went as it should, one after another.
    static func all(_ steps: Bool...) -> Bool { !steps.contains(false) }

    static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool { await PrintBench.wait(seconds, until: condition) }

    // MARK: A bench

    /// A badge open on screen, and Print Directly's sheets on it, pressed and read as somebody would.
    class Desk {
        let document: BadgeDocument, window: BadgeWindowController, finding: any DirectPrinterFinding
        var sheet: NSWindow? { window.window?.attachedSheet }
        var flow: PrintDirectlyFlow? { PrintDirectlyFlow.latest }
        var words: String { PrintBench.words(in: sheet) }
        var history: [PrintJob] { document.history.jobs }

        /// `finding` is what the sheets find already.
        init(_ design: BadgeDesign, finding: any DirectPrinterFinding) {
            self.finding = finding
            (document, window) = PrintBench.open(design)
        }

        /// File ▸ Print Directly…, by the menu's own item.
        func open() async -> Bool {
            guard let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first(where: { $0.title == "Print Directly…" }), let action = item.action else { return false }
            guard window.validateBatchItem(item) == true, NSApp.sendAction(action, to: window, from: item) else { return false }
            // Another check's printer can have been the last one used, and is waited for a moment.
            return await DirectCheck.wait { sheet != nil && words.contains("Cancel") && (finding.printers.isEmpty || flow?.model.printer != nil) }
        }

        /// Presses a button of the sheet that's up, once it's there. A Mac that's busy with other things takes its time.
        func press(_ title: String) async -> Bool {
            guard await DirectCheck.wait(30, until: { PrintBench.button(title, in: self.sheet)?.isEnabled == true }) else { return false }
            return await PrintBench.press(title, in: sheet)
        }

        /// Presses Print in the options.
        func print() async -> Bool { await press("Print") }

        /// Waits for a print that's going well to be over.
        func isOver() async -> Bool { await DirectCheck.wait(90) { sheet == nil && flow?.isOver != false && !finding.printers.contains(where: DirectReach.isPrinting) } }

        func says(_ words: String...) async -> Bool { await DirectCheck.wait(30) { words.allSatisfy(self.words.contains) } }

        func close() { PrintBench.close(document) }
    }

    /// A desk with an invented printer to print on.
    final class Bench: Desk {
        let finder: HeronFinder
        var printer: HeronPrinter { finder.printer }

        init(_ design: BadgeDesign, on printers: [DirectPrinter] = [DirectSamples.printer("Heron 2 Duo")], speaking tongue: RealTongue? = nil) {
            finder = HeronFinder(printers)
            finder.printer.tongue = tongue
            DirectSamples.begin(finder, drivers: tongue != nil)
            super.init(design, finding: finder)
        }

        /// Whose cards came, by the number on the stripe.
        var people: [String] { printer.jobs.map { $0.tracks[.two].flatMap(Int.init).map { PrintBench.name($0 - 1) } ?? "" } }
    }

    static func names(_ range: Range<Int>) -> [String] { range.map(PrintBench.name) }

    // MARK: Choices

    private static func checkChoices() async {
        let design = DirectSamples.badge(people: 4), run = BadgeRun(design: design, assets: AssetStore())
        let one = DirectSamples.printer("Heron 1"), duo = DirectSamples.printer("Heron 2 Duo"), either = DirectSamples.printer("Egret 3")
        let finder = HeronFinder([one, duo, either])
        DirectSamples.begin(finder)

        var model = PrintDirectlyModel(run: run)
        check("nothing's looked for before it's shown", finder.lookers == 0 && model.printer == nil)
        model.open()
        check("the first printer is picked", model.printer == one && finder.lookers == 1)
        check("everyone's badge, both sides, one of each", model.choice == .all && model.sides == .both && model.badgeCount == 4 && model.copies == 1)
        check("a printer that turns nothing over prints fronts, then backs", model.passes == [[.front], [.back]] && model.summary == "4 cards, fronts and then backs", model.summary)
        model.copies = 3
        check("copies are counted", model.cardCount == 12 && model.summary.hasPrefix("12 cards"))
        model.pick(duo.id)
        check("one that does prints both at once", model.passes == [[.front, .back]] && model.summary == "12 cards")
        model.sides = .back
        check("the back alone is one pass", model.passes == [[.back]])
        check("and it's said whose card goes in first", model.whoseBackIsFirst?.contains("has to be \(PrintBench.name(0))’s.") == true)
        model.choice = .design
        check("not for one card", model.badgeCount == 1 && model.whoseBackIsFirst == nil)
        model.choice = .all
        model.sides = .both
        check("nor for both sides", model.whoseBackIsFirst == nil)
        check("settings are the driver's own", model.card.settings.map(\.role) == [.ribbon, .black, .frontCoat, .backCoat], "\(model.card.settings.map(\.role))")
        check("the stripe is written to begin with", model.writesStripe && model.tracks == [.one, .two] && model.card.writesStripe)
        model.card.choose("ymcko-k", for: .ribbon)
        model.writesStripe = false
        check("or left alone", model.tracks.isEmpty)
        model.remember()
        model.close()
        check("it stops looking", finder.lookers == 0)

        model = PrintDirectlyModel(run: run)
        model.open()
        check("last time's printer is picked again", model.printer == duo && model.card.choices[.ribbon] == "ymcko-k" && !model.writesStripe)
        model.pick(one.id)
        check("each printer has its own", model.card.choices[.ribbon] == nil && model.writesStripe)
        model.pick(either.id)
        check("one that's sold both ways is asked about", model.card.asksAboutTurning && model.passes.count == 2)
        model.card.turnsCards = true
        check("and believed", model.passes == [[.front, .back]])
        check("one that writes no stripe says so", model.tracks.isEmpty && model.card.advice.contains { $0.contains("stripe") }, "\(model.card.advice)")

        // Printers come and go.
        finder.printers = [one, duo]
        check("one that goes isn't replaced by itself", await wait { model.missing == "Acme Egret 3" } && model.printer == nil && !model.canPrint)
        finder.printers = [one, duo, either]
        check("and is there again when it's back", await wait { model.printer == either } && model.canPrint)
        model.close()

        // The one used last can take a moment to be found, and the wait is over once somebody picks another.
        DirectPreferences.printer = duo.id
        finder.printers = [one]
        model = PrintDirectlyModel(run: run)
        model.open()
        check("it waits for last time's printer", model.printer == nil && model.isWaiting)
        finder.printers = [one, duo]
        check("and takes it when it's found", await wait { model.printer == duo })
        model.close()
        finder.printers = [one]
        model = PrintDirectlyModel(run: run)
        model.open()
        check("but not for long", await wait { model.printer == one })
        model.close()

        // What can't print.
        let small = PrintDirectlyModel(run: run, printer: DirectSamples.printer("Wren Mini"))
        finder.printers = [DirectSamples.printer("Wren Mini")]
        small.open()
        check("a card it doesn't take is refused", !small.canPrint && small.refusal == DirectError.cardSize.errorDescription, small.refusal ?? "nil")
        small.close()

        // A blank back needs no second pass.
        var blank = design
        blank.back = CardSide()
        finder.printers = [one]
        let bare = PrintDirectlyModel(run: BadgeRun(design: blank, assets: AssetStore()), printer: one)
        bare.open()
        check("a back with nothing on it isn't printed by itself", bare.passes == [[.front]] && bare.summary == "4 cards", "\(bare.passes)")
        bare.close()

        // What's kept for next time names no one.
        let kept = PrinterRegistry.shared.store.dictionaryRepresentation().values.map { value in (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)" }.joined()
        check("nobody's details are kept", !names(0..<4).contains(where: kept.contains))
    }

    // MARK: Cards

    /// The dots a printer gets are the very ones the composer decided on.
    private static func checkCards() async {
        let design = DirectSamples.badge(people: 2), run = BadgeRun(design: design, assets: AssetStore()), person = design.data.records[1]
        func maker(_ name: String, _ choices: PrinterChoices = PrinterChoices(), tracks: [StripeTrack] = StripeTrack.allCases) -> DirectCardMaker {
            let profile = DirectSamples.profile(name)
            return try! DirectCardMaker(run: run, profile: profile, driver: HeronDriver(profile: profile), choices: choices, tracks: tracks)
        }
        func card(_ maker: DirectCardMaker, _ sides: [SideKind]) -> JobReading? { (try? maker.job(for: person, sides: sides)).flatMap(HeronDriver.read) }

        for (name, sides) in [("Heron 2 Duo", SideKind.allCases), ("Heron 1", [.front]), ("Heron 1", [.back]), ("Egret 3", [.front]), ("Heron 9 Fine", SideKind.allCases)] {
            let maker = maker(name), read = card(maker, sides), badge = run.badge(for: person), plan = maker.plan(for: sides)!
            check("\(name), \(sides): the job is whole", read?.problems == [] && read?.sides.count == sides.count, "\(String(describing: read?.problems))")
            for (index, side) in sides.enumerated() {
                guard let read, read.sides.indices.contains(index), let panels = CardComposer.panels(side, of: badge, assets: run.assets, plan: plan, raster: maker.raster, bleed: design.margins.bleed),
                      let dyes = PanelDots.dyes(of: panels.color) else { check("\(name): \(side) is there", false); continue }
                let got = read.sides[index]
                check("\(name): \(side)'s dots are the composer's", got.yellow == dyes.yellow && got.magenta == dyes.magenta && got.cyan == dyes.cyan && got.resinBlack == panels.others[.resinBlack].flatMap(PanelDots.init))
                check("\(name): \(side)'s background runs off every corner", bareCorners(got).isEmpty, "bare at \(bareCorners(got))")
                check("\(name): \(side)'s clear coat is in the shape of its layers", (got.overlay != nil) == (side == .front && name != "Egret 3") && got.overlay == panels.others[.overlay].flatMap(PanelDots.init))
            }
            check("\(name), \(sides): each side is told apart", read?.sides.map(\.side) == sides)
        }
        check("the mark is where it was drawn", card(maker("Heron 2 Duo"), SideKind.allCases)?.sides[0].overlay.map { dots in
            let scale = Double(dots.width) / design.size.width
            return dots[Int(70 * scale), Int(38 * scale)] == 255 && dots[Int(20 * scale), Int(20 * scale)] == 0
        } == true)

        check("the stripe is the person's, without its marks", card(maker("Heron 2 Duo"), SideKind.allCases)?.tracks == [.one: "Card 0002", .two: "0002"], "\(String(describing: card(maker("Heron 2 Duo"), SideKind.allCases)?.tracks))")
        check("it's written as the front prints, since it's on the back", card(maker("Heron 1"), [.front])?.tracks.count == 2 && card(maker("Heron 1"), [.back])?.tracks.isEmpty == true)
        check("and not when stripes are left alone", card(maker("Heron 2 Duo", tracks: []), SideKind.allCases)?.tracks.isEmpty == true)
        let coats = PrinterChoices([.frontCoat: "stripe", .backCoat: "none"])
        check("the choices are the driver's to read", card(maker("Heron 1", coats), [.back])?.commands == ["backCoat=none", "frontCoat=stripe"])

        // The picture on the left is of those dots.
        let fine = maker("Heron 9 Fine")
        let picture = await fine.picture(of: .front, for: person, printedWith: SideKind.allCases)
        let corners = picture.flatMap(paleCorner)
        check("the preview's round corner has no pale edge, as the card won't", corners == false, "\(String(describing: corners))")
        check("the preview has the printer's own dots", picture?.width == fine.raster.width && picture?.height == fine.raster.height, "\(String(describing: picture?.width)) \(fine.raster.width)")
    }

    /// The corners of a side's dots where nothing prints. The badge's background is all over it, and a printer takes the whole card, so
    /// there are none, unless the artwork stops at the card's rounded edge. `shift` is how many dots up the job puts the picture.
    static func bareCorners(_ side: JobReading.Side, shift: Int = 0) -> [String] {
        let dyes = [side.yellow, side.magenta, side.cyan].compactMap(\.self)
        // Black alone is a pattern of dots, so some near the corner will do.
        let all = dyes.isEmpty ? [side.resinBlack].compactMap(\.self) : dyes, near = dyes.isEmpty ? 5 : 1
        guard let first = all.first, first.width > near, first.height > near + shift else { return ["everywhere"] }
        let rows = [("top", 0), ("bottom", first.height - near - shift)], columns = [("left", 0), ("right", first.width - near)]
        return rows.flatMap { row in
            columns.compactMap { column in
                let hasInk = (row.1..<row.1 + near).contains { y in (column.1..<column.1 + near).contains { x in all.contains { $0[x, y] > 0 } } }
                return hasInk ? nil : "\(row.0) \(column.0)"
            }
        }
    }

    /// Whether a picture of a card with a plain background is paler along its round corner; nil when it can't be read.
    private static func paleCorner(_ image: CGImage) -> Bool? {
        let size = 40
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { bytes in
            guard let corner = image.cropping(to: CGRect(x: 0, y: 0, width: size, height: size)), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(corner, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        // Past the corner it's see-through. The red is the same but for rounding, and the other two show a pale edge best.
        let shades = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] == 255 }.map { Int(bytes[$0 + 1]) }
        guard isDrawn, let least = shades.min(), let most = shades.max() else { return nil }
        return most - least > 8
    }

    // MARK: The sheet

    private static func checkSheet() async {
        // With no printer.
        var bench = Bench(DirectSamples.badge(people: 3, spoiled: true), on: [])
        check("no printer: it opens", await bench.open())
        check("no printer: says what to do", await bench.says("No Printer Found", "Plug a card printer into this Mac", "Acme Heron 1, Heron 2 Duo, Egret 3, Wren Mini and Heron 9 Fine", "Open Printer Doctor"), bench.words)
        check("no printer: nothing to print", PrintBench.button("Print", in: bench.sheet)?.isEnabled == false)
        check("no printer: the network is a choice", PrintBench.controls(in: bench.sheet).contains { $0.role == "AXCheckBox" && $0.label.contains("Look for printers on the network") })
        bench.finder.printers = [DirectSamples.printer("Heron 2 Duo")]
        check("one that's plugged in then turns up by itself", await all(bench.says("Ready", "Color ribbon (YMCKO), enough for about 120 cards"), bench.flow?.model.printer?.name == "Acme Heron 2 Duo"), bench.words)
        check("it says nobody has tried it", await bench.says("DogTags’ own driver for the Heron 2 Duo hasn’t been tried on a real one yet."), bench.words)
        check("it says whose card is shown", await bench.says("The first card is \(PrintBench.name(0))’s."), bench.words)
        for label in ["Badges", "Sides", "Copies", "Printer", "Ribbon", "Black", "Clear Coat, Front", "Clear Coat, Back", "Write the magnetic stripe", "Front of the first card, as it will print", "Back of the first card, as it will print"] {
            check("VoiceOver finds “\(label)”", await wait(5) { PrintBench.controls(in: bench.sheet).contains { $0.label.contains(label) } }, bench.words)
        }
        let nameless = PrintBench.controls(in: bench.sheet).filter { ["AXButton", "AXPopUpButton", "AXCheckBox", "AXTextField", "AXIncrementor", "AXMenuButton"].contains($0.role) && $0.spokenName == "" }
        check("every control has a name", nameless.isEmpty, "\(nameless.map { "\($0.role) \($0.frame)" })")

        // How it is follows the printer.
        bench.printer.answer = "stopped cards,cover|Color ribbon|1"
        check("out of cards is said", await bench.says("The printer is out of cards", "The printer’s cover is open", "enough for about 1 card"), bench.words)
        check("and that the ribbon won't last", await bench.says("The ribbon has enough for about 1 card. Have a new one ready."), bench.words)
        bench.printer.answer = "busy"
        check("busy is said", await bench.says("Busy"))
        bench.printer.answer = "???"
        check("nonsense is no answer", await bench.says("It doesn’t say how it is."), bench.words)
        bench.printer.isGone = true
        check("out of reach is said", await bench.says("Nothing answers there."), bench.words)
        bench.printer.isGone = false
        bench.printer.answer = "ready"
        check("and that it's there again", await bench.says("Ready"))
        check("never two ways to it at once", bench.printer.connections.most == 1, "\(bench.printer.connections)")
        check("nothing was sent", bench.printer.jobCount == 0)

        // A printer that goes.
        bench.finder.printers = [DirectSamples.printer("Heron 1")]
        check("a printer that's gone is said", await bench.says("“Acme Heron 2 Duo” isn’t there any more."), bench.words)
        check("and nothing prints", PrintBench.button("Print", in: bench.sheet)?.isEnabled == false)
        bench.finder.printers = [DirectSamples.printer("Wren Mini")]
        bench.flow?.model.pick(DirectSamples.printer("Wren Mini").id)
        check("a card it doesn't take is said", await bench.says("This printer doesn’t take cards of this size.", "No Preview"), bench.words)
        check("Cancel closes it", await all(bench.press("Cancel"), wait { bench.sheet == nil }, bench.finder.lookers == 0), "\(bench.finder.lookers)")
        try? await Task.sleep(for: .milliseconds(100))
        check("and lets go of the printer", bench.printer.connections.now == 0, "\(bench.printer.connections)")
        bench.close()

        // One that can't answer the way it's connected is asked once.
        bench = Bench(DirectSamples.badge(people: 1), on: [DirectSamples.printer("Heron 1", .queue("Acme_Heron_1"))])
        bench.printer.hears = false
        check("one that can't answer says so", await all(bench.open(), bench.says("DogTags prints to it through the printer macOS has for it, so it can’t say how it is.")), bench.words)
        try? await Task.sleep(for: .milliseconds(300))
        check("and isn't asked again and again", bench.printer.connections.ever == 1, "\(bench.printer.connections)")
        check("turning cards over is explained", await bench.says("This printer doesn’t turn cards over. All the fronts print first."), bench.words)
        // Closing the badge closes it all.
        bench.close()
        check("closing the badge ends it", await wait { bench.finder.lookers == 0 }, "\(bench.finder.lookers)")
    }

    // MARK: The flow

    private static func checkFlow() async {
        var bench = Bench(DirectSamples.badge(people: 5))
        check("File ▸ Print Directly… opens", await bench.open())
        check("the command waits while it's up", bench.window.validateBatchItem(NSMenuItem(title: "", action: #selector(BadgeCommands.dtPrintDirectly(_:)), keyEquivalent: "")) == false)
        let isPrinted = await bench.print(), isOver = await bench.isOver()
        check("it prints", isPrinted && isOver, bench.words)
        check("everyone's card, in order", bench.people == names(0..<5), "\(bench.people)")
        check("each is whole", bench.printer.jobs.allSatisfy { $0.problems.isEmpty && $0.sides.count == 2 && $0.copies == 1 })
        check("each has its own number", bench.printer.jobs.map { $0.tracks[.two] } == ["0001", "0002", "0003", "0004", "0005"])
        check("it's in the history", bench.history.count == 1 && bench.history[0].records.map(\.name) == names(0..<5) && bench.history[0].printer == "Acme Heron 2 Duo" && bench.history[0].sides == [.front, .back], "\(bench.history)")
        check("the printer is let go of", bench.printer.connections.now == 0 && bench.printer.connections.most == 1 && bench.finder.lookers == 0, "\(bench.printer.connections)")

        // Not Yet Printed, with one more person, and copies.
        bench.printer.forget()
        bench.window.controller.selectRecords([bench.document.design.data.records[1].id, bench.document.design.data.records[3].id])
        check("opens again", await bench.open())
        check("with the people selected", bench.flow?.model.choice == .selected)
        bench.flow?.model.copies = 3
        check("copies: it prints", await all(bench.print(), bench.isOver()))
        check("copies come one after another", bench.people == [1, 1, 1, 3, 3, 3].map(PrintBench.name), "\(bench.people)")
        check("copies are in the history", bench.history.count == 2 && bench.history.last?.copies == 3 && bench.history.last?.records.count == 2, "\(bench.history)")

        // Again, from Print History.
        bench.printer.forget()
        bench.window.printAgain(PrintAgainRequest(people: [bench.document.design.data.records[4].id], sides: .front, way: .directly))
        check("Print Again opens it", await bench.says("Badges", "Copies") && bench.flow?.model.choice == .again && bench.flow?.model.badgeCount == 1, bench.words)
        check("with the same sides", bench.flow?.model.sides == .front)
        check("again: it prints", await all(bench.print(), bench.isOver()))
        check("again: only that one", bench.people == [PrintBench.name(4)] && bench.printer.jobs[0].sides.count == 1)
        bench.close()

        // The design by itself is nobody's, and has no stripe.
        bench = Bench(DirectSamples.badge(people: 0))
        check("a badge with nobody in it prints", await all(bench.open(), bench.print(), bench.isOver(), bench.printer.jobCount == 1))
        check("with nothing on its stripe", bench.printer.jobs.first?.tracks.isEmpty == true)
        check("and nothing in the history", bench.history.isEmpty)
        bench.close()

        // What the sheet says on the way.
        bench = Bench(DirectSamples.badge(people: 4))
        bench.printer.pace = .milliseconds(700)
        check("progress: it starts", await all(bench.open(), bench.print()))
        check("progress: whose card, and how far", await bench.says("Printing 4 Cards", "Acme Heron 2 Duo", "\(PrintBench.name(1))’s card is printing", "2 of 4"), bench.words)
        check("progress: it's over", await bench.isOver() && bench.printer.jobCount == 4)
        bench.close()
    }
}
#endif
