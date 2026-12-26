#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` that prints for real, all but the printer: from the menu, through DogTags' own drivers and a real connection,
// to virtual printers of both languages on this Mac's own ports. What they print is held against what's drawn for each person, and so is
// what the history says, whatever goes wrong on the way.
//
// The app may not open a port, so `Tools/check-direct.sh` does, and says which with `-DTDirectPort`. Without that, this part is left out.

extension DirectCheck {
    static func checkWire() async {
        let port = UserDefaults.standard.integer(forKey: "DTDirectPort")
        guard port > 0, port < Int(UInt16.max) else { return print("DTDirectCheck: wire was left out: Tools/check-direct.sh opens the ports for it") }
        // Nothing stands in for the printers, the ways to them or the drivers. A copy with a `-DT` flag looks for no real printer, and reaches
        // nothing but this Mac.
        let finder = DirectPrinters(store: UserDefaults(suiteName: "DTDirectCheck"), usb: nil, network: nil, queues: nil)
        (DirectReach.standIn, DirectReach.catalogStandIn, DirectReach.driverStandIn, DirectPrinters.standIn) = (finder, nil, nil, nil)
        DirectStripes.forget()
        DirectReach.forgetCards()
        let printer = RelayedPrinter(.evolis, port: UInt16(port) + 1)
        defer {
            printer.end()
            DirectStripes.forget()
        }

        await checkAddress(finder, "127.0.0.1:\(port)", printer)
        for (maker, id) in [("evolis", "quantum"), ("magicard", "enduro")] {
            guard var real = realModel(maker, id) else { continue }
            // This one's head is where heads usually are.
            real.shift = 0
            printer.turnOff(on: real.tongue.language)
            printer.forget()
            guard let added = try? finder.add(address: "127.0.0.1:\(port)", model: real.model, of: real.maker) else {
                check("\(id): is added", false)
                continue
            }
            check("\(id): it's the only one there", finder.printers == [added])
            await checkWiredBatches(real, finder, printer)
            await checkWiredTrouble(real, finder, printer)
        }
        if let real = realModel("evolis", "quantum") {
            printer.turnOff(on: .evolis)
            _ = try? finder.add(address: "127.0.0.1:\(port)", model: real.model, of: real.maker)
            await checkWiredTracks(finder, printer)
        }
    }

    /// The way somebody would add one: File ▸ Print Directly…, then Add by Address….
    private static func checkAddress(_ finder: DirectPrinters, _ address: String, _ printer: RelayedPrinter) async {
        let desk = Desk(DirectSamples.badge(people: 2), finding: finder)
        check("by address: with no printer, it says what to do", await all(desk.open(), desk.says("No Printer Found")), desk.words)
        check("by address: Add by Address… is there", await all(desk.press("Add by Address…"), desk.says("Add a Printer by Its Address")), desk.words)
        desk.flow?.adding?.kindID = "evolis/quantum"
        desk.flow?.adding?.address = address
        check("by address: it's added, and says how it is", await all(desk.press("Add"), desk.says("Quantum", "Ready", "enough for about 100 cards")), desk.words)
        check("by address: asked over the wire", printer.questions > 0 && finder.printers.count == 1)
        check("by address: and closed again", await all(desk.press("Cancel"), desk.isOver()))
        desk.close()
    }

    /// Whose cards they are, by the number on their stripes, counting from 0; -1 for one whose tracks aren't one person's.
    private static func people(_ jobs: [JobReading]) -> [Int] {
        jobs.map { job in
            guard let text = job.tracks[.two], let number = Int(text), job.tracks[.one]?.uppercased() == "CARD \(text)" else { return -1 }
            return number - 1
        }
    }

    // MARK: Whole batches

    private static func checkWiredBatches(_ real: RealModel, _ finder: DirectPrinters, _ printer: RelayedPrinter) async {
        let name = "\(real.model.id), over the wire", desk = Desk(DirectSamples.badge(people: 4), finding: finder), records = desk.document.design.data.records
        check("\(name): it opens, and it's ready", await all(desk.open(), desk.says("Ready")), desk.words)
        desk.flow?.model.card.turnsCards = true
        check("\(name): both sides: it prints", await all(desk.print(), desk.isOver(), wait { printer.jobs.count == 4 }), "\(printer.jobs.count) \(desk.words)")
        await compare("\(name): both sides", real, printer.jobs, of: desk, records, SideKind.allCases, PrinterChoices(turnsCards: true))
        check("\(name): both sides: everybody's own stripe", people(printer.jobs) == [0, 1, 2, 3] && printer.cards.allSatisfy(\.kept.isEmpty), "\(people(printer.jobs))")
        check("\(name): both sides: the history", desk.history.count == 1 && desk.history[0].records.map(\.name) == names(0..<4) && desk.history[0].sides == SideKind.allCases, "\(desk.history)")

        printer.forget()
        _ = await desk.open()
        desk.flow?.model.card.turnsCards = false
        check("\(name): by hand: the fronts", await all(desk.print(), desk.says("Turn the Cards Over"), wait { printer.jobs.count == 4 }), desk.words)
        check("\(name): by hand: with their stripes", people(printer.jobs) == [0, 1, 2, 3], "\(people(printer.jobs))")
        check("\(name): by hand: the backs", await all(desk.press("Print Backs"), desk.isOver(), wait { printer.jobs.count == 8 }), desk.words)
        let jobs = printer.jobs
        await compare("\(name): fronts", real, Array(jobs.prefix(4)), of: desk, records, [.front], PrinterChoices(turnsCards: false))
        await compare("\(name): backs", real, Array(jobs.dropFirst(4)), of: desk, records.reversed(), [.back], PrinterChoices(turnsCards: false))
        check("\(name): by hand: nothing's on a stripe that isn't its own", printer.cards.allSatisfy(\.kept.isEmpty) && jobs.dropFirst(4).allSatisfy(\.tracks.isEmpty))
        check("\(name): by hand: the history", desk.history.count == 2 && desk.history[1].records.count == 4 && desk.history[1].sides == SideKind.allCases, "\(desk.history)")
        check("\(name): nothing was cut off or made no sense", printer.cutOff == 0 && printer.dropped == 0, "\(printer.cutOff) \(printer.dropped)")
        desk.close()
    }

    // MARK: What goes wrong

    private static func checkWiredTrouble(_ real: RealModel, _ finder: DirectPrinters, _ printer: RelayedPrinter) async {
        let names = names(0..<5)

        /// Prints five fronts, with something going wrong on the way that `middle` sees to. Whoever's card didn't come then has it printed as
        /// "Not Yet Printed", and everybody has to have had one, with their own picture and stripe, and be in the history once.
        func print(_ what: String, first: Int, _ setUp: () -> Void, middle: (Desk) async -> Bool) async {
            let name = "\(real.model.id), \(what)", desk = Desk(DirectSamples.badge(people: 5), finding: finder)
            printer.forget()
            setUp()
            _ = await desk.open()
            desk.flow?.model.sides = .front
            check("\(name): it goes as it should", await all(desk.print(), middle(desk), desk.isOver()), desk.words)
            check("\(name): these came", await wait { printer.jobs.count == first } && people(printer.jobs) == Array(0..<first), "\(people(printer.jobs))")
            check("\(name): the history has them and nobody else", desk.history.flatMap(\.records).map(\.name) == Array(names.prefix(first)), "\(desk.history)")
            if first < 5 {
                _ = await desk.open()
                desk.flow?.model.choice = .unprinted
                desk.flow?.model.sides = .front
                check("\(name): the rest are the ones not yet printed", desk.flow?.model.badgeCount == 5 - first, desk.words)
                check("\(name): they print", await all(desk.print(), desk.isOver(), wait { printer.jobs.count == 5 }), desk.words)
            }
            check("\(name): everybody has one card, and nobody two", people(printer.jobs) == [0, 1, 2, 3, 4], "\(people(printer.jobs))")
            check("\(name): and is in the history once", desk.history.flatMap(\.records).map(\.name) == names && desk.history.allSatisfy { $0.copies == 1 && $0.sides == [.front] }, "\(desk.history)")
            check("\(name): with nobody else's stripe", printer.cards.allSatisfy(\.kept.isEmpty))
            check("\(name): on a card of their own", printer.cardsOnOthers == 0 && printer.timesEmptied == printer.cutOff, "\(printer.cardsOnOthers) \(printer.timesEmptied) \(printer.cutOff)")
            await compare(name, real, printer.jobs, of: desk, desk.document.design.data.records, [.front], PrinterChoices())
            desk.close()
        }

        let isEvolis = real.tongue.language == .evolis
        await print("out of cards", first: 5) {
            // One of these can say so. The other one takes no more until it has some.
            if isEvolis { printer.say(.noCards, afterCard: 2) } else { printer.stop(at: .init(card: 3)) }
        } middle: { desk in
            guard await desk.says(isEvolis ? "The printer is out of cards. Put some in its feeder." : DirectProgressSheet.stalled) else { return false }
            check("\(real.model.id), out of cards: two have come", printer.jobs.count == 2)
            printer.say(.ready)
            printer.goOn()
            return true
        }
        await print("hanging up in the middle of a card", first: 2) { printer.hangUp(at: .init(card: 3)) } middle: { desk in
            let isSaid = await desk.says("The print stopped at \(names[2])’s badge.", "\(names[0]) and \(names[1]) were already sent", "\(names[2])’s card was cut off partway, so it doesn’t count as printed.",
                                         "To print the other 3 badges, choose Print Directly in the File menu, and then “Not Yet Printed”.")
            check("\(real.model.id), hanging up: part of a card was in it", printer.cutOff == 1)
            return await all(isSaid, desk.press("OK"))
        }
        await print("stopped in the middle of a card", first: 1) { printer.stop(at: .init(card: 2)) } middle: { desk in
            guard await all(wait { printer.hasStopped }, desk.press("Cancel"), desk.press("Stop Now")) else { return false }
            let isSaid = await desk.says("Printing was canceled.", "\(names[0]) was already sent", "\(names[1])’s card was cut off partway, so it doesn’t count as printed.")
            printer.goOn()
            return await all(isSaid, desk.press("OK"), wait { printer.cutOff == 1 })
        }
        await print("stopped after a card", first: 2) { printer.stop(at: .init(card: 2)) } middle: { desk in
            guard await all(wait { printer.hasStopped }, desk.press("Cancel"), desk.says("Stopping after \(names[1])’s card…")) else { return false }
            printer.goOn()
            return await all(desk.says("Printing was canceled.", "\(names[0]) and \(names[1]) were already sent"), desk.press("OK"))
        }
        printer.hangUpAfterCards(true)
        await print("hanging up after each card", first: 5) {} middle: { _ in true }
        check("\(real.model.id), hanging up after each card: it was reached again each time", printer.connections >= 5, "\(printer.connections)")
        printer.hangUpAfterCards(false)
    }

    // MARK: One person's stripe on another's card

    /// This Evolis writes everything it holds each time, whoever it was for, which is the worst a real one could do.
    private static func checkWiredTracks(_ finder: DirectPrinters, _ printer: RelayedPrinter) async {
        var design = DirectSamples.badge(people: 4)
        let pass = DataField(name: "Pass"), off = "I’ve Turned It Off and On"
        design.data.fields.append(pass)
        for (index, text) in ["1001", "", "1003", ""].enumerated() { design.data.records[index].values[pass.id] = text }
        design.stripe = MagneticStripe(track1: "{Number}", track2: "{Pass}")
        design.back = nil
        let desk = Desk(design, finding: finder), both: Set<StripeTrack> = [.one, .two]
        func written() -> [String] { printer.jobs.map { "\($0.tracks[.one] ?? "-") \($0.tracks[.two] ?? "-")" } }
        /// Opens the options for these people, and presses Print.
        func begin(_ places: Int...) async -> Bool {
            printer.forget()
            desk.window.controller.selectRecords(Set(places.map { desk.document.design.data.records[$0].id }))
            guard await desk.open() else { return false }
            desk.flow?.model.choice = .selected
            desk.flow?.model.writesStripe = true
            let hasBlank = places.contains { !$0.isMultiple(of: 2) }
            return await all(desk.print(), hasBlank ? desk.press("Print Anyway") : true)
        }

        DirectStripes.forget()
        check("tracks: two are held back", await all(begin(0, 1, 2, 3), desk.says("2 of these 4 cards can’t print with the others."), desk.press("Print the Other 2"), desk.isOver()), desk.words)
        check("tracks: the others have their own", await wait { printer.jobs.count == 2 } && written() == ["0001 1001", "0003 1003"] && printer.cards.allSatisfy(\.kept.isEmpty), "\(written())")
        check("tracks: the printer still holds both", printer.held == both)

        check("fewer tracks: it has to be turned off first", await all(begin(1, 3), desk.says("Turn the printer off and on first.", "track 2")), desk.words)
        printer.turnOff()
        check("fewer tracks: then they print", await all(desk.press(off), desk.isOver(), wait { printer.jobs.count == 2 }), desk.words)
        check("fewer tracks: with nothing from before", written() == ["0002 -", "0004 -"] && printer.cards.allSatisfy(\.kept.isEmpty), "\(written()) \(printer.cards.map(\.kept))")

        // Canceled once its tracks are in the printer, with not one card out.
        printer.forget()
        printer.stop(at: .init(card: 1))
        check("cut off: a card with two tracks is stopped partway", await all(begin(0), wait { printer.hasStopped }, desk.press("Cancel"), desk.press("Stop Now"), desk.says("Printing was canceled.")), desk.words)
        printer.goOn()
        check("cut off: its tracks are in the printer", await all(desk.press("OK"), desk.isOver(), wait { printer.cutOff == 1 }) && printer.jobs.isEmpty && printer.held == both, "\(printer.held)")
        check("cut off: so it has to be turned off first", await all(begin(1), desk.says("Turn the printer off and on first.")), desk.words)
        printer.turnOff()
        check("cut off: then it prints", await all(desk.press(off), desk.isOver(), wait { printer.jobs.count == 1 }), desk.words)
        check("cut off: with nothing from before", written() == ["0002 -"] && printer.cards.allSatisfy(\.kept.isEmpty), "\(written()) \(printer.cards.map(\.kept))")

        // With no stripe to write, nothing's asked, and nothing's written.
        check("no stripe: two tracks go first", await all(begin(2), desk.isOver(), wait { printer.jobs.count == 1 }, printer.held == both), desk.words)
        _ = await desk.open()
        desk.flow?.model.choice = .all
        desk.flow?.model.writesStripe = false
        printer.forget()
        check("no stripe: everybody prints", await all(desk.print(), desk.press("Print Anyway"), desk.isOver(), wait { printer.jobs.count == 4 }), desk.words)
        check("no stripe: nothing's written", written() == Array(repeating: "- -", count: 4) && printer.cards.allSatisfy(\.kept.isEmpty), "\(written())")

        // And what all of that is for: had DogTags forgotten what it sent, this printer would have written it on the next card.
        DirectStripes.forget()
        check("without it: a stripe would be on somebody else's card", await all(begin(1), desk.isOver(), wait { printer.jobs.count == 1 }) && printer.cards.map(\.kept) == [[.two]], "\(printer.cards.map(\.kept))")
        desk.close()
    }
}
#endif
