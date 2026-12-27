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
        case .filesAndOthers: "The badge has files for a MIFARE DESFire card along with messages or sectors, and no card takes both. Take one or the other out."
        case let .badFile(application, file):
            "No card has a file \(file) in application \(ChipFile.hex(application)). Applications go from 1 to FFFFFF, and files from 0 to 31."
        case let .fileTooLong(file, count, most): "What goes in file \(file) takes \(count.formatted()) bytes, and there’s room for \(most.formatted()). Make it shorter."
        case let .filesOverlap(application, file): "Two things go in file \(file) of application \(ChipFile.hex(application)). Give one of them another file."
        case let .needsKey(application): "Application \(ChipFile.hex(application)) needs keys only your organization has. Choose the ones to change it, write it and read it with."
        case let .keysDiffer(application):
            "The files in application \(ChipFile.hex(application)) have different keys to change it with, or only some have keys for each card. Choose the same for all of them."
        case let .tooManyKeys(application): "The files in application \(ChipFile.hex(application)) have too many different keys: it takes 14. Use some of them more than once."
        case let .needsDESFire(kind):
            "This card\(kind == .other(nil) ? "" : " (\(kind.title))") has no files DogTags can write. Use a MIFARE DESFire card, EV1 or later."
        case let .wrongFileKey(application, use):
            "The key chosen \(Self.words(for: use)) application \(ChipFile.hex(application)) isn’t the one this card has. Choose another key or another card: cards can close for good after many wrong keys."
        case let .otherApplication(application):
            "This card already has an application \(ChipFile.hex(application)), and it isn’t set up like the badge’s. Give the badge’s another number, or use another card."
        case let .otherFile(application, file):
            "File \(file) of application \(ChipFile.hex(application)) is on this card already, and isn’t set up like the badge’s. Use another file or another card."
        case let .noRoom(needed, left): "The badge’s files take \(needed.formatted()) bytes, and this card has \(left.formatted()) left. Use another card."
        case .isFull: "This card has no room for another application or file. Use another card."
        case .isClosed: "Whoever set up this card lets nobody add anything to it. Use another card."
        case .needsNumber: "This card doesn’t give the number it was made with, so keys of its own can’t be worked out. Use another card, or the same keys for every card."
        case .isWaiting: "This card was given wrong keys, and is making everybody wait. Try it again in a few minutes."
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
        case .desfire: "This is a MIFARE DESFire card, and DogTags only writes files on those, not messages for phones or sectors. Use the kind of card the badge is set up for."
        case let .other(name):
            "DogTags can read this card’s number, but can’t write to it\(name.map { " (\($0))" } ?? ""). Use an NTAG, MIFARE Ultralight or MIFARE Classic card."
        }
    }

    private static func words(for use: ChipFile.Use) -> String {
        switch use {
        case .master: "to change"
        case .write: "to write"
        case .read: "to read"
        }
    }

    /// A reader's two answer bytes, as its manual has them.
    private static func code(_ answer: UInt16) -> String {
        ChipNumberFormat.hex.text(for: Data([UInt8(answer >> 8), UInt8(answer & 0xFF)]))
    }
}
