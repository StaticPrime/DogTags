#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

// The part of `DirectCheck` about who gets which card when something goes wrong on the way: a card that never came out, cards turned over by
// hand after one was lost, copies that were cut short, a printer that's silent for a while, and one that's found in two ways. Whoever has no
// card, or half of one, has to be told of, and nobody may get a side or a stripe that's somebody else's.

extension DirectCheck {
    static func checkWho() async {
        await checkLostOnTheWay()
        await checkFrontsLost()
        await checkBacksStopped()
        await checkCopiesCutShort()
        await checkSilentForAWhile()
        await checkGoingOnAnyway()
        await checkStoppedTooLate()
        await checkChangedMeanwhile()
        await checkTwoPrints()
        await checkClosedMeanwhile()
        await checkBetweenSheets()
        await checkLetGo()
    }

    /// Whether something's said, and soon: all of it is a matter of moments here.
    private static func soon(_ bench: Bench, _ words: String...) async -> Bool { await wait(6) { words.allSatisfy(bench.words.contains) } }

    /// Whose backs these jobs are, by their dots; -1 for nobody's. Backs have no number to go by.
    private static func backs(_ bench: Bench, on name: String = "Heron 1") -> [Int] {
        let run = BadgeRun(design: bench.document.design, assets: AssetStore()), profile = DirectSamples.profile(name)
        let maker = try? DirectCardMaker(run: run, profile: profile, driver: HeronDriver(profile: profile), choices: PrinterChoices())
        let own = bench.document.design.data.records.map { person in (try? maker?.job(for: person, sides: [.back])).flatMap(HeronDriver.read)?.sides[0].magenta }
        return bench.printer.jobs.map { job in own.firstIndex { $0 == job.sides[0].magenta } ?? -1 }
    }

    /// Whose fronts or whole cards came, by the number on the stripe.
    private static func fronts(_ bench: Bench) -> [Int] { bench.printer.jobs.map { $0.tracks[.two].flatMap(Int.init).map { $0 - 1 } ?? -1 } }

    /// Who's in the history, with their sides and how many of each.
    private static func noted(_ bench: Bench) -> Set<String> {
        Set(bench.history.flatMap { job in job.records.map { "\($0.name) \(job.sides.map(\.rawValue).joined(separator: "+")) \(job.copies)" } })
    }

    // MARK: A card that never came out

    /// The printer goes away, or its cover's opened, while it has somebody's card. That one may be half a card or none.
    private static func checkLostOnTheWay() async {
        let bench = Bench(DirectSamples.badge(people: 4))
        for card in [1, 2, 4] {
            bench.printer.forget()
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == card { printer.isGone = true } }
            let look = "Look at \(PrintBench.name(card - 1))’s card before you use it"
            // Nobody waits for one that goes away with the last.
            check("gone after card \(card): it's said", await all(bench.open(), bench.print(), soon(bench, card == 4 ? "Every card was sent" : "Trying to reach the printer again…")), bench.words)
            (bench.printer.cardCame, bench.printer.isGone) = (nil, false)
            check("gone after card \(card): whose card it had is said at the end", await all(soon(bench, "Every card was sent to the printer.", look), bench.press("OK"), bench.isOver()), bench.words)
            check("gone after card \(card): everybody's was sent once", fronts(bench) == [0, 1, 2, 3], "\(fronts(bench))")
        }
        for (answer, problem) in [("stopped cover", "cover is open"), ("stopped noribbon", "has no ribbon in it"), ("stopped wrong", "isn’t the one chosen here")] {
            bench.printer.forget()
            DirectReach.forgetCards()
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == 2 { printer.answer = answer } }
            check("\(answer): it's said", await all(bench.open(), bench.print(), soon(bench, problem)), bench.words)
            (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
            let isSaid = await wait(5) { bench.words.contains("Look at \(PrintBench.name(1))’s card before you use it") }
            check("\(answer): the card that was put out unfinished is said", isSaid && bench.printer.timesEmptied == 1, bench.words)
            if bench.sheet != nil { _ = await bench.press("OK") }
            _ = await bench.isOver()
        }
        bench.close()
    }

    // MARK: Turned over by hand

    /// A front that got stuck isn't in the stack that's turned over. Its back would print on the next person's card, and so on to the end.
    private static func checkFrontsLost() async {
        for card in 1...4 {
            let bench = Bench(DirectSamples.badge(people: 4), on: [DirectSamples.printer("Heron 1")]), who = PrintBench.name(card - 1), others = (0..<4).filter { $0 != card - 1 }
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == card { printer.answer = "stopped jam" } }
            check("front \(card) lost: it's said", await all(bench.open(), bench.print(), soon(bench, "A card is stuck in the printer.")), bench.words)
            (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
            check("front \(card) lost: the stack is to be without it", await soon(bench, "Turn the Cards Over", "Take out \(who)’s card, if it’s there", "That has to leave 3 cards."), bench.words)
            check("front \(card) lost: whose are first and last", await soon(bench, "\(PrintBench.name(others[2])), the last card printed", "\(PrintBench.name(others[0])), the first card printed"), bench.words)
            bench.printer.forget()
            check("front \(card) lost: the backs", await all(bench.press("Print Backs"), soon(bench, "Some backs weren’t printed.", "\(who)’s front may not have come out right, so that badge has no back.")), bench.words)
            check("front \(card) lost: the backs are of the cards in the stack", backs(bench) == others.reversed(), "\(backs(bench))")
            check("front \(card) lost: that one has no back in the history", noted(bench) == Set(others.map { "\(PrintBench.name($0)) front+back 1" } + ["\(who) front 1"]), "\(noted(bench))")
            _ = await bench.press("OK")
            check("front \(card) lost: it's over", await bench.isOver())
            bench.close()
        }
        // A printer that says nothing can lose one without anybody knowing, so the cards are counted. One that answers would have said so.
        for isMute in [true, false] {
            let bench = Bench(DirectSamples.badge(people: 3), on: [DirectSamples.printer("Heron 1")])
            bench.printer.isMute = isMute
            check("fronts, silent \(isMute): the stack is turned over", await all(bench.open(), bench.print(), bench.says("Turn the Cards Over")), bench.words)
            check("fronts, silent \(isMute): whether they're to be counted", bench.words.contains("Count the cards first: there have to be 3.") == isMute, bench.words)
            check("fronts, silent \(isMute): it's over", await all(bench.press("Print Backs"), bench.isOver(), bench.printer.jobCount == 6), bench.words)
            bench.close()
        }
        // The only one there was: there's nothing to turn over.
        let bench = Bench(DirectSamples.badge(people: 1), on: [DirectSamples.printer("Heron 1")])
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped jam" } }
        _ = await all(bench.open(), bench.print(), soon(bench, "A card is stuck in the printer."))
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        check("the only front lost: it's said, and no back is asked for", await soon(bench, "The backs weren’t printed.", "\(PrintBench.name(0))’s front may not have come out right"), bench.words)
        check("the only front lost: nothing more was sent", bench.printer.jobCount == 1)
        _ = await bench.press("OK")
        check("the only front lost: it's over", await bench.isOver())
        bench.close()
    }

    /// Stopped in the middle of the backs, whoever is there has to know whose card goes in next, and after that, whose have no back.
    private static func checkBacksStopped() async {
        let bench = Bench(DirectSamples.badge(people: 4), on: [DirectSamples.printer("Heron 1")])
        _ = await all(bench.open(), bench.print(), soon(bench, "Turn the Cards Over"))
        bench.printer.forget()
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 2 { printer.answer = "stopped jam" } }
        check("backs stopped: whose card has to be next", await all(bench.press("Print Backs"), soon(bench, "A card is stuck in the printer.", "The next card to go in has to be \(PrintBench.name(1))’s")), bench.words)
        check("backs stopped: canceled", await all(bench.press("Cancel"), soon(bench, "Printing was canceled.")), bench.words)
        check("backs stopped: who has no back", await soon(bench, "\(PrintBench.name(0)) and \(PrintBench.name(1)) have only their fronts"), bench.words)
        check("backs stopped: the history", noted(bench) == ["\(PrintBench.name(0)) front 1", "\(PrintBench.name(1)) front 1", "\(PrintBench.name(2)) front+back 1", "\(PrintBench.name(3)) front+back 1"], "\(noted(bench))")
        check("backs stopped: the cards sent", backs(bench) == [3, 2], "\(backs(bench))")
        check("backs stopped: how to print the others", bench.words.contains("The first card the printer takes has to be \(PrintBench.name(0))’s"), bench.words)
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        _ = await bench.press("OK")
        check("backs stopped: it's over", await bench.isOver())
        // Those two backs by themselves are in the list's order, and the badges are whole after that.
        bench.printer.forget()
        bench.window.controller.selectRecords(Set(bench.document.design.data.records.prefix(2).map(\.id)))
        _ = await bench.open()
        bench.flow?.model.choice = .selected
        bench.flow?.model.sides = .back
        check("backs stopped: the other two", await all(bench.print(), bench.isOver()) && backs(bench) == [0, 1], "\(backs(bench)) \(bench.words)")
        // Out of cards, the last back may still be waiting for its card.
        _ = await bench.open()
        bench.flow?.model.choice = .all
        _ = await all(bench.print(), soon(bench, "Turn the Cards Over"))
        bench.printer.forget()
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped cards" } }
        check("backs out of cards: whose card has to be next", await all(bench.press("Print Backs"), soon(bench, "The next card to go in has to be \(PrintBench.name(3))’s, or \(PrintBench.name(2))’s if that one has its back already.")), bench.words)
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        check("backs out of cards: then the rest", await bench.isOver() && backs(bench) == [3, 2, 1, 0], "\(backs(bench))")
        bench.close()
    }

    // MARK: Copies

    private static func checkCopiesCutShort() async {
        for count in 1...8 {
            let bench = Bench(DirectSamples.badge(people: 3))
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == count { printer.answer = "stopped cards" } }
            _ = await bench.open()
            bench.flow?.model.copies = 3
            check("copies, \(count) sent: canceled", await all(bench.print(), soon(bench, "The printer is out of cards."), bench.press("Cancel"), soon(bench, "Printing was canceled.")), bench.words)
            let whole = count / 3, part = count % 3, who = PrintBench.name(whole)
            let words = "Only \(part) of \(who)’s 3 cards \(part == 1 ? "was" : "were") sent"
            check("copies, \(count) sent: who has too few is said", bench.words.contains(words) == (part > 0) && bench.words.contains("Only ") == (part > 0), bench.words)
            check("copies, \(count) sent: the history", noted(bench) == Set((0..<whole).map { "\(PrintBench.name($0)) front+back 3" } + (part > 0 ? ["\(who) front+back \(part)"] : [])), "\(noted(bench))")
            _ = await bench.press("OK")
            check("copies, \(count) sent: it's over", await bench.isOver())
            bench.close()
        }
    }

    // MARK: A printer that's silent for a while

    /// One that can be asked and is slow to say isn't given up on: it can get stuck later on, and the next cards would print on that one.
    private static func checkSilentForAWhile() async {
        let bench = Bench(DirectSamples.badge(people: 8))
        bench.printer.cardCame = { [printer = bench.printer] in
            if $0 == 1 { printer.isMute = true }
            if $0 == 5 { (printer.isMute, printer.answer) = (false, "stopped jam") }
        }
        check("silent for four cards: then it's stuck, and it's said", await all(bench.open(), bench.print(), bench.says("A card is stuck in the printer.")), "\(bench.printer.jobCount) \(bench.words)")
        check("silent for four cards: nothing went on top of it", bench.printer.jobCount == 5 && bench.printer.cardsOnOthers == 0, "\(bench.printer.jobCount) \(bench.printer.cardsOnOthers)")
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        check("silent for four cards: whose it was", await soon(bench, "Look at \(PrintBench.name(4))’s card before you use it"), bench.words)
        if bench.sheet != nil { _ = await bench.press("OK") }
        check("silent for four cards: everybody's was sent", await bench.isOver() && fronts(bench) == Array(0..<8), "\(fronts(bench))")
        bench.close()
    }

    // MARK: Going on anyway

    /// What it said was true: it took the card and has nothing to print it on. The one before may have been waiting for a card as well.
    private static func checkGoingOnAnyway() async {
        for (answer, words) in [("stopped cards", "out of cards"), ("stopped cover", "cover is open"), ("stopped jam", "card is stuck"), ("stopped noribbon", "has no ribbon")] {
            let bench = Bench(DirectSamples.badge(people: 3))
            bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = answer } }
            check("\(answer), gone on anyway: it's stopped", await all(bench.open(), bench.print(), soon(bench, words)), bench.words)
            check("\(answer), gone on anyway: the next goes", await all(bench.press("Go On Anyway"), wait { bench.printer.jobCount == 2 }, soon(bench, words)), bench.words)
            (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
            check("\(answer), gone on anyway: both cards are to be looked at", await soon(bench, "Every card was sent", "Look at the cards of \(PrintBench.name(0)) and \(PrintBench.name(1))"), bench.words)
            _ = await bench.press("OK")
            check("\(answer), gone on anyway: it's over", await bench.isOver() && fronts(bench) == [0, 1, 2], "\(fronts(bench))")
            bench.close()
        }
        // It was well after all: what it said was only how its last card went. There's nothing to look at.
        let bench = Bench(DirectSamples.badge(people: 7))
        bench.printer.cardCame = { [printer = bench.printer] in printer.answer = $0 == 1 ? "stopped cards" : "ready" }
        check("well after all: nothing's said", await all(bench.open(), bench.print(), soon(bench, "out of cards"), bench.press("Go On Anyway"), bench.isOver()) && fronts(bench) == Array(0..<7), bench.words)
        // Everybody is named, as nothing else says whose cards they are. The printer's well again by the last one.
        bench.printer.forget()
        bench.printer.cardCame = { [printer = bench.printer] in _ = $0; printer.answer = "stopped cards" }
        _ = await all(bench.open(), bench.print())
        for card in 1...6 { _ = await all(wait { bench.printer.jobCount == card }, bench.press("Go On Anyway")) }
        _ = await wait { bench.printer.jobCount == 7 }
        bench.printer.answer = "ready"
        check("gone on each time: everybody's named", await soon(bench, "Every card was sent") && (0..<6).allSatisfy { bench.words.contains(PrintBench.name($0)) } && !bench.words.contains(" more"), bench.words)
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        _ = await bench.press("OK")
        check("gone on each time: it's over", await bench.isOver())
        bench.close()
    }

    // MARK: Stop Now, too late

    /// The card had all gone by the time it was called off. It's printed, so it isn't to be printed again.
    private static func checkStoppedTooLate() async {
        let bench = Bench(DirectSamples.badge(people: 3))
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.isStuck = true } }
        bench.printer.finishesAnyway = true
        _ = await all(bench.open(), bench.print(), soon(bench, "\(PrintBench.name(1))’s card is printing"), bench.press("Cancel"))
        check("Stop Now, too late: canceled", await all(bench.press("Stop Now"), soon(bench, "Printing was canceled.")), bench.words)
        check("Stop Now, too late: two came", fronts(bench) == [0, 1], "\(fronts(bench))")
        check("Stop Now, too late: both count as sent", bench.words.contains("\(PrintBench.name(0)) and \(PrintBench.name(1)) were already sent") && !bench.words.contains("cut off"), bench.words)
        check("Stop Now, too late: and are in the history", noted(bench) == Set((0..<2).map { "\(PrintBench.name($0)) front+back 1" }), "\(noted(bench))")
        (bench.printer.cardCame, bench.printer.isStuck, bench.printer.finishesAnyway) = (nil, false, false)
        _ = await bench.press("OK")
        check("Stop Now, too late: it's over", await bench.isOver())
        bench.close()
    }

    // MARK: A badge that changes while it prints

    /// Records are changed, deleted, added, undone and saved while their cards print. The cards are as they were when the print began, and so
    /// is the history; whoever is new isn't in it.
    private static func checkChangedMeanwhile() async {
        let bench = Bench(DirectSamples.badge(people: 4)), ids = bench.document.design.data.records.map(\.id), number = bench.document.design.data.field(named: "Number")!.id
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("DirectCheck \(UUID().uuidString).\(BadgeFile.fileExtension)")
        defer { try? FileManager.default.removeItem(at: file) }
        bench.printer.cardCame = { [printer = bench.printer] in if $0 == 1 { printer.answer = "stopped cards" } }
        check("changed meanwhile: it's stopped after the first", await all(bench.open(), bench.print(), soon(bench, "out of cards")), bench.words)
        // The second card is made already, and the others aren't.
        let controller: DesignController = bench.window.controller
        controller.setValue("0099", for: number, in: ids[1])
        controller.setValue("0098", for: number, in: ids[2])
        controller.deleteRecords([ids[3]])
        let added = controller.addRecord()
        let isSaved = await withCheckedContinuation { done in bench.document.save(to: file, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { done.resume(returning: $0 == nil) } }
        check("changed meanwhile: it can be saved", isSaved)
        for _ in 0..<2 { bench.document.undoManager?.undo() }
        controller.deleteRecords([ids[0]])
        (bench.printer.cardCame, bench.printer.answer) = (nil, "ready")
        check("changed meanwhile: every card is as it was", await bench.isOver() && fronts(bench) == [0, 1, 2, 3], "\(fronts(bench)) \(bench.words)")
        check("changed meanwhile: and so is the history", bench.history.count == 1 && bench.history[0].records.map(\.id) == ids, "\(noted(bench))")
        check("changed meanwhile: who's new isn't in it", !bench.history.flatMap(\.records).contains { $0.id == added })
        bench.close()
    }

    // MARK: Two prints at once

    /// A printer that keeps an earlier card's tracks, found over its cable and on the network. Two badges printing to it at once, one with two
    /// tracks and one with a single one, would come out with each other's.
    private static func checkTwoPrints() async {
        guard let real = realModel("evolis", "quantum") else { return }
        func badge(_ track2: String) -> BadgeDesign {
            var design = DirectSamples.badge(people: 3)
            design.back = nil
            design.stripe = MagneticStripe(track1: "{Number}", track2: track2)
            return design
        }
        /// Whether a card without track 2 came after one with it.
        func isMixed(_ bench: Bench) -> Bool {
            let tracks = bench.printer.jobs.map { Set($0.tracks.keys.map(\.rawValue)) }
            return tracks.indices.dropFirst().contains { tracks[$0] == [1] && tracks[..<$0].contains([1, 2]) }
        }
        let cable = real.printer(id: "cable"), network = real.printer(.address("192.168.1.40", port: 9100), id: "network"), off = "I’ve Turned It Off and On"
        let twice = "DogTags is already printing to a printer that may be this one."
        for (first, second) in [(cable, network), (network, cable), (cable, cable)] {
            DirectStripes.forget()
            let bench = Bench(badge("{Number}"), on: first.id == second.id ? [cable] : [cable, network], speaking: real.tongue), name = "two prints, \(first.id) and \(second.id)"
            let other = Desk(badge(""), finding: bench.finder)
            bench.printer.pace = .milliseconds(1500)
            _ = await bench.open()
            bench.flow?.model.pick(first.id)
            let one = bench.flow
            check("\(name): the first prints", await all(bench.print(), wait { bench.printer.jobCount == 1 }), bench.words)
            check("\(name): the second opens", await other.open(), other.words)
            other.flow?.model.pick(second.id)
            _ = await other.print()
            // With or without the question about what the printer has.
            if await wait(4, until: { other.words.contains(off) || other.words.contains("DogTags is already printing") }), other.words.contains(off) { _ = await other.press(off) }
            check("\(name): the second is told to wait", await wait(8) { other.words.contains(first.id == second.id ? "DogTags is already printing to the" : twice) }, other.words)
            _ = await wait { one?.isOver != false }
            check("\(name): nobody has another's track", !isMixed(bench) && bench.printer.jobCount == 3, "\(bench.printer.jobs.map { $0.tracks.count })")
            // Then it can, once the printer has been off.
            bench.printer.pace = .zero
            _ = await other.press("OK")
            check("\(name): then it goes, once the printer has been off", await all(wait { other.words.contains("Badges") }, other.print(), wait { other.words.contains(off) }, other.press(off), other.isOver(), bench.printer.jobCount == 6), other.words)
            other.close()
            bench.close()
        }

        // Another print comes and goes while it's asked for the printer to be turned off and on: that can have been before it.
        for second in [network, cable] {
            DirectStripes.forget()
            DirectStripes.note([.one, .two], sentTo: cable)
            let bench = Bench(badge("{Number}"), on: [cable, network], speaking: real.tongue), other = Desk(badge(""), finding: bench.finder), name = "a print in between, by \(second.id)"
            _ = await other.open()
            other.flow?.model.pick(cable.id)
            check("\(name): it's asked", await all(other.print(), wait { other.words.contains(off) }), other.words)
            _ = await bench.open()
            bench.flow?.model.pick(second.id)
            let between = bench.flow
            _ = await bench.print()
            if second.id == cable.id {
                check("\(name): that one has to wait", await bench.says("DogTags is already printing to the"), bench.words)
                _ = await bench.press("OK")
                _ = await bench.press("Cancel")
                check("\(name): then it goes", await all(other.press(off), other.isOver(), bench.printer.jobCount == 3) && !isMixed(bench), other.words)
            } else {
                check("\(name): that one prints", await all(wait { between?.isOver != false }, bench.printer.jobCount == 3), bench.words)
                check("\(name): it's asked again", await all(other.press(off), wait { other.words.contains(off) }, bench.printer.jobCount == 3), other.words)
                check("\(name): and then it goes", await all(other.press(off), other.isOver(), bench.printer.jobCount == 6), other.words)
            }
            other.close()
            bench.close()
        }
        DirectStripes.forget()
    }

    // MARK: A badge that's closed while something's asked

    /// Nobody can close a badge by hand while something is on it. If it's closed some other way, whatever is up then, the print ends and the
    /// printer is free: AppKit gives no answer to an alert whose window has gone.
    private static func checkClosedMeanwhile() async {
        guard let real = realModel("evolis", "quantum") else { return }
        let printer = DirectSamples.printer("Egret 3"), byHand = DirectSamples.printer("Heron 1"), kept = real.printer()
        var plain = DirectSamples.badge(people: 3), mixed = plain
        plain.back = nil
        mixed.back = nil
        mixed.stripe = MagneticStripe(track1: "{Number}", track2: "")
        /// A name, what's printed on what, what's done to the printer first, and what's up when the badge closes.
        let cases: [(name: String, design: BadgeDesign, printer: DirectPrinter, tongue: RealTongue?, before: (Bench) -> Void, words: String)] = [
            ("a card to look for", plain, printer, nil, { DirectReach.noteCard(in: $0.finder.printers[0]) }, "Look for a card in the printer."),
            ("cards to turn over", DirectSamples.badge(people: 3), byHand, nil, { _ in }, "Turn the Cards Over"),
            ("a printer to turn off", mixed, kept, real.tongue, { DirectStripes.note([.one, .two], sentTo: $0.finder.printers[0]) }, "Turn the printer off and on first."),
            ("a printer that's out of cards", plain, byHand, nil, { $0.printer.answer = "stopped cards" }, "The printer is out of cards."),
            ("how it ended", plain, byHand, nil, { $0.printer.fails = (2, .cutOff) }, "The print stopped at"),
            ("why it can't be reached", plain, byHand, nil, { $0.printer.isGone = true }, "DogTags couldn’t reach"),
        ]
        for (name, design, printer, tongue, before, words) in cases {
            DirectStripes.forget()
            let bench = Bench(design, on: [printer], speaking: tongue)
            before(bench)
            check("closed at \(name): it's up", await all(bench.open(), bench.print(), bench.says(words)), bench.words)
            let count = bench.printer.jobCount, flow = bench.flow
            bench.close()
            let isFree = await wait(10) { !DirectReach.isPrinting(to: printer) && flow?.isOver != false && bench.printer.connections.now == 0 }
            check("closed at \(name): the printer is free, and nothing more goes", isFree && bench.printer.jobCount == count, "\(DirectReach.isPrinting(to: printer)) \(bench.printer.jobCount) of \(count)")
            if DirectReach.isPrinting(to: printer) { DirectReach.giveBack(printer) }
        }
        DirectStripes.forget()
    }

    // MARK: Between two sheets

    /// Follows a print from one sheet to the next, pressing these buttons as they come up, and does something as the sheet with this number
    /// goes, counting from 1: nothing is up then, and anybody could close the window or start something else. Every place where a print
    /// waits is looked at. Gives back whether that many went, and whether a card was sent with nothing on screen that could stop it.
    private static func follow(_ flow: PrintDirectlyFlow?, on window: NSWindow, pressing titles: [String], gap number: Int, _ act: @escaping () -> Void) async -> (found: Bool, unseen: Bool) {
        final class Seen {
            var gaps = 0, isFound = false
            let act: () -> Void
            init(_ act: @escaping () -> Void) { self.act = act }
        }
        let seen = Seen(act)
        let ended = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated {
                guard flow?.isOver == false else { return }
                seen.gaps += 1
                guard seen.gaps == number else { return }
                seen.isFound = true
                seen.act()
            }
        }
        defer { NotificationCenter.default.removeObserver(ended) }
        var isUnseen = false
        let end = Date().addingTimeInterval(40)
        while flow?.isOver == false, Date() < end {
            if window.attachedSheet == nil, let progress = flow?.progress, progress.isSending, !progress.isStopping { isUnseen = true }
            for title in titles where PrintBench.button(title, in: window.attachedSheet)?.isEnabled == true { _ = await PrintBench.press(title, in: window.attachedSheet) }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return (seen.isFound, isUnseen)
    }

    private static func checkBetweenSheets() async {
        // A printer that's asked for a while as Print is pressed, that may have a card inside, and that doesn't turn cards over: there's a gap
        // before the first card, on both sides of the question, and on both sides of the stack that's turned over.
        let presses = ["Print", "It’s Empty", "Print Backs", "OK"], printer = DirectSamples.printer("Egret 3")
        var number = 0, isFound = true
        while isFound, number < 12 {
            number += 1
            let bench = Bench(DirectSamples.badge(people: 2), on: [printer]), window = bench.window.window!
            bench.printer.isMute = true
            DirectReach.noteCard(in: printer)
            _ = await bench.open()
            let flow = bench.flow
            var sent = 0
            let result = await follow(flow, on: window, pressing: presses, gap: number) {
                sent = bench.printer.jobCount
                bench.close()
            }
            isFound = result.found
            check("gap \(number): no card goes with nothing on screen to stop it", !result.unseen)
            let isFree = await wait(12) { !DirectReach.isPrinting(to: printer) && bench.printer.connections.now == 0 && flow?.isOver != false }
            check("gap \(number): the printer is given back, and it's over", isFree, "\(DirectReach.isPrinting(to: printer)) \(bench.printer.connections.now) \(flow?.isOver as Any)")
            if isFound {
                check("gap \(number): closed, and nothing more goes", bench.printer.jobCount == sent, "\(sent), then \(bench.printer.jobCount)")
                check("gap \(number): the history has what went", bench.history.reduce(0) { $0 + $1.records.count * $1.sides.count } == sent, "\(sent) \(noted(bench))")
            } else {
                check("no gap \(number): it goes to the end", bench.printer.jobCount == 4, "\(bench.printer.jobCount)")
                bench.close()
            }
            if DirectReach.isPrinting(to: printer) { DirectReach.giveBack(printer) }
        }
        check("gaps: there are some, and they've all been tried", number > 4 && number < 12, "\(number)")

        // After some of the cards, when the printer jams and then says no more: closed before anybody is asked about it, the badge is saved with
        // the ones that went.
        var one = DirectSamples.badge(people: 4)
        one.back = nil
        for number in [2, 3] {
            let bench = Bench(one), window = bench.window.window!, printer = bench.printer
            printer.cardCame = { [weak printer] in if $0 == 2 { printer?.answer = "stopped jam" } }
            _ = await bench.open()
            let flow = bench.flow
            let mute = Task {
                _ = await wait(20) { if case .stopped = flow?.progress?.state { true } else { false } }
                printer.isMute = true
            }
            var words = ""
            let result = await follow(flow, on: window, pressing: presses, gap: number) {
                words = "\(noted(bench).sorted())"
                bench.close()
            }
            let isOver = await wait(12) { flow?.isOver != false && printer.connections.now == 0 }
            await mute.value
            check("a jam, then gap \(number): it's over, and nothing more went", result.found && !result.unseen && isOver && printer.jobCount == 2, "\(result) \(isOver) \(printer.jobCount)")
            check("a jam, then gap \(number): what went was in the history as it closed", words == "\(["\(PrintBench.name(0)) front 1", "\(PrintBench.name(1)) front 1"].sorted())", words)
        }

        // Put in the Dock in a gap: it's back, with something to press, before a card goes.
        do {
            let bench = Bench(one), window = bench.window.window!
            bench.printer.isMute = true
            bench.printer.pace = .milliseconds(300)
            _ = await bench.open()
            let flow = bench.flow
            var isHidden = false
            let watched = Task { await follow(flow, on: window, pressing: ["Print"], gap: 1) { window.miniaturize(nil) } }
            var isIn = false
            _ = await wait(20) {
                if window.isMiniaturized { isIn = true }
                if flow?.progress?.isSending == true, window.isMiniaturized || bench.sheet?.isVisible != true { isHidden = true }
                return flow?.isOver != false
            }
            let result = await watched.value
            check("in the Dock: it's back before a card goes", isIn && !isHidden && !window.isMiniaturized && bench.printer.jobCount == 4, "\(result) \(isHidden) \(window.isMiniaturized) \(bench.printer.jobCount)")
            bench.close()
        }

        // Print pressed twice, as the options go.
        do {
            let bench = Bench(one)
            _ = await bench.open()
            let flow = bench.flow
            flow?.print()
            flow?.print()
            var seen: Set<String> = []
            let isOver = await wait(15) {
                if let title = bench.sheet?.title, !title.isEmpty { seen.insert(title) } else if bench.words.contains("already printing") { seen.insert("already printing") }
                return flow?.isOver != false && bench.sheet == nil
            }
            check("Print pressed twice: it prints once, and says nothing about another print", isOver && bench.printer.jobCount == 4 && !seen.contains("already printing"), "\(isOver) \(bench.printer.jobCount) \(seen.sorted())")
            bench.close()
        }

        // The same with a test card, on a window that isn't a badge's.
        let finder = HeronFinder([printer])
        DirectSamples.begin(finder)
        let own = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 700), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        own.isReleasedWhenClosed = false
        own.makeKeyAndOrderFront(nil)
        finder.printer.isMute = true
        let test = PrintDirectlyFlow(testCardFor: printer, on: own)
        test.showOptions()
        _ = await wait(10) { PrintBench.button("Print", in: own.attachedSheet)?.isEnabled == true }
        let closed = await follow(test, on: own, pressing: presses, gap: 1) { own.close() }
        check("a test card: its window closes before the first card, and none goes", closed.found && finder.printer.jobCount == 0 && !own.isVisible, "\(finder.printer.jobCount) \(own.isVisible)")
        let isGivenBack = await wait(12) { !DirectReach.isPrinting(to: printer) && test.isOver }
        check("a test card: the printer is given back", isGivenBack)
        if DirectReach.isPrinting(to: printer) { DirectReach.giveBack(printer) }
        own.close()

        // Something else in the gap: Print Directly once more, or another sheet. The second doesn't open, and nothing goes under the other.
        let bench = Bench(DirectSamples.badge(people: 2), on: [DirectSamples.printer("Heron 2 Duo")]), window = bench.window.window!
        _ = await bench.open()
        let flow = bench.flow
        var isOffered = true, other: PhotoSheet?
        let watched = Task { await follow(flow, on: window, pressing: ["Print"], gap: 1) {
            isOffered = bench.window.validateBatchItem(NSMenuItem(title: "", action: #selector(BadgeCommands.dtPrintDirectly(_:)), keyEquivalent: "")) == true
            other = PhotoSheet.present(on: window, title: "Something Else") { _ in Text("Something else") }
        } }
        _ = await wait(10) { other != nil }
        try? await Task.sleep(for: .seconds(4))
        check("something else: Print Directly isn't offered twice", !isOffered)
        check("something else: nothing goes while it's up", bench.printer.jobCount == 0, "\(bench.printer.jobCount)")
        other?.close()
        let isSeen = await bench.says("Printing 2 Cards")
        let result = await watched.value
        check("something else: then it prints, where it can be seen", isSeen && !result.unseen && bench.printer.jobCount == 2, "\(isSeen) \(result.unseen) \(bench.printer.jobCount)")
        check("something else: and it can be opened again", await all(wait(10) { flow?.isOver != false }, bench.open()), bench.words)
        bench.close()
    }

    // MARK: Afterward

    /// Once a print is over and its badge closed, nothing keeps it: it has everybody's records and pictures.
    private static func checkLetGo() async {
        weak var document: BadgeDocument?
        var isPrinted = false
        do {
            let bench = Bench(DirectSamples.badge(people: 2), on: [DirectSamples.printer("Heron 1")])
            document = bench.document
            isPrinted = await all(bench.open(), bench.print(), bench.press("Print Backs"), bench.isOver(), bench.printer.jobCount == 4)
            bench.close()
        }
        check("afterward: it printed", isPrinted)
        check("afterward: the print is let go of", await wait(10) { PrintDirectlyFlow.latest == nil })
        check("afterward: so is the badge", await wait(10) { document == nil })
    }
}
#endif
