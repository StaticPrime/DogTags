#if DEBUG
import AppKit
import ApplicationServices
import DogTagsKit

/// The print check's `cards` section: printing on card printers, all of them invented (`CardPrintSamples`). The pages are read back
/// dot by dot, and each job's settings the way its driver would be given them.
extension PrintCheck {
    /// A job as the printer would have had it.
    struct SentJob {
        let title: String
        /// The driver's own options, by its words.
        let options: [String: String]
        let copies: Int
        let isPicture: Bool
        let url: URL
        var pdf: PrintedPDF? { PrintedPDF(url) }
    }

    /// Prints in several jobs, each kept in a file of its own.
    final class Jobs {
        var sent: [SentJob] = []
        /// The job that fails, counting from 1.
        var failing: Int?
        /// The one that's canceled, in macOS's progress panel.
        var canceling: Int?
        private(set) var wasCanceled = false
        /// Called after each job is taken.
        var taken: ((Int) -> Void)?

        init() {
            PrintRehearsal.jobFile = { [weak self] operation in
                guard let self, failing != sent.count + 1 else { return nil }
                let url = PrintBench.folder.appendingPathComponent("Job \(sent.count + 1).pdf")
                let info = operation.printInfo
                sent.append(SentJob(title: operation.jobTitle ?? "", options: PrintCheck.jobOptions(info), copies: info.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] as? Int ?? 0,
                                    isPicture: (operation.view as? BadgePrintView)?.place != nil, url: url))
                if canceling == sent.count { operation.showsProgressPanel = true }
                taken?(sent.count)
                return url
            }
            PrintRehearsal.drawing = { [weak self] _ in
                guard let self, canceling == sent.count, !wasCanceled else { return }
                guard let button = NSApp.windows.lazy.filter(PrintBench.isProgress).compactMap({ Self.cancelButton(in: $0.contentView) }).first else { return }
                wasCanceled = true
                button.performClick(nil)
            }
        }

        private static func cancelButton(in view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let button = view as? NSButton, button.title == "Cancel" { return button }
            return view.subviews.lazy.compactMap(cancelButton).first
        }

        func end() { (PrintRehearsal.jobFile, PrintRehearsal.drawing) = (nil, nil) }

        /// Whose page each is, over all the jobs: "Ana Silva front".
        var pages: [String] { sent.flatMap { job in job.pdf.map { pdf in (1...max(pdf.count, 1)).map { PrintCheck.who(pdf.text($0)) } } ?? [] } }
    }

    static func who(_ text: String) -> String {
        let name = (0..<12).map(PrintBench.name).first { text.contains($0) } ?? "?"
        return "\(name) \(text.contains("Back of") ? "back" : "front")"
    }

    /// What the printing system would hand the driver with a print's settings. Nothing is sent.
    static func jobOptions(_ info: NSPrintInfo) -> [String: String] {
        var printer: PMPrinter?, text: UnsafeMutablePointer<CChar>?
        guard PMSessionGetCurrentPrinter(OpaquePointer(info.pmPrintSession()), &printer) == noErr, let printer,
              PMPrintSettingsToOptionsWithPrinterAndPageFormat(OpaquePointer(info.pmPrintSettings()), printer, OpaquePointer(info.pmPageFormat()), &text) == noErr, let text else {
            return DriverOptions.read(info)
        }
        defer { free(text) }
        // A list of name=value, with quotes around a value that has a space in it.
        var options: [String: String] = [:], word = "", isQuoted = false
        for character in String(cString: text) + " " {
            if character == "'" { isQuoted.toggle() } else if character == " ", !isQuoted {
                let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2 { options[String(parts[0])] = String(parts[1]) }
                word = ""
            } else { word.append(character) }
        }
        return options.filter { !$0.key.hasPrefix("com.apple") }
    }

    static func checkCards() async {
        let store = PrinterRegistry.shared.store, suite = "DTPrintCheckCards"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        PrinterRegistry.shared.store = UserDefaults(suiteName: suite) ?? store
        PrintRehearsal.countsAsSent = true
        defer {
            PrinterRegistry.shared.store = store
            UserDefaults.standard.removePersistentDomain(forName: suite)
            PrintRehearsal.countsAsSent = false
            PrintRehearsal.panel = nil
            PrintRehearsal.jobFile = nil
            CardPrinters.standIn = { _ in nil }
            CardPapers.standIn = nil
        }
        let only = UserDefaults.standard.string(forKey: "DTPrintCheckCards")?.components(separatedBy: ",")
        let parts: [(String, () async -> Void)] = [("jobs", checkJobs), ("pages", checkCardPages), ("options", checkCardOptions), ("settings", checkCardSettings),
                                                   ("backs", checkBacksAfter), ("stripes", checkStripes), ("mishaps", checkCardMishaps), ("test card", checkTestCard), ("papers", checkCardPapers),
                                                   ("sheets", checkSheetPrinters), ("known", checkKnownPrinters), ("many", checkMemory)]
        for (name, part) in parts where only?.contains(name) ?? true {
            // Each starts as a new badge does, with whatever sides it has.
            BadgePrintChoices(badges: .all, sides: .both, includesBleed: false).store(in: NSPrintInfo.shared)
            let start = Date()
            await part()
            print(String(format: "DTPrintCheck: cards, %@ (%.1f s)", name, Date().timeIntervalSince(start)))
        }
    }

    static func use(_ printer: CardPrinters.Printer?) { CardPrinters.standIn = { _ in printer } }

    // MARK: Cutting a print into jobs

    private static func checkJobs() {
        let both: [SideKind] = [.front, .back]
        func jobs(_ pages: [Int], _ way: CardPrinterModel.Sides, copies: Int = 1, reversed: Bool = false, stripe: SideKind? = nil) -> CardJobs? {
            CardJobs(pages, sides: both, copies: copies, isReversed: reversed, way: way, stripeSide: stripe)
        }
        check("cards that are turned over by the printer go as one job", jobs(Array(1...6), .atOnce) == nil && jobs(Array(1...6), .unknown) == nil && jobs(Array(1...6), .apart) == nil)
        check("one side is one job too", CardJobs([1, 2, 3], sides: [.front], way: .one) == nil && CardJobs([1, 2, 3], sides: [.back], way: .one) == nil)
        let uneven = jobs([2, 3, 4, 5], .atOnce, copies: 2)
        check("a range that starts on a back doesn't put it on the next card", uneven?.first.map(\.pages) == [[2, 2], [3, 4, 3, 4], [5, 5]] && uneven?.first.map(\.sides) == [[.back], both, [.front]],
              "\(uneven?.first ?? [])")

        let turned = jobs(Array(1...6), .backsAfter)
        check("fronts print first", turned?.first == [.init(pages: [1, 3, 5], sides: [.front])] && turned?.stack == [0, 1, 2] && turned?.last.isEmpty == true)
        check("then backs, the last card's first", turned?.backs() == [.init(pages: [6, 4, 2], sides: [.back])])
        check("or the first card's, on a printer that takes them so", turned?.backs(lastCardFirst: false) == [.init(pages: [2, 4, 6], sides: [.back])])
        let copies = jobs(Array(1...4), .backsAfter, copies: 2)
        check("copies have their backs in the same order", copies?.first.first?.pages == [1, 3, 1, 3] && copies?.backs().first?.pages == [4, 2, 4, 2])
        let last = jobs(Array(1...4), .backsAfter, reversed: true)
        check("printing from the last card turns the backs round as well", last?.first.first?.pages == [3, 1] && last?.backs().first?.pages == [2, 4])
        let some = jobs([2, 3, 4, 5], .backsAfter)
        check("cards with one side wait till the stack is done", some?.first == [.init(pages: [3], sides: [.front])] && some?.backs().first?.pages == [4]
              && some?.last == [.init(pages: [2], sides: [.back]), .init(pages: [5], sides: [.front])], "\(String(describing: some))")

        let striped = jobs(Array(1...4), .atOnce, copies: 2, stripe: .back)
        check("a stripe takes a job a card", striped?.first == [.init(pages: [1, 2, 1, 2], sides: both, card: 0, hasStripe: true), .init(pages: [3, 4, 3, 4], sides: both, card: 1, hasStripe: true)])
        let behind = jobs(Array(1...4), .backsAfter, copies: 2, stripe: .back)
        check("one on the back is written as the front prints, once", behind?.first.map(\.pages) == [[1, 1], [3, 3]] && behind?.first.allSatisfy(\.hasStripe) == true
              && behind?.backs() == [.init(pages: [4, 4, 2, 2], sides: [.back])])
        let before = jobs(Array(1...4), .backsAfter, stripe: .front)
        check("one on the front as the back does", before?.first == [.init(pages: [1, 3], sides: [.front])] && before?.backs().map(\.pages) == [[4], [2]]
              && before?.backs().map(\.card) == [1, 0] && before?.backs().allSatisfy(\.hasStripe) == true)
        check("a stripe on one-sided cards too", CardJobs([1, 2], sides: [.front], way: .one, stripeSide: .back)?.first.count == 2)
        check("nothing chosen is nothing to do", jobs([], .backsAfter) == nil)

        let info = NSPrintInfo()
        info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 3, NSPrintInfo.AttributeKey.lastPage.rawValue: 9,
                                            NSPrintInfo.AttributeKey.copies.rawValue: 2])
        info.printSettings[kPMPageSetStr] = "odd"
        info.printSettings[kPMOutputOrderStr] = "Reverse"
        let chosen = ChosenPages(count: 6, in: info)
        check("the panel's pages, copies and order are taken up", chosen.pages == [3, 5] && chosen.copies == 2 && chosen.isReversed, "\(chosen)")
        ChosenPages.reset(in: info)
        let again = ChosenPages(count: 6, in: info), options = jobOptions(info)
        check("and aren't done a second time in each job", again.pages == Array(1...6) && again.copies == 1 && !again.isReversed && options["page-set"] == nil && options["copies"] ?? "1" == "1", "\(options)")
        info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 8, NSPrintInfo.AttributeKey.lastPage.rawValue: 9])
        check("pages past the end are none", ChosenPages(count: 6, in: info).pages.isEmpty)
    }

    // MARK: Pages

    /// A picture's dots, three bytes each.
    private static func dots(of image: CGImage) -> Data? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let made = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var dots = Data(capacity: image.width * image.height * 3)
        for dot in 0..<image.width * image.height { dots.append(made + dot * 4, count: 3) }
        return dots
    }

    /// How many of a page's dots aren't the ones the composer made, going by the picture in the PDF; nil when it's the wrong size.
    private static func difference(_ picture: PlacedPicture, from image: CGImage) -> Int? {
        guard picture.width == image.width, picture.height == image.height, picture.pixels.count == image.width * image.height * 3, let made = dots(of: image) else { return nil }
        return picture.pixels.withUnsafeBytes { bytes in
            made.withUnsafeBytes { made in (0..<image.width * image.height).count { dot in (0..<3).contains { bytes[dot * 3 + $0] != made[dot * 3 + $0] } } }
        }
    }

    /// Prints a page to a PDF for each way round of card and paper, and checks that the driver gets every dot as it was composed. With
    /// `-DTCardPages YES` it writes them out too, for `Tools/check-card-pages.sh` to put through the printing system's own filters.
    private static func checkCardPages() async {
        let printer = CardPrintSamples.printer()
        use(printer)
        for (name, orientation, isPaperTurned) in [("landscape", Orientation.landscape, false), ("portrait", .portrait, false), ("landscape-on-upright", .landscape, true),
                                                    ("portrait-on-wide", .portrait, true)] {
            var design = PrintBench.design(people: 2)
            design.orientation = orientation
            let run = BadgeRun(design: design, assets: AssetStore())
            let info = NSPrintInfo()
            let operation = BadgePrint.operation(for: run, choices: BadgePrintChoices(from: info, for: run), info: info, title: "Pages", problems: ProblemCheck(run: run))
            guard let view = operation.view as? BadgePrintView else { return check("there's a view to print", false) }
            // A card printer's own paper, a little off the card's size.
            let isWide = (design.size.width > design.size.height) != isPaperTurned
            operation.printInfo.orientation = isWide ? .landscape : .portrait
            operation.printInfo.paperSize = isWide ? NSSize(width: 242.9, height: 152.6) : NSSize(width: 152.6, height: 242.9)
            operation.showsPrintPanel = false
            guard PrintRehearsal.allows(operation), operation.run(), let pdf = PrintedPDF(), let plan = view.printer?.plan else { check("\(name): it prints", false); continue }
            let raster = CardRaster(card: design.size, paper: design.size.width > design.size.height ? CGSize(width: 242.9, height: 152.6) : CGSize(width: 152.6, height: 242.9), dotsPerInch: 300)
            check("\(name): a page a side, each one picture", pdf.count == 4 && (1...4).allSatisfy { pdf.pictures($0).count == 1 && pdf.text($0).isEmpty }, "\(pdf.count) \(pdf.pictures(1).count) \(pdf.text(1))")
            for (index, side) in [(1, SideKind.front), (4, .back)] {
                guard let picture = pdf.pictures(index).first, let made = CardComposer.page(side, of: run.badge(for: design.data.records[(index - 1) / 2]), assets: run.assets, plan: plan, raster: raster) else {
                    check("\(name): page \(index) is there", false)
                    continue
                }
                let changed = difference(picture, from: made)
                check("\(name): page \(index) has every dot as it was made", changed == 0 && !picture.isSmoothed && picture.width == (raster.width), "\(String(describing: changed)) changed, \(picture.width) × \(picture.height)")
                let place = picture.transform, size = raster.pointSize, high = isWide ? 152.6 : 242.9
                /// Where a corner of the picture goes, in dots from the paper's top-left corner.
                func corner(_ x: Double, _ y: Double) -> CGPoint {
                    let point = CGPoint(x: x, y: y).applying(place)
                    return CGPoint(x: point.x / 72 * 300, y: (high - point.y) / 72 * 300)
                }
                let topLeft = corner(0, 1), bottomRight = corner(1, 0), across = Double(isPaperTurned ? raster.height : raster.width), down = Double(isPaperTurned ? raster.width : raster.height)
                let wanted: (CGPoint, CGPoint) = !isPaperTurned ? (.zero, CGPoint(x: across, y: down)) : design.size.width > design.size.height ? (CGPoint(x: 0, y: down), CGPoint(x: across, y: 0))
                    : (CGPoint(x: across, y: 0), CGPoint(x: 0, y: down))
                func isNear(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.02 && abs(a.y - b.y) < 0.02 }
                check("\(name): page \(index) is on the printer's dots", isNear(topLeft, wanted.0) && isNear(bottomRight, wanted.1), "\(topLeft) \(bottomRight), wanted \(wanted) for \(size)")
                if UserDefaults.standard.bool(forKey: "DTCardPages") {
                    print("DTCardPage \(name) \(index) \(made.width)x\(made.height): " + (dots(of: made).flatMap { try? ($0 as NSData).compressed(using: .zlib) }?.base64EncodedString() ?? ""))
                }
            }
            check("\(name): each is made once", view.pictureCount == 4, "\(view.pictureCount)")
            if UserDefaults.standard.bool(forKey: "DTCardPages"), let data = try? Data(contentsOf: PrintBench.file) {
                print("DTCardPages \(name) \(jobOptions(operation.printInfo)["orientation-requested"] ?? "-"): " + data.base64EncodedString())
            }
        }

        // The one page follows whichever printer is picked in the panel.
        let bench = PrintBench.open(PrintBench.design(people: 2)), document = bench.document
        defer { PrintBench.close(document) }
        let operation = document.makeBadgePrintOperation()
        guard let view = operation.view as? BadgePrintView else { return }
        check("a printer with a known rule gets pictures", view.place != nil)
        use(CardPrintSamples.printer("Plain") { $0.hasRule = false })
        view.follow(operation.printInfo)
        check("one without gets text and shapes", view.place == nil && operation.printInfo.isHorizontallyCentered && abs(view.frame.width - view.pageSize.width) < 0.01)
        use(CardPrintSamples.printer("Fine") { $0.dotsPerInch = 600 })
        view.follow(operation.printInfo)
        check("a finer printer gets finer pages", view.place?.page.raster.width ?? 0 > 1_900 && view.place?.plan.dotsPerInch == 600, "\(String(describing: view.place?.page.raster))")
        use(nil)
        view.follow(operation.printInfo)
        check("and one that isn't known, what it always did", view.place == nil && DriverOptions.sent(in: operation.printInfo) == SentOptions()
              && DriverOptions.read(operation.printInfo).keys.allSatisfy { !$0.hasPrefix("Badge") }, "\(DriverOptions.read(operation.printInfo))")
        let plain = document.makeBadgePrintOperation()
        check("a Mac with no card printer has macOS's own panel, and one section in it", !(plain.printPanel is CardPrintPanel) && plain.printPanel.accessoryControllers.count == 1
              && (plain.view as? BadgePrintView)?.printer == nil)
        use(printer)
        let asked = document.makeBadgePrintOperation()
        check("one that has one, another section", asked.printPanel is CardPrintPanel && asked.printPanel.accessoryControllers.map(\.title) == ["DogTags", "Card Printer"])
        let pdf = await printBadges(bench)
        check("Print Badges prints the pictures, in one job", pdf?.count == 4 && pdf?.pictures(3).count == 1 && document.history.jobs.count == 1 && document.history.jobs[0].sides == [.front, .back],
              "\(pdf?.count ?? 0) pages, \(document.history.jobs.count) jobs")

        // Resin layers are pure black where the driver's rule isn't known.
        var design = PrintBench.design(people: 0)
        design.front.background = .none
        design.front.layers = [Layer(name: "Resin", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(RGBAColor(hex: "#3355AA")!))), placement: Placement(x: 20, y: 20, width: 20, height: 20), channel: .resinBlack)]
        use(CardPrintSamples.printer("Plain") { $0.hasRule = false })
        let resin = BadgeDocument(design: design).makeBadgePrintOperation(sides: .front)
        resin.showsPrintPanel = false
        let spot = PrintRehearsal.allows(resin) && resin.run() ? PrintedPDF()?.picture(1)?.darkRuns(alongRow: 30, from: 15, to: 45) : nil
        check("resin layers are pure black in shapes", spot?.count == 1 && abs((spot?.first ?? 0) - 200) <= 2, "\(spot ?? [])")
    }

    // MARK: Options

    private static func checkCardOptions() async {
        let bench = PrintBench.open(PrintBench.design(people: 2)), document = bench.document
        defer { PrintBench.close(document) }
        use(CardPrintSamples.printer())
        let operation = document.makeBadgePrintOperation(), info = operation.printInfo
        guard let view = operation.view as? BadgePrintView, let model = view.printer else { return check("there's a card printer", false) }
        func options() -> [String: String] { DriverOptions.read(info).filter { $0.key.hasPrefix("Badge") } }
        func draw() { view.follow(info) }
        check("the first time, the driver's own defaults print, and only the sides are said", options() == ["BadgeSides": "Both"], "\(options())")
        check("and are shown", model.settings.map { model.choice($0) } == ["YMCKO", "Over", "All", "BackAll"] && model.settings.map(\.role) == [.ribbon, .black, .frontCoat, .backCoat],
              "\(model.settings.map { model.choice($0) })")
        draw()
        var changes = 0
        let before = model.changed
        model.changed = { changes += 1; before?() }

        model.choose("BO", for: .ribbon)
        check("a choice goes into the settings at once, with what it needs", options() == ["BadgeSides": "Both", "BadgeRibbon": "BO", "BadgeMode": "Standard"] && changes == 1, "\(options())")
        check("and to the driver", jobOptions(info).filter { $0.key.hasPrefix("Badge") } == options(), "\(jobOptions(info))")
        check("the preview follows", (operation.printPanel.accessoryControllers.last as? CardPrinterAccessory)?.revision == 1)
        draw()
        model.choose("YMCKO", for: .ribbon)
        check("the next choice takes out what only the last one needed", options() == ["BadgeSides": "Both", "BadgeRibbon": "YMCKO"], "\(options())")
        check("from the driver too", jobOptions(info)["BadgeMode"] == nil)
        guard let section = operation.printPanel.accessoryControllers.first as? BadgePrintAccessory else { return check("there's a section for badges", false) }
        section.sidesIndex = OutputSides.allCases.firstIndex(of: .front) ?? 0
        check("one side is one side to the driver as well", options()["BadgeSides"] == "Front", "\(options())")
        section.sidesIndex = OutputSides.allCases.firstIndex(of: .both) ?? 0
        check("and two are two", options()["BadgeSides"] == "Both")

        // The driver's own pane.
        info.printSettings["BadgeMode"] = "Standard"
        info.printSettings["BadgeTray"] = "Lower"
        draw()
        model.choose("KO", for: .ribbon)
        draw()
        check("what's set in the driver's pane stays, when DogTags never set it", options()["BadgeMode"] == "Standard" && options()["BadgeTray"] == "Lower", "\(options())")
        model.choose("BO", for: .ribbon)
        model.choose("YMCKO", for: .ribbon)
        check("even after a choice that needed the same", options()["BadgeMode"] == "Standard", "\(options())")
        info.printSettings["BadgeRibbon"] = "YMCKOK"
        info.printSettings["BadgeCoat"] = "NoStripe"
        draw()
        check("a setting changed there shows here", model.choices[.ribbon] == "YMCKOK" && model.choices[.frontCoat] == "NoStripe", "\(model.choices)")
        info.printSettings["BadgeRibbon"] = "GOLD"
        draw()
        let ribbon = model.settings.first { $0.role == .ribbon }
        check("one DogTags doesn't offer is shown as the driver's", ribbon.map { model.choice($0) == nil } == true && model.setElsewhere[.ribbon] == "Gold Foil" && options()["BadgeRibbon"] == "GOLD",
              "\(model.setElsewhere) \(options())")
        info.printSettings.removeObject(forKey: "BadgeCoat")
        draw()
        check("taken out there, it's the driver's default again", model.choices[.frontCoat] == nil && model.setElsewhere[.frontCoat] == nil)

        // Conflicts are said, and nothing's stopped.
        check("nothing's said while everything goes together", model.conflicts.isEmpty)
        model.choose("KO", for: .ribbon)
        model.choose("NoStripe", for: .frontCoat)
        check("choices the driver won't take together are named", model.conflicts == ["The printer’s driver says “Ribbon: Black and clear coat (KO)” and “Clear Coat, Front: All but the magnetic stripe” can’t be used together, so it may change one of them."],
              "\(model.conflicts)")

        // Another printer, and back.
        use(CardPrintSamples.printer("Other"))
        draw()
        check("another printer starts from its own choices", model.choices == PrinterChoices() && options() == ["BadgeSides": "Both", "BadgeMode": "Standard", "BadgeTray": "Lower"], "\(options())")
        use(nil)
        draw()
        check("and one that isn't known gets nothing of DogTags'", options() == ["BadgeMode": "Standard", "BadgeTray": "Lower"] && DriverOptions.sent(in: info) == SentOptions(), "\(options())")
        check("and says so", model.printer == nil && model.settings.isEmpty)

        // Backs by themselves go through as fronts, with the back's clear coat.
        use(CardPrintSamples.printer())
        draw()
        section.sidesIndex = OutputSides.allCases.firstIndex(of: .back) ?? 0
        draw()
        model.choose("BackNoStripe", for: .backCoat)
        draw()
        check("a back alone has its coat in the front's place", options()["BadgeCoat"] == "NoStripe" && options()["BadgeSides"] == "Front" && model.choices[.frontCoat] == nil
              && model.choices[.backCoat] == "BackNoStripe", "\(options()) \(model.choices)")

        // macOS's own setting for two sides, once it's been touched, says the same as the driver's.
        PMSetDuplex(OpaquePointer(info.pmPrintSettings()), PMDuplexMode(kPMDuplexTumble))
        DriverOptions.change(info, to: ["Duplex": "None"])
        check("macOS's two-sided setting agrees with the driver's", jobOptions(info)["sides"] == "one-sided", "\(jobOptions(info))")

        // Kept once a print goes ahead, for that printer alone.
        PrintRehearsal.panel = { operation in
            (operation.view as? BadgePrintView)?.printer?.choose("KO", for: .ribbon)
            return false
        }
        await printBadges(bench)
        check("choices in a print that's canceled aren't kept", PrinterRegistry.shared.choices(forQueue: "Badger") == PrinterChoices())
        PrintRehearsal.panel = { operation in
            (operation.view as? BadgePrintView)?.printer?.choose("KO", for: .ribbon)
            return true
        }
        PrintRehearsal.countsAsSent = false
        await printBadges(bench)
        check("nor in a PDF's", PrinterRegistry.shared.choices(forQueue: "Badger") == PrinterChoices())
        PrintRehearsal.countsAsSent = true
        await printBadges(bench)
        PrintRehearsal.panel = nil
        check("a print's are", PrinterRegistry.shared.choices(forQueue: "Badger") == PrinterChoices([.ribbon: "KO"]) && PrinterRegistry.shared.choices(forQueue: "Other") == PrinterChoices())
        let next = document.makeBadgePrintOperation()
        check("and the next print starts from them", DriverOptions.read(next.printInfo)["BadgeRibbon"] == "KO" && (next.view as? BadgePrintView)?.printer?.choices[.ribbon] == "KO")
        check("what's sent has no notes of DogTags' own", PrintRehearsal.last.map { DriverOptions.sent(in: $0.printInfo) } == SentOptions())
        PrinterRegistry.shared.choose(PrinterChoices(), forQueue: "Badger")

        // Two copies of two-sided cards.
        PrintRehearsal.panel = { operation in
            operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] = 2
            PMSetCollate(OpaquePointer(operation.printInfo.pmPrintSettings()), false)
            return true
        }
        section.sidesIndex = OutputSides.allCases.firstIndex(of: .both) ?? 0
        await printBadges(bench)
        PrintRehearsal.panel = nil
        let sent = PrintRehearsal.last.map { jobOptions($0.printInfo) } ?? [:]
        check("copies of two-sided cards go a whole set at a time", sent["copies"] == "2" && sent["collate"]?.lowercased() == "true" && sent["BadgeSides"] == "Both", "\(sent)")
    }

    /// What the section says, for printers of each kind.
    private static func checkCardSettings() {
        var design = PrintBench.design(people: 2)
        for index in 0..<5 {
            design.front.layers.append(Layer(name: "Seal \(index)", content: .shape(ShapeContent(kind: .ellipse, fill: .solid(.black))), placement: Placement(x: 5, y: 5, width: 9, height: 9), channel: .uv))
        }
        func model(_ printer: CardPrinters.Printer?, design: BadgeDesign = design) -> CardPrinterModel {
            use(printer)
            let run = BadgeRun(design: design, assets: AssetStore()), model = CardPrinterModel(run: run, pages: BadgePrintChoices(from: NSPrintInfo(), for: run))
            model.refresh(NSPrintInfo())
            return model
        }
        let badger = model(CardPrintSamples.printer())
        check("advice is for this printer, each thing once", badger.advice.count == 6 && Set(badger.advice).count == 6 && badger.advice[0].contains("Seal 0") && badger.way == .atOnce, "\(badger.advice)")
        let turning = model(CardPrintSamples.printer { $0.sides = 1 })
        check("a printer that doesn't turn cards over prints fronts, then backs", turning.way == .backsAfter, "\(turning.way)")
        // Turned over by hand, a back gets the whole ribbon, so its black barcode could be printed with resin.
        check("and a back that gets the whole ribbon is advised on by it", turning.advice.count == 6 && turning.advice.last?.contains("Resin Black") == true, "\(turning.advice)")
        turning.setPrintsBacksAfter(false)
        check("unless it's not wanted", turning.way == .apart)
        let varies = model(CardPrintSamples.printer { ($0.sides, $0.sidesVary) = (1, true) })
        check("one that's sold both ways is asked about", varies.asksAboutTurning && varies.way == .backsAfter)
        varies.turnsCards = true
        check("and does what's answered", varies.way == .atOnce && varies.choices.turnsCards == true)
        check("one that nothing's known of decides itself", model(CardPrintSamples.printer { $0.knowsSides = false }).way == .unknown)
        check("what's only from a guide is said to be", model(CardPrintSamples.printer { $0.evidence = .guide }).evidence?.contains("Acme’s own guides") == true && badger.evidence == nil)
        let inkjet = model(CardPrintSamples.inkjet())
        check("an inkjet with a card tray isn't taken for a card printer", inkjet.plan == nil && inkjet.way == .unknown && inkjet.settings.isEmpty && inkjet.evidence != nil)
        let striped = CardPrintSamples.striped(people: 2)
        check("a stripe that can't be written is said", model(CardPrintSamples.printer(), design: striped).advice.contains { $0.contains("won’t be written") } && !model(CardPrintSamples.printer(), design: striped).writesStripe)
        let writer = model(CardPrintSamples.printer { $0.tracks = [.track1, .track2] }, design: striped)
        check("one that can isn't", !writer.advice.contains { $0.contains("won’t be written") } && writer.writesStripe && writer.stripeTracks == [.one, .two])
        writer.pages.badges = .design
        check("the design alone has nothing for it", !writer.writesStripe)
        check("a track the driver doesn't take is left out", model(CardPrintSamples.printer { $0.tracks = [.track2] }, design: striped).stripeTracks == [.two])
    }

    // MARK: Fronts, then backs

    /// The sheet that's up on a window, once it's this one.
    static func sheet(on window: NSWindow, saying words: String) async -> NSWindow? {
        _ = await wait(10) { window.attachedSheet != nil && PrintBench.words(in: window.attachedSheet).contains(words) }
        return window.attachedSheet
    }

    static func gone(from window: NSWindow) async {
        _ = await wait(10) { window.attachedSheet == nil }
        await settle()
    }

    private static func checkBacksAfter() async {
        let bench = PrintBench.open(PrintBench.design(people: 3)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        use(CardPrintSamples.printer { ($0.sides, $0.hasRule) = (1, false) })
        let names = (0..<3).map(PrintBench.name)
        func start() { NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil) }

        var jobs = Jobs()
        start()
        var sheet = await sheet(on: window, saying: "Turn the Cards Over")
        let words = PrintBench.words(in: sheet)
        check("the fronts print first, everybody's", jobs.pages == names.map { "\($0) front" }, "\(jobs.pages)")
        check("as one-sided cards", jobs.sent.first?.options["BadgeSides"] == "Front")
        check("then a sheet says how to put the cards back", words.contains("all 3 fronts") && words.contains("like the page of a book") && words.contains("\(names[2]) on both sides"), words)
        check("the fronts are noted by then", document.history.jobs.map(\.sides) == [[.front]] && document.history.jobs[0].records.count == 3)
        check("Print Backs is there", await PrintBench.press("Print Backs", in: sheet))
        _ = await wait(10) { jobs.sent.count == 2 }
        await gone(from: window)
        check("the backs print from the last card to the first", jobs.pages.suffix(3) == names.reversed().map { "\($0) back" }, "\(jobs.pages)")
        check("and it's one print in the history, of both sides", document.history.jobs.map(\.sides) == [[.front, .back]] && document.history.jobs[0].records.map(\.name) == names, "\(document.history.jobs)")
        jobs.end()

        // Canceled in between.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        start()
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        check("Cancel is there", await PrintBench.press("Cancel", in: sheet))
        await gone(from: window)
        check("canceling leaves the fronts, and notes just those", jobs.sent.count == 1 && document.history.jobs.map(\.sides) == [[.front]] && window.attachedSheet == nil)
        jobs.end()

        // The other order, kept for the printer. Two copies of some of the pages.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        PrintRehearsal.panel = { operation in
            operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 1,
                                                               NSPrintInfo.AttributeKey.lastPage.rawValue: 4, NSPrintInfo.AttributeKey.copies.rawValue: 2])
            return true
        }
        start()
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        let first = PrintBench.controls(in: sheet).first { $0.role == "AXRadioButton" && $0.label.hasPrefix(names[0]) }
        check("the order can be the other way", first?.press() == true)
        _ = await PrintBench.press("Print Backs", in: sheet)
        _ = await wait(10) { jobs.sent.count == 2 }
        await gone(from: window)
        PrintRehearsal.panel = nil
        check("a range and copies hold for both", jobs.pages == [0, 1, 0, 1].map { "\(names[$0]) front" } + [0, 1, 0, 1].map { "\(names[$0]) back" } && jobs.sent.allSatisfy { $0.copies == 1 }, "\(jobs.pages)")
        check("and are noted", document.history.jobs.map(\.copies) == [2] && document.history.jobs[0].records.count == 2)
        check("the order's kept for the printer", !BackOrder.lastCardFirst(forQueue: "Badger") && BackOrder.lastCardFirst(forQueue: "Other"))
        BackOrder.set(lastCardFirst: true, forQueue: "Badger")
        jobs.end()

        // The backs don't go through.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        jobs.failing = 2
        start()
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        _ = await PrintBench.press("Print Backs", in: sheet)
        sheet = await self.sheet(on: window, saying: "couldn’t be printed")
        check("backs that fail are said", PrintBench.words(in: sheet).contains("have only their fronts"), PrintBench.words(in: sheet))
        _ = await PrintBench.press("OK", in: sheet)
        await gone(from: window)
        check("and only fronts are noted", document.history.jobs.map(\.sides) == [[.front]])
        jobs.end()

        // Cancel in macOS's own progress panel, which a job by itself has.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        jobs.canceling = 2
        start()
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        _ = await PrintBench.press("Print Backs", in: sheet)
        sheet = await self.sheet(on: window, saying: "only their fronts")
        check("a job can be canceled as it prints", jobs.wasCanceled)
        check("and isn't said to have failed", PrintBench.words(in: sheet).contains("Printing was canceled."), PrintBench.words(in: sheet))
        _ = await PrintBench.press("OK", in: sheet)
        await gone(from: window)
        check("and what had printed is noted", document.history.jobs.map(\.sides) == [[.front]])
        jobs.end()

        // Saving a PDF is one file with every page.
        document.editHistory { $0.jobs = [] }
        PrintRehearsal.countsAsSent = false
        let pdf = await printBadges(bench)
        PrintRehearsal.countsAsSent = true
        check("a PDF has both sides, in order", pdf?.count == 6 && pdf.map { who($0.text(2)) } == "\(names[0]) back" && document.history.jobs.isEmpty)

        // Asked for without a panel, by a script say, it still can't go as one job.
        jobs = Jobs()
        let operation = document.makeBadgePrintOperation()
        operation.showsPrintPanel = false
        document.runModalPrintOperation(operation, delegate: nil, didRun: nil, contextInfo: nil)
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        check("a print with no panel does the same", sheet != nil && jobs.pages == names.map { "\($0) front" })
        _ = await PrintBench.press("Cancel", in: sheet)
        await gone(from: window)
        jobs.end()
        document.editHistory { $0.jobs = [] }
    }

    // MARK: Magnetic stripes

    private static func checkStripes() async {
        let bench = PrintBench.open(CardPrintSamples.striped(people: 4)), document = bench.document, window = bench.window.window!
        defer { PrintBench.close(document) }
        let names = (0..<4).map(PrintBench.name)
        func start() { NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: document, from: nil) }
        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule) = ([.track1, .track2], false) })

        var jobs = Jobs()
        PrintRehearsal.panel = { operation in
            operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] = 2
            return true
        }
        start()
        _ = await wait(20) { document.history.jobs.count == 1 }
        await gone(from: window)
        PrintRehearsal.panel = nil
        check("each card is a job of its own", jobs.sent.count == 4 && jobs.sent.map { $0.pdf?.count } == [4, 4, 4, 4] && jobs.sent.allSatisfy { $0.copies == 1 }, "\(jobs.sent.map { ($0.pdf?.count, $0.copies) })")
        check("with both sides of that person", jobs.pages == names.flatMap { ["\($0) front", "\($0) back", "\($0) front", "\($0) back"] }, "\(jobs.pages)")
        check("and their own tracks, with their marks", jobs.sent.map { $0.options["BadgeTrack1"] } == names.map { "%\($0.uppercased())?" }
              && jobs.sent.map { $0.options["BadgeTrack2"] } == (1...4).map { String(format: ";%04d?", $0) }, "\(jobs.sent.map(\.options))")
        check("printed on both sides at once", jobs.sent.allSatisfy { $0.options["BadgeSides"] == "Both" })
        check("no job is named after anybody", Set(jobs.sent.map(\.title)).count == 1 && names.allSatisfy { name in !jobs.sent[0].title.contains(name) }, jobs.sent[0].title)
        check("it's one print in the history", document.history.jobs.count == 1 && document.history.jobs[0].records.map(\.name) == names && document.history.jobs[0].copies == 2)
        let kept = PrinterRegistry.shared.store.dictionaryRepresentation().values.map { value in (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)" }.joined()
        check("nothing of it is in the preferences", !kept.contains("ANA SILVA") && !kept.contains("BadgeTrack") && !kept.contains("%ANA") && !kept.contains(";0001?"))
        check("or left in the badge's own settings, with anything else of the driver's", !"\(document.printInfo.printSettings)".contains("SILVA") && DriverOptions.read(document.printInfo).keys.allSatisfy { !$0.hasPrefix("Badge") }
              && DriverOptions.sent(in: document.printInfo) == SentOptions(), "\(document.printInfo.printSettings)")
        jobs.end()

        // One that fails stops the rest.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        jobs.failing = 3
        start()
        var sheet = await sheet(on: window, saying: "stopped at \(names[2])")
        var words = PrintBench.words(in: sheet)
        check("a job that fails stops the rest, and says who was sent", jobs.sent.count == 2 && words.contains("\(names[0]) and \(names[1]) were already sent") && words.contains("the other 2 badges"), words)
        _ = await PrintBench.press("OK", in: sheet)
        await gone(from: window)
        check("only they're noted", document.history.jobs.map { $0.records.map(\.name) } == [Array(names[0..<2])] && document.badgeRun().count(.unprinted) == 2)
        jobs.end()

        // Canceled after the second.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        jobs.taken = { count in
            guard count == 2, let progress = window.attachedSheet else { return }
            // Escape, which is Cancel on the sheet over the work.
            DispatchQueue.main.async { PrintBench.press("\u{1B}", code: 53, in: progress) }
        }
        start()
        sheet = await self.sheet(on: window, saying: "Printing was canceled")
        words = PrintBench.words(in: sheet)
        check("Cancel stops it, and says who was sent", jobs.sent.count == 2 && words.contains("\(names[0]) and \(names[1]) were"), "\(jobs.sent.count) \(words)")
        _ = await PrintBench.press("OK", in: sheet)
        await gone(from: window)
        check("and notes them", document.history.jobs.map(\.records.count) == [2])
        jobs.end()

        // A range that starts in the middle of somebody's card.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        PrintRehearsal.panel = { operation in
            operation.printInfo.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: false, NSPrintInfo.AttributeKey.firstPage.rawValue: 2, NSPrintInfo.AttributeKey.lastPage.rawValue: 4])
            return true
        }
        start()
        _ = await wait(20) { !document.history.jobs.isEmpty }
        await gone(from: window)
        PrintRehearsal.panel = nil
        check("of a range of pages, only theirs print", jobs.pages == ["\(names[0]) back", "\(names[1]) front", "\(names[1]) back"] && jobs.sent.map { $0.options["BadgeSides"] } == ["Front", "Both"], "\(jobs.pages)")
        check("and the history says which sides", document.history.jobs.map(\.sides) == [[.back], [.front, .back]] || document.history.jobs.map(\.sides) == [[.front, .back], [.back]], "\(document.history.jobs.map(\.sides))")
        jobs.end()

        // Fronts, then backs: the stripe is written once.
        document.editHistory { $0.jobs = [] }
        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule, $0.sides) = ([.track1], false, 1) })
        jobs = Jobs()
        start()
        sheet = await self.sheet(on: window, saying: "Turn the Cards Over")
        check("on a printer that doesn't turn cards over, it goes with the fronts", jobs.sent.count == 4 && jobs.sent.allSatisfy { $0.options["BadgeTrack1"]?.hasPrefix("%") == true && $0.options["BadgeTrack2"] == nil })
        _ = await PrintBench.press("Print Backs", in: sheet)
        _ = await wait(10) { jobs.sent.count == 5 }
        await gone(from: window)
        check("and not with the backs", jobs.sent.last?.options["BadgeTrack1"] == nil && jobs.sent.last?.pdf?.count == 4 && document.history.jobs.map(\.sides) == [[.front, .back]])
        jobs.end()

        // The design alone, and a printer with no encoder: one job, and nothing written.
        document.editHistory { $0.jobs = [] }
        jobs = Jobs()
        use(CardPrintSamples.printer { $0.hasRule = false })
        let pdf = await printBadges(bench)
        check("a printer that can't write one prints as ever", jobs.sent.isEmpty && pdf?.count == 8 && document.history.jobs.count == 1)
        jobs.end()

        // Somebody's name that no stripe can hold is found before anything prints.
        let spoiled = PrintBench.open(CardPrintSamples.striped(people: 5)), own = spoiled.window.window!
        defer { PrintBench.close(spoiled.document) }
        use(CardPrintSamples.printer { ($0.tracks, $0.hasRule) = ([.track1, .track2], false) })
        jobs = Jobs()
        NSApp.sendAction(#selector(NSDocument.printDocument(_:)), to: spoiled.document, from: nil)
        sheet = await self.sheet(on: own, saying: "magnetic stripe")
        words = PrintBench.words(in: sheet)
        check("a stripe that can't be written is said before printing", words.contains("\(PrintBench.name(4))’s magnetic stripe can’t be written") && jobs.sent.isEmpty, words)
        _ = await PrintBench.press("Print Anyway", in: sheet)
        _ = await wait(20) { !spoiled.document.history.jobs.isEmpty }
        await gone(from: own)
        check("and printed anyway, that card has none of it", jobs.sent.count == 5 && jobs.sent[4].options.keys.allSatisfy { !$0.hasPrefix("BadgeTrack") } && jobs.sent[3].options["BadgeTrack2"] == ";0004?",
              "\(jobs.sent.map { $0.options["BadgeTrack2"] })")
        jobs.end()

        let stop = CardPrintFlow.words(sent: (0..<8).map(PrintBench.name), left: (8..<20).map(PrintBench.name), failedAt: nil, backsLeft: false)
        check("a long list of people is cut short", stop.detail.contains("Dana Whitfield, and 4 more were already sent") && stop.detail.contains("the other 12 badges"), stop.detail)
        check("nobody sent is nothing sent", CardPrintFlow.words(sent: [], left: (0..<3).map(PrintBench.name), failedAt: "", backsLeft: false).detail.contains("Nothing was sent"))
    }

    // MARK: The test card

    private static func checkTestCard() async {
        let bench = PrintBench.open(PrintBench.design(people: 1))
        defer { PrintBench.close(bench.document) }
        let sample = CardPrintSamples.printer(), report = PrinterReport(name: "Acme Badger 5", queue: "Badger", identity: PrinterIdentity(manufacturer: "Acme", model: "Badger 5"), description: sample.profile.description)
        use(sample)
        let operation = TestCardPrinting.operation(for: .init(report: report, profile: sample.profile), info: NSPrintInfo())
        guard let view = operation.view as? BadgePrintView, let model = view.printer else { return check("the test card has a printer", false) }
        let before = view.run.design
        /// What's on a card, whose layers are new each time it's laid out.
        func words(_ design: BadgeDesign) -> [String] { design.front.layers.map(\.name) }
        view.follow(operation.printInfo)
        view.follow(operation.printInfo)
        check("it's laid out again only when something's different", view.run.design == { view.follow(operation.printInfo); return view.run.design }())
        check("the test card has the panel and the pages of any badge", view.place != nil && operation.printPanel is CardPrintPanel && view.pages.count == 2 && operation.jobTitle == "Test Card")
        PrintRehearsal.panel = { _ in
            model.choose("KO", for: .ribbon)
            return true
        }
        var isDone: Bool?
        TestCardPrinting.run(operation, on: bench.window.window) { isDone = $0 }
        _ = await wait(10) { isDone != nil }
        PrintRehearsal.panel = nil
        check("it prints", isDone == true && PrintedPDF()?.count == 2 && PrintedPDF()?.pictures(1).count == 1)
        check("it says what it was printed with, as chosen in the panel", words(view.run.design) != words(before) && words(view.run.design) == words(TestCardPrinting.design(for: sample.profile, choices: PrinterChoices([.ribbon: "KO"]))))
        check("it's in nobody's history", bench.document.history.jobs.isEmpty)
        check("and what was chosen is kept for the printer", PrinterRegistry.shared.choices(forQueue: "Badger")[.ribbon] == "KO")
        PrinterRegistry.shared.choose(PrinterChoices(), forQueue: "Badger")

        // One that may turn cards over has a back to print once it's said that it does.
        let varies = CardPrintSamples.printer("Varies") { ($0.sides, $0.sidesVary) = (1, true) }
        use(varies)
        let asked = TestCardPrinting.operation(for: .init(report: report, profile: varies.profile), info: NSPrintInfo())
        guard let own = asked.view as? BadgePrintView, let choice = own.printer else { return }
        let section = asked.printPanel.accessoryControllers.first as? BadgePrintAccessory
        section?.loadViewIfNeeded()
        check("a printer that may turn cards over is asked about", own.pages.count == 1 && choice.asksAboutTurning)
        choice.turnsCards = true
        own.follow(asked.printInfo)
        check("and then the card has a back", own.pages.count == 2 && section?.sidesIndex == OutputSides.allCases.firstIndex(of: .both) && DriverOptions.read(asked.printInfo)["BadgeSides"] == "Both",
              "\(own.pages.count) \(DriverOptions.read(asked.printInfo))")
    }

    // MARK: Trays and borderless paper

    private static func checkCardPapers() {
        let card = CGSize(width: 85.6, height: 53.98), papers = CardPapers(CardPrintSamples.trayPapers, card: card)
        check("the card's own papers are offered, the one it starts on first", papers.cards.map(\.id) == ["card.Fullbleed", "card"], "\(papers.cards.map(\.id))")
        check("then ones without borders it fits on, the smallest first", papers.borderless.map(\.id) == ["photo-4x6.Fullbleed", "na-letter.Fullbleed"], "\(papers.borderless.map(\.id))")
        check("by the printer's names", papers.offered.map(papers.title) == ["PVC ID Card (Borderless)", "PVC ID Card", "4 x 6 Borderless", "US Letter (Borderless)"], "\(papers.offered.map(papers.title))")
        let office = CardPapers(CardPrintSamples.officePapers, card: card)
        check("a printer with neither says what it has", office.offered.isEmpty && office.note(printer: "Front Desk").contains("“Front Desk” lists no paper the size of a card, and none without borders. It has US Letter, A4, and 2 more."),
              office.note(printer: "Front Desk"))
        let plain = CardPapers([CardPaperOption(id: "na-letter", title: "US Letter", size: CGSize(width: 612, height: 792), margins: 0)], card: card).note(printer: "Front Desk")
        check("one whose papers all come without borders isn't said to have none", plain.hasPrefix("“Front Desk” lists no paper the size of a card. It has US Letter."), plain)
        let cards = CardPapers([CardPaperOption(id: "CR80", title: "CR80", size: CGSize(width: 153, height: 243), margins: 0)], card: card)
        check("a card printer's paper isn't called borderless", cards.cards.first.map(cards.isBorderless) == false)

        CardPapers.standIn = { _ in CardPrintSamples.trayPapers }
        defer { CardPapers.standIn = nil }
        use(nil)
        var design = PrintBench.design(people: 1)
        // A box in the middle of the card, to measure.
        design.front = CardSide(background: .solid(PrintBench.front), layers: [Layer(name: "Box", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(.black))), placement: Placement(x: 32.8, y: 16.99, width: 20, height: 20))])
        let document = BadgeDocument(design: design), operation = document.makeBadgePrintOperation(sides: .front), info = operation.printInfo
        guard let view = operation.view as? BadgePrintView, let paper = view.paper, let section = operation.printPanel.accessoryControllers.first as? BadgePrintAccessory else { return check("there's paper to choose", false) }
        section.representedObject = info
        _ = section.view
        func popup(_ name: String) -> NSPopUpButton? { subviews(of: section.view).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == name } }
        func print(_ id: String) -> (width: Double, height: Double, picture: PagePicture)? {
            guard let index = popup("Paper")?.itemTitles.firstIndex(of: id), let menu = popup("Paper") else { return nil }
            menu.selectItem(at: index)
            menu.sendAction(menu.action, to: menu.target)
            var range = NSRange()
            _ = view.knowsPageRange(&range)
            view.follow(info)
            guard PrintRehearsal.allows(operation), operation.run(), let pdf = PrintedPDF(), let picture = pdf.picture(1) else { return nil }
            return (pdf.size(1).width, pdf.size(1).height, picture)
        }
        check("the panel lists them", popup("Paper")?.itemTitles.suffix(4) == ["PVC ID Card (Borderless)", "PVC ID Card", "4 x 6 Borderless", "US Letter (Borderless)"], "\(popup("Paper")?.itemTitles ?? [])")
        let bleed = design.margins.bleed
        if let page = print("4 x 6 Borderless") {
            check("the paper is the one chosen, turned like the card", abs(page.width - 152.4) < 0.1 && abs(page.height - 101.6) < 0.1, "\(page.width) × \(page.height)")
            let left = page.picture.firstInk(alongRow: 50.8) ?? 0, top = page.picture.firstInk(downColumn: 76.2) ?? 0
            check("the card is in its middle at its real size, with its bleed", abs(left - ((152.4 - card.width) / 2 - bleed)) < 0.15 && abs(top - ((101.6 - card.height) / 2 - bleed)) < 0.15, "\(left) \(top)")
            let box = page.picture.darkRuns(alongRow: 50.8, from: 60, to: 92)
            check("nothing is stretched", box.count == 1 && abs((box.first ?? 0) - 200) <= 1, "\(box)")
            check("and the panel says why there's a bleed", section.localizedSummaryItems().contains { $0[.itemName] == "Bleed" && $0[.itemDescription] != "None" } && paper.isBorderless && !view.choices.includesBleed)
        } else { check("it prints on photo paper", false, "\(popup("Paper")?.itemTitles ?? [])") }
        // An operation runs once, so what the page would be is asked of the view.
        if let menu = popup("Paper"), let index = menu.itemTitles.firstIndex(of: "PVC ID Card") {
            menu.selectItem(at: index)
            menu.sendAction(menu.action, to: menu.target)
            view.follow(info)
            check("a card tray with borders prints the card alone", !paper.isBorderless && view.bleed == 0 && CardPaper.fits(info.paperSize, card: card))
        }
        CardPapers.standIn = { _ in CardPrintSamples.officePapers }
        view.follow(info)
        let words = subviews(of: section.view).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
        check("a printer with none says so in the panel", words.contains("It has US Letter, A4, and 2 more") && popup("Paper")?.itemTitles == ["Custom, the size of the card"], words)
        use(CardPrintSamples.printer())
        let onCards = document.makeBadgePrintOperation(sides: .front).printPanel.accessoryControllers.first as? BadgePrintAccessory
        let hidden = onCards.map { subviews(of: $0.view).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Paper" }?.isHiddenOrHasHiddenAncestor }
        check("a card printer has no paper to choose", hidden != .some(.some(false)), "\(String(describing: hidden))")
    }

    // MARK: Print on Sheets

    private static func checkSheetPrinters() {
        let letter = CGSize(width: 215.9, height: 279.4), last = SheetPreferences.printer
        defer { SheetPreferences.printer = last }
        SheetPreferences.printer = nil
        func first(_ printers: [String], _ cards: Set<String>, usual: String) -> String? { PrintSheetsModel.firstPrinter(of: printers, besides: cards, usual: usual, for: letter) }
        check("a card printer that's the Mac's default isn't chosen for sheets", first(["Badger", "Office"], ["Badger"], usual: "Badger") == "Office")
        check("another default is", first(["Badger", "Den", "Office"], ["Badger"], usual: "Office") == "Office")
        check("with only card printers, none is", first(["Badger"], ["Badger"], usual: "Badger") == nil)
        let run = BadgeRun(design: PrintBench.design(people: 2), assets: AssetStore())
        let model = PrintSheetsModel(run: run, printers: ["Badger"], cardPrinters: ["Badger"])
        check("and it's said why", model.printer == nil && model.cardPrinterNote?.contains("only printer is a card printer") == true, model.cardPrinterNote ?? "nothing")
        model.printer = "Badger"
        check("one that's picked is said to be a card printer", model.cardPrinterNote?.hasPrefix("This is a card printer") == true)
        check("others say nothing", PrintSheetsModel(run: run, printers: ["Office"], cardPrinters: []).cardPrinterNote == nil)
    }

    // MARK: Every printer in the catalog

    /// Each model DogTags knows, set up with a driver that has everything the catalog says of it, on every choice of every setting.
    private static func checkKnownPrinters() {
        var design = CardPrintSamples.striped(people: 1)
        design.front.layers.append(Layer(name: "Seal", content: .shape(ShapeContent(kind: .ellipse, fill: .solid(.black))), placement: Placement(x: 5, y: 40, width: 9, height: 9), channel: .resinBlack))
        let run = BadgeRun(design: design, assets: AssetStore())
        var wrong: [String] = [], count = 0, left: [String] = []
        for maker in PrinterCatalog.standard.makers {
            for model in maker.models {
                let sample = DoctorSamples.known(maker, model), printer = CardPrinters.Printer(queue: sample.id, profile: sample.profile)
                use(printer)
                let info = NSPrintInfo(), section = CardPrinterModel(run: run, pages: BadgePrintChoices(from: info, for: run))
                section.refresh(info)
                section.refresh(info)
                count += 1
                if section.printer == nil { wrong.append("\(sample.name) isn't known") }
                if section.settings.contains(where: { $0.choices.count < 2 || $0.role.isTrack }) { wrong.append("\(sample.name) has a setting with nothing to choose") }
                for setting in section.settings {
                    for choice in setting.choices {
                        section.choose(choice.id, for: setting.role)
                        section.refresh(info)
                        if section.choices[setting.role] != choice.id { wrong.append("\(sample.name): \(setting.keyword) \(choice.id) doesn't stay") }
                        if setting.role != .backColors, DriverOptions.read(info)[setting.keyword] != choice.id { wrong.append("\(sample.name): \(setting.keyword) \(choice.id) isn't sent") }
                    }
                }
                use(nil)
                section.refresh(info)
                let words = Set((printer.profile.description?.options ?? []).map(\.keyword)), stays = DriverOptions.read(info).keys.filter(words.contains)
                if !stays.isEmpty { left.append("\(sample.name): \(stays)") }
            }
        }
        check("every printer in the catalog can be chosen for, setting by setting", wrong.isEmpty && count > 50, "\(count): \(wrong.prefix(8))")
        check("and leaves nothing behind for the next one", left.isEmpty, "\(left.prefix(8))")
    }

    // MARK: Many cards

    /// How many cards the check of memory prints. One page kept from each would take five times the room it allows.
    private static let manyCards = 120

    /// Many cards take no more room than a few.
    private static func checkMemory() async {
        use(CardPrintSamples.printer())
        let run = BadgeRun(design: PrintBench.design(people: manyCards), assets: AssetStore()), document = BadgeDocument(design: run.design)
        let operation = document.makeBadgePrintOperation(run, sides: .front)
        operation.showsPrintPanel = false
        guard let view = operation.view as? BadgePrintView, PrintRehearsal.allows(operation) else { return check("\(manyCards) cards are ready to print", false) }
        let watch = MemoryWatch(), start = Date(), isDone = operation.run(), took = Date().timeIntervalSince(start), samples = watch.stop()
        check("\(manyCards) cards print", isDone && PrintedPDF()?.count == manyCards && view.pictureCount == manyCards, "\(view.pictureCount)")
        // The first sixth is long enough for everything that's kept to be there.
        let early = samples.prefix(max(samples.count / 6, 1)).max() ?? 0, most = samples.max() ?? 0, grown = Double(most - early) / 1_048_576
        check("and take no more memory than the first of them", samples.count > 20 && grown < 60, String(format: "%.0f MB more, %d looks", grown, samples.count))
        print(String(format: "DTPrintCheck: %d cards in %.1f s, %.0f MB at most, %.0f MB more than the first of them took", manyCards, took, Double(most) / 1_048_576, grown))
    }

    fileprivate static func subviews(of view: NSView) -> [NSView] { [view] + view.subviews.flatMap(subviews) }
}

/// Looks at how much memory the app has, over and over, while the main thread is busy.
private nonisolated final class MemoryWatch: @unchecked Sendable {
    private let lock = NSLock(), timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
    private var samples: [Int] = []

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.look() }
        timer.resume()
    }

    private func look() {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        if result == KERN_SUCCESS { lock.withLock { samples.append(Int(info.phys_footprint)) } }
    }

    func stop() -> [Int] {
        timer.cancel()
        return lock.withLock { samples }
    }
}
#endif
