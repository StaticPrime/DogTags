#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` about who gets which card when something goes wrong on the way: a card that never came out, cards turned over by
// hand after one was lost, copies that were cut short, a printer that's silent for a while, and one that's found in two ways. Whoever has no
// card, or half of one, has to be told of, and nobody may get a side or a stripe that's somebody else's.

extension DirectCheck {
    static func checkWho() async {
        await checkTwoPrints()
        await checkClosedMeanwhile()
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
}
#endif
