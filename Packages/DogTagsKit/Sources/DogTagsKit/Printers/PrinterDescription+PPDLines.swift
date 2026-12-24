import Foundation

/// An entry of a PPD file, `*Keyword Option/Translation: value`, by where its parts are in the file. A quoted value is what's
/// between its quotes, which can take up many lines.
struct PPDEntry {
    var keyword: Range<Int>
    var option: Range<Int>
    var translation: Range<Int>
    var value: Range<Int>
}

/// Goes through a PPD file entry by entry. Lines may end in any way, comments and lines that aren't entries are passed over, and a
/// quote that's never closed costs its own entry only.
struct PPDScanner {
    private let bytes: UnsafeBufferPointer<UInt8>
    private var position = 0

    init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    mutating func next() -> PPDEntry? {
        while position < bytes.count {
            let start = position, end = lineEnd(from: start)
            position = end + 1
            guard bytes[start] == Self.star, start + 1 < end, bytes[start + 1] != Self.percent else { continue }
            var place = start + 1
            while place < end, bytes[place] != Self.colon, !Self.isBlank(bytes[place]) { place += 1 }
            var entry = PPDEntry(keyword: (start + 1)..<place, option: place..<place, translation: place..<place, value: place..<place)
            let named = place
            while place < end, bytes[place] != Self.colon, bytes[place] != Self.slash { place += 1 }
            entry.option = trimmed(named..<place)
            if place < end, bytes[place] == Self.slash {
                let translated = place + 1
                while place < end, bytes[place] != Self.colon { place += 1 }
                entry.translation = trimmed(translated..<place)
            }
            // Without a colon it isn't an entry: "*End".
            guard place < end else { continue }
            place += 1
            while place < end, Self.isBlank(bytes[place]) { place += 1 }
            entry.value = place < end && bytes[place] == Self.quote ? quoted(from: place + 1, lineEnd: end) : trimmed(place..<end)
            return entry
        }
        return nil
    }

    /// The value from just after its opening quote to the closing one, leaving `position` at the line after that.
    private mutating func quoted(from start: Int, lineEnd end: Int) -> Range<Int> {
        var close = start
        while close < bytes.count, bytes[close] != Self.quote { close += 1 }
        if close < end { return start..<close }
        // Nothing closes it, or what seems to is another entry's opening quote: the entry is its first line.
        guard close < bytes.count, !opensAnEntry(close, after: end) else { return trimmed(start..<end) }
        position = lineEnd(from: close) + 1
        return start..<close
    }

    /// Whether the quote at `place` begins an entry's value: `*PageSize A4/A4: "`.
    private func opensAnEntry(_ place: Int, after earliest: Int) -> Bool {
        var start = place
        while start > earliest, !Self.isLineEnd(bytes[start - 1]) { start -= 1 }
        guard start < place, bytes[start] == Self.star else { return false }
        var last = place - 1
        while last > start, Self.isBlank(bytes[last]) { last -= 1 }
        return bytes[last] == Self.colon
    }

    private func lineEnd(from start: Int) -> Int {
        var place = start
        while place < bytes.count, !Self.isLineEnd(bytes[place]) { place += 1 }
        return place
    }

    private func trimmed(_ range: Range<Int>) -> Range<Int> {
        var low = range.lowerBound, high = range.upperBound
        while low < high, Self.isBlank(bytes[low]) { low += 1 }
        while high > low, Self.isBlank(bytes[high - 1]) { high -= 1 }
        return low..<high
    }

    static let star = UInt8(ascii: "*"), percent = UInt8(ascii: "%"), colon = UInt8(ascii: ":"), slash = UInt8(ascii: "/"), quote = UInt8(ascii: "\"")
    static func isBlank(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 }
    static func isLineEnd(_ byte: UInt8) -> Bool { byte == 0x0A || byte == 0x0D }
    static func isSpace(_ byte: UInt8) -> Bool { isBlank(byte) || isLineEnd(byte) }
}

/// How a PPD's words are stored, by the names its `LanguageEncoding` gives.
enum PPDEncoding {
    case utf8, westernISO, centralEuropeanISO, turkishISO, japanese, mac, windows

    init(named name: String) {
        self = switch name.lowercased() {
        case "utf-8", "utf8": .utf8
        case "isolatin2": .centralEuropeanISO
        case "isolatin5": .turkishISO
        case "jis83-rksj": .japanese
        case "macstandard": .mac
        case "windowsansi": .windows
        default: .westernISO
        }
    }

    private var foundation: String.Encoding {
        switch self {
        case .utf8: .utf8
        // Windows's Western letters are ISO's, and more where ISO has none.
        case .westernISO, .windows: .windowsCP1252
        case .centralEuropeanISO: .isoLatin2
        case .turkishISO: .windowsCP1254
        case .japanese: .shiftJIS
        case .mac: .macOSRoman
        }
    }

    /// A PPD's words, without anything that can't be shown. Many files are in UTF-8 whatever they say they're in, and letters in the
    /// other encodings hardly ever look like it.
    func string(_ bytes: some Collection<UInt8>, hexadecimal: Bool) -> String {
        if !bytes.contains(where: { $0 < 0x20 || $0 >= 0x7F || $0 == UInt8(ascii: "<") }) { return String(decoding: bytes, as: UTF8.self) }
        let plain = hexadecimal ? Self.readingHexadecimal(Array(bytes)) : Array(bytes)
        let text = (self == .japanese ? nil : String(bytes: plain, encoding: .utf8)) ?? String(bytes: plain, encoding: foundation)
            ?? String(bytes: plain, encoding: .windowsCP1252) ?? String(bytes: plain, encoding: .isoLatin1) ?? ""
        return Self.shown(text)
    }

    /// Bytes written as `<C3A9>` put back as they were. Anything else in angle brackets stays.
    static func readingHexadecimal(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.contains(UInt8(ascii: "<")) else { return bytes }
        var result: [UInt8] = [], place = 0
        result.reserveCapacity(bytes.count)
        while place < bytes.count {
            if bytes[place] == UInt8(ascii: "<"), let (read, end) = hexadecimal(in: bytes, from: place + 1) {
                result += read
                place = end
            } else {
                result.append(bytes[place])
                place += 1
            }
        }
        return result
    }

    private static func hexadecimal(in bytes: [UInt8], from start: Int) -> (bytes: [UInt8], end: Int)? {
        var result: [UInt8] = [], half: UInt8?, place = start
        while place < bytes.count, bytes[place] != UInt8(ascii: ">") {
            let byte = bytes[place]
            place += 1
            if PPDScanner.isSpace(byte) { continue }
            let digit: UInt8
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = byte - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = byte - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = byte - UInt8(ascii: "A") + 10
            default: return nil
            }
            if let high = half {
                // "Tray <10>" is a tray's name, not a control character.
                guard high >= 2 else { return nil }
                result.append(high << 4 | digit)
                half = nil
            } else {
                half = digit
            }
        }
        return place < bytes.count && half == nil && !result.isEmpty ? (result, place + 1) : nil
    }

    /// Text as it can be shown: control characters, and those that turn the text around them backwards, are spaces.
    static func shown(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let isHidden = switch scalar.value {
            case 0..<0x20, 0x7F..<0xA0, 0x2028...0x202E, 0x2066...0x2069, 0xFEFF: true
            default: false
            }
            scalars.append(isHidden ? " " : scalar)
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }
}
