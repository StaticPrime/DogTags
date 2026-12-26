import Testing
@testable import DogTagsKit

/// One person's magnetic stripe never ends up on another's card, on a printer that may still have an earlier card's tracks.
struct KeptTracksTests {
    private func stripe(_ tracks: Int...) -> MagneticStripe {
        var stripe = MagneticStripe()
        for number in tracks { stripe[StripeTrack(rawValue: number)!] = "12" }
        return stripe
    }

    @Test func cardsWithTheSameTracksGoTogether() {
        let all = SharedTracks([stripe(1, 2), stripe(2, 1), stripe(1, 2)])
        #expect(all.gaps.isEmpty && all.written == [.one, .two])
        #expect(SharedTracks([stripe(3)]).gaps.isEmpty && SharedTracks([stripe(3)]).written == [.three])
        #expect(SharedTracks([]).gaps.isEmpty && SharedTracks([]).written.isEmpty)
    }

    /// Whatever the order: the first card of a print comes after the last one of another.
    @Test func aCardThatLeavesOneOutDoesnt() {
        let mixed = SharedTracks([stripe(1), stripe(1, 2), nil, stripe(1, 2), stripe(2), stripe()])
        #expect(mixed.written == [.one, .two])
        #expect(mixed.gaps == [.init(place: 0, tracks: [.two]), .init(place: 2, tracks: [.one, .two]), .init(place: 4, tracks: [.one]), .init(place: 5, tracks: [.one, .two])])
        // Nobody has them all, so nobody goes.
        #expect(SharedTracks([stripe(1), stripe(2)]).gaps.map(\.place) == [0, 1])
        // Those that are left can go without another gap turning up, in any mix there is.
        let kinds: [MagneticStripe?] = [nil, stripe(1), stripe(2), stripe(3), stripe(1, 2), stripe(1, 3), stripe(2, 3), stripe(1, 2, 3)]
        for first in kinds { for second in kinds { for third in kinds {
            let stripes = [first, second, third], shared = SharedTracks(stripes), held = Set(shared.gaps.map(\.place))
            let rest = stripes.indices.filter { !held.contains($0) }.map { stripes[$0] }
            #expect(rest.allSatisfy { ($0?.tracks ?? []) == shared.written } && SharedTracks(rest).gaps.isEmpty)
        } } }
    }

    @Test func aPrintWithNoStripesNeedsNothing() {
        let none = SharedTracks([nil, stripe(), nil])
        #expect(none.gaps.isEmpty && none.written.isEmpty)
        var sent = SentTracks()
        sent.note([.one, .two], sentTo: "a", model: "quantum")
        #expect(sent.leftOut(by: [], in: "a", model: "quantum").isEmpty)
    }

    @Test func anEarlierPrintsTracks() {
        var sent = SentTracks()
        #expect(sent.leftOut(by: [.one], in: "a", model: "quantum").isEmpty)
        sent.note([.one, .two], sentTo: "a", model: "quantum")
        #expect(sent.leftOut(by: [.one, .two], in: "a", model: "quantum").isEmpty && sent.leftOut(by: [.one, .two, .three], in: "a", model: "quantum").isEmpty)
        #expect(sent.leftOut(by: [.one], in: "a", model: "quantum") == [.two] && sent.leftOut(by: [.three], in: "a", model: "quantum") == [.one, .two])
        // Nothing's in it once it's been off, until something's sent again.
        sent.restarted("a")
        #expect(sent.leftOut(by: [.one], in: "a", model: "quantum").isEmpty)
        sent.note([.one], sentTo: "a", model: "quantum")
        #expect(sent.leftOut(by: [.two], in: "a", model: "quantum") == [.one] && sent.leftOut(by: [.one], in: "a", model: "quantum").isEmpty)
        // A print that writes more doesn't make it forget the rest.
        sent.note([.three], sentTo: "a", model: "quantum")
        #expect(sent.leftOut(by: [.three], in: "a", model: "quantum") == [.one])
        sent.note([], sentTo: "b", model: "quantum")
        #expect(sent.leftOut(by: [.three], in: "b", model: "quantum") == [.one])
    }

    /// The same printer can be found over USB, on the network and as one of macOS's, or at another USB port.
    @Test func theSamePrinterFoundAnotherWay() {
        var sent = SentTracks()
        sent.note([.one, .two], sentTo: "usb:1", model: "quantum")
        #expect(sent.leftOut(by: [.one], in: "queue:Q", model: "quantum") == [.two] && sent.leftOut(by: [.one], in: "usb:2", model: "quantum") == [.two])
        #expect(sent.leftOut(by: [.one], in: "usb:9", model: "tattoo").isEmpty)
        // Another one that's plugged in beside it can't be it.
        #expect(sent.leftOut(by: [.one], in: "usb:2", model: "quantum", others: ["usb:1"]).isEmpty)
        // Turning one off and on says nothing of the other.
        sent.restarted("usb:2")
        #expect(sent.leftOut(by: [.one], in: "usb:2", model: "quantum").isEmpty && sent.leftOut(by: [.one], in: "usb:1", model: "quantum") == [.two])
        // What it's sent after that counts again.
        sent.note([.three], sentTo: "usb:1", model: "quantum")
        #expect(sent.leftOut(by: [.one], in: "usb:2", model: "quantum") == [.three])
    }

    /// An Evolis may keep them. A Magicard's job has all its tracks in it, each time.
    @Test func whichPrintersKeepThem() throws {
        for maker in PrinterCatalog.standard.makers {
            for model in maker.models where model.direct != nil {
                let driver = try #require(PrinterProfile.direct(model, of: maker)?.directDriver)
                #expect(driver.keepsTracks == (maker.id == "evolis"), "\(maker.title(of: model))")
            }
        }
    }
}
