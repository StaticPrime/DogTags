import DogTagsKit
import Foundation

/// What the smart card screens call things.
nonisolated enum ChipWords {
    /// Several things in a sentence: "a, b, and c".
    static func list(_ things: [String]) -> String { things.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }

    /// A reader's own name, on one line and no longer than there's room for: the reader says it, so it can be anything.
    static func name(ofReader name: String) -> String {
        let name = CodeAnswer.shown(String(name.prefix(200)))
        return name.isEmpty ? "Card Reader" : name.count > 60 ? name.prefix(59) + "…" : name
    }

    /// What anybody close by could do as new cards get their keys, before a stack of them does.
    static let privately = "Set up new cards somewhere private. They get their first keys by radio, and a receiver close by could pick those up."
    /// What has to be known before a stack of cards is written.
    static let untriedFiles = "Nobody has tried DogTags with a real MIFARE DESFire card yet, so begin with one you can spare, and try it on your doors."

    /// Which cards have room for messages this long.
    static func fits(_ bytes: Int) -> String {
        let able = ChipRoom.phoneCards.filter { $0.room >= bytes }.map(\.title), unable = ChipRoom.phoneCards.filter { $0.room < bytes }.map(\.title)
        if able.isEmpty { return "No card has room for that: the largest holds \(ChipRoom.most.formatted())." }
        if unable.isEmpty { return "\(list(able)) cards all have room for that." }
        return "\(list(able)) cards have room for that. \(list(unable)) cards don’t."
    }
}

extension ChipNumberFormat {
    /// A made-up number, as long as most cards have, written this way.
    nonisolated var example: String { text(for: Data([0x04, 0xA2, 0xB3, 0xC4, 0xD5, 0xE6, 0x80])) }

    var title: String {
        switch self {
        case .hex: "Letters and digits"
        case .hexReversed: "Letters and digits, back to front"
        case .decimal: "Digits only"
        case .decimalReversed: "Digits only, back to front"
        }
    }
}

extension ChipError {
    /// Whether it's how the badge is set up that's wrong, whoever the card is for and whichever card it is.
    nonisolated var isAboutRecipe: Bool {
        switch self {
        case .sectorsOverlap, .messagesAndSectors, .filesAndOthers, .badFile, .filesOverlap, .needsKey, .keysDiffer, .tooManyKeys: true
        default: false
        }
    }
}

/// What's said while cards are encoded, besides that all's well.
struct EncodeProblem: Equatable {
    /// What a button does about it, for a card that's on the reader or a person whose turn it is.
    enum Way: Equatable {
        case tryAgain
        /// The card that was on the reader before its person's turn came is theirs.
        case useCard
        /// The card was somebody else's, and becomes this person's.
        case giveCard
        /// It isn't the card that refused a key, though it doesn't say so.
        case isAnother
        case writeAnyway

        var title: String {
            switch self {
            case .tryAgain: "Try Again"
            case .useCard: "Use This Card"
            case .giveCard: "Use It Anyway"
            case .isAnother: "It’s Another Card"
            case .writeAnyway: "Write It Anyway"
            }
        }
    }

    var title: String
    /// What to do.
    var detail: String
    var way: Way?
    /// Whether another card won't help: it's what's written that's wrong.
    var isAboutWords = false
    /// Whether it's nobody's mistake, so there's no sound for it.
    var isQuiet = false
}

/// The card somebody put down is another person's.
struct CardIsTaken: Error, Equatable {
    /// Whose; nil for a card that's the same for everybody.
    var name: String?
    /// Whether it was done in this batch, rather than known by the number in their record.
    var isJustDone: Bool
    /// Whether that's only known by what's written on it, since it gives another number each time.
    var isByWords = false
}

enum EncodeWords {
    /// What went wrong with a person's card, and what to do. It never has a key, a card's number or what's on a card in it.
    ///
    /// - Parameter name: Whose card it is; nil for a badge that's the same for everybody.
    static func problem(_ error: any Error, for name: String?) -> EncodeProblem {
        let whose = name.map { "\($0)’s" } ?? "the"
        switch error {
        case let error as CardIsTaken where error.isByWords:
            let owner = error.name ?? "somebody else"
            return EncodeProblem(title: "This card has what was written for \(owner).",
                                 detail: "It gives another number each time it’s read, so it can be the one that’s done already. Take it away, and put \(whose) card on the reader.", way: .giveCard)
        case let error as CardIsTaken where error.isJustDone:
            guard let owner = error.name else { return EncodeProblem(title: "This card is done already.", detail: "Take it away, and put another on the reader.", way: .giveCard) }
            return EncodeProblem(title: "This is \(owner)’s card, which is done.", detail: "Take it away, and put \(whose) card on the reader.", way: .giveCard)
        case let error as CardIsTaken:
            let owner = error.name ?? "somebody else"
            return EncodeProblem(title: "This card is \(owner)’s, going by the number in their record.",
                                 detail: "Take it away, and put \(whose) card on the reader. If you use it anyway, the number is taken out of \(owner)’s record.", way: .giveCard)
        case ChipReaderError.inUse:
            return EncodeProblem(title: "Another app is using the card.", detail: "Wait until it’s done, or quit it, then try again.", way: .tryAgain)
        case ChipReaderError.noReader:
            return EncodeProblem(title: "The card reader isn’t there.", detail: "Plug it in again to go on.")
        case ChipEncodingError.noNumber:
            return EncodeProblem(title: "This card has no number of its own.", detail: "It gives another one each time it’s read, as some bank cards and phones do. Use another card.")
        case let ChipEncodingError.words(trouble): return words(trouble, for: name)
        case ChipEncodingError.mayHaveRefused:
            return EncodeProblem(title: "This may be the card whose key was wrong.",
                                 detail: "It gives another number each time it’s read, so DogTags can’t tell. Cards can close for good after many wrong keys. Use another card, or say that this is one.", way: .isAnother)
        case let ChipError.missingKey(key): return words(ChipError.missingKey(CodeAnswer.shown(key)), for: name)
        case let problem as SectorKeyProblem:
            return EncodeProblem(title: "The card keys couldn’t be read.", detail: problem.localizedDescription, isAboutWords: true)
        case let error as ChipError:
            switch error {
            // No other card helps with these.
            case _ where error.isAboutRecipe, .badLink: return words(error, for: name)
            default: break
            }
            // What went wrong, and then what to do about it.
            let said = error.localizedDescription, end = said.range(of: ". ")
            return EncodeProblem(title: end.map { said[..<$0.lowerBound] + "." } ?? said, detail: end.map { String(said[$0.upperBound...]) } ?? "", way: isWorthTrying(error) ? .tryAgain : nil)
        default:
            return EncodeProblem(title: "The card couldn’t be written.", detail: "Try again. If it goes on, use another card.", way: .tryAgain)
        }
    }

    /// Whether the same card can do better the second time. One that refused a key to its files never gets that key again.
    private static func isWorthTrying(_ error: ChipError) -> Bool {
        switch error {
        case .cardGone, .notKept, .refused, .wrongKey, .isWaiting: true
        default: false
        }
    }

    /// Something wrong with what's to be written, whichever card it's for.
    static func words(_ trouble: ChipError, for name: String?) -> EncodeProblem {
        EncodeProblem(title: "\(name.map { "\($0)’s card" } ?? "The card") can’t be written.",
                      detail: "\(trouble.localizedDescription) \(name == nil ? "" : "Skip this one for now, or stop. ")What’s written is set in Smart Card, in the Card menu.", isAboutWords: true)
    }

    /// Somebody has nothing in a field that's written.
    ///
    /// - Parameter leavesSomething: Whether something that's on their card already isn't written over then.
    static func empty(_ fields: [String], for name: String, leavesSomething: Bool) -> EncodeProblem {
        let list = ChipWords.list(fields.count > 3 ? fields.prefix(2) + ["\(fields.count - 2) more fields"] : fields)
        return EncodeProblem(title: "\(name)’s \(list) \(fields.count == 1 ? "is" : "are") empty.",
                             detail: "It’s part of what’s written. Skip this one for now and fill it in, or write the card without it."
                                 + (leavesSomething ? " If the card’s been used before, what was there stays." : ""), way: .writeAnyway, isAboutWords: true)
    }

    static let unreadable = EncodeProblem(title: "The reader can’t make this card out.", detail: "Lay it flat in the middle of the reader, by itself. If that doesn’t help, it may be a kind the reader doesn’t know.")

    static func alreadyThere(_ name: String?) -> EncodeProblem {
        EncodeProblem(title: "There’s a card on the reader already.", detail: name.map { "If it’s for \($0), use it. If it isn’t, take it away." } ?? "Use it, or take it away.", way: .useCard, isQuiet: true)
    }
}
