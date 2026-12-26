#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` about what happens on the way: a printer that stops, goes away or says nothing, somebody who cancels, cards
// turned over, and what's asked before a card is used.

extension DirectCheck {
    // MARK: A printer with something wrong

    static func checkTrouble() async {
        var bench = Bench(DirectSamples.badge(people: 4))
        // Out of cards after the second, and put right a moment later.
        for (answer, words) in [("stopped cards", "The printer is out of cards. Put some in its feeder."), ("stopped ribbon", "The ribbon is used up. Put in a new one."),
                                ("stopped cover", "The printer’s cover is open. Close it to go on."), ("stopped jam", "A card is stuck in the printer."), ("stopped stripe", "The magnetic stripe couldn’t be written."),
                                ("stopped E77", "The printer says: E77")] {
            bench.printer.forget()
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == 2 { printer.answer = answer } }
            check("\(answer): it starts", await all(bench.open(), bench.print()))
            check("\(answer): it's said, and that it goes on by itself", await bench.says(words, "DogTags goes on by itself once it’s put right.", "The printer has stopped"), bench.words)
            try? await Task.sleep(for: .milliseconds(200))
            check("\(answer): nothing's sent meanwhile", bench.printer.jobCount == 2, "\(bench.printer.jobCount)")
            bench.printer.cardCame = nil
            bench.printer.answer = "ready"
            let canSpoil = answer != "stopped cards", look = "Look at \(PrintBench.name(1))’s card before you use it: it may not have come out right."
            if canSpoil {
                check("\(answer): the card that was in it is to be looked at", await bench.says("Every card was sent to the printer.", look), bench.words)
                check("\(answer): said once", await bench.press("OK"))
            }
            check("\(answer): it goes on by itself, to the end", await bench.isOver() && bench.people == names(0..<4), "\(bench.people)")
            check("\(answer): a card that may be inside is put out before the next", bench.printer.cardsOnOthers == 0 && bench.printer.timesEmptied == (answer == "stopped cards" ? 0 : 1), "\(bench.printer.timesEmptied)")
        }
        check("each print is whole in the history", bench.history.count == 6 && bench.history.allSatisfy { $0.records.count == 4 })

        // After a while it offers to go on without the printer's word: what it says could be read wrong.
        bench.printer.forget()
        bench.printer.answer = "stopped hot"
        check("cooling down is said without more to do", await all(bench.open(), bench.print(), bench.says("It goes on by itself."), !bench.words.contains("once it’s put right")), bench.words)
        check("it can be sent the card anyway", await bench.press("Go On Anyway"))
        check("one card at a time", await all(wait { bench.printer.jobCount == 1 }, bench.says("The printer is cooling down.")))
        bench.printer.answer = "busy"
        check("a printer that's busy is waited for", await wait { !bench.words.contains("cooling") } && bench.printer.jobCount == 1)
        bench.printer.answer = "ready"
        check("then the rest go", await bench.isOver() && bench.printer.jobCount == 4)

        // It goes away between two cards, and comes back in another place.
        bench.printer.forget()
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.isGone = true } }
        check("gone: it starts", await all(bench.open(), bench.print()))
        check("gone: it's said", await bench.says("Trying to reach the printer again…"), bench.words)
        bench.printer.cardCame = nil
        bench.printer.isGone = false
        check("gone: it goes on once it's back", await all(bench.says("Every card was sent to the printer."), bench.press("OK"), bench.isOver()) && bench.people == names(0..<4), "\(bench.people)")

        // It goes away in the middle of one: that card isn't sent twice.
        for (error, words) in [(DirectError.cutOff, "The printer stopped listening partway through."), (.noAnswer, "The printer didn’t answer."), (.notReached("The other end hung up."), "The other end hung up.")] {
            bench.printer.forget()
            bench.printer.fails = (3, error)
            let earlier = bench.history.count
            check("cut off: it starts", await all(bench.open(), bench.print()))
            check("cut off: it stops at that card, with why", await bench.says("The print stopped at \(PrintBench.name(2))’s badge.", words, "\(PrintBench.name(0)) and \(PrintBench.name(1)) were already sent to the printer"), bench.words)
            check("cut off: it's said that some of it may come out", await bench.says("\(PrintBench.name(2))’s card was cut off partway, so it doesn’t count as printed.", "look at it before you print it again"), bench.words)
            check("cut off: nothing more is sent", bench.printer.jobCount == 2)
            check("cut off: who was sent is in the history", bench.history.count == earlier + 1 && bench.history.last?.records.map(\.name) == names(0..<2), "\(bench.history.last?.records.map(\.name) ?? [])")
            check("cut off: it's over", await all(bench.press("OK"), bench.isOver()))
        }
        // In the middle of the very first: part of a card isn't nothing.
        bench.printer.forget()
        bench.printer.fails = (1, .cutOff)
        check("cut off at once: it's said", await all(bench.open(), bench.print(), bench.says("The print stopped at \(PrintBench.name(0))’s badge.", "\(PrintBench.name(0))’s card was cut off partway")), bench.words)
        check("cut off at once: not that nothing was sent", !bench.words.contains("Nothing was sent"), bench.words)
        check("cut off at once: it's over", await all(bench.press("OK"), bench.isOver()))
        bench.printer.fails = nil
        bench.printer.forget()
        check("cut off: the next print goes", await all(bench.open(), bench.print(), bench.isOver(), bench.printer.jobCount == 4))
        check("cut off: once the card that was left inside is out", bench.printer.timesEmptied == 1 && bench.printer.cardsOnOthers == 0, "\(bench.printer.timesEmptied)")
        bench.printer.forget()
        check("cut off: and the one after needs none of it", await all(bench.open(), bench.print(), bench.isOver(), bench.printer.timesEmptied == 0))

        // Not there to begin with: nothing's lost, and the options come back.
        bench.printer.forget()
        bench.printer.isGone = true
        let before = bench.history.count
        check("unreached: it says so", await all(bench.open(), bench.print(), bench.says("DogTags couldn’t reach the Acme Heron 2 Duo.", "Nothing answers there.")), bench.words)
        check("unreached: the options come back", await all(bench.press("OK"), bench.says("Print Directly", "Badges"), bench.history.count == before), bench.words)
        bench.printer.isGone = false
        check("unreached: and it prints from there", await all(bench.print(), bench.isOver(), bench.printer.jobCount == 4))

        // How it's set up is in its cards, and one that's changed in the middle is believed.
        bench.printer.forget()
        bench.printer.answer = "ready|Color ribbon|120|1.4|7"
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 2 { printer.answer = "ready|Color ribbon|120|1.4|9" } }
        check("set up: it prints", await all(bench.open(), bench.print(), bench.isOver()))
        let heads = bench.printer.jobs.map { $0.commands.filter { $0.hasPrefix("setup") } }
        check("set up: each card is made for how it is", heads == [["setup head=7"], ["setup head=7"], ["setup head=9"], ["setup head=9"]], "\(heads)")
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")

        // It takes half a card and no more.
        bench.printer.forget()
        bench.printer.isStuck = true
        check("stalled: it's said", await all(bench.open(), bench.print(), bench.says("The printer has taken nothing for a while.")), bench.words)
        bench.printer.isStuck = false
        check("stalled: it goes on", await bench.isOver() && bench.printer.jobCount == 4)

        // Another print has it.
        _ = await DirectReach.take(bench.finder.printers[0])
        check("in use: it says so", await all(bench.open(), bench.print(), bench.says("DogTags is already printing to the Acme Heron 2 Duo.")), bench.words)
        DirectReach.giveBack(bench.finder.printers[0])
        check("in use: the options come back", await all(bench.press("OK"), bench.says("Badges"), bench.press("Cancel")))
        bench.close()

        // One that never says how it is, one that can't, and one whose answers can't be read. None of them is waited for: a pause here would
        // be longer than the check's patience.
        let pace = DirectPrinting.pace
        var told: [String] = []
        DirectPrinting.announced = { told.append($0) }
        defer { (DirectPrinting.pace, DirectPrinting.announced) = (pace, nil) }
        (DirectPrinting.pace.busy, DirectPrinting.pace.stopped) = (.seconds(200), .seconds(200))
        let silent = DirectProgressSheet.silence(ofOneThatAnswers: false), quiet = DirectProgressSheet.silence(ofOneThatAnswers: true)
        for (name, hears, isMute, answer) in [("says nothing", true, true, "ready"), ("only takes", false, true, "ready"), ("says nonsense", true, false, "E42|Color ribbon|50|1.4|7")] {
            bench = Bench(DirectSamples.badge(people: 6))
            (bench.printer.hears, bench.printer.isMute, bench.printer.answer, bench.printer.pace) = (hears, isMute, answer, .milliseconds(200))
            told = []
            check("\(name): it starts", await all(bench.open(), bench.print()))
            check("\(name): it's said", await bench.says(silent), bench.words)
            check("\(name): every card goes, with no pause", await all(wait { bench.printer.jobCount == 6 }, bench.isOver(), bench.people == names(0..<6)), "\(bench.people)")
            check("\(name): VoiceOver has it once", told.count { $0 == silent } == 1 && !told.contains(quiet), "\(told)")
            bench.close()
        }
        // One that answers now and then: that's said once as well, and stays.
        bench = Bench(DirectSamples.badge(people: 6))
        bench.printer.pace = .milliseconds(200)
        told = []
        bench.printer.cardCame = { [printer = bench.printer] in printer.answer = $0.isMultiple(of: 2) ? "ready" : "E42" }
        check("now and then: it's said", await all(bench.open(), bench.print(), bench.says(quiet)), bench.words)
        check("now and then: every card goes, with no pause", await all(wait { bench.printer.jobCount == 6 }, bench.isOver(), bench.people == names(0..<6)), "\(bench.people)")
        check("now and then: VoiceOver has it once", told.count { $0 == quiet || $0 == silent } == 1, "\(told)")
        bench.printer.cardCame = nil
        bench.close()
        DirectPrinting.pace = pace
        // What it had stopped for isn't taken to be over for one answer that's lost.
        bench = Bench(DirectSamples.badge(people: 2))
        bench.printer.answer = "stopped cover"
        check("lost answers: it's stopped", await all(bench.open(), bench.print(), bench.says("cover is open")), bench.words)
        bench.printer.willAnswer(["???", "???"])
        try? await Task.sleep(for: .milliseconds(200))
        check("lost answers: it still is", bench.printer.jobCount == 0 && bench.words.contains("cover is open"), bench.words)
        bench.printer.answer = "???"
        check("lost answers: but it doesn't hang on it", await bench.isOver() && bench.printer.jobCount == 2, "\(bench.printer.jobCount)")
        bench.close()
    }

    // MARK: A card that's left inside

    /// A card that was cut off can still be in the printer, and the next would print on it. It's put out, or somebody looks.
    static func checkLeftInside() async {
        let question = "Look for a card in the printer.", empty = "It’s Empty"
        // One that can't be told to, and one that says nothing after it was told: it may have taken that for more of the card.
        for (name, printer, isMute) in [("one that can't be told", DirectSamples.printer("Egret 3"), false), ("one that says nothing", DirectSamples.printer("Heron 2 Duo"), true)] {
            var design = DirectSamples.badge(people: 3)
            design.back = nil
            let bench = Bench(design, on: [printer])
            bench.printer.fails = (2, .cutOff)
            check("left inside, \(name): a card is cut off", await all(bench.open(), bench.print(), bench.says("The print stopped at \(PrintBench.name(1))’s badge."), bench.press("OK"), bench.isOver(), bench.printer.holdsCard), bench.words)
            (bench.printer.fails, bench.printer.isMute) = (nil, isMute)
            bench.printer.forget()
            check("left inside, \(name): somebody has to look", await all(bench.open(), bench.print(), bench.says(question, "Turn the printer off, take out any card that’s left in it, and turn it on again.")), bench.words)
            check("left inside, \(name): nothing has gone, and Return doesn't say it's empty", bench.printer.jobCount == 0 && bench.sheet?.defaultButtonCell == nil)
            check("left inside, \(name): Cancel goes back", await all(bench.press("Cancel"), bench.says("Badges", "Copies"), bench.printer.jobCount == 0), bench.words)
            check("left inside, \(name): it's asked again", await all(bench.print(), bench.says(question)), bench.words)
            bench.printer.holdsCard = false
            check("left inside, \(name): then it prints", await all(bench.press(empty), bench.isOver(), bench.printer.jobCount == 3), bench.words)
            check("left inside, \(name): on cards of their own", bench.printer.cardsOnOthers == 0)
            bench.printer.forget()
            check("left inside, \(name): and isn't asked again", await all(bench.open(), bench.print(), bench.isOver(), bench.printer.jobCount == 3), bench.words)
            bench.close()
        }

        // Stopped with its last card inside, and nobody waited: the next print, a test card's or another badge's, puts it out.
        var bench = Bench(DirectSamples.badge(people: 2))
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 2 { printer.answer = "stopped jam" } }
        check("left inside at the end: it's said", await all(bench.open(), bench.print(), bench.says("A card is stuck in the printer."), bench.press("Don’t Wait"), bench.says("Look at"), bench.press("OK"), bench.isOver()), bench.words)
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        bench.printer.forget()
        let window = bench.window.window!
        PrintDirectlyFlow(testCardFor: bench.finder.printers[0], on: window).showOptions()
        check("left inside at the end: a test card puts it out first", await all(bench.says("Print Test Card Directly", "Ready"), bench.print(), bench.isOver(), bench.printer.jobCount >= 1, bench.printer.timesEmptied == 1, bench.printer.cardsOnOthers == 0), bench.words)
        bench.close()

        // One that says a card is stuck before this print has sent any: it's from one that nobody waited for.
        bench = Bench(DirectSamples.badge(people: 2))
        (bench.printer.holdsCard, bench.printer.answer) = (true, "stopped jam")
        check("left inside before: it's said", await all(bench.open(), bench.print(), bench.says("A card is stuck in the printer.")), bench.words)
        bench.printer.answer = "ready"
        check("left inside before: it's put out first", await all(bench.isOver(), bench.printer.jobCount == 2, bench.printer.timesEmptied == 1, bench.printer.cardsOnOthers == 0), bench.words)
        bench.close()

        // The same printer, found another way or not.
        let printer = DirectSamples.printer("Heron 1"), moved = DirectSamples.printer("Heron 1", called: "Moved"), other = DirectSamples.printer("Heron 2 Duo")
        DirectReach.forgetCards()
        DirectReach.noteCard(in: printer)
        check("left inside: moved to another port", DirectReach.mayHoldCard(moved, among: [moved, other]) && DirectReach.mayHoldCard(printer, among: [printer]))
        check("left inside: beside it, it's another printer", !DirectReach.mayHoldCard(moved, among: [printer, moved]) && !DirectReach.mayHoldCard(other, among: [other]))
        let networked = DirectSamples.printer("Heron 1", called: "Networked", .address("192.168.1.40", port: 9100))
        check("left inside: found on the network as well, it can be the same one", DirectReach.mayHoldCard(networked, among: [printer, networked]))
        DirectReach.noteEmpty(moved, among: [moved, other])
        check("left inside: once it's empty, it is", !DirectReach.mayHoldCard(moved, among: [moved]))
        check("left inside: one that was away meanwhile can have its card still", DirectReach.mayHoldCard(printer, among: [printer, moved]))
        DirectReach.noteEmpty(printer, among: [printer])
        check("left inside: until that one's empty too", !DirectReach.mayHoldCard(printer, among: [printer]))
        // Left over the cable, and printed to over the network, or the other way round, with both there.
        for order in [[printer, networked], [networked, printer]] {
            var design = DirectSamples.badge(people: 1)
            design.back = nil
            bench = Bench(design, on: order)
            bench.printer.fails = (1, .cutOff)
            _ = await bench.open()
            bench.flow?.model.pick(order[0].id)
            check("left inside, two ways: a card is cut off", await all(bench.print(), bench.says("The print stopped at"), bench.press("OK"), bench.isOver(), bench.printer.holdsCard), bench.words)
            check("left inside, two ways: it's kept for when DogTags is opened again", UserDefaults(suiteName: "DTDirectCheck")?.data(forKey: "CardsLeftInPrinters") != nil)
            bench.printer.fails = nil
            bench.printer.forget()
            _ = await bench.open()
            bench.flow?.model.pick(order[1].id)
            check("left inside, two ways: it's put out first", await all(bench.print(), bench.isOver(), bench.printer.jobCount == 1, bench.printer.timesEmptied == 1, bench.printer.cardsOnOthers == 0), "\(bench.printer.timesEmptied) \(bench.printer.cardsOnOthers) \(bench.words)")
            bench.close()
        }

        // DogTags is quit by force in the middle of a card, or while the printer is stopped with one: it's known already.
        bench = Bench(DirectSamples.badge(people: 2))
        func isKnown() -> Bool { DirectReach.mayHoldCard(bench.finder.printers[0], among: bench.finder.printers) }
        bench.printer.isStuck = true
        check("left inside, quit by force: known while a card goes", await all(bench.open(), bench.print(), bench.says("card is printing"), wait(5) { isKnown() }), bench.words)
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped jam" } }
        bench.printer.isStuck = false
        check("left inside, quit by force: and while the printer is stopped", await bench.says("A card is stuck in the printer.") && isKnown(), bench.words)
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        check("left inside, quit by force: and not once it's over", await all(bench.says("Look at"), bench.press("OK"), bench.isOver()) && !isKnown(), bench.words)
        bench.close()

        // What's only waited for isn't a card inside.
        bench = Bench(DirectSamples.badge(people: 3))
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped hot" } }
        check("cooling down: nothing's put out", await all(bench.open(), bench.print(), bench.says("It goes on by itself.")), bench.words)
        bench.printer.answer = "ready"
        check("cooling down: and it goes on", await all(bench.isOver(), bench.printer.timesEmptied == 0, bench.printer.jobCount == 3))
        bench.close()
    }

    // MARK: Somebody stops it

    static func checkStopping() async {
        let bench = Bench(DirectSamples.badge(people: 5))
        bench.printer.pace = .milliseconds(600)
        check("Cancel: it starts", await all(bench.open(), bench.print(), bench.says("\(PrintBench.name(1))’s card is printing")), bench.words)
        check("Cancel: it stops after the card on its way", await all(bench.press("Cancel"), bench.says("Stopping after \(PrintBench.name(1))’s card…", "Stop Now")), bench.words)
        check("Cancel: and says how far it came", await bench.says("Printing was canceled.", "\(PrintBench.name(0)) and \(PrintBench.name(1)) were already sent to the printer",
                                                                    "To print the other 3 badges, choose Print Directly in the File menu, and then “Not Yet Printed”."), bench.words)
        check("Cancel: two cards came", bench.printer.jobCount == 2 && bench.history.last?.records.map(\.name) == names(0..<2))
        check("Cancel: that's all", await all(bench.press("OK"), bench.isOver()))

        // The rest are the ones not yet printed.
        bench.printer.pace = .zero
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.choice = .unprinted
        check("Not Yet Printed prints the rest", await all(bench.print(), bench.isOver(), bench.people == names(2..<5)), "\(bench.people)")
        check("Cancel: no card was left inside", bench.printer.timesEmptied == 0)
        bench.document.editHistory { $0.jobs = [] }

        // Half a card.
        bench.printer.forget()
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.isStuck = true } }
        check("Stop Now: it starts", await all(bench.open(), bench.print(), bench.says("\(PrintBench.name(1))’s card is printing"), bench.press("Cancel")))
        check("Stop Now: doesn't wait for the card", await all(bench.press("Stop Now"), bench.says("Printing was canceled.", "\(PrintBench.name(0)) was already sent", "\(PrintBench.name(1))’s card was cut off partway, so it doesn’t count as printed.")), bench.words)
        (bench.printer.cardCame, bench.printer.isStuck) = (nil, false)
        check("Stop Now: that card doesn't count as printed", bench.history.count == 1 && bench.history[0].records.map(\.name) == names(0..<1), "\(bench.history)")
        check("Stop Now: it's over", await all(bench.press("OK"), bench.isOver(), bench.printer.connections.now == 0), "\(bench.printer.connections)")

        // The next is on a card of its own.
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.choice = .unprinted
        check("Stop Now: then the rest print, once that card is out", await all(bench.print(), bench.isOver(), bench.people == names(1..<5), bench.printer.timesEmptied == 1, bench.printer.cardsOnOthers == 0), "\(bench.people) \(bench.printer.timesEmptied)")
        bench.document.editHistory { $0.jobs.removeLast() }

        // Before anything has gone, and while it's stopped.
        bench.printer.forget()
        bench.printer.answer = "stopped cards"
        check("canceled before the first card, the options come back", await all(bench.open(), bench.print(), bench.says("The printer is out of cards."), bench.press("Cancel"), bench.says("Badges", "Sides")), bench.words)
        check("and nothing was sent", bench.printer.jobCount == 0 && bench.history.count == 1)
        check("Escape closes them", await { PrintBench.press("\u{1B}", code: 53, in: bench.sheet!); return await wait { bench.sheet == nil } }())
        bench.printer.answer = "ready"

        // The last card isn't waited for unless somebody wants to.
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 5 { printer.answer = "busy" } }
        check("the last card is waited for", await all(bench.open(), bench.print(), bench.says("The last card is coming out…", "Don’t Wait")), bench.words)
        check("or not", await all(bench.press("Don’t Wait"), bench.isOver(), bench.history.last?.records.count == 5))
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")

        // Copies that are cut short are noted as many as there are.
        bench.printer.forget()
        bench.document.editHistory { $0.jobs = [] }
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 4 { printer.answer = "stopped cards" } }
        _ = await bench.open()
        bench.flow?.model.copies = 3
        check("copies: canceled in the middle of a person's", await all(bench.print(), bench.says("The printer is out of cards."), bench.press("Cancel"), bench.says("Printing was canceled."), bench.press("OK"), bench.isOver()))
        check("copies: each person's as many as came", Set(bench.history.map { "\($0.records.map(\.name)) \($0.copies)" }) == ["\(names(0..<1)) 3", "\(names(1..<2)) 1"], "\(bench.history)")
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")

        // Its window goes.
        bench.printer.forget()
        bench.printer.pace = .milliseconds(100)
        check("closed: it starts", await all(bench.open(), bench.print(), wait { bench.printer.jobCount == 1 }))
        bench.close()
        check("a badge that's closed stops its print", await wait { bench.flow?.progress == nil && !DirectReach.isPrinting(to: bench.finder.printers[0]) && bench.finder.lookers == 0 } && bench.printer.jobCount < 5,
              "\(bench.printer.jobCount)")
    }

    // MARK: Cards turned over by hand

    static func checkBacks() async {
        let bench = Bench(DirectSamples.badge(people: 4), on: [DirectSamples.printer("Heron 1")])
        check("backs: it starts", await all(bench.open(), bench.print()))
        check("backs: the fronts, and then how to turn them", await bench.says("Turn the Cards Over", "\(PrintBench.name(3)), the last card printed"), bench.words)
        check("backs: four fronts, with their stripes", bench.people == names(0..<4) && bench.printer.jobs.allSatisfy { $0.sides.count == 1 }, "\(bench.people)")
        check("backs: noted already", bench.history.last?.sides == [.front] && bench.history.last?.records.count == 4)
        let fronts = bench.printer.jobs.map(\.sides[0].cyan)
        bench.printer.forget()
        check("backs: they go in the other order", await all(bench.press("Print Backs"), bench.isOver(), bench.printer.jobCount == 4))
        check("backs: nothing's written twice", bench.printer.jobs.allSatisfy { $0.tracks.isEmpty } && !bench.printer.jobs.contains { fronts.contains($0.sides[0].cyan) })
        let run = BadgeRun(design: bench.document.design, assets: AssetStore()), profile = DirectSamples.profile("Heron 1")
        let maker = try? DirectCardMaker(run: run, profile: profile, driver: HeronDriver(profile: profile), choices: PrinterChoices())
        let expected = (0..<4).reversed().map { place in (try? maker?.job(for: bench.document.design.data.records[place], sides: [.back])).flatMap(HeronDriver.read)?.sides[0].magenta }
        check("backs: each is the right person's", bench.printer.jobs.map(\.sides[0].magenta) == expected)
        check("backs: whole badges in the history", bench.history.count == 1 && bench.history[0].sides == [.front, .back] && bench.history[0].records.count == 4, "\(bench.history)")

        // The order is kept, and Cancel leaves the fronts.
        bench.printer.forget()
        check("backs: the other order", await all(bench.open(), bench.print(), bench.says("Turn the Cards Over")))
        BackOrder.set(lastCardFirst: false, forQueue: PrintDirectlyModel.queue(of: bench.finder.printers[0]))
        check("backs: canceled", await all(bench.press("Cancel"), bench.says("Printing was canceled.", "All of those cards have only their fronts.", "The first card the printer takes has to be \(PrintBench.name(0))’s")), bench.words)
        check("backs: only the fronts are noted", bench.printer.jobCount == 4 && bench.history.count == 2 && bench.history.last?.sides == [.front], "\(bench.history)")
        check("backs: it's over", await all(bench.press("OK"), bench.isOver()))
        bench.printer.forget()
        check("backs: again", await all(bench.open(), bench.print(), bench.says("Turn the Cards Over")))
        // Nobody's there when the backs are to go: the cards are waiting, so it waits for the printer.
        bench.printer.forget()
        bench.printer.isGone = true
        check("backs: a printer that's away then is waited for", await all(bench.press("Print Backs"), bench.says("Trying to reach the printer again…")), bench.words)
        bench.printer.isGone = false
        check("backs: and goes on", await bench.isOver() && bench.printer.jobCount == 4 && bench.printer.jobs.map(\.sides[0].magenta) == expected.reversed(), "\(bench.printer.jobCount)")
        bench.close()

        // A back with nothing on it is done with its front.
        var design = DirectSamples.badge(people: 2)
        design.back = CardSide(zones: [Zone(kind: .magneticStripe)])
        let bare = Bench(design, on: [DirectSamples.printer("Heron 1")])
        check("a bare back isn't printed", await all(bare.open(), bare.print(), bare.isOver(), bare.printer.jobCount == 2, bare.history.last?.sides == [.front, .back]), "\(bare.history)")
        bare.close()
    }

    // MARK: What's asked first

    static func checkQuestions() async {
        var bench = Bench(DirectSamples.badge(people: 5, spoiled: true))
        check("problems: noted in the options", await all(bench.open(), bench.says("2 badges have problems")), bench.words)
        check("problems: asked before printing", await all(bench.print(), bench.says("2 of these 5 badges have something missing or won’t print right.")), bench.words)
        check("problems: Cancel goes back", await all(bench.press("Cancel"), bench.says("Badges", "Copies"), bench.printer.jobCount == 0))
        check("problems: Show… has them too", await all(bench.press("Show…"), bench.says("Print Anyway")))
        check("problems: Print Anyway prints", await all(bench.press("Print Anyway"), bench.isOver(), bench.printer.jobCount == 5))
        check("problems: a record can be shown", await all(bench.open(), bench.print(), bench.press("Show Record"), wait { bench.sheet == nil && bench.window.controller.shownRecord?.id == bench.document.design.data.records[2].id }))
        check("problems: and then it's over", await wait { bench.finder.lookers == 0 } && bench.printer.jobCount == 5)
        bench.close()

        // A stripe that's fine by itself, and that this printer can't be sent. It isn't found out in the middle of a print.
        var design = DirectSamples.badge(people: 4)
        let pass = DataField(name: "Pass")
        design.data.fields.append(pass)
        for (index, text) in ["A1", "B2", "C!3", "D4"].enumerated() { design.data.records[index].values[pass.id] = text }
        design.stripe = MagneticStripe(track1: "{Pass}", track2: "{Number}")
        bench = Bench(design)
        let refused = "\(PrintBench.name(2))’s magnetic stripe can’t be written by this printer."
        check("refused: noted in the options", await all(bench.open(), bench.says("1 badge has a problem")), bench.words)
        check("refused: listed before anything goes, with why", await all(bench.print(), bench.says(refused, "“!”", "Print Anyway"), bench.printer.jobCount == 0), bench.words)
        check("refused: everybody's card prints anyway", await all(bench.press("Print Anyway"), bench.isOver(), bench.printer.jobCount == 4), bench.words)
        check("refused: that one with nothing on its stripe", bench.printer.jobs.map(\.tracks) == [[.one: "A1", .two: "0001"], [.one: "B2", .two: "0002"], [:], [.one: "D4", .two: "0004"]], "\(bench.printer.jobs.map(\.tracks))")
        bench.printer.forget()
        _ = await bench.open()
        bench.flow?.model.writesStripe = false
        check("refused: it doesn't matter when stripes are left alone", await all(bench.print(), bench.isOver(), bench.printer.jobCount == 4), bench.words)
        bench.close()

        // A key that goes in the middle of a print.
        SigningKeys.shared.forget()
        defer { SigningKeys.shared.forget() }
        guard let key = try? await SigningKeys.shared.makeKey(named: "Front Desk"), let secret = SigningKeyring.shared.privateKey(key.id) else { return check("a key", false) }
        bench = Bench(KeysCheck.badge(signed: CodeSigning(key: key.id, keyName: "Front Desk"), people: 3), on: [DirectSamples.printer("Heron 9 Fine")])
        func genuine(_ job: JobReading) async -> Bool {
            guard let picture = job.sides[0].picture() else { return false }
            return await Task.detached { CodeReader.texts(inPicture: picture) }.value.contains { if case .genuine = SigningKeyring.shared.check($0) { true } else { false } }
        }
        for goesOn in [false, true] {
            _ = try? SigningKeyring.shared.add(privateKey: secret, name: "Front Desk")
            bench.printer.forget()
            // It's lost once the first card has gone, when the second has been made already.
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped cover" } }
            check("a key goes: it starts", await all(bench.open(), bench.print(), bench.says("cover is open")), bench.words)
            check("a key goes: the first is signed", await { if let first = bench.printer.jobs.first { await genuine(first) } else { false } }())
            SigningKeyring.shared.remove(key.id)
            (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
            // The next one was made while the key was here, and isn't sent for that. It's asked about.
            check("a key goes: it's asked about", await bench.says("can’t be signed", "Print Anyway"), bench.words)
            let count = bench.printer.jobCount
            if goesOn {
                check("a key goes: printed without it", await all(bench.press("Print Anyway"), bench.says("Look at \(PrintBench.name(0))’s card"), bench.press("OK"), bench.isOver(), bench.printer.jobCount == 3), "\(bench.printer.jobCount) \(bench.words)")
                check("a key goes: the last has no code", await !genuine(bench.printer.jobs[2]))
            } else {
                check("a key goes: or not at all", await all(bench.press("Cancel"), bench.says("Printing was canceled."), bench.printer.jobCount == count), bench.words)
                check("a key goes: it's over", await all(bench.press("OK"), bench.isOver()))
            }
        }
        bench.close()
    }

    // MARK: Add by Address…

    static func checkAdding() async {
        let bench = Bench(DirectSamples.badge(people: 1), on: [])
        check("adding: opens", await all(bench.open(), bench.press("Add by Address…"), bench.says("Add a Printer by Its Address")), bench.words)
        check("adding: needs both", PrintBench.button("Add", in: bench.sheet)?.isEnabled == false)
        guard let adding = bench.flow?.adding else { return check("adding: has a model", false) }
        adding.address = "not an address"
        adding.kindID = "acme/heron-1"
        var told: [String] = []
        DirectPrinting.announced = { told.append($0) }
        check("adding: a wrong address is said", await all(bench.press("Add"), bench.says("“not an address” isn’t a network address.")), bench.words)
        DirectPrinting.announced = nil
        check("adding: and VoiceOver says it", told.contains { $0.hasPrefix("“not an address” isn’t a network address.") }, told.joined(separator: " / "))
        adding.address = " 192.168.1.40 "
        check("adding: it's cleared as it's typed", await wait { !bench.words.contains("isn’t a network address") })
        check("adding: back to the options with it picked", await all(bench.press("Add"), bench.says("Print Directly", "Remove"), bench.flow?.model.printer?.name == "Acme Heron 1"), bench.words)
        check("adding: by its address", bench.finder.printers.first?.way == .address("192.168.1.40", port: 9100))
        check("adding: it can go again", await all(bench.press("Remove"), bench.says("No Printer Found"), bench.finder.removed == ["net:192.168.1.40"]), bench.words)
        bench.finder.networkTrouble = "macOS isn’t letting DogTags look at your network."
        check("adding: why the network can't be looked at is only said when it's to be", !bench.words.contains("isn’t letting DogTags"))
        bench.flow?.model.looksOnNetwork = true
        check("adding: and then it is", await bench.says("isn’t letting DogTags look at your network"), bench.words)
        check("adding: Cancel goes back", await all(bench.press("Add by Address…"), bench.says("Add a Printer by Its Address"), bench.press("Cancel"), bench.says("No Printer Found")))
        check("adding: Cancel closes", await all(bench.press("Cancel"), wait { bench.sheet == nil }, bench.finder.lookers == 0))
        bench.close()
    }

    // MARK: The keyboard

    static func checkKeyboard() async {
        let bench = Bench(DirectSamples.badge(people: 3))
        let shortcut = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "Print Directly…" }
        check("⇧⌘P", shortcut?.keyEquivalent == "p" && shortcut?.keyEquivalentModifierMask == [.command, .shift])
        // As the keyboard does it: in a text field, Return finds the Print button by the event the app is handling.
        func key(_ key: String, _ code: UInt16) { if let sheet = bench.sheet { FieldsCheck.post(key, code, in: sheet) } }

        // Tab goes through the options, whatever this Mac's keyboard settings say of buttons.
        check("keyboard: opens", await bench.open())
        try? await Task.sleep(for: .milliseconds(300))
        var stops: [String] = []
        for _ in 0..<24 {
            key("\t", 48)
            try? await Task.sleep(for: .milliseconds(15))
            if let responder = bench.sheet?.firstResponder { stops.append("\(ObjectIdentifier(responder))") }
        }
        check("keyboard: Tab moves", Set(stops).count >= 1 && !stops.isEmpty, "\(Set(stops).count)")
        key("\r", 36)
        let isPrinted = await wait(10) { bench.printer.jobCount == 3 }
        check("keyboard: Return prints", isPrinted, "\(Set(stops).count) stops")
        guard isPrinted, await bench.isOver() else { return bench.close() }
        bench.printer.answer = "stopped cards"
        check("keyboard: opens again", await bench.open())
        try? await Task.sleep(for: .milliseconds(200))
        key("\r", 36)
        // The options say it's out of cards too: this is the print's own sheet.
        check("keyboard: it waits", await bench.says("The printer has stopped", "The printer is out of cards."), bench.words)
        key("\u{1B}", 53)
        check("keyboard: Escape cancels", await bench.says("Badges", "Copies"), bench.words)
        key("\u{1B}", 53)
        check("keyboard: and closes", await wait { bench.sheet == nil })

        // Add by Address… starts in its field.
        check("keyboard: Add by Address opens", await all(bench.open(), bench.press("Add by Address…"), bench.says("Add a Printer by Its Address")), bench.words)
        try? await Task.sleep(for: .milliseconds(300))
        key("\u{1B}", 53)
        check("keyboard: Escape goes back from it", await bench.says("Badges", "Copies"), bench.words)
        check("keyboard: it opens again", await all(bench.press("Add by Address…"), bench.says("Add a Printer by Its Address")), bench.words)
        try? await Task.sleep(for: .milliseconds(300))
        for (digit, code) in [("1", 18), ("0", 29), (".", 47), ("0", 29), (".", 47), ("0", 29), (".", 47), ("9", 25)] as [(String, UInt16)] { key(digit, code) }
        check("keyboard: it's typed into right away", await wait { bench.flow?.adding?.address == "10.0.0.9" }, bench.flow?.adding?.address ?? "nil")
        bench.flow?.adding?.kindID = "acme/heron-1"
        try? await Task.sleep(for: .milliseconds(200))
        key("\r", 36)
        check("keyboard: Return adds it", await all(bench.says("Badges", "Copies"), bench.finder.printers.contains { $0.way == .address("10.0.0.9", port: 9100) }), bench.words)
        key("\u{1B}", 53)
        check("keyboard: and it closes again", await wait { bench.sheet == nil })
        bench.close()
    }

    // MARK: Thousands

    static func checkMany() async {
        // One side with a name and a number: this isn't optimized, and there are thousands.
        var design = DirectSamples.badge(people: 5_000)
        design.back = nil
        design.front.layers.removeAll { ["Black", "Mark"].contains($0.name) }
        let people = design.data.records.count, bench = Bench(design)
        bench.printer.keepsJobs = false
        check("many: opens", await bench.open())
        let start = Date()
        check("many: starts", await bench.print())
        // Once it's under way, what it takes stays the same to the end.
        _ = await wait(60) { bench.printer.jobCount > 500 }
        let early = Self.memory()
        var most = early
        while bench.printer.jobCount < people - 50, Date().timeIntervalSince(start) < 1_000 {
            try? await Task.sleep(for: .milliseconds(200))
            most = max(most, Self.memory())
        }
        check("many: everyone's", await bench.isOver() && bench.printer.jobCount == people, "\(bench.printer.jobCount)")
        check("many: in the history once", bench.history.count == 1 && bench.history[0].records.count == people, "\(bench.history.map(\.records.count))")
        check("many: memory stays flat", most - early < 60, "\(Int(early)) MB, then \(Int(most)) MB")
        print(String(format: "DTDirectCheck: %d cards, %.0f MB sent, in %.1f s; %.0f MB in use, at most %.0f", people, Double(bench.printer.bytes) / 1e6, Date().timeIntervalSince(start), early, most))
        bench.close()
    }

    /// What this copy of DogTags uses, in megabytes, but for the graphics memory its windows are drawn with: macOS takes some hundreds each time
    /// one's redrawn, and gives them back soon after.
    private static func memory() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? Double(Int64(info.phys_footprint) - info.ledger_tag_graphics_footprint) / 1_048_576 : 0
    }
}
#endif
