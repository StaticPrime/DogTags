#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` about the other places that know of such printers: Printer Doctor and its test card, the previews, the
// inspector and the Magnetic Stripe sheet; and the drivers themselves, as far as they're there.

extension DirectCheck {
    // MARK: Printer Doctor

    static func checkDoctor() async {
        let bench = Bench(DirectSamples.badge(people: 2)), finder = bench.finder, registry = PrinterRegistry.shared
        // As the menu opens it, so this Mac's own printers are read too. Nothing is said of them here, and nothing that's theirs is pressed.
        check("doctor: the menu opens it", NSApp.sendAction(#selector(BadgeCommands.showPrinterDoctor(_:)), to: NSApp.delegate, from: nil))
        guard let doctor = PrinterDoctorWindowController.shared, let window = doctor.window else { return check("doctor: is there", false) }
        func said() -> DoctorPrinter? { doctor.model.printers.first { $0.direct?.id == finder.printers.first?.id } }
        func words() -> String { PrintBench.words(in: window) }
        check("doctor: it's in the list, though macOS doesn't have it", await wait(20) { said()?.status.words == "Ready" } && said()?.group == .cards && said()?.report.queue == nil, "\(String(describing: said()?.status))")
        check("doctor: it looks for such printers as long as it's open", finder.lookers == 1)
        doctor.model.choice = said().map { .printer($0.id) }
        check("doctor: that nothing's needed", await wait { words().contains("DogTags prints to it by itself, with nothing to install.") }, "\(said()?.findings.map(\.id) ?? [])")
        check("doctor: that nobody has tried it", words().contains("DogTags’ own driver for the Heron 2 Duo hasn’t been tried on a real one yet. Print one card and look at it before a batch."))
        check("doctor: that it's ready", words().contains("The printer answers, and says nothing is wrong."))

        // It follows the printer.
        bench.printer.answer = "stopped cards|Color ribbon (YMCKO)|4"
        await doctor.model.check()
        check("doctor: what it says is wrong", said()?.status.words == "Out of cards" && said()?.has("ribbon.low") == true, "\(said()?.findings.map(\.id) ?? [])")
        bench.printer.isGone = true
        await doctor.model.check()
        check("doctor: that it isn't reached", said()?.status.words == "Not reached" && said()?.findings.first?.detail == "Nothing answers there. Check that the printer is turned on and its cable is in.", "\(said()?.findings ?? [])")
        (bench.printer.isGone, bench.printer.answer) = (false, "ready")
        _ = await DirectReach.take(finder.printers[0])
        let asked = bench.printer.questions
        await doctor.model.check()
        check("doctor: a printer that's printing isn't asked", said()?.status.words == "Busy" && bench.printer.questions == asked, said()?.status.words ?? "nil")
        DirectReach.giveBack(finder.printers[0])
        await doctor.model.check()
        check("doctor: and is once it's done", said()?.status.words == "Ready")

        // Print Directly beside it, on the badge that's open.
        finder.printers.append(DirectSamples.printer("Heron 1"))
        check("doctor: another turns up by itself", await wait { doctor.model.printers.contains { $0.direct?.name == "Acme Heron 1" && $0.status.words == "Ready" } }, "\(doctor.model.printers.count)")
        doctor.model.choice = doctor.model.printers.first { $0.direct?.name == "Acme Heron 1" }.map { .printer($0.id) }
        check("doctor: Print Directly opens on the badge, with that printer", await all(wait { words().contains("the Heron 1 hasn’t") }, PrintBench.press("Print Directly…", in: window), bench.says("Badges", "the Heron 1 hasn’t"), bench.flow?.model.printer?.name == "Acme Heron 1"), bench.words)
        check("doctor: and it closes", await all(bench.press("Cancel"), wait { bench.sheet == nil }))

        // Its choices are the ones Print Directly keeps.
        let queue = PrintDirectlyModel.queue(of: finder.printers[1])
        registry.choose(PrinterChoices([.ribbon: "k"]), forQueue: queue)
        check("doctor: goes by what was chosen there", doctor.model.shown?.choices[.ribbon] == "k")
        registry.choose(PrinterChoices(), forQueue: queue)

        // Nothing of whose it is goes in the report.
        finder.printers = [DirectSamples.printer("Heron 2 Duo", called: "Ana Silva’s Heron", .address("badge-room.example.com", port: 9100))]
        await doctor.model.check()
        let report = DoctorReport(printers: doctor.model.printers.filter { $0.direct != nil }, host: doctor.model.host, names: ["anasilva"]).text
        check("doctor: the report has it", report.contains("Acme Heron 2 Duo (card printer)") && report.contains("Print Directly: DogTags’ own driver, over the network") && report.contains("[direct.able]"), report)
        check("doctor: and nothing private", !["Silva", "badge-room", "example.com"].contains(where: report.contains), report)
        window.close()
        check("doctor: it stops looking when it closes", await wait { finder.lookers == 0 }, "\(finder.lookers)")

        // From the sheet, when there's no printer.
        finder.printers = []
        check("doctor: opens from the sheet", await all(bench.open(), bench.press("Open Printer Doctor"), wait { window.isVisible && bench.sheet == nil }, finder.lookers == 1), "\(finder.lookers)")
        window.close()
        bench.close()

        // One macOS has too, found in two ways, is one printer; two of a kind are two.
        let match = DoctorSamples.directMatch(), usb = DoctorSamples.direct(match), queued = DoctorSamples.direct(match, .queue("Acme_Badger_5"))
        func list(_ printers: [PrinterRegistry.Printer], _ direct: [DirectPrinter]) -> [String] {
            let ways = DoctorPrinter.ways(to: printers, among: direct)
            return printers.indices.map { ways.found[$0].map { DirectWords.way($0.way) } ?? "none" } + ways.others.map { "only \(DirectWords.way($0.way))" }
        }
        let known = DoctorSamples.printer(match: match), plugged = DoctorSamples.plugged(match: match)
        check("one printer, two ways: the one it answers by", list([known], [queued, usb]) == ["USB"], "\(list([known], [queued, usb]))")
        check("only through macOS", list([known], [queued]) == ["through macOS"])
        check("plugged in, not added", list([plugged], [usb]) == ["USB"])
        check("beside one of a kind that's added, it's the one that's plugged in", list([known, plugged], [usb]) == ["none", "USB"] && list([known, plugged], [usb, usb]) == ["USB", "USB"], "\(list([known, plugged], [usb]))")
        check("another on the network is another", list([known], [DoctorSamples.direct(match, .address("10.0.0.9", port: 9100))]) == ["none", "only 10.0.0.9"], "\(list([known], [DoctorSamples.direct(match, .address("10.0.0.9", port: 9100))]))")
        check("an office printer isn't it", list([DoctorSamples.office()], [usb]) == ["none", "only USB"])
    }

    // MARK: The test card

    static func checkTestCard() async {
        let bench = Bench(DirectSamples.badge(people: 2)), printer = bench.finder.printers[0]
        guard let window = bench.window.window else { return }
        DoctorActions().printTestCardDirectly(printer, window)
        check("test card: its options", await bench.says("Print Test Card Directly", "Copies", "Ribbon") && !bench.words.contains("Badges") && bench.flow?.model.isTestCard == true, bench.words)
        let before = bench.flow?.model.run.design
        bench.flow?.model.card.choose("k", for: .ribbon)
        check("test card: says how it's printed", await wait { bench.flow?.model.run.design != before })
        check("test card: prints", await all(bench.print(), bench.isOver(), bench.printer.jobCount == 1), bench.words)
        check("test card: with what was chosen, and no stripe", bench.printer.jobs.first?.commands.contains("ribbon=k") == true && bench.printer.jobs.first?.tracks.isEmpty == true, "\(bench.printer.jobs.first?.commands ?? [])")
        check("test card: it's nobody's badge", bench.history.isEmpty)
        bench.printer.fails = (2, .cutOff)
        DoctorActions().printTestCardDirectly(printer, window)
        check("test card: says when it doesn't", await all(bench.says("Copies"), bench.print(), bench.says("The test card couldn’t be printed.", "stopped listening")), bench.words)
        check("test card: it's over", await all(bench.press("OK"), bench.isOver()))
        bench.close()
    }

    // MARK: The previews and the inspector

    static func checkPreviews() async {
        let bench = Bench(DirectSamples.badge(people: 2), on: [DirectSamples.printer("Heron 9 Fine")]), registry = PrinterRegistry.shared
        guard let direct = registry.previewPrinters.last else { return check("previews: the printer is there", false) }
        check("previews: it's named for what it's for", direct.name == "Acme Heron 9 Fine (Print Directly)" && direct.id == PrintDirectlyModel.queue(of: bench.finder.printers[0]), direct.name)
        let preview = PreviewPrinter(queue: direct.id, profile: direct.profile), plan = preview.plan(for: [.front, .back])
        check("previews: the clear coat has a picture of its own", PreviewPrinter.panels(of: plan, on: .front) == [.color, .resinBlack, .overlay] && plan.shaped(on: .front) == [.overlay], "\(PreviewPrinter.panels(of: plan, on: .front))")
        let notes = preview.notes(unready: nil)
        check("previews: that it's untried", notes.contains { $0.hasPrefix("DogTags’ own driver for the Heron 9 Fine hasn’t been tried") } && !notes.contains { $0.contains("picks what prints in resin black") }, "\(notes)")

        // Preview as Printed on the canvas is the simulator's picture of the same plan.
        let canvas = CanvasInteractionCheck(canvas: bench.window.canvas)
        // The lines that help with a design aren't in the simulator's picture.
        bench.window.state.overlays = CanvasOverlayOptions(showsRulers: true, showsGuides: false, snapsToGuides: true, showsSafeArea: false, showsBleed: false, showsZones: false)
        await canvas.pause(0.3)
        canvas.preview.source = PreviewSamples([direct])
        canvas.controller.showRecord(bench.document.design.data.records[0].id)
        bench.window.canvasController.setPreviewOn(true)
        for panel in [nil, Panel.overlay] {
            canvas.preview.show(panel)
            await canvas.settle()
            let shown = canvas.look(), wanted = canvas.simulated(plan, panel: panel)
            let difference = shown.flatMap { shown in wanted.map { shown.difference(from: $0) } } ?? 255
            check("previews: the canvas shows \(panel?.title ?? "the whole card") as it prints directly", difference < 0.5, String(format: "%.2f", difference))
        }
        bench.window.canvasController.setPreviewOn(false)
        bench.close()

        // A Magicard's own watermark, and where it leaves the clear coat out.
        if let real = realModel("magicard", "enduro") {
            func shown(_ values: [SettingRole: String]) -> PreviewPrinter { PreviewPrinter(queue: "one", profile: real.profile, choices: PrinterChoices(values)) }
            func says(_ values: [SettingRole: String]) -> Bool { shown(values).notes(unready: nil).contains { $0.contains("watermark") } }
            check("previews: the watermark is spoken of when there is one", says([.watermark: "globe"]) && !says([.watermark: "globe", .frontCoat: "none", .backColors: "black"]) && !says([.watermark: "globe", .ribbon: "black"]) && !says([:]))
            let design = BadgeDesign.blank(), places = ["stripe", "wide-stripe"].map { shown([.frontCoat: $0]).barePlaces(on: .front, of: design)?.first }
            check("previews: a wide stripe isn't a narrow one", places[0].map { abs($0.height - 14.5) < 0.2 } == true && places[1].map { abs($0.height - 17.9) < 0.2 } == true, "\(places)")
        }

        // What still said that nothing can print a clear coat.
        check("makers: only for what their printers take", DirectPanels.makers(in: DirectSamples.catalog) == [.overlay: ["Acme"]], "\(DirectPanels.makers(in: DirectSamples.catalog))")
        let mark = Layer(name: "Mark", content: .shape(ShapeContent(kind: .ellipse, fill: .solid(.black))), placement: Placement(x: 5, y: 5, width: 9, height: 9), channel: .overlayMask)
        var glow = mark
        (glow.name, glow.channel) = ("Glow", .uv)
        let can = "Print Directly can, on Acme printers when the ribbon has a clear coat."
        func said(_ layers: [Layer], _ makers: [String]) -> [String] { InspectorPrinting.notes(for: layers, in: layers.map { _ in .color }) { $0 == .overlayMask ? makers : [] } }
        check("inspector: a clear coat layer can be printed", said([mark], ["Acme"]).contains(can) && said([mark], ["Acme"]).contains { $0.contains("so with one it’s left out") }, "\(said([mark], ["Acme"]))")
        check("inspector: and not where no printer takes it", !said([mark], []).contains { $0.contains("Print Directly") } && said([mark], []).contains { $0.contains("left out of every print") })
        check("inspector: nor a UV one", !said([glow], ["Acme"]).contains { $0.contains("Print Directly") } && !said([glow, mark], ["Acme"]).contains { $0.contains("Print Directly") })
        var side = CardSide(layers: [mark])
        check("tilting: says so too", LitLayers(side).sentence(for: .tilted, coats: ["Acme"]).hasSuffix("Print Directly can print the clear coat ones on Acme printers.") && !LitLayers(side).sentence(for: .tilted, coats: []).contains("Print Directly"))
        side.layers = [glow]
        check("the black light: not for UV", !LitLayers(side).sentence(for: .blackLight, coats: ["Acme"]).contains("Print Directly"))

        // The Magnetic Stripe sheet.
        let writers = StripeWriter.all(of: [DoctorSamples.plugged(match: DoctorSamples.directMatch()), DoctorSamples.plugged()])
        check("stripe: one that's only plugged in writes it with Print Directly", writers.count == 1 && writers[0].isDirect && writers[0].tracks == StripeTrack.allCases, "\(writers)")
        check("stripe: one with its maker's driver as before", StripeWriter.all(of: [DoctorSamples.printer(match: DoctorSamples.directMatch())]).map(\.isDirect) == [false])

        // What's asked for and can't be had is said in the sheet.
        var design = DirectSamples.badge(people: 1)
        design.front.layers.append(glow)
        let run = BadgeRun(design: design, assets: AssetStore())
        func advice(_ name: String) -> [String] {
            let model = PrintDirectlyModel(run: run, printer: DirectSamples.printer(name), finder: HeronFinder([DirectSamples.printer(name)]))
            model.open()
            defer { model.close() }
            model.card.choose("ymcko", for: .ribbon)
            return model.card.advice
        }
        let shaped = advice("Heron 2 Duo"), whole = advice("Egret 3")
        check("advice: a clear coat layer is left to a printer that takes it", shaped.contains { $0.contains("The clear coat goes only where “Mark” marks it.") } && !shaped.contains { $0.contains("“Mark” is for") }, "\(shaped)")
        check("advice: and said to be left out by one that doesn't", whole.contains { $0.contains("“Mark” is for") }, "\(whole)")
        check("advice: UV is left out by both", shaped.contains { $0.contains("“Glow” is for a UV panel") } && whole.contains { $0.contains("“Glow” is for a UV panel") }, "\(shaped) \(whole)")
    }

    // MARK: DogTags' own drivers

    /// A few cards by each driver there is, for every printer in the catalog that's printed to directly, read back by the reader of its
    /// language. Drivers that aren't there yet are only named.
    static func checkDrivers() async {
        let design = DirectSamples.badge(people: 2), run = BadgeRun(design: design, assets: AssetStore())
        var made = 0, missing: Set<String> = []
        for kind in PrinterCatalog.standard.direct {
            for model in kind.models {
                let name = kind.maker.title(of: model)
                guard let profile = PrinterProfile.direct(model, of: kind.maker), let language = profile.match?.driver?.language, let driver = profile.directDriver else {
                    check("\(name): has a driver", false)
                    continue
                }
                check("\(name): nobody has tried it", profile.untried != nil)
                guard let raster = try? driver.raster(for: design.size), raster.width > 0 else {
                    missing.insert(kind.maker.name)
                    continue
                }
                check("\(name): fits a card", abs(Double(raster.width) - design.size.width / Units.millimetersPerInch * model.dotsPerInch) < model.dotsPerInch / 4, "\(raster.width) dots")
                let sides = model.sides > 1 ? SideKind.allCases : [.front]
                for ribbon in profile.setting(.ribbon)?.choices.map(\.id) ?? [""] {
                    let choices = ribbon.isEmpty ? PrinterChoices() : PrinterChoices([.ribbon: ribbon])
                    do {
                        let maker = try DirectCardMaker(run: run, profile: profile, driver: driver, choices: choices, tracks: model.direct?.writesStripe == true ? StripeTrack.allCases : [])
                        let job = try await maker.made(for: design.data.records[1], sides: sides)
                        guard let (reading, length) = JobReading.read(job, as: language) else {
                            check("\(name), \(ribbon): can be read back", false, "\(job.count) bytes")
                            continue
                        }
                        made += 1
                        check("\(name), \(ribbon): reads back whole", reading.problems.isEmpty && length == job.count, "\(reading.problems), \(length) of \(job.count)")
                        check("\(name), \(ribbon): one copy", reading.copies == 1)
                        check("\(name), \(ribbon): the stripe", model.direct?.writesStripe == true ? reading.tracks[.one]?.uppercased() == "CARD 0002" && reading.tracks[.two] == "0002" : reading.tracks.isEmpty)
                        check("\(name), \(ribbon): the same twice", try await maker.made(for: design.data.records[1], sides: sides) == job)
                        check("\(name), \(ribbon): something prints", reading.sides.contains { $0.picture() != nil })
                    } catch {
                        check("\(name), \(ribbon): makes a card", false, "\(error)")
                    }
                }
            }
        }
        if !missing.isEmpty || made == 0 { print("DTDirectCheck: drivers still to come: \(missing.isEmpty ? "all" : missing.sorted().joined(separator: ", "))") }
        print("DTDirectCheck: \(made) cards read back from DogTags' own drivers")
    }
}
#endif
