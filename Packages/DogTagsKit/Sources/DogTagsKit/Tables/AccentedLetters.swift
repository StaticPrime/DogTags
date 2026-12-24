import Foundation

/// Tells apart the older encodings of alphabets with accented letters, where the same byte is "ñ" in one and "ń" in another:
/// by how common each letter is in the languages that use the encoding, and which letters stand beside it.
struct AccentedLetters {
    /// What a mark, such as a dash, counts for, and one that makes no sense where it is, such as "»" within a word.
    private static let mark = -10.0, misplacedMark = -16.0
    /// Marks that can stand before a word, and after one.
    private static let opening = Set("\u{A0}\u{AD}“‘„«¿¡‚‹©€£".unicodeScalars)
    private static let closing = Set("\u{A0}\u{AD}”’»…™®°ªº›¹²³€".unicodeScalars)
    private static let common = Set("‘’“”–—…•€£©®™°ªº¿¡«»·\u{A0}".unicodeScalars)

    /// All the languages of an alphabet together, then each alone.
    private let languages: [Language]

    static let western = AccentedLetters(.western)
    static let centralEuropean = AccentedLetters(.centralEuropean)
    static let turkish = AccentedLetters(.turkish)

    private init(_ alphabet: AccentedWords.Alphabet) {
        let words = AccentedWords.all.filter { $0.alphabet == alphabet }
        languages = [Language(words)] + words.map { Language([$0]) }
    }

    /// How likely the places are, read by a table, in the language that suits them best: a logarithm, so always below zero.
    func likelihood(of places: [(place: AccentedPlace, count: Int)], in table: ByteTable) -> Double {
        var totals = [Double](repeating: 0, count: languages.count)
        for (place, count) in places {
            let letter = table[place.byte], before = table[place.before], after = table[place.after]
            if letter.isLetter {
                for index in languages.indices { totals[index] += languages[index].likelihood(of: letter, before, after) * Double(count) }
            } else {
                let value = Self.isMisplaced(letter.scalar, before, after) ? Self.misplacedMark : Self.mark
                for index in languages.indices { totals[index] += value * Double(count) }
            }
        }
        return totals.max() ?? 0
    }

    private static func isMisplaced(_ mark: Unicode.Scalar, _ before: ByteTable.Entry, _ after: ByteTable.Entry) -> Bool {
        if !common.contains(mark), !opening.contains(mark), !closing.contains(mark) { return true }
        if after.isLetter, !opening.contains(mark), !(mark == "’" && before.isLetter) { return true }
        return before.isLetter && !closing.contains(mark) && mark != "–" && mark != "—"
    }

    /// How a language, or several together, use their accented letters.
    private struct Language {
        /// Logarithms. The neighbors go by their small letter, since capitals are too rare to say much about.
        private var letters: [Unicode.Scalar: Double] = [:]
        private var before: [Pair: Double] = [:]
        private var after: [Pair: Double] = [:]

        private struct Pair: Hashable {
            let letter: Unicode.Scalar, neighbor: Unicode.Scalar
        }

        /// For whatever isn't in the words: rare, but not impossible.
        private static let unknownLetter = 0.0003, unknownNeighbor = 0.15 / 30
        private static let unknown = (letter: log(unknownLetter), neighbor: log(unknownNeighbor))

        init(_ lists: [AccentedWords]) {
            for list in lists {
                var words = list.words.components(separatedBy: ",")
                // Some names are written in capitals.
                let capitals = words.filter { $0.count < 12 }.enumerated().filter { $0.offset % 6 == 0 }
                words += capitals.map { $0.element.uppercased(with: Locale(identifier: list.language)) }
                var places: [(letter: ByteTable.Entry, before: ByteTable.Entry, after: ByteTable.Entry)] = []
                for word in words {
                    let entries = word.precomposedStringWithCanonicalMapping.unicodeScalars.map(ByteTable.Entry.init)
                    for (index, entry) in entries.enumerated() where entry.scalar.value >= 0x80 && entry.isLetter {
                        places.append((entry, index > 0 ? entries[index - 1] : .none, index + 1 < entries.count ? entries[index + 1] : .none))
                    }
                }
                let share = list.weight / Double(max(places.count, 1))
                for place in places {
                    letters[place.letter.scalar, default: 0] += share
                    before[Pair(letter: place.letter.small, neighbor: place.before.neighbor), default: 0] += share
                    after[Pair(letter: place.letter.small, neighbor: place.after.neighbor), default: 0] += share
                }
            }
            let total = letters.values.reduce(0, +)
            letters = letters.mapValues { log($0 / total * 0.97 + Self.unknownLetter) }
            before = Self.logarithms(before)
            after = Self.logarithms(after)
        }

        private static func logarithms(_ pairs: [Pair: Double]) -> [Pair: Double] {
            let totals = pairs.reduce(into: [Unicode.Scalar: Double]()) { $0[$1.key.letter, default: 0] += $1.value }
            return pairs.reduce(into: [:]) { result, pair in
                result[pair.key] = log(pair.value / (totals[pair.key.letter] ?? 1) * 0.85 + unknownNeighbor)
            }
        }

        func likelihood(of letter: ByteTable.Entry, _ before: ByteTable.Entry, _ after: ByteTable.Entry) -> Double {
            (letters[letter.scalar] ?? Self.unknown.letter)
                + (self.before[Pair(letter: letter.small, neighbor: before.neighbor)] ?? Self.unknown.neighbor)
                + (self.after[Pair(letter: letter.small, neighbor: after.neighbor)] ?? Self.unknown.neighbor)
        }
    }
}

/// A byte from 0x80 up, with the ones on both sides of it (0 at an end of the text).
struct AccentedPlace: Hashable {
    let byte: UInt8, before: UInt8, after: UInt8

    /// Those in the first `limit` places of some text, with how often each comes.
    static func all(in bytes: [UInt8], limit: Int) -> [(place: AccentedPlace, count: Int)] {
        var counts: [AccentedPlace: Int] = [:], seen = 0
        for (index, byte) in bytes.enumerated() where byte >= 0x80 {
            counts[AccentedPlace(byte: byte, before: index > 0 ? bytes[index - 1] : 0,
                                 after: index + 1 < bytes.count ? bytes[index + 1] : 0), default: 0] += 1
            seen += 1
            if seen == limit { break }
        }
        return counts.map { ($0.key, $0.value) }
    }
}

/// What each byte stands for in an encoding with one byte a character. Those it leaves out are U+FFFD.
struct ByteTable: Sendable {
    struct Entry: Sendable {
        let scalar: Unicode.Scalar
        let isLetter: Bool
        /// The small letter, and what it counts as beside another: "_" for anything that isn't a letter.
        let small: Unicode.Scalar, neighbor: Unicode.Scalar

        /// Where a text ends.
        static let none = Entry(" ")

        init(_ scalar: Unicode.Scalar) {
            self.scalar = scalar
            // The ordinals (1.º) count as letters in Unicode.
            isLetter = scalar.properties.isAlphabetic && scalar != "ª" && scalar != "º"
            small = scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar
            neighbor = scalar.properties.isAlphabetic ? small : "_"
        }
    }

    let entries: [Entry]

    init(_ encoding: TableEncoding) {
        entries = (0...0xFF).map { byte in
            guard byte >= 0x80 else { return Entry(Unicode.Scalar(UInt8(byte))) }
            let scalar = String(bytes: [UInt8(byte)], encoding: encoding.foundation)?.unicodeScalars.first ?? "\u{FFFD}"
            // Foundation reads some of those left out as control characters.
            return Entry(scalar.value < 0xA0 ? "\u{FFFD}" : scalar)
        }
    }

    subscript(byte: UInt8) -> Entry { entries[Int(byte)] }

    func text(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bytes.count)
        for byte in bytes { scalars.append(entries[Int(byte)].scalar) }
        return String(scalars)
    }

    static let westernWindows = ByteTable(.westernWindows), westernMac = ByteTable(.westernMac)
    static let centralEuropean = ByteTable(.centralEuropeanWindows), turkish = ByteTable(.turkishWindows)
}
