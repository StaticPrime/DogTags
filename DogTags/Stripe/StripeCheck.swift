#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTStripeCheck YES` checks the magnetic stripe from end to end, on badges of its own with invented people and printers: what the
/// sheet says about a track, who can write it, and the real sheet, opened by its command and typed in. It prints a line for
/// anything wrong, then `DTStripeCheck: n of m checks, passed`, and exits 1 if any failed.
///
/// `-DTStripeSnapshots YES` pictures the sheet instead, and the inspector's Print section with the layers list's marks, light and
/// dark, at the usual and the smallest window size, printing each as base64 after `DTStripeSnapshot name: `;
/// `-DTStripeOnly sheet,print` takes only some of them.
enum StripeCheck {
    private static var hasRun = false

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        let checks = defaults.bool(forKey: "DTStripeCheck"), pictures = defaults.bool(forKey: "DTStripeSnapshots")
        guard checks || pictures, !hasRun else { return }
        hasRun = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            Task {
                if checks { await run() }
                if pictures { await takeSnapshots() }
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0
    private static var failed = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTStripeCheck: FAILED \(name) \(detail())")
        }
    }

    private static func run() async {
        let sections: [(String, () async -> Void)] = [("words", checkWords), ("printers", checkPrinters), ("model", checkModel), ("sheet", checkSheet), ("many", checkMany)]
        for (name, section) in sections {
            let start = Date(), before = failed
            await section()
            print(String(format: "DTStripeCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        print("DTStripeCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    // MARK: Invented people and printers

    private static let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), ends = DataField(name: "Expires", kind: .date),
                       photo = DataField(name: "Photo", kind: .picture)

    private static func data(_ rows: [[String]] = [["Ana Silva", "000123", "2028-12-31"], ["José Costa", "E-7", "2028-12-31"], ["Bo Chen", "", "2027-01-31"]]) -> BadgeData {
        BadgeData(fields: [name, number, ends, photo], records: rows.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip([name.id, number.id, ends.id], $0))) })
    }

    private static func design(_ data: BadgeData = data(), stripe: MagneticStripe? = nil, front: [ZoneKind] = [], back: [ZoneKind]? = []) -> BadgeDesign {
        BadgeDesign(front: CardSide(layers: [Layer(name: "Name", content: .text(TextContent(string: "{Full Name}")), placement: Placement(x: 5, y: 5, width: 60, height: 9))],
                                    zones: front.map { Zone(kind: $0) }),
                    back: back.map { CardSide(zones: $0.map { Zone(kind: $0) }) }, data: data, stripe: stripe)
    }

    private static func writer(_ name: String, _ roles: [SettingRole]) -> StripeWriter? {
        StripeWriter(name: name, profile: PrinterProfile(name: name, settings: roles.map { PrinterProfile.Setting(role: $0, keyword: "Option", choices: []) }))
    }

    // MARK: What's said

    private static func checkWords() async {
        let data = data(), context = ValueContext()
        func status(_ track: StripeTrack, _ text: String, _ person: Int? = 0, everyone: Bool = false) -> StripeTrackStatus {
            let record = person.map { data.records[$0] }
            return StripeTrackStatus(track, text: text, data: data, person: record ?? data.exampleRecord(), name: record.map { data.title(of: $0) },
                                     report: everyone ? StripeReport(MagneticStripe(track1: track == .one ? text : "", track2: track == .two ? text : ""), data: data) : nil, context: context)
        }
        let good = status(.one, "{Full Name}^{ID Number}")
        check("a track shows what's on it for the person, and how much that is", good.example == "ANA SILVA^000123" && good.count == 16 && good.problems == [], "\(good)")
        check("capitals are a note, not a problem", good.notes == ["Small letters are written as capitals."] && status(.one, "{ID Number}").notes == [])
        check("an empty track says nothing", status(.two, "").problems == [] && status(.two, "").count == 0)
        let accented = status(.one, "{Full Name}", 1)
        check("an accented letter says who and why", accented.problems == ["José Costa: Track 1 takes plain letters, digits and most punctuation, not “é”. Stripes have no accented letters."], "\(accented)")
        check("letters on track 2 do too", status(.two, "{ID Number}", 1).problems == ["José Costa: Track 2 takes only digits and : < = >, not “E”."])
        check("tracks 2 and 3 take what they say they do", status(.two, "{ID Number}:<=>").problems == [] && status(.three, "{Expires|yyyyMMdd}").example == "20281231")
        check("something too long gives both lengths", status(.two, "{ID Number}\(String(repeating: "7", count: 40))").problems == ["Ana Silva: Track 2 holds 37 characters, and this is 46."])
        check("words that are the same for everyone name nobody", status(.two, "ABC").problems == ["Track 2 takes only digits and : < = >, not “A”."], "\(status(.two, "ABC").problems)")
        check("a field that isn't there is named, once", status(.one, "{Badge}").problems == ["There’s no field called “Badge”."], "\(status(.one, "{Badge}").problems)")
        check("an empty field is a problem", status(.two, "{ID Number}", 2).problems == ["Bo Chen’s ID Number is empty."])
        check("a picture can't be written", status(.one, "{Photo}").problems == ["“Photo” is a picture, so nothing is written for it."], "\(status(.one, "{Photo}").problems)")
        let all = status(.two, "{ID Number}", everyone: true)
        check("everyone else is counted, and the first named", all.problems == ["It can’t be written for 1 of 3 records. José Costa: Track 2 takes only digits and : < = >, not “E”.", "Part of it is empty for 1 of 3 records."], "\(all.problems)")
        check("the person shown isn't counted twice", status(.two, "{ID Number}", 1, everyone: true).problems.count == 2 && status(.one, "{Full Name}", 1, everyone: true).problems.count == 1)
        let nobody = status(.two, "{ID Number}={Expires|yyMM}", nil)
        check("with nobody yet, a field stands for itself and isn't called wrong", nobody.example.hasPrefix("ID Number=") && nobody.problems == [], "\(nobody)")
        check("but what's wrong for anyone is", status(.two, "A{ID Number}", nil).problems == ["Track 2 takes only digits and : < = >, not “A”."])

        let choices = StripeFields.choices(for: data)
        check("pictures aren't offered", choices.map(\.name) == ["Full Name", "ID Number", "Expires"])
        let ways = choices.last?.styles ?? []
        check("every way to put a date in goes on every track", ways.count == 6 && ways.allSatisfy { way in StripeTrack.allCases.allSatisfy { status($0, way.token).problems == [] } }, "\(ways)")
    }

    private static func checkPrinters() async {
        let all: [SettingRole] = [.track1, .track2, .track3]
        check("a printer without a stripe setting can't write one", writer("Plain", [.ribbon, .black]) == nil)
        let desk = writer("Front Desk", all)!, two = writer("Gate", [.track1, .track2])!
        func note(_ used: [StripeTrack], _ writers: [StripeWriter], looking: Bool = false) -> String { StripeWriter.note(for: used, writers: writers, isLooking: looking) }
        check("without one, the data stays in the badge", note([.two], []).contains("stays in the badge"))
        check("while looking, it says so", note([], [], looking: true) == "Looking at this Mac’s printers…")
        check("one that can is named, with what isn't known", note([.two], [desk]) == "“Front Desk” can write this as each card prints, if there’s a stripe encoder in the printer.", note([.two], [desk]))
        check("two are", note([.one], [desk, two]).hasPrefix("“Front Desk” and “Gate” can"), note([.one], [desk, two]))
        check("only those that can write all of it are", note([.one, .three], [desk, two]).hasPrefix("“Front Desk” can"))
        let ready = DoctorSamples.printer(), plugged = DoctorSamples.plugged(hasDriver: true)
        check("one that's only plugged in isn't named, whatever its driver can do", StripeWriter(name: plugged.name, profile: plugged.profile) != nil && StripeWriter.all(of: [plugged]) == []
              && StripeWriter.all(of: [plugged, ready]).map(\.name) == [ready.name], "\(StripeWriter.all(of: [plugged, ready]))")
        check("one that writes some of it says which", note([.three], [two]).hasPrefix("“Gate” can only write tracks 1 and 2."), note([.three], [two]))
    }

    // MARK: What it does to the badge

    private static func checkModel() async {
        func applied(_ design: BadgeDesign, _ change: (StripeSheetModel) -> Void) -> (design: BadgeDesign, model: StripeSheetModel) {
            let model = StripeSheetModel(design: design, shown: nil)
            change(model)
            var design = design
            model.apply(to: &design)
            return (design, model)
        }
        func zones(_ design: BadgeDesign, _ side: SideKind) -> [ZoneKind] { design[side].zones.map(\.kind) }
        let plain = design()
        let first = applied(plain) { $0[.two] = "{ID Number}" }
        check("the back is marked with a stripe to begin with", zones(first.design, .back) == [.magneticStripe] && zones(first.design, .front) == [] && first.model.actionName == "Add Magnetic Stripe")
        check("the example is the first person's", first.model.personName == "Ana Silva")
        check("nothing typed changes nothing", applied(plain) { _ in }.design == plain && applied(plain) { $0[.one] = "   " }.design == plain)
        check("it can be the front, or neither", zones(applied(plain) { $0[.two] = "1"; $0.placeSide = .front }.design, .front) == [.magneticStripe]
              && applied(plain) { $0[.two] = "1"; $0.marksPlace = false }.design.stripeZones == [])
        let single = applied(design(back: nil)) { $0[.two] = "1" }
        check("a badge with no back isn't given one", !single.design.isDoubleSided && single.design.stripeZones == [] && single.model.placeSide == .front)
        check("a stripe there already is left as it is", applied(design(front: [.magneticStripeTwoTrack])) { $0[.two] = "1" }.design.stripeZones == [.magneticStripeTwoTrack])
        let kept = design(stripe: MagneticStripe(track2: "1", coercivity: .low))
        check("turned down once, it isn't asked for again", !StripeSheetModel(design: kept, shown: nil).marksPlace)
        check("taking everything out leaves no stripe", applied(kept) { $0[.two] = "" }.design.stripe == nil && applied(kept) { $0[.two] = "" }.model.actionName == "Remove Magnetic Stripe")

        let narrow = applied(design(back: [.magneticStripeTwoTrack])) { model in
            check("two tracks are enough for two", !model.lacksThirdTrack)
            model[.three] = "1"
            check("a third track has nowhere to go on a two-track stripe", model.lacksThirdTrack)
        }
        check("which stays until it's changed", narrow.design.stripeZones == [.magneticStripeTwoTrack])
        let widened = applied(design(back: [.magneticStripeTwoTrack])) { $0[.three] = "1"; $0.markThreeTracks() }
        check("Mark Three Tracks changes it", widened.design.stripeZones == [.magneticStripe] && !widened.model.lacksThirdTrack)

        let samples = applied(kept) { model in
            guard let sample = model.samples.last else { return }
            model.start(with: sample)
        }
        check("a starting point fills the tracks in and leaves the cards' strength", samples.design.stripe?.coercivity == .low && samples.design.stripe?.track2 != "1" && !samples.model.samples.isEmpty,
              "\(samples.model.samples.map(\.title))")
        check("pasting a book is cut short", { let model = StripeSheetModel(design: plain, shown: nil); model[.one] = String(repeating: "A", count: 100_000); return model[.one].count == StripeSheetModel.longest }())
    }

    // MARK: The sheet

    private static func views<View: NSView>(_ type: View.Type, in view: NSView?) -> [View] {
        guard let view else { return [] }
        return ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    /// The sheet's text fields, from the top down.
    private static func trackFields(in sheet: NSWindow?) -> [NSTextField] {
        views(NSTextField.self, in: sheet?.contentView).filter(\.isEditable).sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }

    private static func checkSheet() async {
        let bench = FieldsCheck.Bench(design()), window = bench.window.window!, controller = bench.controller
        defer { bench.end() }
        let before = bench.design, edit = bench.item(#selector(BadgeCommands.dtEditStripe(_:)))
        bench.undo.removeAllActions()
        check("the command is in the Card menu, and ready", NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.action == edit.action } == true } == true && bench.window.validateMenuItem(edit))
        controller.showRecord(controller.data.records[0].id)
        NSApp.sendAction(edit.action!, to: bench.window, from: edit)
        guard await FieldsCheck.wait(until: { window.attachedSheet != nil && trackFields(in: window.attachedSheet).count == 3 }), let sheet = window.attachedSheet else {
            return check("Magnetic Stripe opens its sheet with three tracks", false, "\(trackFields(in: window.attachedSheet).count) fields; is the screen locked?")
        }
        check("Magnetic Stripe opens its sheet with three tracks", true)
        check("the command waits while it's up", !bench.window.validateMenuItem(edit))
        check("the sheet is inside the window", sheet.frame.width <= window.minSize.width && sheet.frame.height <= window.frame.height, "\(sheet.frame) in \(window.frame)")
        check("nothing in it is kept for the next launch", !sheet.isRestorable)

        /// Types in a track's field, as the keyboard does.
        func type(_ text: String, in sheet: NSWindow, track: StripeTrack) async -> NSTextView? {
            let fields = trackFields(in: sheet)
            guard fields.count == 3 else { return nil }
            sheet.makeFirstResponder(fields[track.rawValue - 1])
            try? await Task.sleep(for: .milliseconds(150))
            guard let editor = fields[track.rawValue - 1].currentEditor() as? NSTextView else { return nil }
            editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            try? await Task.sleep(for: .milliseconds(150))
            return editor
        }
        _ = await type("{ID Number}", in: sheet, track: .two)
        FieldsCheck.press("\u{1B}", 53, in: sheet)
        check("Escape closes it", await FieldsCheck.wait { window.attachedSheet == nil })
        check("and changes nothing", bench.design == before && !bench.undo.canUndo)

        bench.window.dtEditStripe(nil)
        await FieldsCheck.wait { trackFields(in: window.attachedSheet).count == 3 }
        check("a badge without a stripe has none to remove", ControlDriver.control("Done", in: window.attachedSheet?.contentView) != nil && ControlDriver.control("Remove Stripe Data", in: window.attachedSheet?.contentView) == nil,
              ControlDriver.outline(of: window.attachedSheet?.contentView))
        guard let sheet = window.attachedSheet, let editor = await type("ID--X", in: sheet, track: .one) else { return check("a track can be typed in", false) }
        check("a track can be typed in, and hyphens stay hyphens", editor.string == "ID--X", editor.string)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        check("a field goes in at the insertion point", FieldTyping.insert("{ID Number}", in: sheet) && editor.string == "ID-{ID Number}-X", editor.string)
        _ = await type("{ID Number}={Expires|yyyyMMdd}", in: sheet, track: .two)
        let shown = views(NSTextField.self, in: sheet.contentView).map(\.stringValue)
        check("the text fields hold the fields, not the person's", !shown.contains { $0.contains("000123") }, "\(shown)")
        // As long as anyone takes to reach for Return.
        try? await Task.sleep(for: .milliseconds(200))
        FieldsCheck.post("\r", 36, in: sheet)
        check("Return finishes", await FieldsCheck.wait { window.attachedSheet == nil })
        await FieldsCheck.endEvent()
        check("the badge has the stripe, with its fields", bench.design.stripe == MagneticStripe(track1: "ID-{ID Number}-X", track2: "{ID Number}={Expires|yyyyMMdd}"), "\(String(describing: bench.design.stripe))")
        check("and the person's comes from merging", controller.shownDesign.stripe?.track2 == "000123=20281231")
        check("the back is marked", bench.design.stripeZones == [.magneticStripe] && bench.design.back?.zones.map(\.kind) == [.magneticStripe])
        check("in one undo step", bench.undo.undoActionName == "Add Magnetic Stripe")
        bench.undo.undo()
        check("which undo takes back whole", bench.design == before && !bench.undo.canUndo)
        bench.undo.redo()
        await FieldsCheck.endEvent()

        let after = bench.design
        bench.window.dtEditStripe(nil)
        await FieldsCheck.wait { trackFields(in: window.attachedSheet).count == 3 }
        check("opened again, it has what was kept", trackFields(in: window.attachedSheet).map(\.stringValue) == ["ID-{ID Number}-X", "{ID Number}={Expires|yyyyMMdd}", ""])
        if let sheet = window.attachedSheet { FieldsCheck.post("\r", 36, in: sheet) }
        check("Done closes it", await FieldsCheck.wait(5) { window.attachedSheet == nil })
        await FieldsCheck.endEvent()
        check("and with nothing changed changes nothing", bench.design == after)

        bench.window.dtEditStripe(nil)
        await FieldsCheck.wait(3) { ControlDriver.control("Remove Stripe Data", in: window.attachedSheet?.contentView) != nil }
        let content = window.attachedSheet?.contentView
        if let start = ControlDriver.control("Start With", in: content) {
            let offered = await ControlDriver.choose(["ID Number on Track 2"], from: start)
            check("Start With offers the badge's own fields", offered == controller.data.stripeSampleTitles, "\(String(describing: offered))")
            check("and fills the tracks in", trackFields(in: window.attachedSheet).map(\.stringValue) == ["", "{ID Number}", ""] || controller.data.stripeSampleTitles.first != "ID Number on Track 2",
                  "\(trackFields(in: window.attachedSheet).map(\.stringValue))")
        } else { check("Start With offers the badge's own fields", false, ControlDriver.outline(of: content)) }
        if let last = ControlDriver.control("Insert Field on Track 3", in: content) {
            _ = await ControlDriver.choose(["Expires", "Year, Month ("], from: last)
            check("Insert Field puts one on its own track", trackFields(in: window.attachedSheet).last?.stringValue == "{Expires|yyMM}", trackFields(in: window.attachedSheet).last?.stringValue ?? "")
        } else { check("Insert Field puts one on its own track", false, ControlDriver.outline(of: content)) }
        if let remove = ControlDriver.control("Remove Stripe Data", in: content) {
            remove.press()
        } else {
            check("a badge with a stripe offers Remove", false, ControlDriver.outline(of: content))
            if let sheet = window.attachedSheet { FieldsCheck.press("\u{1B}", 53, in: sheet) }
        }
        await FieldsCheck.wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        check("Remove takes the data and leaves the place", bench.design.stripe == nil && bench.design.stripeZones == [.magneticStripe] && bench.undo.undoActionName == "Remove Magnetic Stripe")
        bench.undo.undo()
        check("in one undo step", bench.design == after)
        controller.showRecord(nil)
    }

    private static func checkMany() async {
        let design = SampleDesign.makeWithRecords(5_000), model = StripeSheetModel(design: design, shown: nil)
        let stripe = MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}")
        let start = Date(), check = Task { await model.check(stripe) }
        var longest = 0.0, last = Date()
        while model.report == nil, Date().timeIntervalSince(start) < 30 {
            try? await Task.sleep(for: .milliseconds(5))
            longest = max(longest, Date().timeIntervalSince(last))
            last = Date()
        }
        await check.value
        Self.check("5,000 people are looked at without holding the sheet up", model.report?.count == 5_000 && longest < 0.5, String(format: "%.2f s", longest))
        print(String(format: "DTStripeCheck: 5,000 people %.2f s in the background", Date().timeIntervalSince(start) - 0.25))
    }

    // MARK: Snapshots

    private static func takeSnapshots() async {
        let only = UserDefaults.standard.string(forKey: "DTStripeOnly")?.components(separatedBy: ",")
        func wants(_ title: String) -> Bool { only?.contains(title) ?? true }
        let desk = [writer("Front Desk", [.track1, .track2, .track3])!]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            NSApp.activate()
            let bench = FieldsCheck.Bench(design()), window = bench.window.window!
            func shoot(_ title: String, _ design: BadgeDesign, person: Int? = 0, writers: [StripeWriter] = [], whole: Bool = false, scrolled: Bool = false,
                       _ prepare: (StripeSheetModel) -> Void = { _ in }) async {
                guard wants(title) else { return }
                let model = StripeSheetModel(design: design, shown: person.flatMap { design.data.records.indices.contains($0) ? design.data.records[$0] : nil })
                prepare(model)
                let sheet = StripeSheet.present(on: window, model: model, writers: writers) { _ in }
                try? await Task.sleep(for: .milliseconds(1_000))
                if scrolled, let scroll = InspectorDebugOptions.scrollViews(in: sheet.window.contentView!).max(by: { $0.frame.height < $1.frame.height }) {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: max((scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height, 0)))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .milliseconds(200))
                }
                snapshot(whole ? window : sheet.window, name: "\(title)-\(suffix)")
                if whole { snapshot(sheet.window, name: "\(title)-sheet-\(suffix)") }
                sheet.close()
                await FieldsCheck.wait { window.attachedSheet == nil }
            }
            let good = MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}={Expires|yyyyMMdd}")
            await shoot("sheet", design())
            await shoot("filled", design(stripe: good, back: [.magneticStripe]), writers: desk)
            await shoot("problems", design(stripe: MagneticStripe(track1: "{Full Name}", track2: "{ID Number}", track3: "{ID Number}77"), back: [.magneticStripeTwoTrack]), person: 1)
            await shoot("nobody", design(BadgeData(fields: [name, number, ends]), stripe: good, back: nil), person: nil)
            window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
            await shoot("smallest", design(), writers: desk, whole: true)
            await shoot("smallest-problems", design(stripe: MagneticStripe(track1: "{Full Name}", track2: "{ID Number}", track3: "{ID Number}77"), back: [.magneticStripeTwoTrack]), person: 1, scrolled: true)
            bench.end()
            if wants("print") { await shootPrinting(suffix) }
        }
        print("DTStripeSnapshots: done")
    }

    /// The inspector's Print section and the marks in the layers list, for several selections.
    private static func shootPrinting(_ suffix: String) async {
        var design = SampleDesign.makeWithRecords(20)
        for (index, channel) in [PrintChannel.resinBlack, .uv, .overlayMask, .metallic, .previewOnly].enumerated() where design.front.layers.indices.contains(index + 1) {
            design.front.layers[index + 1].channel = channel
            design.front.layers[index + 1].fallback = channel == .metallic ? .printInColor : .leaveOut
        }
        let ids = design.front.layers.map(\.id)
        let grouped = design.front.groupLayers([ids[0], ids[1]])
        if let grouped { design.front.updateLayer(id: grouped) { $0.channel = .uv } }
        let bench = FieldsCheck.Bench(design), window = bench.window.window!
        defer { bench.end() }
        let selections: [(String, [LayerID])] = [("resin", [ids[1]]), ("uv", [ids[2]]), ("mixed", [ids[2], ids[4]]), ("group", grouped.map { [$0] } ?? []), ("in-group", [ids[0]])]
        for (title, selection) in selections {
            for (size, frame) in [("", NSSize(width: 1180, height: 800)), ("-smallest", window.minSize)] where size.isEmpty || title == "mixed" {
                window.setFrame(NSRect(origin: window.frame.origin, size: frame), display: true)
                bench.controller.select(selection)
                try? await Task.sleep(for: .milliseconds(700))
                let scrolls = InspectorDebugOptions.scrollViews(in: bench.window.inspectorItem.viewController.view)
                if let scroll = scrolls.max(by: { $0.frame.height < $1.frame.height }), let end = scroll.documentView?.frame.height {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: max(end - scroll.contentView.bounds.height, 0)))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                try? await Task.sleep(for: .milliseconds(300))
                snapshot(window, name: "print-\(title)\(size)-\(suffix)")
            }
        }
    }

    /// A PNG of one window as the window server draws it, or failing that, as its views draw themselves. (The window list
    /// function is deprecated, but a debug build may still use it; it's looked up at run time.)
    private static func snapshot(_ window: NSWindow, name: String) {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        var png: Data?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Create.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 4)?.takeRetainedValue() {
            png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        } else if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            print("DTStripeSnapshots: \(name) was drawn by the window's views")
            view.cacheDisplay(in: view.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        print("DTStripeSnapshot \(name): \(png?.base64EncodedString() ?? "")")
    }
}

private extension BadgeData {
    var stripeSampleTitles: [String] { StripeSamples.samples(for: self).map(\.title) }
}
#endif
