import Foundation

/// How a workbook's cell format shows numbers, as far as it changes what a number is.
enum XLSXCellFormat: Equatable {
    case number
    /// A calendar date, perhaps with a time.
    case date
    /// A time of day.
    case time
    /// Hours that keep counting past 24.
    case elapsed
    /// A whole number filled up with zeros, as ID numbers are.
    case padded(XLSXZeroPadding)

    /// The format for a number format id: the file's own code for it, or else a built-in one.
    init(id: Int, codes: [Int: String]) {
        if let code = codes[id] {
            self.init(code: code)
            return
        }
        switch id {
        // 27 to 36 and 50 to 58 are dates in East Asia. A few are times in some of its languages; a date format whose
        // number has no day in it gives a time anyway.
        case 14...17, 22, 27...31, 34...36, 50...58: self = .date
        case 18...21, 32, 33, 45, 47: self = .time
        case 46: self = .elapsed
        default: self = .number
        }
    }

    /// Reads a format code such as "[$-409]d-mmm-yy;@". Only its first section matters: that's the one for ordinary
    /// numbers. Quoted text, escaped characters, colors and languages aren't codes. Spreadsheet apps take 255 characters at
    /// most; only so many are read, since every cell with the format goes through them.
    init(code: String) {
        let scalars = Array(code.unicodeScalars.prefix(1_000))
        var hasDay = false, hasMonthOrMinute = false, hasTime = false
        var padding: XLSXZeroPadding? = XLSXZeroPadding()
        var index = 0
        scan: while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            switch scalar {
            case ";": break scan
            case "\"":
                while index < scalars.count, scalars[index] != "\"" {
                    padding?.add(literal: scalars[index])
                    index += 1
                }
                index += 1
            case "\\":
                if index < scalars.count { padding?.add(literal: scalars[index]) }
                index += 1
            case "_", "*":
                // A gap as wide as the next character, or that character over and over.
                index += 1
            case "[":
                let start = index
                while index < scalars.count, scalars[index] != "]" { index += 1 }
                let content = String(String.UnicodeScalarView(scalars[start..<index])).lowercased()
                index += 1
                if let first = content.first, "hms".contains(first), content.allSatisfy({ $0 == first }) {
                    self = .elapsed
                    return
                }
                // Colors and languages change nothing; conditions, currencies and other digits do.
                if !content.hasPrefix("$-"), !content.hasPrefix("color"), !content.allSatisfy(\.isLetter) { padding = nil }
            case "a", "A":
                // "AM/PM" and "A/P" hold no months.
                let rest = String(String.UnicodeScalarView(scalars[(index - 1)...].prefix(5))).uppercased()
                index += rest == "AM/PM" ? 4 : rest.hasPrefix("A/P") ? 2 : 0
                padding = nil
            case "d", "D", "y", "Y": hasDay = true
            case "m", "M": hasMonthOrMinute = true
            case "h", "H", "s", "S": hasTime = true
            case "0": padding?.add(digit: true)
            case "#": padding?.add(digit: false)
            case "-", " ", "(", ")", "+", ":", "'": padding?.add(literal: scalar)
            default: padding = nil
            }
        }
        if hasDay || (hasMonthOrMinute && !hasTime) {
            self = .date
        } else if hasTime {
            self = .time
        } else if let padding, padding.zeroCount >= 2 {
            self = .padded(padding)
        } else {
            self = .number
        }
    }
}

/// A number format such as "00000" or "000-00-0000", which shows whole numbers with zeros in front.
struct XLSXZeroPadding: Equatable {
    private enum Part: Equatable {
        case digit(isZero: Bool)
        case literal(Unicode.Scalar)
    }

    private var parts: [Part] = []
    private(set) var zeroCount = 0

    fileprivate mutating func add(digit isZero: Bool) {
        parts.append(.digit(isZero: isZero))
        if isZero { zeroCount += 1 }
    }

    fileprivate mutating func add(literal: Unicode.Scalar) {
        parts.append(.literal(literal))
    }

    /// The number as the format shows it: 123 as "00123". Nil for numbers it would change, such as 12.5.
    func text(for number: Double) -> String? {
        guard number >= 0, number < 1e15, number == number.rounded() else { return nil }
        var digits = number == 0 ? [] : Array(String(Int64(number)).unicodeScalars)
        var backward: [Unicode.Scalar] = []
        let firstDigit = parts.firstIndex { if case .digit = $0 { true } else { false } }
        for (index, part) in parts.enumerated().reversed() {
            switch part {
            case let .literal(scalar): backward.append(scalar)
            case let .digit(isZero):
                if let digit = digits.popLast() { backward.append(digit) } else if isZero { backward.append("0") }
                // More digits than places: the first place takes the rest.
                if index == firstDigit { backward.append(contentsOf: digits.reversed()) }
            }
        }
        return String(String.UnicodeScalarView(backward.reversed()))
    }
}

/// The numbers workbooks keep dates as.
enum XLSXDates {
    /// Days between the 1900 system's day 0 and the 1904 system's.
    private static let offset1904 = 1_462
    /// The 1900 system's number for 1970-01-01.
    private static let epoch = 25_569
    /// December 31, 9999.
    private static let last = 2_958_465

    /// What a number shown as a date is: its date without the time, or its time when it has no day. Nil when no calendar
    /// day has that number.
    static func dateCell(_ number: Double, uses1904: Bool) -> TableCell? {
        guard let (day, seconds) = split(number) else { return nil }
        let serial = uses1904 ? day + offset1904 : day
        guard serial >= 0, serial <= last else { return nil }
        if serial == 0 { return seconds > 0 ? TableCell(TableDate.clock(seconds: seconds)) : nil }
        // Day 60 is February 29, 1900, a day there never was: it's the last of February here, and the days before it
        // are one off from the days after.
        let days = serial - epoch + (serial < 60 ? 1 : 0)
        return TableCell(TableDate.text(days: days), kind: .date)
    }

    /// A time of day, "14:30"; or with `isElapsed`, hours counted past 24.
    static func timeCell(_ number: Double, isElapsed: Bool) -> TableCell? {
        guard let (day, seconds) = split(number), day >= 0 else { return nil }
        return TableCell(TableDate.clock(seconds: isElapsed ? day * 86_400 + seconds : seconds))
    }

    /// The number for a date given in days from 1970-01-01; nil before 1900, which the 1900 system can't hold.
    static func number(days: Int) -> Int? {
        let serial = days + epoch
        if serial > 60 { return serial }
        return serial > 1 ? serial - 1 : nil
    }

    /// Whole days and seconds, to the nearest thousandth of a second, since times are fractions that aren't exact.
    private static func split(_ number: Double) -> (day: Int, seconds: Int)? {
        guard abs(number) < 10_000_000 else { return nil }
        let milliseconds = Int((number * 86_400_000).rounded())
        let day = Int((Double(milliseconds) / 86_400_000).rounded(.down))
        return (day, min((milliseconds - day * 86_400_000 + 500) / 1000, 86_399))
    }
}
