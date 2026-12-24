import Foundation

/// The codes on products (ISO/IEC 15420): EAN-13, EAN-8, UPC-A and UPC-E. Each takes its digits with the check digit, which
/// has to be right, or without it, and then it's worked out.
enum RetailCodes {
    /// The seven modules of a digit left of the center, 1 for dark. Right of the center they're the other way round, light for
    /// dark; and the second left-hand set ("G") is the right-hand one read backward.
    static let leftPatterns = [0b0001101, 0b0011001, 0b0010011, 0b0111101, 0b0100011, 0b0110001, 0b0101111, 0b0111011, 0b0110111, 0b0001011]
    /// Which of EAN-13's six left-hand digits use the second set, by the first digit, which has no bars of its own.
    static let firstDigitPatterns = [0b000000, 0b001011, 0b001101, 0b001110, 0b010011, 0b011001, 0b011100, 0b010101, 0b010110, 0b011010]
    /// The same for UPC-E's six digits, by its check digit, when it starts with 0; the other way round when it starts with 1.
    static let checkDigitPatterns = [0b111000, 0b110100, 0b110010, 0b110001, 0b101100, 0b100110, 0b100011, 0b101010, 0b101001, 0b100101]

    static func ean13(_ value: String) throws -> BarcodeSymbol {
        let digits = try completed(value, count: 13, expected: "12 or 13 digits", for: .ean13)
        return longSymbol(digits, quietZone: .init(left: 11, right: 7), text: [
            run(digits[0..<1], -9..<(-2)), run(digits[1..<7], 3..<45), run(digits[7..<13], 50..<92),
        ], tallColumns: [0..<3, 45..<50, 92..<95])
    }

    /// The same bars as EAN-13 with a zero in front. Its first and last digits are written outside the bars, and their bars are
    /// tall too.
    static func upcA(_ value: String) throws -> BarcodeSymbol {
        let digits = try completed(value, count: 12, expected: "11 or 12 digits", for: .upcA)
        return longSymbol([0] + digits, quietZone: .init(left: 9, right: 9), text: [
            run(digits[0..<1], -9..<(-2)), run(digits[1..<6], 10..<45), run(digits[6..<11], 50..<85), run(digits[11..<12], 97..<104),
        ], tallColumns: [0..<10, 45..<50, 85..<95])
    }

    static func ean8(_ value: String) throws -> BarcodeSymbol {
        let digits = try completed(value, count: 8, expected: "7 or 8 digits", for: .ean8)
        var row = BarRow()
        row.append([1, 1, 1])
        for digit in digits[0..<4] { row.append(bits: leftPatterns[digit], count: 7) }
        row.append(bits: 0b01010, count: 5)
        for digit in digits[4..<8] { row.append(bits: right(digit), count: 7) }
        row.append([1, 1, 1])
        return row.symbol(quietZone: .init(left: 7, right: 7), text: [run(digits[0..<4], 3..<31), run(digits[4..<8], 36..<64)],
                          tallColumns: [0..<3, 31..<36, 64..<67])
    }

    /// Takes the six digits in the bars; seven, starting with the 0 or 1 written before them; or all eight.
    static func upcE(_ value: String) throws -> BarcodeSymbol {
        var digits = try BarcodeValue.digits(value, for: .upcE)
        guard (6...8).contains(digits.count) else { throw BarcodeError.wrongLength(expected: "6, 7 or 8 digits", .upcE) }
        if digits.count == 6 { digits.insert(0, at: 0) }
        guard digits[0] <= 1 else { throw BarcodeError.wrongLength(expected: "a first digit of 0 or 1", .upcE) }
        let check = checkDigit(expandedUPCE(Array(digits[0..<7])))
        if digits.count == 7 { digits.append(check) }
        guard digits[7] == check else { throw BarcodeError.wrongCheckDigit(expected: String(check), .upcE) }
        let sets = digits[0] == 0 ? checkDigitPatterns[check] : ~checkDigitPatterns[check]
        var row = BarRow()
        row.append([1, 1, 1])
        for (place, digit) in digits[1..<7].enumerated() {
            row.append(bits: left(digit, secondSet: sets >> (5 - place) & 1 == 1), count: 7)
        }
        row.append(bits: 0b010101, count: 6)
        return row.symbol(quietZone: .init(left: 9, right: 7),
                          text: [run(digits[0..<1], -9..<(-2)), run(digits[1..<7], 3..<45), run(digits[7..<8], 52..<58)],
                          tallColumns: [0..<3, 45..<51])
    }

    /// The eleven digits of the UPC-A code that seven of UPC-E's stand for, which its check digit is worked out from: the last
    /// says where the zeros left out go.
    static func expandedUPCE(_ digits: [Int]) -> [Int] {
        let start = digits[0], d = Array(digits[1..<7])
        return switch d[5] {
        case 0...2: [start, d[0], d[1], d[5], 0, 0, 0, 0, d[2], d[3], d[4]]
        case 3: [start, d[0], d[1], d[2], 0, 0, 0, 0, 0, d[3], d[4]]
        case 4: [start, d[0], d[1], d[2], d[3], 0, 0, 0, 0, 0, d[4]]
        default: [start, d[0], d[1], d[2], d[3], d[4], 0, 0, 0, 0, d[5]]
        }
    }

    /// What brings the digits' sum, every other one from the last tripled, up to a multiple of ten.
    static func checkDigit(_ digits: [Int]) -> Int {
        let sum = digits.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10
    }

    // MARK: Parts

    /// All `count` digits, the last the check digit.
    private static func completed(_ value: String, count: Int, expected: String, for symbology: Symbology) throws -> [Int] {
        let digits = try BarcodeValue.digits(value, for: symbology)
        guard digits.count == count || digits.count == count - 1 else { throw BarcodeError.wrongLength(expected: expected, symbology) }
        let check = checkDigit(Array(digits.prefix(count - 1)))
        guard digits.count == count else { return digits + [check] }
        guard digits[count - 1] == check else { throw BarcodeError.wrongCheckDigit(expected: String(check), symbology) }
        return digits
    }

    /// The 95 modules EAN-13 and UPC-A share, for thirteen digits.
    private static func longSymbol(_ digits: [Int], quietZone: BarcodeSymbol.QuietZone, text: [BarcodeSymbol.TextRun],
                                   tallColumns: [Range<Int>]) -> BarcodeSymbol {
        let sets = firstDigitPatterns[digits[0]]
        var row = BarRow()
        row.append([1, 1, 1])
        for (place, digit) in digits[1..<7].enumerated() {
            row.append(bits: left(digit, secondSet: sets >> (5 - place) & 1 == 1), count: 7)
        }
        row.append(bits: 0b01010, count: 5)
        for digit in digits[7..<13] { row.append(bits: right(digit), count: 7) }
        row.append([1, 1, 1])
        return row.symbol(quietZone: quietZone, text: text, tallColumns: tallColumns)
    }

    private static func left(_ digit: Int, secondSet: Bool) -> Int {
        guard secondSet else { return leftPatterns[digit] }
        let pattern = right(digit)
        return (0..<7).reduce(0) { $0 << 1 | pattern >> $1 & 1 }
    }

    private static func right(_ digit: Int) -> Int { ~leftPatterns[digit] & 0b1111111 }

    private static func run(_ digits: ArraySlice<Int>, _ columns: Range<Int>) -> BarcodeSymbol.TextRun {
        BarcodeSymbol.TextRun(string: digits.map(String.init).joined(), columns: columns)
    }
}
