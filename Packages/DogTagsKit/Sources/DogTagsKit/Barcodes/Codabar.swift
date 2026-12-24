import Foundation

/// Codabar: digits and six symbols, between two of the letters A to D.
enum Codabar {
    static let characters = Array("0123456789-$:/.+ABCD".unicodeScalars)
    /// Bars and spaces by turns, 1 for wide, in the order of `characters`.
    static let patterns = """
        0000011 0000110 0001001 1100000 0010010 1000010 0100001 0100100 0110000 1001000
        0001100 0011000 1000101 1010001 1010100 0010101 0011010 0101001 0001011 0001110
        """.split(whereSeparator: \.isWhitespace).map { BarRow.widths($0) }

    /// The value with the letters that start and stop it: its own when it has a pair, or an A at each end.
    static func symbol(for value: String) throws -> BarcodeSymbol {
        func isLetter(_ scalar: Unicode.Scalar?) -> Bool { scalar.map { ("A"..."D").contains($0) } ?? false }
        let scalars = value.unicodeScalars
        let hasOwnPair = scalars.count >= 2 && isLetter(scalars.first) && isLetter(scalars.last)
        let inside = hasOwnPair ? String(value.unicodeScalars.dropFirst().dropLast()) : value
        let body = try BarcodeValue.scalars(inside, for: .codabar) { !isLetter($0) && characters.contains($0) }
        let ends: (Unicode.Scalar, Unicode.Scalar) = hasOwnPair ? (scalars.first ?? "A", scalars.last ?? "A") : ("A", "A")
        var row = BarRow()
        for (place, scalar) in ([ends.0] + body + [ends.1]).enumerated() {
            if place > 0 { row.appendSpace() }
            if let index = characters.firstIndex(of: scalar) { row.append(patterns[index]) }
        }
        return row.symbol(quietZone: .init(left: 10, right: 10), caption: value)
    }
}

/// Interleaved 2 of 5 (ISO/IEC 16390): digits in pairs, the first in the bars and the second in the spaces between them.
enum Interleaved2of5 {
    /// 1 for wide.
    static let patterns = ["00110", "10001", "01001", "11000", "00101", "10100", "01100", "00011", "10010", "01010"].map { BarRow.widths($0) }

    /// An odd count of digits gets a zero in front, which is written under the bars too, since readers give it back.
    static func symbol(for value: String) throws -> BarcodeSymbol {
        var digits = try BarcodeValue.digits(value, for: .interleaved2of5)
        if !digits.count.isMultiple(of: 2) { digits.insert(0, at: 0) }
        var row = BarRow()
        row.append([1, 1, 1, 1])
        for index in stride(from: 0, to: digits.count, by: 2) {
            row.append(zip(patterns[digits[index]], patterns[digits[index + 1]]).flatMap { [$0, $1] })
        }
        row.append([BarRow.wide, 1, 1])
        return row.symbol(quietZone: .init(left: 10, right: 10), caption: digits.map(String.init).joined())
    }
}
