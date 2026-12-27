import Foundation

/// What went wrong and what to do about it, for the screen. No key, number or words of a card's are ever in it.
extension ChipError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .cardGone: "The card was taken away too soon. Put it back on the reader, and leave it there until it’s done."
        case let .wrongKind(kind): Self.words(forWrongKind: kind)
        case let .tooLong(count, most) where most <= 0: "The messages take \(count.formatted()) bytes, and this card has no room for any. Use another card."
        case let .tooLong(count, most):
            "The messages take \(count.formatted()) bytes, and there’s room for \(most.formatted()). Make them shorter"
                + (most < ChipKind.ntag216.room ? ", or use a card with more room." : ": no card has more.")
        case let .badLink(why): "A link can’t be opened by a phone. \(why)"
        case let .sectorTooLong(sector, count, most):
            "What goes in sector \(sector) takes \(count.formatted()) bytes, and there’s room for \(most.formatted()). Make it shorter, or put it in a longer sector."
        case let .badSector(sector):
            "Sector \(sector) can’t be written where the badge says: the card doesn’t have it, or that block is kept for the card’s number or its keys. Choose another."
        case let .sectorsOverlap(sector): "Two things go in the same block of sector \(sector). Move one of them."
        case .messagesAndSectors: "The badge has both messages for phones and sectors, and no card takes both. Take one or the other out."
        case let .wrongKey(sector): "The key chosen for sector \(sector) doesn’t open it to be written. Choose the card’s own key, or use another card."
        case let .missingKey(name):
            name.trimmed.isEmpty ? "A key the badge uses isn’t on this Mac. Add it, or choose another."
                : "The key “\(name.shortened(to: 40))” isn’t on this Mac. Add it, or choose another."
        case .isLocked: "This card is locked or takes a password, so it can’t be changed. Use another card."
        case .notKept: "What was written didn’t read back the same. Try again, and if it happens again, use another card."
        case let .refused(answer):
            "The reader couldn’t do that with this card\(answer == 0 ? "" : " (\(Self.code(answer)))"). Lay the card flat in the middle of the reader, and try again."
        }
    }

    private static func words(forWrongKind kind: ChipKind) -> String {
        switch kind {
        case .classic1K, .classic4K: "This is a \(kind.title) card, which has no messages for phones. Use an NTAG or MIFARE Ultralight card."
        case .ntag213, .ntag215, .ntag216, .ultralight: "This card (\(kind.title)) has no sectors. Use a MIFARE Classic card."
        case .desfire: "This is a MIFARE DESFire card, which has no messages for phones or sectors. Use the kind of card the badge is set up for."
        case let .other(name):
            "DogTags can read this card’s number, but can’t write to it\(name.map { " (\($0))" } ?? ""). Use an NTAG, MIFARE Ultralight or MIFARE Classic card."
        }
    }

    /// A reader's two answer bytes, as its manual has them.
    private static func code(_ answer: UInt16) -> String {
        ChipNumberFormat.hex.text(for: Data([UInt8(answer >> 8), UInt8(answer & 0xFF)]))
    }
}
