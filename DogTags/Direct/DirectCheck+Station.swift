#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` about chips that are written in the printer before a card prints. Whatever happens on the way, every card that prints
// has one person's picture, stripe and chip, its number is in their record, and nothing is written to a card the printer didn't bring.

extension DirectCheck {
    static func checkStation() async {
        defer {
            ChipReaders.standIn = nil
            DirectReach.forgetCards()
            DirectStripes.forget()
        }
        (DirectReach.catalogStandIn, DirectReach.driverStandIn) = (nil, nil)
        guard realModel("evolis", "quantum") != nil else { return }
        let parts: [(String, () async -> Void)] = [("options", checkStationOptions), ("batch", checkStationBatch), ("refused", checkRefusedChips), ("stops", checkStationStops),
                                                   ("readers", checkWrongReaders), ("trouble", checkStationTrouble), ("hand", checkStationByHand), ("numbers", checkNumbersKept),
                                                   ("work", checkStationAtWork), ("files", checkFilesInPrinter)]
        // `-DTStationOnly trouble,readers` does some of them.
        let only = UserDefaults.standard.string(forKey: "DTStationOnly")?.components(separatedBy: ",")
        for (name, part) in parts where only?.contains(name) ?? true {
            let start = Date()
            await part()
            print("DTDirectCheck: station, \(name): \(Int(-start.timeIntervalSinceNow.rounded())) s")
        }
    }

    /// What a check says when nothing on the way may have gone wrong.
    private static func isClean(_ bench: ChipBench) -> Bool {
        let printer = bench.printer
        return printer.held == nil && !DirectReach.mayHoldCard(printer.printers[0], among: printer.printers) && !DirectReach.isPrinting(to: printer.printers[0]) && ChipReaders.shared.readers.isEmpty
    }

    /// How things are, for a check that went wrong.
    private static func what(_ bench: ChipBench) -> String {
        let printer = bench.printer
        return "\(bench.words) \(printer.came.map { $0.job == nil ? "blank" : "printed" }), put out \(printer.timesEmptied) times, \(printer.feeder.count) left, \(bench.numbers.map(\.isEmpty)), \(printer.held == nil ? "none" : "one") inside, "
            + "\(DirectReach.mayHoldCard(printer.printers[0], among: printer.printers) ? "maybe" : "not") known, \(ChipReaders.shared.readers.count) readers, \(bench.history.map(\.records.count))"
    }

    // MARK: The options

    private static func checkStationOptions() async {
        var bench = ChipBench(chipBadge(people: 3), cards: deal(3))
        let title = "Write each card’s chip in the printer first"
        check("station: it opens", await bench.open())
        check("station: the choice is there, and off", await bench.says(title) && bench.flow?.model.station.isWanted == false, bench.words)
        check("station: no reader is looked for until it's on", ChipReaders.shared.readers.isEmpty && !bench.words.contains("Reader in the printer"))
        check("station: without it, the empty numbers are a problem", await bench.says("3 badges have problems"), bench.words)
        guard let model = bench.flow?.model else { return check("station: there's a model", false) }
        model.station.isWanted = true
        check("station: the reader has to be chosen", await bench.says("Reader in the printer", "Choose the reader that’s in the printer.") && !model.canPrint, bench.words)
        check("station: it says what it does, and that nobody has tried it", await bench.says("prints once its chip is done", "Nobody has tried this on a real printer yet, so begin with one card.", "The chip’s number goes in “Chip”, so there’s one card for each person."), bench.words)
        check("station: the empty numbers aren't a problem any more", await wait { model.peopleWithProblems?.isEmpty == true }, "\(model.peopleWithProblems?.count ?? -1)")
        model.copies = 3
        check("station: one card for each person", model.cardCount == 3 && model.summary.hasPrefix("3 cards"), model.summary)
        model.copies = 1
        let nameless = PrintBench.controls(in: bench.sheet).filter { ["AXButton", "AXPopUpButton", "AXCheckBox", "AXTextField", "AXIncrementor", "AXMenuButton"].contains($0.role) && $0.spokenName == "" }
        check("station: every control has a name", nameless.isEmpty, "\(nameless.map(\.role))")
        // A card that lies on a reader wasn't brought by the printer.
        let stranger = CheckCard("04AA0000000001")
        bench.printer.desk.put(stranger, on: ChipPrinter.onDesk)
        model.station.readerName = ChipPrinter.onDesk
        check("station: a reader with a card on it isn't the printer's", await bench.says("There’s a card on the reader “\(ChipPrinter.onDesk)” already") && !model.canPrint, bench.words)
        model.station.readerName = ChipPrinter.inside
        check("station: an empty one can be", await wait { model.canPrint }, bench.words)
        bench.printer.desk.unplug(ChipPrinter.inside)
        check("station: one that's unplugged is said to be", await bench.says("“\(ChipPrinter.inside)” isn’t there") && !model.canPrint, bench.words)
        bench.printer.desk.plugIn(ChipPrinter.inside)
        bench.printer.hears = false
        check("station: Cancel closes it", await all(wait { model.canPrint }, bench.press("Cancel"), wait { bench.sheet == nil }))
        check("station: and lets go of the readers", ChipReaders.shared.readers.isEmpty && stranger.commandCount == 0)
        check("station: it's off the next time, and no reader was chosen by looking", await bench.start(reader: nil) && bench.flow?.model.station.readerName == nil)
        check("station: a printer that can't say how it is can't", await bench.says("The printer can’t say how it is the way it’s connected") && bench.flow?.model.canPrint == false, bench.words)
        bench.close()

        // Letters on a track of digits, said before there's a card.
        bench = ChipBench(chipBadge(people: 2, on: [.two], format: .hex), cards: deal(2))
        check("station: letters don't go on track 2", await all(bench.start(), bench.says("The chip’s number can’t be written on the magnetic stripe: it has letters")) && bench.flow?.model.canPrint == false, bench.words)
        bench.flow?.model.writesStripe = false
        check("station: they needn't", await wait { bench.flow?.model.canPrint == true }, bench.words)
        bench.close()

        // Printers with no reader inside, or only one for a card's contacts.
        for (maker, id) in [("evolis", "dualys-3"), ("evolis", "tattoo"), ("magicard", "enduro")] {
            guard let maker = PrinterCatalog.standard.makers.first(where: { $0.id == maker }), let model = maker.models.first(where: { $0.id == id }), let profile = PrinterProfile.direct(model, of: maker) else { continue }
            let choice = DirectStationChoice(run: BadgeRun(design: chipBadge(people: 1), assets: AssetStore()))
            choice.use(DirectPrinter(id: id, name: id, profile: profile, way: .usb(1)), driver: profile.directDriver)
            check("station: \(id) has none", !choice.isOffered && choice.isRelevant)
        }
        check("station: with the number on the card, that comes first", StationNotes.elsewhere(printsNumber: true).contains("Do that first") && !StationNotes.elsewhere(printsNumber: false).contains("first"))
        check("station: whether the number's printed", chipBadge(people: 0).printsChipNumber && chipBadge(people: 0, on: [], front: false, back: true).printsChipNumber && !chipBadge(people: 0, on: [], front: false).printsChipNumber && !chipBadge(people: 0, keeps: false).printsChipNumber)
    }

    // MARK: Whole batches

    private static func checkStationBatch() async {
        // The number on the card and the stripe, both sides at once.
        var bench = ChipBench(chipBadge(people: 4), cards: deal(6))
        let before = bench.document.design
        check("batch: it prints", await all(bench.start(), bench.print(), bench.isOver()), bench.words)
        check("batch: everybody's card is theirs", await people("batch", bench, compares: true) == [0, 1, 2, 3])
        check("batch: four cards were taken, and none put out", bench.printer.taken == 4 && bench.printer.timesEmptied == 0 && bench.printer.feeder.count == 2, "\(bench.printer.taken) \(bench.printer.timesEmptied)")
        check("batch: it's in the history", bench.history.count == 1 && bench.history[0].records.map(\.name) == names(0..<4))
        check("batch: nothing's left behind", isClean(bench))
        let after = bench.document.design
        try? await Task.sleep(for: .milliseconds(100))
        bench.document.undoManager?.undo()
        check("batch: the numbers are one undo step", bench.document.design == before)
        bench.document.undoManager?.redo()
        check("batch: and come back", bench.document.design == after && after != before)
        check("batch: the reader is remembered for the printer, and not that it was on", await bench.open() && bench.flow?.model.station.readerName == ChipPrinter.inside && bench.flow?.model.station.isWanted == false)
        check("batch: it closes", await bench.press("Cancel"))
        bench.close()

        // The number nowhere on the card, so each is made while the one before prints; and no number kept, with two cards each.
        bench = ChipBench(chipBadge(people: 3, on: [], front: false), cards: deal(3))
        check("made ahead: it prints", await all(bench.start(), bench.print(), bench.isOver()), bench.words)
        check("made ahead: everybody's card is theirs", await people("made ahead", bench, compares: true) == [0, 1, 2])
        bench.close()
        bench = ChipBench(chipBadge(people: 2, on: [], front: false, keeps: false), cards: deal(4))
        check("two each: it prints", await all(bench.start { $0.copies = 2 }, bench.print(), bench.isOver()), bench.words)
        check("two each: everybody has two", await people("two each", bench) == [0, 0, 1, 1])
        bench.close()

        // What's said on the way, and only one print or batch writes chips at a time.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2, pace: .milliseconds(40)))
        let other = NSObject()
        check("on the way: it says whose chip it is", await all(bench.start(), bench.print(), bench.says("Writing \(PrintBench.name(0))’s chip…")), bench.words)
        check("on the way: nobody else can encode", !EncodeCardsModel.take(for: other))
        check("on the way: it's over", await bench.isOver())
        check("on the way: then they can", EncodeCardsModel.take(for: other))
        bench.printer.feeder = deal(2, from: 2)
        check("on the way: and a print has to wait", await all(bench.start(), bench.print(), bench.says("The chips can’t be written.", "Smart cards are being encoded in another window.")), bench.words)
        EncodeCardsModel.letGo(by: other)
        check("on the way: nothing has gone", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.printer.taken == 2))
        bench.close()
    }

    // MARK: Chips that can't be written

    private static func checkRefusedChips() async {
        // At the start, in the middle and at the end.
        for (name, condition) in [("locked", CheckCard.Condition.locked), ("worn out", .worn), ("no chip it knows", .mute)] {
            let bench = ChipBench(chipBadge(people: 6), cards: deal(6, spoiled: [0: condition, 2: condition, 5: condition]))
            check("\(name): it goes on without them", await all(bench.start(), bench.print(), bench.says("3 cards weren’t printed.", "Those cards came out with nothing printed on them.")), bench.words)
            check("\(name): it says whose", bench.words.contains("\(PrintBench.name(0)), \(PrintBench.name(2)), and \(PrintBench.name(5)): "), bench.words)
            check("\(name): it's over", await all(bench.press("OK"), bench.isOver()))
            check("\(name): everybody else's card is theirs", await people(name, bench) == [1, 3, 4])
            check("\(name): those cards came out blank", bench.printer.came.count == 6 && bench.printer.came.enumerated().filter { $0.element.job == nil }.map(\.offset) == [0, 2, 5])
            check("\(name): nobody has the number of a card that isn't theirs", [0, 2, 5].allSatisfy { bench.numbers[$0].isEmpty }, "\(bench.numbers.map(\.isEmpty))")
            check("\(name): only the others are in the history", bench.history.flatMap(\.records).map(\.name) == [1, 3, 4].map(PrintBench.name), "\(bench.history)")
            check("\(name): nothing's left behind", isClean(bench))
            // The rest are the ones not yet printed.
            bench.printer.forget()
            bench.printer.feeder = deal(3, from: 6)
            check("\(name): the three print afterward", await all(bench.start { $0.choice = .unprinted }, bench.print(), bench.isOver()), bench.words)
            check("\(name): on cards of their own", await people("\(name), afterward", bench) == [0, 2, 5])
            bench.close()
        }
        // Three in a row, and the first when that was asked for.
        var bench = ChipBench(chipBadge(people: 6), cards: deal(6, spoiled: [1: .locked, 2: .locked, 3: .locked]))
        check("three in a row: it stops", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(3))’s badge.", "This card is locked", "\(PrintBench.name(0)) was already sent", "\(PrintBench.name(3))’s card came out with nothing printed on it.")), bench.words)
        check("three in a row: nothing more is taken", await all(bench.press("OK"), bench.isOver(), bench.printer.taken == 4, bench.printer.feeder.count == 2, isClean(bench)))
        check("three in a row: the card is out, unprinted", await people("three in a row", bench) == [0] && bench.printer.came.count == 4)
        bench.close()
        bench = ChipBench(chipBadge(people: 3), cards: deal(3, spoiled: [1: .locked]))
        check("stop at the first: it does", await all(bench.start { $0.station.stopsAtFirst = true }, bench.print(), bench.says("The print stopped at \(PrintBench.name(1))’s badge.")), bench.words)
        check("stop at the first: one card came, and one is out", await all(bench.press("OK"), bench.isOver(), people("stop at the first", bench) == [0], bench.printer.came.count == 2, isClean(bench)))
        bench.close()

        // A card whose number is in somebody else's record, and one with a number that changes.
        var design = chipBadge(people: 3)
        let field = design.data.field(named: "Chip")!.id, cards = deal(4)
        design.data.records[2][field] = number(of: cards[0])
        bench = ChipBench(design, cards: cards)
        check("somebody else's: it isn't used", await all(bench.start(), bench.says("It replaces what 1 of them already has there.")), bench.words)
        check("somebody else's: it's said whose it is", await all(bench.print(), bench.says("1 card wasn’t printed.", "The card is \(PrintBench.name(2))’s, going by the number in their record.")), bench.words)
        check("somebody else's: nothing was written on it", await all(bench.press("OK"), bench.isOver(), cards[0].writeCount == 0, people("somebody else's", bench) == [1, 2]))
        bench.close()
        let restless = CheckCard(.ntag215, nil)
        bench = ChipBench(chipBadge(people: 2), cards: [restless] + deal(1))
        check("no number of its own: it isn't used", await all(bench.start(), bench.print(), bench.says("1 card wasn’t printed.", "The chip has no number of its own")), bench.words)
        check("no number of its own: nothing was written", await all(bench.press("OK"), bench.isOver(), restless.writeCount == 0, people("no number", bench) == [1]))
        bench.close()

        // People with nothing to write: a card that was used would keep somebody else's words.
        design = chipBadge(people: 3)
        let note = DataField(name: "Note")
        design.data.fields.append(note)
        design.chip?.messages[0].words = "{Note}"
        for index in [0, 2] { design.data.records[index][note.id] = "Card \(String(format: "%04d", index + 1))" }
        bench = ChipBench(design, cards: deal(3))
        // The empty field is a problem by itself, wherever its words go. It's their only one, so they're asked about once.
        check("nothing to write: it's said first", await all(bench.start(), bench.print(), bench.says("1 of these 3 cards can’t be written.", "\(PrintBench.name(1)): There’s nothing to write for them")), bench.words)
        check("nothing to write: Cancel goes back", await all(bench.press("Cancel"), bench.says("Badges"), bench.printer.taken == 0), bench.words)
        check("nothing to write: the others print", await all(bench.print(), bench.press("Print the Other 2"), bench.isOver(), people("nothing to write", bench) == [0, 2]), bench.words)
        bench.close()

        // Only the one with nothing to write has something on another track. That one doesn't print, so the others lack nothing.
        let place = DataField(name: "Place")
        design.data.fields.append(place)
        design.data.records[1][place.id] = "HALL 1"
        design.stripe?[.one] = "{Place}"
        bench = ChipBench(design, cards: deal(3))
        check("nothing to write, another track: the others print", await all(bench.start(), bench.print(), bench.press("Print Anyway"), bench.press("Print the Other 2"),
                                                                            wait { bench.sheet == nil || bench.words.contains("track") }, bench.sheet == nil, bench.isOver()), bench.words)
        check("nothing to write, another track: each with their own", await people("nothing to write, another track", bench) == [0, 2])
        bench.close()

        // Chips that are only read for their numbers. Nothing's said to be written on them.
        design = chipBadge(people: 2)
        design.chip?.messages = []
        bench = ChipBench(design, cards: deal(2, spoiled: [0: .mute], pace: .milliseconds(60)))
        check("only read: it goes on without one", await all(bench.start(), bench.print(), wait { bench.numbers[1].isEmpty == false }), bench.words)
        bench.flow?.progress?.stopNow()
        check("only read: what's said is true", await bench.says("\(PrintBench.name(1))’s card had its chip read and then wasn’t printed.") && !bench.words.contains("written"), bench.words)
        check("only read: it's over", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), isClean(bench)))
        bench.close()
    }

    /// Files on MIFARE DESFire cards. One whose keys are others is given a wrong one once, and isn't printed on.
    private static func checkFilesInPrinter() async {
        let keys = SectorKeys.shared, made = await ChipsCheck.fileBench(keys)
        var design = chipBadge(people: 3)
        design.chip?.messages = []
        design.chip?.files = made.chip?.files ?? []
        design.chip?.files[0].words = "Card {Number}"
        let numbers = (1...3).map { Data([0x04, 0xDF, 0, 0, 0, 0, $0]) }, cards = numbers.enumerated().map { index, number in
            var card = SimulatedDESFire(.ev3, number: number)
            if index == 1 { card.applications[ChipsCheck.doors] = .init(keys: [.init(ChipsCheck.wrongKey.bytes)]) }
            return CheckCard(card)
        }
        let bench = ChipBench(design, cards: cards)
        check("files: it says to begin with one", await all(bench.start(), bench.says("begin with one you can spare")), bench.words)
        check("files: it goes on without the card that has another key", await all(bench.print(), bench.says("1 card wasn’t printed.", "isn’t the one this card has")), bench.words)
        check("files: it's over", await all(bench.press("OK"), bench.isOver()))
        var written: [String?] = [], refused: [Int] = []
        for card in cards {
            written.append(await card.words(inFile: 1, of: ChipsCheck.doors, with: ChipsCheck.readKey.bytes))
            refused.append(await card.refusedKeys())
        }
        check("files: everybody else's card is theirs", written == ["Card 0001", nil, "Card 0003"] && bench.printer.came.map { $0.job == nil } == [false, true, false], "\(written) \(bench.printer.came.map { $0.job == nil })")
        check("files: the wrong key was tried once", refused == [0, 1, 0], "\(refused)")
        check("files: the numbers are kept", bench.numbers == [ChipNumberFormat.decimal.text(for: numbers[0]), "", ChipNumberFormat.decimal.text(for: numbers[2])])
        check("files: nothing's left behind", isClean(bench))
        bench.close()

        // One that gives another number each time comes back. It's known by what's on it.
        var plain = chipBadge(people: 3, on: [], front: false, keeps: false)
        plain.chip?.messages = []
        plain.chip?.files = design.chip?.files ?? []
        let hidden = CheckCard(SimulatedDESFire(.ev2, number: Data([0x04, 0xDF, 0, 0, 0, 0, 9]), givesRandomNumbers: true)), again = ChipBench(plain, cards: [hidden, hidden])
        check("files: a card that comes back stops it", await all(again.start(), again.print(), again.says("written for somebody else in this print")), again.words)
        check("files: and it's over", await all(again.press("OK"), again.isOver()))
        check("files: it's still the first person's", await hidden.words(inFile: 1, of: ChipsCheck.doors, with: ChipsCheck.readKey.bytes) == "Card 0001" && again.printer.came.map { $0.job == nil } == [false, true], "\(again.printer.came.map { $0.job == nil })")
        again.close()
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    // MARK: Somebody stops it

    private static func checkStationStops() async {
        // Before a card has come to the reader.
        var bench = ChipBench(chipBadge(people: 3), cards: deal(3))
        bench.printer.takesCards = false
        check("canceled on the way: it's waiting", await all(bench.start(), bench.print(), bench.says("Bringing \(PrintBench.name(0))’s card to the reader…")), bench.words)
        check("canceled on the way: the options come back", await all(bench.press("Cancel"), bench.says("Badges", "Copies")), bench.words)
        check("canceled on the way: the printer was told to put it out", bench.printer.timesEmptied == 1 && bench.printer.came.isEmpty && !DirectReach.mayHoldCard(bench.printer.printers[0], among: bench.printer.printers))
        bench.printer.takesCards = true
        check("canceled on the way: it prints from there", await all(bench.print(), bench.isOver(), people("canceled on the way", bench) == [0, 1, 2]))
        bench.close()

        // At the reader, before anything's written, and while it is.
        let slow = deal(3, pace: .milliseconds(30))
        bench = ChipBench(chipBadge(people: 3), cards: slow)
        bench.printer.cardTaken = { [weak bench] in if $0 == 2 { bench?.flow?.progress?.stop() } }
        check("canceled at the reader: it stops", await all(bench.start(), bench.print(), bench.says("Printing was canceled.", "\(PrintBench.name(0)) was already sent")), bench.words)
        check("canceled at the reader: nothing was written on that card", await all(bench.press("OK"), bench.isOver(), slow[1].writeCount == 0, isClean(bench)), "\(slow[1].writeCount)")
        check("canceled at the reader: one came, and one is out", await people("canceled at the reader", bench) == [0] && bench.printer.came.count == 2 && bench.numbers[1].isEmpty)
        bench.close()
        let slower = deal(3, pace: .milliseconds(30))
        bench = ChipBench(chipBadge(people: 3), cards: slower)
        check("canceled as it's written: it's writing", await all(bench.start(), bench.print(), wait { slower[1].writeCount > 0 }), bench.words)
        check("canceled as it's written: that card is finished", await all(bench.press("Cancel"), bench.says("Printing was canceled.", "\(PrintBench.name(0)) and \(PrintBench.name(1)) were already sent")), bench.words)
        check("canceled as it's written: and printed", await all(bench.press("OK"), bench.isOver(), people("canceled as it's written", bench) == [0, 1], bench.printer.came.count == 2, isClean(bench)))
        bench.close()
        let slowest = deal(3, pace: .milliseconds(30))
        bench = ChipBench(chipBadge(people: 3), cards: slowest)
        check("stopped as it's written: it's writing", await all(bench.start(), bench.print(), wait { slowest[1].writeCount > 0 }), bench.words)
        bench.flow?.progress?.stopNow()
        check("stopped as it's written: that card comes out unprinted, and it's said", await bench.says("Printing was canceled.", "\(PrintBench.name(1))’s card had its chip written and then wasn’t printed."), bench.words)
        check("stopped as it's written: its number isn't theirs", await all(bench.press("OK"), bench.isOver(), people("stopped as it's written", bench) == [0], bench.numbers[1].isEmpty, bench.printer.came.count == 2, isClean(bench)), "\(bench.numbers.map(\.isEmpty))")
        bench.close()

        // Between two tries to write one, when the reader had lost it.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        let lost = bench.printer.feeder[0], pace = DirectStation.pace
        lost.leave(after: 12)
        DirectStation.pace.settling = .milliseconds(1_000)
        bench.printer.cardTaken = { [weak bench] _ in
            Task {
                _ = await wait(5) { lost.isAway }
                try? await Task.sleep(for: .milliseconds(200))
                lost.leave(after: nil)
                bench?.printer.desk.put(lost, on: ChipPrinter.inside)
                bench?.flow?.progress?.stop()
            }
        }
        check("canceled between two tries: it's said that it has something written", await all(bench.start(), bench.print(), bench.says("Printing was canceled.", "\(PrintBench.name(0))’s card had its chip written and then wasn’t printed.")), what(bench))
        check("canceled between two tries: it's over", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), isClean(bench)), what(bench))
        DirectStation.pace = pace
        bench.close()

        // While it prints: that card's sent to the end, or cut off.
        bench = ChipBench(chipBadge(people: 3), cards: deal(4))
        bench.printer.gate.hold(2)
        check("canceled as it prints: it's printing", await all(bench.start(), bench.print(), wait { bench.printer.gate.isHolding }, bench.says("\(PrintBench.name(1))’s card is printing")), bench.words)
        check("canceled as it prints: it waits for it", await all(bench.press("Cancel"), bench.says("Stopping after \(PrintBench.name(1))’s card…")), bench.words)
        bench.printer.gate.open()
        check("canceled as it prints: then it stops", await all(bench.says("Printing was canceled."), bench.press("OK"), bench.isOver(), people("canceled as it prints", bench) == [0, 1], isClean(bench)), bench.words)
        bench.printer.forget()
        bench.printer.gate.hold(1)
        check("stopped as it prints: it's printing", await all(bench.start { $0.choice = .unprinted }, bench.print(), wait { bench.printer.gate.isHolding }), bench.words)
        check("stopped as it prints: it's said that the card was cut off", await all(bench.press("Cancel"), bench.press("Stop Now"), bench.says("\(PrintBench.name(2))’s card was cut off partway")), bench.words)
        check("stopped as it prints: a card may be inside", await all(bench.press("OK"), bench.isOver(), DirectReach.mayHoldCard(bench.printer.printers[0], among: bench.printer.printers)))
        bench.printer.gate.open()
        check("stopped as it prints: it's put out before the next", await all(bench.start { $0.choice = .unprinted }, bench.print(), bench.isOver(), people("stopped as it prints", bench) == [2], bench.printer.timesEmptied == 1, isClean(bench)), bench.words)
        bench.close()
    }

    // MARK: A reader that isn't the printer's

    private static func checkWrongReaders() async {
        // No card comes to the one that was chosen.
        var bench = ChipBench(chipBadge(people: 3), cards: deal(3))
        bench.printer.takesCards = false
        check("no card comes: it's said, with what to check", await all(bench.start(), bench.print(), bench.says("No card came to the reader “\(ChipPrinter.inside)”.", "that it’s for contactless cards", "No badge was printed.")) && !bench.words.contains("came out"), bench.words)
        check("no card comes: the options come back", await all(bench.press("OK"), bench.says("Badges", "Copies"), bench.press("Cancel"), bench.isOver(), isClean(bench)), bench.words)
        bench.close()

        // It comes to another. Nothing's written on it, wherever it is.
        bench = ChipBench(chipBadge(people: 3), cards: deal(4))
        bench.printer.takesTo = ChipPrinter.onDesk
        let first = bench.printer.feeder[0]
        check("another reader: it's said which", await all(bench.start(), bench.print(), bench.says("A card came to the reader “\(ChipPrinter.onDesk)” while the printer was bringing one to “\(ChipPrinter.inside)”.")), bench.words)
        check("another reader: the card's untouched, and put out", first.commandCount == 0 && bench.printer.timesEmptied == 1 && bench.printer.held == nil)
        check("another reader: the other can be chosen there", await all(bench.press("OK"), bench.says("Badges")))
        bench.flow?.model.station.readerName = ChipPrinter.onDesk
        check("another reader: and it prints", await all(bench.print(), bench.isOver(), people("another reader", bench) == [0, 1, 2]), bench.words)
        bench.close()

        // Somebody's card on a reader on the desk, which is taken for the printer's: before the print, and as the printer brings one.
        bench = ChipBench(chipBadge(people: 3), cards: deal(3))
        let stranger = CheckCard("04AA0000000002")
        check("a card on the desk: it's ready", await all(bench.start(reader: ChipPrinter.onDesk), wait { bench.flow?.model.canPrint == true }))
        bench.flow?.print()
        bench.printer.desk.put(stranger, on: ChipPrinter.onDesk)
        check("a card on the desk: it's not written", await all(bench.says("There’s a card on the reader “\(ChipPrinter.onDesk)” already"), bench.press("OK"), bench.says("Badges"), stranger.commandCount == 0, bench.printer.taken == 0), bench.words)
        bench.printer.desk.takeAway()
        bench.printer.cardTaken = { [weak bench] _ in bench?.printer.desk.put(stranger, on: ChipPrinter.onDesk) }
        check("a card on the desk: nor as the printer brings one", await all(wait { bench.flow?.model.canPrint == true }, bench.print(), bench.says("A card came to the reader “\(ChipPrinter.inside)” while")), bench.words)
        check("a card on the desk: nothing was asked of it", stranger.commandCount == 0 && bench.printer.held == nil && bench.numbers.allSatisfy(\.isEmpty), "\(stranger.commandCount)")
        check("a card on the desk: it's over", await all(bench.press("OK"), bench.press("Cancel"), bench.isOver()))
        bench.close()

        // A card that stays where it is after its print can't be the printer's.
        bench = ChipBench(chipBadge(people: 3), cards: deal(3))
        bench.printer.staysOnReader = true
        check("it stays: it's said", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(1))’s badge.", "The card before is still on the reader “\(ChipPrinter.inside)”", "\(PrintBench.name(0))’s card is still on the reader")), bench.words)
        check("it stays: nobody else's was written", await all(bench.press("OK"), bench.isOver(), bench.numbers.filter { !$0.isEmpty }.count == 1, bench.printer.taken == 1))
        bench.printer.desk.takeAway()
        bench.printer.forget()
        check("it stays: the only card, too", await all(bench.start { model in
            model.choice = .unprinted
            bench.window.controller.selectRecords([bench.document.design.data.records[1].id])
        }, bench.press("Cancel"), bench.start { $0.choice = .selected }, bench.print(), bench.says("Every card was sent to the printer.", "is still on the reader")), bench.words)
        _ = await bench.press("OK")
        bench.close()
    }

    // MARK: A printer or a reader with something wrong

    private static func checkStationTrouble() async {
        // Out of cards after the second.
        var bench = ChipBench(chipBadge(people: 4), cards: deal(2))
        check("out of cards: it's said", await all(bench.start(), bench.print(), bench.says("The printer is out of cards.")), bench.words)
        bench.printer.feeder = deal(2, from: 2)
        bench.printer.condition = .ready
        check("out of cards: it goes on by itself", await all(bench.isOver(), people("out of cards", bench) == [0, 1, 2, 3], isClean(bench)), bench.words)
        bench.close()
        // What it says of its last try can stay so.
        bench = ChipBench(chipBadge(people: 2), cards: [])
        check("out of cards, still: it's said", await all(bench.start(), bench.print(), bench.says("The printer is out of cards.")), bench.words)
        bench.printer.feeder = deal(2)
        bench.printer.cardTaken = { [weak bench] _ in bench?.printer.condition = .ready }
        check("out of cards, still: it can be told to go on", await all(bench.press("Go On Anyway"), bench.isOver(), people("out of cards, still", bench) == [0, 1]), bench.words)
        bench.close()

        // One that never says how it is.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        bench.printer.condition = .silent
        check("silent: no card is touched", await all(bench.start(), bench.print(), bench.says("The printer doesn’t say how it is, so DogTags can’t tell when it’s done with a card.")), bench.words)
        check("silent: the options come back", await all(bench.press("OK"), bench.says("Badges"), bench.printer.taken == 0, bench.press("Cancel"), bench.isOver()), bench.words)
        bench.close()

        // The reader's unplugged with a card on it, and between two.
        bench = ChipBench(chipBadge(people: 3), cards: deal(3, pace: .milliseconds(20)))
        bench.printer.cardTaken = { [weak bench] in if $0 == 2 { bench?.printer.desk.unplug(ChipPrinter.inside) } }
        check("unplugged: it's said", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(1))’s badge.", "“\(ChipPrinter.inside)” isn’t there")), bench.words)
        check("unplugged: the card is out", await all(bench.press("OK"), bench.isOver(), people("unplugged", bench) == [0], isClean(bench), bench.printer.came.count == 2))
        bench.close()

        // A card that's there, and never answers.
        bench = ChipBench(chipBadge(people: 2), cards: deal(1, pace: .seconds(3_600)) + deal(1, from: 1))
        let hung = Date()
        check("no answer: it isn't waited for forever", await all(bench.start(), bench.print(), bench.says("1 card wasn’t printed.", "\(PrintBench.name(0)): The reader lost the card before it was done.")), what(bench))
        check("no answer: only the other prints", await all(bench.press("OK"), bench.isOver(), people("no answer", bench) == [1], bench.printer.came.count == 2, isClean(bench)) && hung.timeIntervalSinceNow > -60, what(bench))
        bench.close()

        // The reader loses the card for a moment while it's written.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        let lost = bench.printer.feeder[0]
        lost.leave(after: 12)
        bench.printer.cardTaken = { [weak bench] in
            guard $0 == 1 else { return }
            Task {
                _ = await wait(5) { lost.isAway }
                lost.leave(after: nil)
                bench?.printer.desk.takeAway(from: ChipPrinter.inside)
                bench?.printer.desk.put(lost, on: ChipPrinter.inside)
            }
        }
        check("lost for a moment: it's written all the same", await all(bench.start(), bench.print(), bench.isOver(), people("lost for a moment", bench) == [0, 1], isClean(bench)), bench.words)
        bench.close()
        // Another is there when it looks again.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        let gone = bench.printer.feeder[0], stranger = CheckCard("04AA0000000003")
        gone.leave(after: 12)
        bench.printer.cardTaken = { [weak bench] in
            guard $0 == 1 else { return }
            Task {
                _ = await wait(5) { gone.isAway }
                bench?.printer.desk.put(stranger, on: ChipPrinter.inside)
            }
        }
        check("another in its place: it isn't written", await all(bench.start(), bench.print(), bench.says("Another card was on the reader before the first was done."), stranger.writeCount == 0), bench.words)
        check("another in its place: nobody has either number", bench.numbers.allSatisfy(\.isEmpty))
        check("another in its place: nothing's left behind", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), isClean(bench)), what(bench))
        bench.close()

        // The card's gone once it's written: its print would be on a new one.
        bench = ChipBench(chipBadge(people: 2), cards: deal(3))
        bench.printer.cardTaken = { [weak bench] _ in
            Task {
                guard await wait(10, until: { bench?.numbers.first?.isEmpty == false }) else { return }
                bench?.printer.loseCard()
            }
        }
        check("gone before its print: it's said", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(0))’s badge.", "The card was gone from the reader before it could print.", "\(PrintBench.name(0))’s card had its chip written and then wasn’t printed.")), bench.words)
        check("gone before its print: nothing printed, and nobody has its number", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), bench.printer.came.count == 1, bench.printer.came[0].job == nil, bench.numbers.allSatisfy(\.isEmpty)))
        bench.close()

        // The printer hangs up before any of the print has gone, and lets go of the card.
        bench = ChipBench(chipBadge(people: 2), cards: deal(3))
        bench.printer.gate.refuse { [weak printer = bench.printer] in await printer?.loseCard() }
        check("gone as the printer's reached again: it's said", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(0))’s badge.", "The card was gone from the reader before it could print.")), what(bench))
        check("gone as the printer's reached again: nothing printed", bench.printer.came.allSatisfy { $0.job == nil } && bench.numbers.allSatisfy(\.isEmpty), what(bench))
        check("gone as the printer's reached again: it's over", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), isClean(bench)), what(bench))
        bench.close()
        // When it's still there, it gets its print.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        bench.printer.gate.refuse {}
        check("still there as the printer's reached again: it prints", await all(bench.start(), bench.print(), bench.isOver(), people("reached again", bench) == [0, 1], isClean(bench)), what(bench))
        bench.close()

        // A card gets stuck while the printer has nothing to say.
        bench = ChipBench(chipBadge(people: 2), cards: deal(2))
        bench.printer.atWork = .seconds(3)
        bench.printer.cardCame = { [weak bench] in if $0 == 1 { bench?.printer.condition = .cardStuck } }
        check("stuck without a word: it's said", await all(bench.start(), bench.print(), bench.says("A card is stuck in the printer.")), what(bench))
        check("stuck without a word: the next isn't brought meanwhile", bench.printer.taken == 1 && bench.printer.feeder.count == 1, what(bench))
        bench.printer.condition = .ready
        // It's told to put that one out, and has nothing to say to that either.
        check("stuck without a word: somebody looks before the next", await all(bench.says("Look for a card in the printer."), bench.printer.timesEmptied <= 1, bench.press("It’s Empty")), what(bench))
        check("stuck without a word: that card is to be looked at", await all(bench.says("Look at \(PrintBench.name(0))’s card before you use it"), bench.press("OK"), bench.isOver(), people("stuck without a word", bench) == [0, 1], isClean(bench)), what(bench))
        bench.close()
        // It still says it had no cards, and then that all's well.
        bench = ChipBench(chipBadge(people: 1), cards: deal(1))
        (bench.printer.atWork, bench.printer.condition) = (.milliseconds(2_500), .noCards)
        bench.printer.cardCalled = { [weak bench] in bench?.printer.condition = .ready }
        check("well after going on: nothing's to be looked at", await all(bench.start(), bench.print(), bench.press("Go On Anyway"), bench.isOver(), people("well after going on", bench) == [0]), what(bench))
        bench.close()

        // A key that goes in the middle, with the chips' numbers on the stripes: no card can be made before its number is known.
        SigningKeys.shared.forget()
        defer { SigningKeys.shared.forget() }
        guard let key = try? await SigningKeys.shared.makeKey(named: "Front Desk") else { return check("a key", false) }
        var design = chipBadge(people: 3)
        design.front.layers.append(Layer(name: "Signed Code", content: .barcode(BarcodeContent(symbology: .qr, value: "{Number}", signing: CodeSigning(key: key.id, keyName: "Front Desk"))),
                                         placement: Placement(x: 50, y: 15, width: 30, height: 30), channel: .resinBlack))
        bench = ChipBench(design, cards: deal(3))
        bench.printer.cardCame = { [weak bench] in if $0 == 1 { bench?.printer.condition = .coverOpen } }
        check("a key goes: it starts", await all(bench.start(), bench.print(), bench.says("cover is open")), what(bench))
        SigningKeyring.shared.remove(key.id)
        bench.printer.condition = .ready
        check("a key goes: it's asked about", await bench.says("can’t be signed", "Print Anyway"), what(bench))
        check("a key goes: the others print without it", await all(bench.press("Print Anyway"), wait { bench.printer.came.count { $0.job != nil } == 3 || bench.words.contains("The print stopped") }, !bench.words.contains("The print stopped")), what(bench))
        check("a key goes: each on their own card", await people("a key goes", bench) == [0, 1, 2], what(bench))
        _ = await bench.press("OK")
        check("a key goes: it's over", await bench.isOver(), what(bench))
        bench.close()

        // Cut off while a card that's written prints: it can come out all the same, so its number is kept.
        bench = ChipBench(chipBadge(people: 3), cards: deal(4))
        bench.printer.gate.cutOff(2)
        check("cut off: it's said", await all(bench.start(), bench.print(), bench.says("The print stopped at \(PrintBench.name(1))’s badge.", "\(PrintBench.name(1))’s card was cut off partway")), bench.words)
        check("cut off: a card may be inside", await all(bench.press("OK"), bench.isOver(), DirectReach.mayHoldCard(bench.printer.printers[0], among: bench.printer.printers), !bench.numbers[1].isEmpty))
        check("cut off: that's known when DogTags is opened again", DirectReach.mayHoldCard(bench.printer.printers[0], among: bench.printer.printers))
        bench.printer.gate.open()
        check("cut off: it's put out, and the rest print", await all(bench.start { $0.choice = .unprinted }, bench.print(), bench.isOver(), people("cut off", bench) == [0, 1, 2], bench.printer.timesEmptied == 1, isClean(bench)), what(bench))
        bench.close()

        // One that doesn't put a card out when it's told.
        bench = ChipBench(chipBadge(people: 3), cards: deal(4, spoiled: [1: .locked]))
        bench.printer.putsOut = false
        check("it stays inside: it's said", await all(bench.start { $0.station.stopsAtFirst = true }, bench.print(), bench.says("There may still be a card in the printer.")), bench.words)
        check("it stays inside: that's kept", await all(bench.press("OK"), bench.isOver(), bench.printer.held != nil, DirectReach.mayHoldCard(bench.printer.printers[0], among: bench.printer.printers)))
        bench.printer.putsOut = true
        check("it stays inside: it's put out before the next print, on this badge or another", await all(bench.start { $0.choice = .unprinted }, bench.print(), bench.isOver(), people("it stays inside", bench) == [0, 1, 2], isClean(bench)), what(bench))
        bench.close()
    }

    // MARK: A printer that takes its time

    /// It can have nothing to say while it's at work, and a card can come to another reader before its own has come.
    private static func checkStationAtWork() async {
        let pace = DirectStation.pace
        defer { DirectStation.pace = pace }
        (DirectStation.pace.coming, DirectStation.pace.longest, DirectStation.pace.leaving, DirectStation.pace.puttingOut) = (.seconds(15), .seconds(30), .seconds(15), .seconds(15))

        // Somebody's card is put on the reader on the desk, which was taken for the printer's, before the printer's card has come to its own.
        var bench = ChipBench(chipBadge(people: 2), cards: deal(2)), stranger = CheckCard("04AA0000000005")
        bench.printer.atWork = .milliseconds(1_500)
        bench.printer.cardCalled = { [weak bench] in bench?.printer.desk.put(stranger, on: ChipPrinter.onDesk) }
        check("somebody's card first: it's not taken for the printer's", await all(bench.start(reader: ChipPrinter.onDesk), bench.print(), bench.says("A card came to the reader “\(ChipPrinter.inside)” while")), what(bench))
        check("somebody's card first: nothing's written on it", stranger.writeCount == 0 && bench.printer.came.allSatisfy { $0.job == nil } && bench.numbers.allSatisfy(\.isEmpty), "\(stranger.writeCount) \(what(bench))")
        check("somebody's card first: it's over", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel"), bench.isOver(), bench.printer.held == nil), what(bench))
        bench.close()
        // Nor when the printer has none to bring.
        (bench, stranger) = (ChipBench(chipBadge(people: 2), cards: []), CheckCard("04AA0000000006"))
        bench.printer.atWork = .milliseconds(500)
        bench.printer.cardCalled = { [weak bench] in bench?.printer.desk.put(stranger, on: ChipPrinter.onDesk) }
        check("somebody's card, and none in the printer: that's said", await all(bench.start(reader: ChipPrinter.onDesk), bench.print(), bench.says("The printer is out of cards.")), what(bench))
        bench.printer.desk.takeAway()
        check("somebody's card, and none in the printer: nothing's written on it", await all(bench.press("Cancel"), bench.says("Badges"), stranger.writeCount == 0, bench.press("Cancel"), bench.isOver(), isClean(bench)), "\(stranger.writeCount) \(what(bench))")
        bench.close()

        // It says nothing at all while it brings a card, prints one or puts one out, and that takes longer than it's asked a few times.
        bench = ChipBench(chipBadge(people: 3), cards: deal(3, spoiled: [1: .locked]))
        bench.printer.atWork = .seconds(9)
        check("nothing to say at work: it's waited for", await all(bench.start(), bench.print(), wait(120) { ["1 card wasn’t printed.", "The print stopped", "Look for a card"].contains(where: bench.words.contains) }, bench.words.contains("1 card wasn’t printed.")), what(bench))
        check("nothing to say at work: everybody's card is theirs", await all(bench.press("OK"), bench.isOver(), people("nothing to say at work", bench) == [0, 2], isClean(bench)), what(bench))
        bench.close()
    }

    // MARK: Backs by hand, and a badge that's closed

    private static func checkStationByHand() async {
        var bench = ChipBench(chipBadge(people: 4, back: true), cards: deal(4, spoiled: [1: .locked]))
        check("by hand: the fronts print", await all(bench.start(turnsCards: false), bench.print(), bench.says("Take out the cards that weren’t printed.", "The cards of \(PrintBench.name(1))", "That leaves 3 cards.")), bench.words)
        check("by hand: each with its own chip", await people("by hand, fronts", bench, sides: [.front], compares: true) == [0, 2, 3])
        let fronts = bench.printer.came.filter { $0.job != nil }.map(\.card), writes = fronts.map(\.writeCount)
        check("by hand: the others are turned over", await all(bench.press("OK"), bench.says("Turn the Cards Over", "Wait until all 3 fronts have printed")), bench.words)
        bench.printer.forget()
        bench.printer.feeder = fronts.reversed()
        check("by hand: the backs print", await all(bench.press("Print Backs"), bench.says("1 card wasn’t printed."), bench.press("OK"), bench.isOver()), bench.words)
        let backs = bench.printer.came, records = bench.document.design.data.records
        check("by hand: no chip is written twice", bench.printer.taken == 0 && fronts.map(\.writeCount) == writes)
        check("by hand: each on its own card", backs.map { ObjectIdentifier($0.card) } == fronts.reversed().map(ObjectIdentifier.init))
        await compare("by hand, backs", bench.printer.real, backs.compactMap(\.job), of: bench, [3, 2, 0].map { records[$0] }, [.back], PrinterChoices(turnsCards: false))
        bench.close()

        // Its window goes, at the reader and as a card prints.
        let cards = deal(3, pace: .milliseconds(20))
        bench = ChipBench(chipBadge(people: 3), cards: cards)
        bench.printer.cardTaken = { [weak bench] in if $0 == 2 { bench.map { PrintBench.close($0.document) } } }
        let printer = bench.printer
        check("closed at the reader: it starts", await all(bench.start(), bench.print()))
        check("closed at the reader: the card is put out", await wait { printer.came.count == 2 && !DirectReach.isPrinting(to: printer.printers[0]) } && printer.came[1].job == nil && printer.held == nil, "\(printer.came.count)")
        check("closed at the reader: nothing's left behind", await wait { isClean(bench) })
        check("closed at the reader: nor waiting", EncodeCardsModel.take(for: printer))
        EncodeCardsModel.letGo(by: printer)
        printer.desk.putAway()
    }

    // MARK: The numbers in the badge

    /// One undo step for a print, however often the badge is saved on the way.
    private static func checkNumbersKept() async {
        let (document, window) = PrintBench.open(chipBadge(people: 3)), controller: DesignController = window.controller, field = document.design.data.field(named: "Chip")!.id
        defer { PrintBench.close(document) }
        let ids = document.design.data.records.map(\.id), start = document.design, print = UUID()
        func numbers() -> [String] { document.design.data.records.map { $0[field] } }
        check("numbers: the first goes in", controller.keepPrintedChipNumber("1", in: field, of: ids[0], print: print) && numbers() == ["1", "", ""])
        document.updateChangeCount(.changeCleared)
        check("numbers: saved", !document.hasUnautosavedChanges)
        check("numbers: one after a save needs saving", controller.keepPrintedChipNumber("2", in: field, of: ids[1], print: print) && document.hasUnautosavedChanges)
        UndoSteps.end()
        try? await Task.sleep(for: .milliseconds(100))
        document.undoManager?.undo()
        try? await Task.sleep(for: .milliseconds(50))
        check("numbers: one step takes them all back", document.design == start, "\(numbers())")
        check("numbers: and that needs saving", document.hasUnautosavedChanges)
        document.undoManager?.redo()
        check("numbers: they come back together", numbers() == ["1", "2", ""], "\(numbers())")
        check("numbers: the next print's are a step of their own", controller.keepPrintedChipNumber("3", in: field, of: ids[2], print: UUID()))
        UndoSteps.end()
        try? await Task.sleep(for: .milliseconds(100))
        document.undoManager?.undo()
        check("numbers: which goes by itself", numbers() == ["1", "2", ""], "\(numbers())")

        // An edit, a save, a number, a save, and another number in the same step. Taking the numbers back counts as one change, and so does the
        // edit, though the file has both the edit and a number.
        let last = UUID()
        controller.perform("Edit") { $0.data.records[2][$0.data.fields[0].id] = "Somebody Else" }
        UndoSteps.end()
        try? await Task.sleep(for: .milliseconds(100))
        document.updateChangeCount(.changeCleared)
        _ = controller.keepPrintedChipNumber("5", in: field, of: ids[0], print: last)
        document.updateChangeCount(.changeCleared)
        let saved = document.design
        _ = controller.keepPrintedChipNumber("6", in: field, of: ids[1], print: last)
        for (name, isUndo) in [("the numbers are back", true), ("the edit too", true), ("the edit again", false), ("the numbers again", false)] {
            UndoSteps.end()
            try? await Task.sleep(for: .milliseconds(100))
            if isUndo { document.undoManager?.undo() } else { document.undoManager?.redo() }
            try? await Task.sleep(for: .milliseconds(100))
            check("numbers: with an edit and two saves, \(name): there's something to save", document.design == saved || document.hasUnautosavedChanges)
        }
        check("numbers: nobody's isn't kept", !controller.keepPrintedChipNumber("4", in: field, of: BadgeRecord().id, print: print))
    }
}
#endif
