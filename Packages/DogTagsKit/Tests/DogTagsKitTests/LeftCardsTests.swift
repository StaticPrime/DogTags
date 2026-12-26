import Foundation
import Testing
@testable import DogTagsKit

/// The next card never prints on one that was left inside, whichever way the printer is found, and whether DogTags was closed in between.
struct LeftCardsTests {
    @Test func oneThatWasLeft() {
        var left = LeftCards()
        #expect(!left.mayBeIn("a", model: "enduro"))
        left.emptied("a")
        #expect(left == LeftCards())
        left.note(in: "a", model: "enduro")
        #expect(left.mayBeIn("a", model: "enduro") && !left.mayBeIn("b", model: "quantum"))
        left.emptied("a")
        #expect(!left.mayBeIn("a", model: "enduro") && !left.mayBeIn("b", model: "enduro"))
        // Another time is another card.
        left.note(in: "a", model: "enduro")
        #expect(left.mayBeIn("a", model: "enduro"))
    }

    /// The same printer can be found over USB, on the network and as one of macOS's, even at the same time.
    @Test func theSamePrinterFoundAnotherWay() {
        var left = LeftCards()
        left.note(in: "usb:1", model: "enduro")
        #expect(left.mayBeIn("net:1", model: "enduro") && left.mayBeIn("usb:2", model: "enduro"))
        // Another one that's plugged in beside it can't be it.
        #expect(!left.mayBeIn("usb:2", model: "enduro", others: ["usb:1"]) && left.mayBeIn("usb:1", model: "enduro", others: ["usb:2"]))
        // That one is empty says nothing of another, which may have been away all along.
        left.emptied("net:1")
        #expect(!left.mayBeIn("net:1", model: "enduro") && left.mayBeIn("usb:1", model: "enduro") && left.mayBeIn("usb:2", model: "enduro"))
        // One that's left after that counts again.
        left.note(in: "usb:2", model: "enduro")
        #expect(left.mayBeIn("net:1", model: "enduro"))
        for id in ["usb:1", "usb:2"] { left.emptied(id) }
        #expect(["usb:1", "usb:2", "net:1"].allSatisfy { !left.mayBeIn($0, model: "enduro") })
    }

    @Test func itCanBeSaved() throws {
        var left = LeftCards()
        left.note(in: "usb:1", model: "enduro")
        left.note(in: "usb:2", model: "enduro")
        left.emptied("net:1")
        let read = try JSONDecoder().decode(LeftCards.self, from: JSONEncoder().encode(left))
        #expect(read == left && read.mayBeIn("usb:1", model: "enduro") && !read.mayBeIn("net:1", model: "enduro"))
    }
}
