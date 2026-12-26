#if DEBUG
import AppKit
import DogTagsKit

/// `-DTDirectDemo all` pictures every state of Print Directly's sheets with invented printers and people, and Printer Doctor with such a
/// printer, in light and dark at a usual window size and in light at the smallest, printing each PNG as base64 after
/// `DTPrintSnapshotData <name>.png: `. `-DTDirectDemo ready,paused` pictures only some.
enum DirectDemo {
    private enum Screen: String, CaseIterable {
        // The options.
        case ready, oneSide, attention, queue, gone, none, network, refused, testCard, adding, wrongAddress, problems
        // Magnetic stripes that could get on the wrong card.
        case stripes, stripesApart, stripesLeft, stripeRefused
        // A card that may still be inside.
        case lookInside
        // The print.
        case reaching, printing, paused, goOn, cooling, lost, silent, stalled, stopping, last, turning
        // What's said at the end.
        case doubtful, canceled, failed, unreached, inUse
        case doctor, doctorPaused, doctorUnreached, doctorBoth
        // Chips written in the printer (`DirectCheck+StationPrinter.swift`).
        case chips, chipsChosen, chipsWrong, chipsElsewhere, chipsHeldBack, chipComing, chipWriting, chipsRefused, chipsNoCard, chipsTurning
    }

    static func runIfRequested() {
        guard let names = UserDefaults.standard.string(forKey: "DTDirectDemo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                DirectCheck.prepare()
                let only = names.components(separatedBy: ","), looks = UserDefaults.standard.string(forKey: "DTDirectDemoLooks")?.components(separatedBy: ",")
                for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) {
                    for (name, isDark, size) in [("light", false, NSSize(width: 1280, height: 800)), ("dark", true, NSSize(width: 1280, height: 800)), ("small", false, NSSize(width: 820, height: 480))]
                    where looks?.contains(name) ?? true {
                        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                        await show(screen, size: size, name: "\(screen.rawValue)-\(name)")
                    }
                }
                PrintBench.end()
                UserDefaults.standard.removePersistentDomain(forName: "DTDirectCheck")
                fflush(stdout)
                exit(0)
            }
        }
    }

    private static func show(_ screen: Screen, size: NSSize, name: String) async {
        if screen.rawValue.hasPrefix("doctor") { return await showDoctor(screen, size: size, name: name) }
        if screen.rawValue.hasPrefix("chip") { return await DirectCheck.showChips(screen.rawValue, size: size, name: name) }
        let printers = switch screen {
        case .none, .network: [DirectPrinter]()
        case .oneSide, .turning: [DirectSamples.printer("Heron 1"), DirectSamples.printer("Heron 9 Fine")]
        case .queue: [DirectSamples.printer("Egret 3", .queue("Acme_Egret_3"))]
        case .refused: [DirectSamples.printer("Wren Mini")]
        case .lookInside: [DirectSamples.printer("Egret 3", called: "Front Desk Egret")]
        case .stripes, .stripesApart, .stripesLeft, .stripeRefused: [DirectCheck.realModel("evolis", "quantum")!.printer()]
        default: [DirectSamples.printer("Heron 9 Fine", called: "Front Desk Heron")]
        }
        // The usual sample, with everything on it, where the card's to be seen; and one with a stripe.
        var design = screen == .problems ? DirectSamples.badge(people: 34, spoiled: true) : SampleDesign.makeWithRecords(34)
        if screen == .oneSide { design = DirectSamples.badge(people: 34, spoiled: true) }
        let isAboutStripes = [.stripes, .stripesApart, .stripesLeft, .stripeRefused].contains(screen)
        if isAboutStripes {
            design = DirectSamples.badge(people: 34)
            design.stripe = MagneticStripe(track1: "{Number}", track2: "{Pass}")
            let pass = DataField(name: "Pass"), number = design.data.fields.first { $0.name == "Number" }!
            design.data.fields.append(pass)
            for index in design.data.records.indices { design.data.records[index].values[pass.id] = screen == .stripesLeft || screen != .stripeRefused && index % 5 == 3 || screen == .stripesApart && index.isMultiple(of: 2) ? "" : "\(5_000 + index)" }
            if screen == .stripesApart { for index in design.data.records.indices where !index.isMultiple(of: 2) { design.data.records[index].values[number.id] = "" } }
            if screen == .stripeRefused { design.data.records[2].values[number.id] = "10;03" }
            DirectStripes.forget()
            if screen == .stripesLeft { DirectStripes.note([.one, .two], sentTo: printers[0]) }
        }
        let bench = DirectCheck.Bench(design, on: printers, speaking: isAboutStripes ? DirectCheck.realModel("evolis", "quantum")?.tongue : nil), printer = bench.printer, window = bench.window.window!
        defer { bench.close() }
        window.setFrame(NSRect(x: 60, y: 60, width: size.width, height: size.height), display: true)
        DirectPrinting.pace.goingOn = [.goOn, .cooling].contains(screen) ? .milliseconds(300) : .seconds(600)
        DirectPrinting.pace.stalled = screen == .stalled ? .milliseconds(300) : .seconds(600)
        func stop(at card: Int, _ answer: String) { printer.cardCame = { if $0 == card { printer.answer = answer } } }
        switch screen {
        case .attention: printer.answer = "stopped cards,cover|Color ribbon (YMCKO)|12"
        case .queue: printer.hears = false
        case .paused: stop(at: 8, "stopped cards")
        case .goOn: stop(at: 8, "busy")
        case .cooling: stop(at: 8, "stopped hot")
        case .doubtful, .last: stop(at: screen == .last ? 34 : 9, screen == .last ? "busy" : "stopped jam")
        case .lost: printer.cardCame = { if $0 == 8 { printer.isGone = true } }
        case .silent:
            printer.isMute = true
            printer.cardCame = { if $0 == 8 { printer.pace = .seconds(30) } }
        case .stalled: printer.cardCame = { if $0 == 8 { printer.isStuck = true } }
        case .printing, .stopping: printer.cardCame = { if $0 == 8 { printer.pace = .seconds(30) } }
        case .canceled: stop(at: 8, "stopped cards")
        case .failed: printer.fails = (9, .cutOff)
        case .unreached: printer.isGone = true
        case .reaching: printer.answer = "busy"
        case .network:
            bench.finder.looksOnNetwork = true
            bench.finder.isLooking = true
        case .inUse: _ = await DirectReach.take(printers[0])
        case .lookInside: DirectReach.noteCard(in: printers[0])
        default: break
        }
        if screen == .testCard {
            PrintDirectlyFlow(testCardFor: printers[0], on: window).showOptions()
        } else {
            _ = await bench.open()
        }
        switch screen {
        case .ready, .attention, .queue, .none, .network, .refused, .testCard: break
        case .oneSide: bench.flow?.model.copies = 2
        case .gone:
            _ = await bench.says("Front Desk Heron", "Ready")
            bench.finder.printers = []
        case .adding, .wrongAddress:
            _ = await bench.press("Add by Address…")
            _ = await bench.says("Add a Printer by Its Address")
            bench.flow?.adding?.kindID = "acme/heron-9-fine"
            if screen == .wrongAddress {
                bench.flow?.adding?.address = "front desk"
                _ = await bench.press("Add")
            }
        default:
            _ = await bench.print()
            // The usual sample's people have no photos.
            if screen != .problems, screen != .stripeRefused { _ = await bench.press("Print Anyway") }
            switch screen {
            case .problems: break
            case .stripeRefused: _ = await bench.says("can’t be written by this printer")
            case .lookInside: _ = await bench.says("Look for a card in the printer.")
            case .stripes: _ = await bench.says("can’t print with the others")
            case .stripesApart: _ = await bench.says("can’t print together")
            case .stripesLeft: _ = await bench.says("I’ve Turned It Off and On")
            case .printing, .stopping, .silent: _ = await bench.says("9 of 34")
            case .paused: _ = await bench.says("out of cards")
            case .lost: _ = await bench.says("Trying to reach the printer again")
            case .stalled: _ = await bench.says(DirectProgressSheet.stalled)
            case .turning: _ = await bench.says("Turn the Cards Over")
            case .last: _ = await bench.says("Don’t Wait")
            case .goOn, .cooling: _ = await bench.says("Go On Anyway")
            case .doubtful:
                _ = await bench.says("DogTags goes on by itself")
                printer.answer = "ready"
                _ = await bench.says("Every card was sent")
            case .canceled:
                _ = await bench.says("out of cards")
                _ = await bench.press("Cancel")
                _ = await bench.says("Printing was canceled.")
            case .failed: _ = await bench.says("The print stopped at")
            case .unreached: _ = await bench.says("couldn’t reach")
            case .inUse: _ = await bench.says("already printing")
            default: break
            }
            if screen == .stopping { _ = await bench.press("Cancel") }
        }
        // Let the preview draw, and the sheet settle.
        try? await Task.sleep(for: .milliseconds(1_000))
        if bench.flow?.progress == nil { _ = await DirectCheck.wait(5) { RecordsCheck.all(NSProgressIndicator.self, in: bench.sheet?.contentView).isEmpty } }
        try? await Task.sleep(for: .milliseconds(300))
        PrintSnapshots.picture(window, name)
        if screen == .inUse { DirectReach.giveBack(printers[0]) }
        (printer.cardCame, printer.isStuck, printer.isGone, printer.pace) = (nil, false, false, .zero)
        bench.flow?.progress?.stopNow()
        if let alert = window.attachedSheet, bench.flow?.sheet?.window !== alert { window.endSheet(alert) }
        try? await Task.sleep(for: .milliseconds(150))
        DirectSamples.end()
    }

    private static func showDoctor(_ screen: Screen, size: NSSize, name: String) async {
        let match = DoctorSamples.directMatch(), usb = DirectSamples.printer("Heron 2 Duo")
        let printers = screen == .doctorBoth ? [DoctorSamples.printer("Reception Badge Printer", match: match), DoctorSamples.office()] : [DoctorSamples.office()]
        let direct = screen == .doctorBoth ? [DoctorSamples.direct(match)] : [usb, DirectSamples.printer("Heron 1", called: "Upstairs Heron", .address("192.168.1.40", port: 9100))]
        let heard: DirectHearing = switch screen {
        case .doctorPaused: .said(DirectStatus(.stopped([.noCards]), ribbon: "Color ribbon (YMCKO)", cardsLeft: 12, firmware: "1.4"))
        case .doctorUnreached: .unreached("Nothing answers there. Check that the printer is turned on and its cable is in.")
        default: .said(DirectStatus(.ready, ribbon: "Color ribbon (YMCKO)", cardsLeft: 120, firmware: "1.4"))
        }
        let model = DoctorModel(catalog: DirectSamples.catalog, actions: DoctorSamples.Notes().actions, look: { .init(host: DoctorSamples.host, printers: printers, direct: direct) }, ask: { _ in heard })
        let controller = PrinterDoctorWindowController(model: model), window = controller.window!
        let small = PrinterDoctorWindowController.smallestSize, usual = PrinterDoctorWindowController.usualSize
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 80), size: size.width < 1000 ? small : NSSize(width: usual.width, height: usual.height + 120)), display: true)
        window.orderFrontRegardless()
        await model.check()
        try? await Task.sleep(for: .milliseconds(900))
        PrintSnapshots.picture(window, name)
        window.close()
    }
}
#endif
