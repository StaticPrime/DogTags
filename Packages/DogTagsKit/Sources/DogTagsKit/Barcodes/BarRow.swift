import Foundation

/// The single row of a one-dimensional code, built a bar and a space at a time.
struct BarRow {
    /// True is dark.
    private(set) var modules: [Bool] = []

    /// Adds a bar, a space, a bar and so on, `widths` modules wide.
    mutating func append(_ widths: [Int]) {
        for (index, width) in widths.enumerated() {
            modules.append(contentsOf: repeatElement(index.isMultiple(of: 2), count: width))
        }
    }

    /// Adds `count` modules from the low bits of `bits`, the highest first; 1 is dark.
    mutating func append(bits: Int, count: Int) {
        for bit in stride(from: count - 1, through: 0, by: -1) { modules.append(bits >> bit & 1 == 1) }
    }

    mutating func appendSpace(_ width: Int = 1) {
        modules.append(contentsOf: repeatElement(false, count: width))
    }

    /// The finished code. With `caption`, that's written under the whole of it.
    func symbol(quietZone: BarcodeSymbol.QuietZone, caption: String) -> BarcodeSymbol {
        symbol(quietZone: quietZone, text: [BarcodeSymbol.TextRun(string: caption, columns: 0..<modules.count)])
    }

    func symbol(quietZone: BarcodeSymbol.QuietZone, text: [BarcodeSymbol.TextRun], tallColumns: [Range<Int>] = []) -> BarcodeSymbol {
        BarcodeSymbol(columns: modules.count, rows: 1, modules: modules, quietZone: quietZone, text: text, tallColumns: tallColumns)
    }

    /// Patterns written as digits, "212222 222122", as lists of widths.
    static func patterns(_ text: String) -> [[Int]] {
        text.split(whereSeparator: \.isWhitespace).map { $0.compactMap(\.wholeNumberValue) }
    }

    /// The width of a wide bar or space next to a narrow one, for the kinds with only the two. Codes with bars as fine as a
    /// card's need more than twice, so it's three.
    static let wide = 3

    /// The widths for a pattern of narrow (0) and wide (1) bars and spaces.
    static func widths(_ pattern: some Sequence<Character>) -> [Int] {
        pattern.map { $0 == "1" ? wide : 1 }
    }
}

/// Checking values before they're encoded.
enum BarcodeValue {
    /// Far more characters than a one-dimensional code can hold and still scan: over a meter of bars on a card printer.
    static let longestRow = 256

    /// The value's characters as code points, once every one of them is allowed and there aren't too many. The error for
    /// others names each once, in the order they come up.
    static func scalars(_ value: String, for symbology: Symbology, isAllowed: (Unicode.Scalar) -> Bool) throws -> [Unicode.Scalar] {
        guard !value.isEmpty else { throw BarcodeError.empty }
        // A long value is refused before it's looked through.
        guard value.utf8.count <= longestRow * 8 else { throw BarcodeError.tooLong(symbology) }
        guard value.unicodeScalars.allSatisfy(isAllowed) else {
            var seen: Set<Character> = [], characters = ""
            for character in value where !character.unicodeScalars.allSatisfy(isAllowed) && seen.insert(character).inserted {
                characters.append(character)
            }
            throw BarcodeError.unsupportedCharacters(characters, symbology)
        }
        let scalars = Array(value.unicodeScalars)
        guard scalars.count <= longestRow else { throw BarcodeError.tooLong(symbology) }
        return scalars
    }

    /// The value's digits, when it's nothing but digits.
    static func digits(_ value: String, for symbology: Symbology) throws -> [Int] {
        try scalars(value, for: symbology, isAllowed: isDigit).map { Int($0.value) - 48 }
    }

    static func isDigit(_ scalar: Unicode.Scalar) -> Bool { (48...57).contains(scalar.value) }

    /// A value as it's written under its bars: control characters, which have no shape, as spaces.
    static func caption(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.map { $0.value < 32 || $0.value == 127 ? " " : $0 }))
    }
}
