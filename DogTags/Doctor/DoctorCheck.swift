#if DEBUG
import AppKit
import DogTagsKit
import PDFKit

/// `-DTDoctorCheck YES` checks Printer Doctor on invented printers: that every thing the diagnosis can find is said in the window with
/// the right button, that the list, the choice and looking again work, that the report gives nothing private away, and that the test
/// card is saved whole. It then looks at this Mac's own printers, reading only, and says how many there are and nothing else of them.
///
/// Nothing is opened, copied, printed or run: the window's actions only make a note.
enum DoctorCheck {
    static func runIfRequested() {
        DoctorDemo.runIfRequested()
        guard UserDefaults.standard.bool(forKey: "DTDoctorCheck") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                for (name, section) in [("cases", checkCases), ("window", checkWindow), ("list", checkList), ("report", checkReport), ("words", checkWords), ("catalog", checkCatalog), ("test card", checkTestCard),
                                        ("installed drivers", checkInstalled), ("this Mac", checkThisMac)] as [(String, () async -> Void)] {
                    let start = Date(), before = failed
                    await section()
                    print(String(format: "DTDoctorCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
                    fflush(stdout)
                }
                print("DTDoctorCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0, failed = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTDoctorCheck: FAILED \(name) \(detail())")
        }
    }

    private typealias Samples = DoctorSamples

    private static func doctorPrinter(_ printer: PrinterRegistry.Printer, on host: PrinterHost = Samples.host) -> DoctorPrinter {
        DoctorPrinter(printer, on: host, catalog: Samples.catalog)
    }

    private static func doctorPrinter(_ sample: Samples.Case) -> DoctorPrinter {
        DoctorPrinter(sample.printer, on: sample.host, catalog: Samples.catalog, direct: sample.direct, heard: sample.heard)
    }

    /// Printer Doctor's window with printers that can be changed, and notes of what it would have done.
    private final class Bench {
        var host = Samples.host
        var printers: [PrinterRegistry.Printer] = []
        /// The ones DogTags prints to by itself, and what each says when it's asked.
        var direct: [DirectPrinter] = []
        var heard: DirectHearing?
        /// Held in the middle of a look while true.
        var isHeld = false
        private(set) var looks = 0
        let notes = Samples.Notes()
        private(set) var controller: PrinterDoctorWindowController!
        var model: DoctorModel { controller.model }
        var window: NSWindow { controller.window! }

        init(_ printers: [PrinterRegistry.Printer] = []) {
            self.printers = printers
            let model = DoctorModel(catalog: Samples.catalog, actions: notes.actions, look: { [unowned self] in
                looks += 1
                while isHeld { try? await Task.sleep(for: .milliseconds(10)) }
                return .init(host: host, printers: self.printers, direct: direct)
            }, ask: { [unowned self] _ in heard })
            controller = PrinterDoctorWindowController(model: model)
            window.setFrameOrigin(NSPoint(x: 80, y: 80))
            window.orderFrontRegardless()
        }

        func words() -> String { PrintBench.words(in: window) }
        func button(_ title: String) -> PrintBench.Control? { PrintBench.button(title, in: window) }
        func press(_ title: String) async -> Bool { await PrintBench.press(title, in: window) }
    }

    /// Words no one should have to read on screen.
    private static let jargon = ["PPD", "CUPS", "queue", "nil", "Optional(", "keyword", "  ", "'s", "n't"]

    // MARK: What's found

    private static func checkCases() async {
        var seen: Set<String> = []
        for sample in Samples.cases {
            let printer = doctorPrinter(sample)
            seen.formUnion(printer.findings.map(\.id))
            check("\(sample.name): findings", printer.findings.map(\.id) == sample.findings, "\(printer.findings.map(\.id))")
            check("\(sample.name): status", printer.status.words == sample.status, printer.status.words)
            check("\(sample.name): status is short", printer.status.words.split(separator: " ").count <= 3)
            check("\(sample.name): group", printer.group == (sample.printer.report.queue == nil && sample.direct == nil ? .notAdded : sample.name.hasPrefix("office") || sample.name == "scanner" ? .others : .cards))
        }
        // Everything the diagnosis can say, so nothing new goes unseen here.
        let all: Set<String> = ["ready", "queue.scannerOnly", "queue.none", "queue.paused", "queue.default", "driver.missing", "driver.notForMac", "driver.unread", "driver.generic", "driver.other",
                                "driver.intelOnly", "driver.systemNewer", "driver.systemOlder", "driver.version", "driver.programsMissing", "driver.programsBlocked", "driver.programsUnsafe",
                                "driver.filesBlocked", "driver.filesMissing", "driver.note.1", "model.note.1", "model.unknown", "connection.offline", "cards.empty", "cards.low", "cards.jam", "cards.tray",
                                "cover.open", "output.full", "ribbon.missing", "ribbon.empty", "supplies.low", "printer.fault", "paper.notCard", "direct.able", "direct.note.1", "direct.unreached", "direct.silent", "direct.busy", "ribbon.low", "ribbon.wrong", "stripe.notWritten",
                                "cooling", "driver.others"]
        check("every finding has a sample", seen == all, "\(seen.symmetricDifference(all).sorted())")

        // A test card is stopped only by what would ruin it, or stop it coming out at all.
        for (name, canPrint) in [("ready", true), ("offline", true), ("no cards", true), ("fault", true), ("closed profiles", true), ("unknown", true), ("office", true), ("Intel driver", true),
                                 ("generic", false), ("Rosetta missing", false), ("missing program", false), ("plugged", false), ("scanner", false), ("Intel driver on macOS 28", false)] {
            let sample = Samples.cases.first { $0.name == name }!
            check("\(name): test card", (doctorPrinter(sample).noTestCard == nil) == canPrint)
        }
    }

    /// Every state in the window: it's all said, and the button does what it says.
    private static func checkWindow() async {
        let bench = Bench()
        for sample in Samples.cases {
            bench.printers = [sample.printer]
            bench.host = sample.host
            // What the last one's printer said stands until there's something newer, and this may be the same printer.
            bench.direct = []
            await bench.model.check()
            (bench.direct, bench.heard) = (sample.sighting.direct, sample.heard)
            await bench.model.check()
            guard bench.model.hasNoCardPrinter || bench.model.shown != nil else {
                check("\(sample.name): chosen", false)
                continue
            }
            if bench.model.hasNoCardPrinter { bench.model.choice = .printer(bench.model.printers[0].id) }
            guard let printer = bench.model.shown, !printer.findings.isEmpty else { continue }
            var words = ""
            check("\(sample.name): shown", await PrintBench.wait(5) {
                words = bench.words()
                return words.contains("\(printer.name), \(sample.status)") && printer.findings.allSatisfy { words.contains($0.title) && ($0.detail.isEmpty || words.contains($0.detail)) }
            }, words)
            for finding in printer.findings {
                check("\(sample.name): says \(finding.id)", [finding.title, finding.detail, finding.severity.title].allSatisfy { $0.isEmpty || words.contains($0) }, words)
            }
            check("\(sample.name): status in the list", words.contains("\(printer.name), \(sample.status)"), words)
            check("\(sample.name): plain words", !jargon.contains { words.contains($0) }, "\(jargon.filter { words.contains($0) })")
            for fact in printer.abilities(with: printer.choices) { check("\(sample.name): \(fact.title)", fact.lines.allSatisfy(words.contains)) }
            // One that macOS doesn't have prints its test card directly.
            let hasTestCard = !printer.isScanner && (sample.direct == nil || printer.report.queue != nil)
            check("\(sample.name): a scanner has no test card", (bench.button("Print Test Card…") != nil) == hasTestCard)
            for title in ["Print Directly…", "Print Test Card Directly…"] { check("\(sample.name): \(title)", (bench.button(title) != nil) == (sample.direct != nil)) }
            if hasTestCard { check("\(sample.name): Print Test Card", bench.button("Print Test Card…")?.isEnabled == (printer.noTestCard == nil)) }

            let maker = printer.profile.match?.maker.name
            for remedy in Set(printer.findings.compactMap(\.remedy)) {
                let opened = bench.notes.opened.count, copied = bench.notes.copied.count
                guard printer.findings.filter({ $0.remedy?.title(maker: maker) == remedy.title(maker: maker) }).count == 1 else { continue }
                check("\(sample.name): \(remedy.title(maker: maker))", await bench.press(remedy.title(maker: maker)))
                switch remedy {
                case let .openPage(url): check("\(sample.name): opens the page", bench.notes.opened.dropFirst(opened) == [url] && url == Samples.page)
                case .openPrinterSettings: check("\(sample.name): opens System Settings", bench.notes.opened.dropFirst(opened) == [DoctorActions.printerSettings])
                case let .copyCommand(command):
                    check("\(sample.name): copies the command", bench.notes.copied.dropFirst(copied) == [command])
                    check("\(sample.name): shows it in full, and what it does", words.contains(command) && words.contains(DoctorCommand.explanation(of: command)))
                    check("\(sample.name): says it was copied", await PrintBench.wait(2) { bench.words().contains("Copied") })
                }
            }
        }
        check("nothing was printed or saved by looking", bench.notes.printed.isEmpty && bench.notes.saved.isEmpty && bench.notes.direct.isEmpty)
        (bench.direct, bench.heard) = ([], nil)

        // The details open and close, and start closed for another printer.
        func hasDetails() -> Bool { bench.words().contains("rastertobadger: ") }
        bench.printers = [Samples.printer { $0.architectures[PrinterScout.programPath("rastertobadger")] = [.x86_64]; $0.access[PrinterScout.programPath("commandtobadger")] = .missing }, Samples.printer("Spare")]
        bench.host = Samples.host
        await bench.model.check()
        bench.model.choice = .printer(bench.printers[0].id)
        // Once the last printer's have gone, which have the same button.
        check("details are closed", await PrintBench.wait(5) { bench.words().contains("Part of the driver is missing.") && bench.button("Details") != nil } && !hasDetails())
        var wasPressed = await bench.press("Details"), changed = await PrintBench.wait(3) { hasDetails() }
        check("details open", wasPressed && changed)
        let details = bench.words()
        for word in ["Acme Badger 5 Card Printer", "2.10.4", "macOS 13 to 27", "rastertobadger: Intel only, runs with Rosetta", "commandtobadger: missing", "USB"] { check("details: \(word)", details.contains(word), details) }
        check("no address in the details", !details.contains("://") && !details.contains("B5-000417"))
        wasPressed = await bench.press("Details")
        changed = await PrintBench.wait(3) { !hasDetails() }
        check("details close", wasPressed && changed)
        _ = await bench.press("Details")
        bench.model.choice = .printer(bench.printers[1].id)
        check("another printer's are closed", await PrintBench.wait(3) { bench.model.shown?.name == "Spare" && !hasDetails() })

        // The test card's buttons, for a printer that can print one.
        bench.printers = [Samples.printer()]
        bench.host = Samples.host
        await bench.model.check()
        await PrintBench.wait(5) { !bench.words().contains("Spare") }
        check("Print Test Card", await bench.press("Print Test Card…") && bench.notes.printed == ["Acme Badger 5"], "\(bench.notes.printed)")
        check("Save Test Card", await bench.press("Save Test Card…") && bench.notes.saved == ["Acme Badger 5"], "\(bench.notes.saved)")

        // And the ones that print directly, once there's a badge for the first.
        bench.printers = [Samples.plugged(match: Samples.directMatch())]
        bench.direct = [Samples.direct()]
        bench.notes.hasBadge = false
        await bench.model.check()
        bench.model.choice = .printer(bench.printers[0].id)
        check("Print Directly needs a badge", await PrintBench.wait(5) { bench.words().contains("Open a badge to print it.") } && bench.button("Print Directly…")?.isEnabled == false, bench.words())
        // Looking again, as it does when the window comes to the front, finds a badge that was opened meanwhile, and that it's gone again.
        for hasBadge in [true, false, true] {
            bench.notes.hasBadge = hasBadge
            await bench.model.check()
            check("Print Directly \(hasBadge ? "can be pressed once there's a badge" : "can't once it's closed")", await PrintBench.wait(3) {
                bench.button("Print Directly…")?.isEnabled == hasBadge && bench.words().contains("Open a badge to print it.") != hasBadge
            }, bench.words())
        }
        let wasDirect = await bench.press("Print Directly…"), wasCard = await bench.press("Print Test Card Directly…")
        check("Print Directly", wasDirect && wasCard && bench.notes.direct == ["badge on Acme Badger 5", "test card on Acme Badger 5"], "\(bench.notes.direct)")
        bench.direct = []

        // A page that isn't a web page never opens.
        let opened = bench.notes.opened.count
        bench.notes.actions.carryOut(.openPage(URL(fileURLWithPath: "/Applications/Calculator.app")))
        check("only web pages open", bench.notes.opened.count == opened)
        bench.window.close()
    }

    // MARK: The list

    private static func checkList() async {
        let cases = Dictionary(uniqueKeysWithValues: Samples.cases.map { ($0.name, $0.printer) })
        let bench = Bench()
        check("asks before it knows", bench.model.lastLooked == nil && bench.words().contains("Looking at this Mac’s printers…"), bench.words())
        check("no report before it has looked", !bench.controller.validateMenuItem(NSMenuItem(title: "Copy", action: #selector(PrinterDoctorWindowController.copy(_:)), keyEquivalent: "")))
        await bench.model.check()
        check("no printers", await PrintBench.wait(3) { bench.words().contains("No Printers") } && bench.model.choice == nil, bench.words())
        check("no printers: System Settings", await bench.press("Open Printers & Scanners") && bench.notes.opened == [DoctorActions.printerSettings])

        bench.printers = [cases["office"]!]
        await bench.model.check()
        check("no card printer", await PrintBench.wait(3) { bench.words().contains("No Card Printer") } && bench.model.choice == .noCardPrinter, bench.words())
        check("sheets still print", bench.words().contains("File ▸ Print on Sheets…"))
        check("no card printer: said in the list", bench.words().contains("None found") && bench.words().contains("Front Desk Printer, Ready"), bench.words())

        // Card printers come first and one that's only plugged in last, whatever order macOS lists them in; two of a kind are two.
        let badge = Samples.printer("Badge Printer"), spare = Samples.printer("Spare")
        bench.printers = [cases["plugged"]!, cases["office"]!, badge, cases["plugged"]!, spare]
        await bench.model.check()
        check("order", bench.model.printers.map(\.name) == ["Badge Printer", "Spare", "Front Desk Printer", "Acme Badger 5", "Acme Badger 5"], "\(bench.model.printers.map(\.name))")
        check("each is one of its own", Set(bench.model.printers.map(\.id)).count == 5)
        check("a card printer is chosen once there is one", bench.model.shown?.name == "Badge Printer", "\(String(describing: bench.model.choice))")

        // The choice stays while it's there, and goes to the first card printer when it isn't.
        bench.model.choice = .printer(spare.id)
        bench.printers.reverse()
        await bench.model.check()
        check("keeps the choice", bench.model.shown?.name == "Spare")
        bench.printers.removeAll { $0.id == spare.id }
        await bench.model.check()
        check("chooses another when it's gone", bench.model.shown?.name == "Badge Printer")
        check("only a plugged in one is chosen over the others", await { bench.printers = [cases["office"]!, cases["plugged"]!]; await bench.model.check(); return bench.model.shown?.group == .notAdded }())

        // Looking again: the button, ⌘R, and coming to the front. The list stays up meanwhile, with a spinner.
        var looks = bench.looks
        check("Check Again", await bench.press("Check Again"))
        check("Check Again looks", await PrintBench.wait(3) { bench.looks == looks + 1 && !bench.model.isLooking }, "\(bench.looks - looks)")
        looks = bench.looks
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: bench.window.windowNumber, context: nil, characters: "r",
                                     charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!
        check("⌘R looks", bench.window.performKeyEquivalent(with: event))
        check("⌘R looked", await PrintBench.wait(3) { bench.looks == looks + 1 && !bench.model.isLooking })
        looks = bench.looks
        bench.isHeld = true
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: bench.window)
        check("looks when it comes to the front", await PrintBench.wait(3) { bench.looks == looks + 1 && bench.model.isLooking })
        check("says so, with the list up", await PrintBench.wait(3) { bench.words().contains("Checking…") } && bench.words().contains("Front Desk Printer"), bench.words())
        await bench.model.check()
        check("one look at a time", bench.looks == looks + 1)
        bench.isHeld = false
        check("says when it looked", await PrintBench.wait(3) { bench.words().contains("Checked at ") && !bench.words().contains("Checking…") }, bench.words())

        // The report, by its button and by Edit ▸ Copy.
        check("Copy Report", await bench.press("Copy Report"))
        check("Copy Report copies", await PrintBench.wait(2) { bench.notes.copied == [bench.model.report] })
        check("Edit ▸ Copy", NSApp.sendAction(#selector(PrinterDoctorWindowController.copy(_:)), to: bench.controller, from: nil) && bench.notes.copied.count == 2)
        bench.window.close()

        // The menu's command is the app delegate's, so it works with no badge open.
        let action = #selector(BadgeCommands.showPrinterDoctor(_:))
        check("File ▸ Printer Doctor", NSApp.delegate?.responds(to: action) == true && NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.action == action } ?? false } == true)
    }

    // MARK: The report

    private static func checkReport() async {
        // Everything macOS might know of a printer, with someone's name, the printer's serial number and its place in all of it.
        let secrets = ["SN0042-77", "Ana", "Silva", "anasilva", "Studio-Mac", "badge-room", "10.0.0.17", "4f:2a", "hunter2", "Building 9", "Head too hot", "YMCKO Ribbon"]
        let names = ["anasilva", "Ana Silva", "Studio-Mac.local", "Studio-Mac"]
        func spoil(_ report: inout PrinterReport, address: String) {
            report.name = "Ana Silva’s Badger, Building 9"
            report.queue = "Ana_Silva_s_Badger_Building_9"
            report.address = address
            report.identity.address = address
            report.identity.model = "Badger 5 SN0042-77"
            report.description?.nickName = "Acme Badger 5 (sn0042-77) at Studio-Mac.local"
            report.description?.version = "2.10.4 SN0042-77"
            report.description?.programs = ["/Users/anasilva/rastertobadger", "rasterto SN0042-77"]
            report.reasons = ["com.acme.SN0042-77-error", "media-empty-error"]
            report.message = "Head too hot at 10.0.0.17"
            report.supplies = [.init(name: "YMCKO Ribbon SN0042-77", level: 4)]
            report.isDefault = true
        }
        for match in [Samples.match(), nil] {
            for address in ["usb://Acme/Badger%205?serial=SN0042-77", "ipp://anasilva:hunter2@badge-room.example.com:631/printers/Ana_Silva_s_Badger?uuid=4f:2a", "socket://10.0.0.17:9100",
                            "dnssd://Ana%20Silva%E2%80%99s%20Badger._ipp._tcp.local./?uuid=4f:2a", "not an address SN0042-77"] {
                let printer = doctorPrinter(Samples.printer(match: match) { spoil(&$0, address: address) })
                let text = DoctorReport(printers: [printer], host: Samples.host, names: names).text
                // An address nobody can read apart can't have its number told from the rest.
                let hidden = address.hasPrefix("usb") ? secrets : secrets.filter { $0 != "SN0042-77" }
                check("nothing private: \(address)", !hidden.contains { text.localizedCaseInsensitiveContains($0) }, "\(hidden.filter { text.localizedCaseInsensitiveContains($0) })\n\(text)")
                check("no address: \(address)", !text.contains("://") && !text.contains(address))
                check("still says what's wrong", ["[cards.empty]", "Out of cards", "Reports: one of its own; media-empty-error"].allSatisfy(text.contains), text)
            }
        }

        // Nor of what a printer DogTags prints to by itself says of itself, or where it is.
        for way in [DirectPrinter.Way.address("badge-room", port: 9100), .announced(name: "Ana Silva’s Badger", type: "_pdl-datastream._tcp", domain: "local."), .queue("Ana_Silva_s_Badger")] {
            for heard in [DirectHearing.said(DirectStatus(.stopped([.other("SN0042-77 Head too hot")]), ribbon: "YMCKO Ribbon SN0042-77", cardsLeft: 3, firmware: "SN0042-77")), .unreached("badge-room (10.0.0.17) hung up on Ana Silva.")] {
                var direct = Samples.direct(Samples.directMatch(), way)
                (direct.id, direct.name) = ("SN0042-77", "Ana Silva’s Badger")
                let printer = DoctorPrinter(DoctorPrinter.onlyDirect(direct), on: Samples.host, catalog: Samples.catalog, direct: direct, heard: heard)
                let text = DoctorReport(printers: [printer], host: Samples.host, names: names).text
                check("nothing private of one on the network", !secrets.contains { text.localizedCaseInsensitiveContains($0) }, "\(secrets.filter { text.localizedCaseInsensitiveContains($0) })\n\(text)")
                check("but how it's printed to", text.contains("Print Directly: DogTags’ own driver") && text.contains("Acme Badger 5"), text)
            }
        }
        check("a version is told from a number that's its own", ["1.4", "V2.10b", "1503.4"].allSatisfy(DoctorReport.isVersion) && !["SN0042-77", "0042771234", "A1B2", "1.4 0042", ""].contains(where: DoctorReport.isVersion))

        // What helps is there.
        let all = Samples.cases.map { doctorPrinter($0) }, text = DoctorReport(printers: all, host: Samples.host, names: names).text
        for word in ["DogTags Version", "macOS 27.3, Rosetta installed", "Acme Badger 5 (card printer)", "Bolt OfficeJet 90 Series-AirPrint (printer; DogTags doesn’t know this model)", "(plugged in, not added)",
                     "Problem: The driver needs Rosetta. [driver.intelOnly]", "Version: 2.10.4", "rastertobadger: Apple silicon and Intel", "rastertobadger: missing", "Connection: USB", "Reports: media-empty-error"] {
            check("the report has “\(word)”", text.contains(word), text)
        }
        for sample in Samples.cases { for finding in doctorPrinter(sample).findings { check("the report has \(finding.id)", text.contains("[\(finding.id)]")) } }
        check("no serial number, address, queue or name", !["B5-000417", "N3-000052", "://", "front-desk", "Acme_Badger", "Front_Desk", "Front Desk"].contains { text.localizedCaseInsensitiveContains($0) }, text)
        check("a report with no printers", DoctorReport(printers: [], host: Samples.host, names: names).text.contains("This Mac has no printers."))

        // Names too short or too ordinary to take out leave the words alone.
        let short = DoctorPrivacy(Samples.printer().report, names: ["bo", "", "print"])
        check("ordinary words stay", short.clean("Acme Badger 5 Card Printer") == "Acme Badger 5 Card Printer", short.clean("Acme Badger 5 Card Printer"))
        check("one line, not endless", short.clean("a\nb\u{7}c" + String(repeating: "x", count: 5_000)).count <= 120 && !short.clean("a\nb").contains("\n"))
    }

    // MARK: Words

    private static func checkWords() async {
        check("Rosetta's command", DoctorCommand.explanation(of: "softwareupdate --install-rosetta").contains("Apple’s license"))
        let opens = DoctorCommand.explanation(of: "sudo chmod -R a+rX '/Library/Printers/Acme' '/Library/Printers/Bolt'")
        check("a command that opens folders", opens.contains("/Library/Printers/Acme and /Library/Printers/Bolt") && opens.contains("administrator’s password"), opens)
        for command in ["softwareupdate --install-rosetta", "sudo chmod -R a+rX '/Library/Printers/Acme'", "something else"] {
            let words = DoctorCommand.explanation(of: command)
            check("\(command): run in Terminal, not by DogTags", words.contains("DogTags never runs it") && words.contains("Terminal") && words.contains("password"))
        }
        for (text, dots) in [("300dpi", 300), ("600x1200dpi", 600), ("300 dpi", nil), ("dpi", nil), ("0dpi", nil), ("99999999999999999999dpi", nil), ("300x", nil), ("1x2x3dpi", nil), ("", nil)] as [(String, Double?)] {
            check("“\(text)” in dots", DoctorPrinter.dots(text) == dots, "\(String(describing: DoctorPrinter.dots(text)))")
        }
        func fact(_ title: String, _ match: CatalogMatch?) -> [String] { doctorPrinter(Samples.printer(match: match)).abilities(with: PrinterChoices()).first { $0.title == title }?.lines ?? [] }
        check("ribbons", fact("Ribbons", Samples.match()) == Samples.ribbons.map(\.title))
        check("resolution", fact("Resolution", Samples.match { $0.dotsPerInch = 600 }) == ["600 dots per inch"] && fact("Resolution", nil) == ["300 dots per inch"])
        check("card sizes", fact("Card sizes", Samples.match()) == ["CR80 (Standard ID Card)", "CR79 (Adhesive Back)"] && fact("Card sizes", nil) == ["Standard Card", "Smaller Card"])
        check("a bare edge", fact("Edges", Samples.match { $0.margin = 1.5 })[0].contains("1.5 mm"), "\(fact("Edges", Samples.match { $0.margin = 1.5 }))")
        check("an inkjet's", !fact("Two-sided badges", Samples.match { $0.kind = .inkjetTray; $0.method = .inkjet }).contains { $0.contains("turns") })
        let writes = "DogTags can write track 1 as each card prints, if there’s a stripe encoder in the printer"
        func stripe(_ tracks: [SettingRole]) -> String { fact("Magnetic stripe", Samples.match(driver: Samples.driver { $0.settings = [$0.settings[0]] + tracks.map { DriverSetting(role: $0, keyword: "\($0)") } })).first ?? "" }
        check("a stripe", fact("Magnetic stripe", Samples.match()) == [writes] && stripe([.track1, .track2]).contains("write tracks 1 and 2 as") && stripe([.track1, .track2, .track3]).contains("write it as"), stripe([.track1, .track2]))
        check("no stripe", stripe([]) == "DogTags can’t write it with this driver")
        checkSides()
        // How sure it is goes by the weaker of the printer's and the driver's.
        func evidence(_ model: PrinterEvidence, _ driver: PrinterEvidence) -> String { doctorPrinter(Samples.printer(match: Samples.match(driver: Samples.driver { $0.evidence = driver }) { $0.evidence = model })).evidence ?? "" }
        check("evidence", evidence(.printed, .printed) == "Checked on printed cards." && evidence(.printed, .driver).hasPrefix("From the printer’s driver") && evidence(.driver, .guide).hasPrefix("From Acme’s own guides"))
    }

    /// What's said of printing both sides is no surer than what's known.
    private static func checkSides() {
        func said(_ sides: Int, varies: Bool = false, _ turnsCards: Bool? = nil, twoSided: [String: String] = ["BadgeSides": "Both"], isPluggedIn: Bool = false, _ change: (inout PrinterReport) -> Void = { _ in }) -> String {
            let match = Samples.match(driver: Samples.driver { $0.twoSided = twoSided }) { ($0.sides, $0.sidesVary) = (sides, varies) }
            let printer = doctorPrinter(isPluggedIn ? Samples.plugged(match: match) : Samples.printer(match: match, change))
            return printer.abilities(with: PrinterChoices(turnsCards: turnsCards)).first { $0.title == "Two-sided badges" }?.lines.first ?? ""
        }
        let both = "Both sides at once: it turns each card over", one = "One side at a time: the cards go through again for their backs", depends = "It’s sold with and without a card turner, so that depends on yours"
        func noSides(_ report: inout PrinterReport) { report.description?.options.removeAll { $0.keyword == "BadgeSides" } }
        for (name, words, expected) in [("two", said(2), both), ("one", said(1), one), ("sold both ways", said(1, varies: true), depends), ("said to turn cards", said(1, varies: true, true), both),
                                        ("said not to", said(1, varies: true, false), one), ("an answer that isn't asked for", said(1, true), one),
                                        ("two, not in its driver", said(2, nil, noSides), "One side at a time: its driver doesn’t offer to turn cards over"),
                                        ("both ways, not in its driver", said(1, varies: true, true, noSides), "One side at a time: its driver doesn’t offer to turn cards over"),
                                        ("two, not known how", said(2, twoSided: [:]), "It can turn cards over, if its driver is set to"), ("not known", said(1, twoSided: [:]), "Its driver’s own settings decide"),
                                        ("both ways, not known how", said(1, varies: true, true, twoSided: [:]), depends), ("generic driver", said(2) { $0.description = Samples.generic }, "It can turn cards over, if its driver is set to"),
                                        ("plugged in, two", said(2, isPluggedIn: true), both), ("plugged in, one", said(1, isPluggedIn: true), one), ("plugged in, both ways", said(1, varies: true, isPluggedIn: true), depends),
                                        ("plugged in, not known", said(1, twoSided: [:], isPluggedIn: true), "")] {
            check("sides: \(name)", words == expected, words)
        }
    }

    // MARK: The printers DogTags knows

    /// Everything said of each printer in the real catalog, set up or only plugged in, in words anyone can read.
    private static func checkCatalog() async {
        let catalog = PrinterCatalog.standard, all = catalog.makers.flatMap { maker in maker.models.map { (maker, $0) } }
        check("there are printers", all.count > 100, "\(all.count)")
        var shown: [String: PrinterRegistry.Printer] = [:]
        for (maker, model) in all {
            for isPluggedIn in [false, true] {
                let printer = DoctorPrinter(Samples.known(maker, model, isPluggedIn: isPluggedIn), on: Samples.host, catalog: catalog), name = "\(printer.name)\(isPluggedIn ? ", plugged in" : "")"
                let driver = maker.drivers.first { $0.id == model.driver }
                check("\(name): known", printer.model?.id == model.id, printer.model?.id ?? "nil")
                guard printer.model?.id == model.id else { continue }
                check("\(name): group", printer.group == (isPluggedIn ? .notAdded : model.kind == .card ? .cards : .others), "\(printer.group)")
                check("\(name): needs its driver", !isPluggedIn || printer.has("direct.able") || printer.has(driver != nil ? "driver.missing" : model.kind == .card ? "driver.notForMac" : "queue.none"), "\(printer.findings.map(\.id))")
                check("\(name): isn't taken for another driver's", isPluggedIn || !printer.has("driver.other") && !printer.has("driver.generic"), "\(printer.findings.map(\.id))")
                let facts = printer.abilities(with: PrinterChoices()) + printer.driverDetails(on: Samples.host)
                let words = facts.flatMap { [$0.title] + $0.lines } + printer.findings.flatMap { [$0.title, $0.detail] } + [printer.status.words, printer.evidence ?? "", printer.kind ?? ""]
                check("\(name): plain words", !words.contains { line in jargon.contains(where: line.contains) }, "\(words.filter { line in jargon.contains(where: line.contains) })")
                check("\(name): nothing empty", facts.allSatisfy { !$0.lines.isEmpty && !$0.lines.contains("") })
                check("\(name): each once", Set(facts.map(\.title)).count == facts.count, "\(facts.map(\.title))")
                check("\(name): ribbons", facts.contains { $0.title == "Ribbons" } == (driver?.settings.contains { $0.role == .ribbon } == true))
                check("\(name): says how it's known", printer.evidence != nil && (printer.evidence == "Checked on printed cards.") == ([model.evidence, driver?.evidence ?? .printed].allSatisfy { $0 == .printed }))
                for remedy in printer.findings.compactMap(\.remedy) { if case let .openPage(url) = remedy { check("\(name): a page on the web", url.scheme == "https") } }
                // One by each driver, and one with none, is looked at in the window.
                if !isPluggedIn { shown["\(maker.id) \(driver?.id ?? "")"] = shown["\(maker.id) \(driver?.id ?? "")"] ?? printer.printer }
            }
        }

        let bench = Bench()
        for (name, printer) in shown.sorted(by: { $0.key < $1.key }) {
            bench.printers = [printer]
            await bench.model.check()
            bench.model.choice = bench.model.printers.first.map { .printer($0.id) }
            guard let shown = bench.model.shown else { check("\(name): shown", false); continue }
            var words = ""
            check("\(name): shown", await PrintBench.wait(5) {
                words = bench.words()
                return words.contains(shown.name) && words.contains(shown.evidence ?? "") && shown.abilities(with: PrinterChoices()).allSatisfy { $0.lines.allSatisfy(words.contains) }
            }, words)
            for fact in shown.abilities(with: PrinterChoices()) { check("\(name): shows \(fact.title)", fact.lines.allSatisfy(words.contains), words) }
        }

        // What's said of a printer in the print panel shows here at once.
        let registry = PrinterRegistry.shared, usual = registry.store, name = "DTDoctorCheck"
        if let store = UserDefaults(suiteName: name) {
            registry.store = store
            defer {
                registry.store = usual
                store.removePersistentDomain(forName: name)
            }
            bench.printers = [Samples.printer(match: Samples.match { ($0.sides, $0.sidesVary) = (1, true) })]
            await bench.model.check()
            bench.model.choice = .printer(bench.printers[0].id)
            check("it depends", await PrintBench.wait(5) { bench.words().contains("so that depends on yours") })
            registry.choose(PrinterChoices(turnsCards: true), forQueue: bench.printers[0].id)
            check("it turns cards once that's said", await PrintBench.wait(5) { bench.words().contains("Both sides at once") && !bench.words().contains("so that depends on yours") })
        }
        bench.window.close()
    }

    // MARK: The test card

    private static func checkTestCard() async {
        let printer = doctorPrinter(Samples.printer("Reception"))
        check("its name", TestCardFile.name(for: printer) == "Test Card – Acme Badger 5" && TestCardFile.name(for: doctorPrinter(Samples.printer("A/B: C", match: nil))) == "Test Card – A-B- C",
              TestCardFile.name(for: doctorPrinter(Samples.printer("A/B: C", match: nil))))
        check("its extension", TestCardFile.name("Test 2.5", as: .pdf) == "Test 2.5.pdf" && TestCardFile.name("Test 2.5.pdf", as: .badge) == "Test 2.5.dogtags" && TestCardFile.name("A.PDF", as: .pdf) == "A.pdf")
        let design = TestCardFile.design(for: printer)
        check("on the first card the printer takes", design.stock == .cr80 && TestCardFile.design(for: doctorPrinter(Samples.printer(match: Samples.match { $0.cards = ["odd", "cr79"] }))).stock == .cr79)
        let badge = (try? TestCardFile.data(design, as: .badge)).flatMap { try? BadgeFile.read($0) }
        check("a badge that opens as it was", badge?.design == design && badge?.missingAssets.isEmpty == true)
        let page = (try? TestCardFile.data(design, as: .pdf)).flatMap(PDFDocument.init(data:))
        check("a PDF with a page a side", page?.pageCount == design.sides.count)

        // The format's menu changes the name, without the panel being shown.
        let panel = NSSavePanel(), options = TestCardOptions(panel: panel)
        check("a badge to start with", options.format == .badge && panel.allowedContentTypes == [TestCardFile.Format.badge.type])
        check("wide enough", options.fittingSize.width > 150 && options.fittingSize.height > 30, "\(options.fittingSize)")
    }

    // MARK: This Mac

    /// A driver that's installed with no printer set up is found by its file's name and then by what's in it.
    private static func checkInstalled() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DTDoctorCheck", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ name: String, _ model: String) {
            try? Data("*PPD-Adobe: \"4.3\"\n*Manufacturer: \"Acme\"\n*ModelName: \"\(model)\"\n*NickName: \"\(model)\"\n*FileVersion: \"9\"\n".utf8).write(to: folder.appendingPathComponent(name))
        }
        func found() -> String? { PrinterScout.installedDescription(for: Samples.match(), catalog: Samples.catalog, in: folder)?.modelName }
        check("no drivers", found() == nil)
        write("Acme Weasel.ppd", "Acme Weasel 2")
        write("something.ppd", "Acme Badger 5")
        try? Data("Acme".utf8).write(to: folder.appendingPathComponent("acme.ppd"))
        check("another printer's, and one that isn't named for it", found() == nil, found() ?? "")
        write("cups_badger-5.ppd", "Acme Badger 5")
        check("the printer's own", found() == "Acme Badger 5")
        check("no folder", PrinterScout.installedDescription(for: Samples.match(), catalog: Samples.catalog, in: folder.appendingPathComponent("none")) == nil)
    }

    private static func checkThisMac() async {
        // The window as the menu opens it, with no badge needed. Nothing in it is pressed: its buttons are the real ones here.
        check("the menu opens it", NSApp.sendAction(#selector(BadgeCommands.showPrinterDoctor(_:)), to: NSApp.delegate, from: nil) && PrinterDoctorWindowController.shared?.window?.isVisible == true)
        let shared = PrinterDoctorWindowController.shared
        check("it looks by itself", await PrintBench.wait(20) { shared?.model.lastLooked != nil && shared?.model.isLooking == false })
        NSApp.sendAction(#selector(BadgeCommands.showPrinterDoctor(_:)), to: NSApp.delegate, from: nil)
        check("there's one of it", PrinterDoctorWindowController.shared === shared && NSApp.windows.count { $0.isVisible && $0.windowController is PrinterDoctorWindowController } == 1)
        check("it isn't kept for the next launch", shared?.window?.isRestorable == false && shared?.window?.frameAutosaveName.isEmpty == true)
        shared?.close()

        let found = await DoctorModel.lookAtThisMac()
        let printers = found.printers.map { DoctorPrinter($0, on: found.host, catalog: .standard) }
        print("DTDoctorCheck: this Mac has \(printers.count) printers, \(printers.count { $0.group == .cards }) for cards and \(printers.count { $0.group == .notAdded }) not added")
        check("macOS's version", found.host.system.count == 2 && found.host.system[0] >= 14)
        check("each has something said of it", printers.allSatisfy { !$0.findings.isEmpty && !$0.status.words.isEmpty })
        check("each driver is read", found.printers.allSatisfy { $0.report.queue == nil || $0.report.description != nil })
        let report = DoctorReport(printers: printers, host: found.host).text
        let secrets = found.printers.flatMap { printer -> [String] in
            let address = printer.report.address ?? ""
            let serial = URLComponents(string: address)?.queryItems?.compactMap(\.value) ?? []
            return [address] + serial + [(printer.report.queue ?? "").contains("_") ? printer.report.queue! : ""]
        } + [NSUserName(), NSFullUserName()]
        // Which one isn't printed: it's this person's.
        check("nothing private in the report", !secrets.contains { $0.count > 2 && report.localizedCaseInsensitiveContains($0) })
    }
}
#endif
