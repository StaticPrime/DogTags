import Foundation

/// Code 39 (ISO/IEC 16388): digits, capitals and seven symbols, each nine bars and spaces of which three are wide.
enum Code39 {
    static let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%*".unicodeScalars)
    /// Bars and spaces by turns, 1 for wide, in the order of `characters`. The last is the asterisk that starts and stops a code.
    static let patterns = """
        000110100 100100001 001100001 101100000 000110001 100110000 001110000 000100101 100100100 001100100
        100001001 001001001 101001000 000011001 100011000 001011000 000001101 100001100 001001100 000011100
        100000011 001000011 101000010 000010011 100010010 001010010 000000111 100000110 001000110 000010110
        110000001 011000001 111000000 010010001 110010000 011010000
        010000101 110000100 011000100 010101000 010100010 010001010 000101010 010010100
        """.split(whereSeparator: \.isWhitespace).map { BarRow.widths($0) }

    static func symbol(for value: String) throws -> BarcodeSymbol {
        let asterisk = characters.count - 1
        let scalars = try BarcodeValue.scalars(value, for: .code39) { $0 != "*" && characters.contains($0) }
        let indexes = [asterisk] + scalars.compactMap { characters.firstIndex(of: $0) } + [asterisk]
        var row = BarRow()
        for (place, index) in indexes.enumerated() {
            if place > 0 { row.appendSpace() }
            row.append(patterns[index])
        }
        return row.symbol(quietZone: .init(left: 10, right: 10), caption: value)
    }
}

/// Code 93: like Code 39 but denser, with two check characters. Characters it has no pattern for are written as a pair, one
/// of four shifts and a letter, which readers turn back, so it holds all of ASCII.
enum Code93 {
    static let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%".unicodeScalars)
    /// Bar and space widths, in the order of `characters`, then the shifts ($), (%), (/) and (+).
    static let patterns = BarRow.patterns("""
        131112 111213 111312 111411 121113 121212 121311 111114 131211 141111 211113 211212 211311 221112 221211 231111 112113 112212
        112311 122112 132111 111123 111222 111321 121122 131121 212112 212211 211122 211221 221121 222111 112122 112221 122121 123111
        121131 311112 311211 321111 112131 113121 211131 121221 312111 311121 122211
        """)
    /// Starts and stops a code. A single bar comes after the last.
    static let guardPattern = [1, 1, 1, 1, 4, 1]

    private enum Shift: Int { case dollar = 43, percent, slash, plus }

    static func symbol(for value: String) throws -> BarcodeSymbol {
        let scalars = try BarcodeValue.scalars(value, for: .code93) { $0.isASCII }
        var values = scalars.flatMap { self.values(for: UInt8($0.value)) }
        values += checkCharacters(values)
        var row = BarRow()
        row.append(guardPattern)
        for value in values { row.append(patterns[value]) }
        row.append(guardPattern)
        row.append([1])
        return row.symbol(quietZone: .init(left: 10, right: 10), caption: BarcodeValue.caption(value))
    }

    /// The two check characters, called C and K. Each adds up the values times their places counted from the right, C's
    /// starting over after 20 and K's, which takes C in, after 15.
    static func checkCharacters(_ values: [Int]) -> [Int] {
        func check(_ values: [Int], longestPlace: Int) -> Int {
            values.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % longestPlace + 1) } % 47
        }
        let first = check(values, longestPlace: 20)
        return [first, check(values + [first], longestPlace: 15)]
    }

    /// An ASCII character's own value, or a shift's and a letter's.
    static func values(for character: UInt8) -> [Int] {
        if let own = characters.firstIndex(of: Unicode.Scalar(character)) { return [own] }
        func pair(_ shift: Shift, _ letter: Int) -> [Int] { [shift.rawValue, 10 + letter] }
        let code = Int(character)
        return switch code {
        case 0: pair(.percent, 20)
        case 1...26: pair(.dollar, code - 1)
        case 27...31: pair(.percent, code - 27)
        case 33...44: pair(.slash, code - 33)
        case 58: pair(.slash, 25)
        case 59...63: pair(.percent, code - 59 + 5)
        case 64: pair(.percent, 21)
        case 91...95: pair(.percent, code - 91 + 10)
        case 96: pair(.percent, 22)
        case 97...122: pair(.plus, code - 97)
        default: pair(.percent, code - 123 + 15)
        }
    }
}
