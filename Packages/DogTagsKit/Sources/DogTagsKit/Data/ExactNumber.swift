import Foundation

/// A decimal number as its digits, however many there are, so a long ID number is never rounded to its neighbor.
struct ExactNumber: Hashable, Sendable {
    /// Never set for zero.
    let isNegative: Bool
    /// The digits before the point, without zeros in front; empty for a number under one.
    let whole: String
    /// The digits after the point, without zeros at the end.
    let fraction: String

    init(isNegative: Bool = false, whole: String, fraction: String = "") {
        self.whole = String(whole.drop { $0 == "0" })
        self.fraction = String(fraction.reversed().drop { $0 == "0" }.reversed())
        self.isNegative = isNegative && !(self.whole.isEmpty && self.fraction.isEmpty)
    }

    /// Its shortest form: "1250.5".
    var text: String { (isNegative ? "-" : "") + (whole.isEmpty ? "0" : whole) + (fraction.isEmpty ? "" : ".\(fraction)") }

    /// How many digits it takes to write, zeros at either end aside.
    var digitCount: Int { whole.utf8.count + fraction.utf8.count }

    /// The longest text read as a number.
    static let longest = 64

    /// The number `text` is, written plainly ("1250.5") or the way a locale writes them ("1.250,50"); nil for anything else,
    /// such as a phone number, a version ("1.2.3") or a number with letters ("12E4", which is more likely an ID).
    ///
    /// One mark can be either a decimal point or a group separator. Between groups of three digits it's what the locale has
    /// it be: "1.234" is over a thousand in Germany. Anywhere else, it's a decimal point.
    init?(_ text: String, decimalSeparator: String, groupingSeparator: String) {
        guard let parts = Self.parts(of: text, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator) else { return nil }
        self.init(isNegative: parts.isNegative, whole: parts.whole, fraction: parts.fraction)
    }

    /// The same number in the form records keep: "1250.50" for "1.250,50" in Germany. Every digit typed is kept, zeros at
    /// either end too; there are no separators, and a plus sign goes.
    static func stored(_ text: String, decimalSeparator: String, groupingSeparator: String) -> String? {
        guard let parts = parts(of: text, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator) else { return nil }
        let isZero = !(parts.whole + parts.fraction).contains { $0 != "0" }
        return (parts.isNegative && !isZero ? "-" : "") + (parts.whole.isEmpty ? "0" : parts.whole) + (parts.fraction.isEmpty ? "" : ".\(parts.fraction)")
    }

    /// The number a record keeps: the digits 0 to 9, perhaps with a minus sign in front and a point among them, and nothing
    /// else. It's the same number on every Mac. Nil for text that isn't one.
    init?(stored text: String) {
        let text = text.trimmed, isNegative = text.utf8.first == UInt8(ascii: "-")
        let body = isNegative ? text.utf8.dropFirst() : text.utf8[...]
        guard body.count <= Self.longest + 1, let first = body.first, let last = body.last, Self.isDigit(first), Self.isDigit(last) else { return nil }
        let point = body.firstIndex(of: UInt8(ascii: ".")) ?? body.endIndex
        let whole = body[..<point], fraction = body[point...].dropFirst()
        guard whole.count + fraction.count <= Self.longest, whole.allSatisfy(Self.isDigit), fraction.allSatisfy(Self.isDigit) else { return nil }
        self.init(isNegative: isNegative, whole: String(decoding: whole, as: UTF8.self), fraction: String(decoding: fraction, as: UTF8.self))
    }

    /// The number text is on any Mac: one as records keep it, or typed so that it's the same whichever mark the decimals have.
    /// "1,250.50" and "2,5" are; "1,250" isn't, since it's a little over one in Germany.
    init?(anywhere text: String) {
        if let number = ExactNumber(stored: text) {
            self = number
        } else if let number = ExactNumber(text, decimalSeparator: ".", groupingSeparator: ","),
                  number == ExactNumber(text, decimalSeparator: ",", groupingSeparator: ".") {
            self = number
        } else {
            return nil
        }
    }

    /// A number's sign, and its digits as they were typed on either side of the point.
    private static func parts(of text: String, decimalSeparator: String,
                              groupingSeparator: String) -> (isNegative: Bool, whole: String, fraction: String)? {
        guard text.utf8.count <= longest * 2 else { return nil }
        // Digits as 0 to 9 and marks as ".", ",", "'" or " ", without the invisible marks some locales write.
        var body: [UInt8] = [], isNegative = false, hasSign = false
        for scalar in text.trimmed.unicodeScalars {
            switch scalar {
            case "0"..."9": body.append(UInt8(scalar.value))
            case ".", ",", "'": body.append(UInt8(scalar.value))
            case "’": body.append(UInt8(ascii: "'"))
            case " ", "\u{A0}", "\u{202F}", "\u{2009}": body.append(UInt8(ascii: " "))
            case "\u{66B}": body.append(UInt8(ascii: decimalSeparator == "," ? "," : "."))
            case "\u{66C}": body.append(UInt8(ascii: decimalSeparator == "," ? "." : ","))
            case "\u{200E}", "\u{200F}", "\u{61C}": continue
            case "-", "\u{2212}", "+":
                guard body.isEmpty, !hasSign else { return nil }
                hasSign = true
                isNegative = scalar != "+"
            default:
                guard let digit = scalar.decimalDigit else { return nil }
                body.append(UInt8(ascii: "0") + UInt8(digit))
            }
        }
        guard body.count <= Self.longest, body.contains(where: Self.isDigit), let last = body.last, Self.isDigit(last) else { return nil }
        let marks = body.indices.filter { !Self.isDigit(body[$0]) }
        guard let lastMark = marks.last else { return (isNegative, String(decoding: body, as: UTF8.self), "") }
        let kinds = Set(marks.map { body[$0] })
        let mark = body[lastMark]
        let isDecimalMark = mark == UInt8(ascii: ".") || mark == UInt8(ascii: ",")
        let isDecimal: Bool
        if kinds.count > 2 {
            return nil
        } else if kinds.count == 2 {
            // Two kinds of mark: the last one, which comes once, is the decimal point.
            guard isDecimalMark, marks.filter({ body[$0] == mark }).count == 1 else { return nil }
            isDecimal = true
        } else if marks.count > 1 || !isDecimalMark {
            // A space or an apostrophe is a separator only where the locale has one: "555 0100" isn't a number.
            guard isDecimalMark || Self.isSame(mark, as: groupingSeparator) else { return nil }
            isDecimal = false
        } else {
            isDecimal = Self.isSame(mark, as: decimalSeparator) || !Self.isSame(mark, as: groupingSeparator) || !Self.isGrouped(body[...])
        }
        let whole = isDecimal ? body[..<lastMark] : body[...], fraction = isDecimal ? body[(lastMark + 1)...] : []
        guard Self.isGrouped(whole) || !whole.contains(where: { !Self.isDigit($0) }) else { return nil }
        return (isNegative, String(decoding: whole.filter(Self.isDigit), as: UTF8.self), String(decoding: fraction, as: UTF8.self))
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }

    private static func isSame(_ mark: UInt8, as separator: String) -> Bool {
        switch separator {
        case " ", "\u{A0}", "\u{202F}", "\u{2009}": mark == UInt8(ascii: " ")
        case "'", "’": mark == UInt8(ascii: "'")
        // The Arabic marks were read as these.
        case "\u{66B}": mark == UInt8(ascii: ".")
        case "\u{66C}": mark == UInt8(ascii: ",")
        default: separator.utf8.count == 1 && separator.utf8.first == mark
        }
    }

    /// Whether digits are separated the way numbers are: three in the last group, two or three in each before it (two in
    /// India), and one to three in the first, which doesn't begin with a zero.
    private static func isGrouped(_ body: ArraySlice<UInt8>) -> Bool {
        let groups = body.split(omittingEmptySubsequences: false) { !isDigit($0) }
        guard groups.count > 1, let first = groups.first, let last = groups.last else { return false }
        return (1...3).contains(first.count) && first.first != UInt8(ascii: "0") && last.count == 3
            && groups.dropFirst().dropLast().allSatisfy { (2...3).contains($0.count) }
    }
}

extension Unicode.Scalar {
    /// The digit this is in any script's numbers: 4 for "٤". Nil for anything else, "½" and "Ⅳ" included.
    var decimalDigit: Int? {
        guard properties.numericType == .decimal, let value = properties.numericValue, (0...9).contains(value) else { return nil }
        return Int(value)
    }
}

extension ExactNumber: Comparable {
    static func < (lhs: ExactNumber, rhs: ExactNumber) -> Bool {
        guard lhs.isNegative == rhs.isNegative else { return lhs.isNegative }
        let (small, large) = lhs.isNegative ? (rhs, lhs) : (lhs, rhs)
        // With no zeros in front, more digits make a larger number, and as many compare in order.
        let smallCount = small.whole.utf8.count, largeCount = large.whole.utf8.count
        if smallCount != largeCount { return smallCount < largeCount }
        return small.whole == large.whole ? small.fraction < large.fraction : small.whole < large.whole
    }
}
