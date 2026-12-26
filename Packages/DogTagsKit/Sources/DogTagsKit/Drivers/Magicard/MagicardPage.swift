import CryptoKit
import Foundation

/// One side of a card as its job prints it. The card lies down, seen from the side that's printed, with its top edge at the top; dots run
/// left to right from there.
struct MagicardPage {
    /// The front is what the printer takes for the front: a back printed by itself is one too, unless the printer turns the card over for it.
    var side = SideKind.front
    /// Whether the ribbon has colors for this side, and black, whether or not anything's in them.
    var hasColor = true, hasBlack = true
    /// Yellow, magenta and cyan, 0 to 255 a dot. One with nothing in it is empty.
    var dyes: [[UInt8]] = [[], [], []]
    /// 255 where black resin prints and 0 where it doesn't, or empty.
    var black: [UInt8] = []
    /// Nil for no clear coat.
    var coat: MagicardCoat?

    var isBlank: Bool { black.isEmpty && dyes.allSatisfy(\.isEmpty) }
    /// The ribbon's panels in the printer's words. A side with no panels at all is one of the black.
    var format: String { hasColor ? hasBlack ? "BGRK" : "BGR" : "K" }

    /// A time to put in a job, which has a place for one. It's made up from what's printed, so the same card always gives the same job.
    static func madeUpTime(for parts: some Sequence<Data>) -> UInt32 {
        var hash = SHA256()
        for part in parts { hash.update(data: part) }
        return 0x6000_0000 | hash.finalize().prefix(4).reduce(0) { $0 << 8 | UInt32($1) } & 0x0FFF_FFFF
    }
}

/// The clear coat over one side.
struct MagicardCoat: Hashable {
    enum Bare: String, CaseIterable { case stripe, wideStripe = "wide-stripe", chip, largeChip = "large-chip" }

    /// The place left out of it, if any.
    var bare: Bare?
    /// The number of the watermark that's pressed into it, if any.
    var watermark: Int?
    /// Whether the card goes through the other way round, so the place left out is at its opposite corner.
    var isTurned = false
}

/// What the dyes print for a design's colors.
///
/// The printer's maker has tables for this that aren't free to use, and nobody has measured a card printed by DogTags yet. So all three dyes
/// follow the same plain curve, which keeps grays as gray as the ribbon's own dyes make them. Tables measured from real cards belong here.
struct MagicardColors: Hashable {
    /// The ink for each of 256 shades, for yellow, magenta and cyan.
    var tables: [[UInt8]]

    /// One curve for all three. Above 1, light shades get more ink; 1 changes nothing, as the maker's driver does with its color correction off.
    init(gamma: Double = 1) {
        let table = (0...255).map { UInt8((pow(Double($0) / 255, 1 / max(gamma, 0.01)) * 255).rounded()) }
        tables = [table, table, table]
    }

    static let standard = MagicardColors()
}

/// What's known of one printer from its answer, which changes how a job is written.
struct MagicardSetup: Hashable {
    /// The print head's name.
    var head = "KGE2"
    /// Where the head is set to print from along the card's short side: 50 is the middle.
    var headPosition = 50
    /// What its own program calls itself, which a job repeats to it.
    var firmware = ""

    init() {}

    /// From `words`, going around by way of the app. Anything that isn't right is left as usual.
    init(_ words: [String: String]) {
        if let head = words["head"], Self.heads.contains(head) { self.head = head }
        if let position = words["head-position"].flatMap(Int.init), Self.headPositions.contains(position) { headPosition = position }
        if let firmware = words["firmware"] { self.firmware = Self.plain(firmware) }
    }

    var words: [String: String] { ["head": head, "head-position": String(headPosition), "firmware": firmware] }

    static let heads = ["KGE2", "KEE1", "KEE4"]
    /// Where a head can be set to print from. A printer that hasn't been told says 0, which stands for the middle.
    static let headPositions = 1...100

    /// A version with only what one is made of, since it's put among a job's words.
    static func plain(_ version: String) -> String {
        String(String.UnicodeScalarView(version.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "." || $0 == "-") }.prefix(24)))
    }
}
