#if DEBUG
import AppKit
import DogTagsKit

// The part of `DirectCheck` about who gets which card when something goes wrong on the way: a card that never came out, cards turned over by
// hand after one was lost, copies that were cut short, a printer that's silent for a while, and one that's found in two ways. Whoever has no
// card, or half of one, has to be told of, and nobody may get a side or a stripe that's somebody else's.

extension DirectCheck {
    static func checkWho() async {
        await checkClosedMeanwhile()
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
