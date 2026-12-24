import Foundation

extension StripeTrack {
    /// The most characters a track holds between its marks.
    public var capacity: Int {
        switch self {
        case .one: 76
        case .two: 37
        case .three: 104
        }
    }

    /// The character before a track's text, which tells a reader where it starts. It's added as the track is written, and can't
    /// be in the text itself; neither can `endMark`.
    public var startMark: Character { self == .one ? "%" : ";" }
    /// The character after a track's text.
    public static let endMark: Character = "?"

    /// Whether a character can be in the track's text. Track 1 takes a space, digits, capital letters and ASCII's punctuation
    /// up to "_", and small letters too, which are written as capitals (see `written`). Tracks 2 and 3 take digits and ":<=>".
    public func allows(_ character: Character) -> Bool {
        character != startMark && character != Self.endMark && code(for: character) != nil
    }

    /// The text as the track holds it. Track 1 has no small letters, so a to z become capitals: a reader gives back "ANA SILVA"
    /// for "Ana Silva". Nothing else is changed.
    public func written(_ text: String) -> String {
        guard self == .one else { return text }
        return String(decoding: text.utf8.map(Self.capital), as: UTF8.self)
    }

    /// Whether the track holds `text` as something other than what was typed: with capitals in place of its small letters.
    public func changesLetters(of text: String) -> Bool { self == .one && text.utf8.contains { Self.capital($0) != $0 } }

    /// A track's text with its start and end marks ("%…?" on track 1, ";…?" on the others), checked. Small letters on track 1
    /// come out as capitals (`changesLetters(of:)` says when there are any). Empty text gives an empty string: the track is
    /// left alone.
    public func marked(_ text: String) throws -> String {
        guard !text.isEmpty else { return "" }
        try check(text[...])
        return "\(startMark)\(written(text))\(Self.endMark)"
    }

    /// The bits written to the track for marked text: each character with its parity, lowest bit first, and the check character
    /// (LRC) after them. An empty string, for a track that's left alone, has none. The zeros before and after, which readers
    /// find their speed by, are the printer's to write.
    public func bits(_ marked: String) throws -> [Bool] {
        guard !marked.isEmpty else { return [] }
        guard marked.first == startMark, marked.last == Self.endMark else { throw StripeError.notMarked(self) }
        try check(marked.dropFirst().dropLast())
        let codes = marked.compactMap(code)
        // It makes the ones in each place even in number, marks and itself included. Its own parity is like any character's.
        let lrc = codes.reduce(0, ^)
        let places = self == .one ? 6 : 4
        return (codes + [lrc]).flatMap { code in
            (0..<places).map { code >> $0 & 1 == 1 } + [code.nonzeroBitCount.isMultiple(of: 2)]
        }
    }

    /// Throws what's wrong with the text between a track's marks.
    private func check(_ text: Substring) throws {
        if let stray = text.first(where: { !allows($0) }) { throw StripeError.characterNotAllowed(stray, self) }
        guard text.count <= capacity else { throw StripeError.tooLong(self, count: text.count, most: capacity) }
    }

    /// A character's bits on the track without its parity, as a number; nil when the track has none for it. Track 1's set is
    /// ASCII from the space to "_", and the other tracks' from "0" to "?", each counted from its first.
    private func code(for character: Character) -> UInt8? {
        guard let ascii = character.asciiValue else { return nil }
        let set: ClosedRange<UInt8> = self == .one ? 0x20...0x5F : 0x30...0x3F
        let code = self == .one ? Self.capital(ascii) : ascii
        return set.contains(code) ? code - set.lowerBound : nil
    }

    /// The capital for a small letter from a to z. Any other byte is itself, those of letters outside ASCII too.
    private static func capital(_ byte: UInt8) -> UInt8 { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) ? byte - 32 : byte }
}

extension StripeError: LocalizedError {
    /// A sentence for the screen: "Track 2 takes only digits and : < = >, not “A”."
    public var errorDescription: String? {
        switch self {
        case let .characterNotAllowed(character, track) where character == track.startMark || character == StripeTrack.endMark:
            "\(track.title) can’t have “\(character)” in it: it marks where the track \(character == track.startMark ? "starts" : "ends"), and is added for you."
        case let .characterNotAllowed(character, .one):
            "\(StripeTrack.one.title) takes plain letters, digits and most punctuation, not \(BarcodeError.name(of: character))."
        case let .characterNotAllowed(character, track): "\(track.title) takes only digits and : < = >, not \(BarcodeError.name(of: character))."
        case let .tooLong(track, count, most): "\(track.title) holds \(most) characters, and this is \(count.formatted())."
        case let .notMarked(track): "\(track.title) needs its start and end marks."
        }
    }
}
