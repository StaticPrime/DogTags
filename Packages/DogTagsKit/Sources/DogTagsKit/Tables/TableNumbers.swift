import Foundation

/// Numbers as tables write them: in full, with no more digits than a person would type.
enum TableNumber {
    /// A number a file holds, as a cell's text; nil when it isn't one. Whole numbers are kept digit for digit, however
    /// long, since they may be ID numbers.
    static func text(stored: String) -> String? {
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        if isWhole(trimmed) { return trimmed }
        return value(trimmed).map(text)
    }

    /// A number cell's text in full, as records keep numbers: "0.0000000001" for "1E-10". Nil when it isn't a number, or takes
    /// more digits than one can have.
    static func plain(_ text: String) -> String? {
        let text = text.trimmed
        if ExactNumber(stored: text) != nil { return text }
        guard let value = value(text) else { return nil }
        guard value != 0 else { return "0" }
        let (digits, point) = parts(of: text)
        guard !digits.isEmpty, abs(point) <= ExactNumber.longest else { return nil }
        let zeros = String(repeating: "0", count: point <= 0 ? -point : max(point - digits.count, 0))
        let plain = (value < 0 ? "-" : "") + (point <= 0 ? "0." + zeros + digits
            : point >= digits.count ? digits + zeros : digits.prefix(point) + "." + digits.dropFirst(point))
        return ExactNumber(stored: plain) == nil ? nil : plain
    }

    /// The number text says, in the plain way files write numbers ("-1250.5", "1.5E+22").
    static func value(_ text: String) -> Double? {
        let isPlain = text.utf8.allSatisfy { byte in
            (0x30...0x39).contains(byte) || byte == 0x2B || byte == 0x2D || byte == 0x2E || byte == 0x45 || byte == 0x65
        }
        guard isPlain, let number = Double(text), number.isFinite else { return nil }
        return number
    }

    /// Up to 15 significant digits, as spreadsheets show them, so 0.1 + 0.2 is "0.3"; whole numbers stay exact as far as
    /// a `Double` holds them.
    static func text(_ number: Double) -> String {
        guard number.isFinite, number != 0 else { return "0" }
        if number == number.rounded(), abs(number) < 9_007_199_254_740_992 { return String(Int64(number)) }
        var (digits, point) = parts(of: number.description)
        if digits.count > 15 { (digits, point) = parts(of: String(format: "%.14e", number)) }
        let sign = number < 0 ? "-" : ""
        if point > 21 || point < -8 {
            return sign + digits.prefix(1) + (digits.count > 1 ? "." + digits.dropFirst() : "") + (point > 0 ? "E+" : "E") + String(point - 1)
        }
        if point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + digits }
        if point >= digits.count { return sign + digits + String(repeating: "0", count: point - digits.count) }
        return sign + digits.prefix(point) + "." + digits.dropFirst(point)
    }

    /// Whether a number cell's text can be stored as a number and mean the same in any app: "1250.50" can; "007", "1,250"
    /// and anything past 15 significant digits can't.
    static func isStorable(_ text: String) -> Bool {
        guard let value = value(text) else { return false }
        var plain = text
        if plain.contains("."), !plain.lowercased().contains("e") {
            while plain.hasSuffix("0") { plain.removeLast() }
            if plain.hasSuffix(".") { plain.removeLast() }
        }
        guard self.text(value) == plain else { return false }
        return value == 0 || parts(of: plain).digits.count <= 15
    }

    /// Digits alone, perhaps after a minus sign, with no zeros in front.
    private static func isWhole(_ text: String) -> Bool {
        let digits = text.utf8.first == 0x2D ? text.utf8.dropFirst() : text.utf8[...]
        guard let first = digits.first, digits.count <= 40, digits.allSatisfy({ (0x30...0x39).contains($0) }) else { return false }
        return first != 0x30 || text == "0"
    }

    /// The significant digits of a number written as "-12.5" or "1.25e+01", and where its decimal point goes among them:
    /// ("125", 2).
    private static func parts(of text: String) -> (digits: String, point: Int) {
        let pieces = text.lowercased().split(separator: "e")
        let mantissa = pieces[0].drop { $0 == "-" }.split(separator: ".", omittingEmptySubsequences: false)
        let whole = mantissa[0], fraction = mantissa.count > 1 ? mantissa[1] : ""
        var digits = String(whole + fraction)
        var point = whole.count + (pieces.count > 1 ? Int(pieces[1]) ?? 0 : 0)
        while digits.hasPrefix("0") {
            digits.removeFirst()
            point -= 1
        }
        while digits.hasSuffix("0") { digits.removeLast() }
        return (digits, point)
    }
}
