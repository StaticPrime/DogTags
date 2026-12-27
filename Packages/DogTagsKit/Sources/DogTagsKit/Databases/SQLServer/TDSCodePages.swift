import CoreFoundation
import Foundation
import os

/// Which Windows code page a collation's `varchar` text is in, by SQL Server's own tables, and that text read.
enum TDSCodePages {
    static let utf8 = 65001

    /// 0 for a collation only `nchar` and `nvarchar` can use, nil for one that says nothing.
    static func codePage(of collation: TDSCollation) -> Int? {
        if collation.isUTF8 { return utf8 }
        if collation.sortID != 0 { return codePage(sortID: collation.sortID) }
        let language = UInt16(collation.info & 0xFFFF)
        return language == 0 ? nil : localeCodePages[language] ?? 1252
    }

    /// The code page of one of SQL Server's own collations: 52 is SQL_Latin1_General_CP1_CI_AS, in 1252.
    private static func codePage(sortID: UInt8) -> Int? {
        switch sortID {
        case 30...35: 437
        case 40...45, 49, 55...61: 850
        case 50...54, 71...75, 183...186, 210...217: 1252
        case 80...98: 1250
        case 104...108: 1251
        case 112...114, 120...122, 124: 1253
        case 128...130: 1254
        case 136...138: 1255
        case 144...146: 1256
        case 152...160: 1257
        case 192, 193, 200: 932
        case 194, 195, 201: 949
        case 196, 197, 202: 950
        case 198, 199, 203: 936
        case 204...206: 874
        default: nil
        }
    }

    /// The Windows locales whose code page isn't 1252. Chinese, Serbian, Azeri, Uzbek and Bosnian differ within one language, so all 16 bits count.
    private static let localeCodePages: [UInt16: Int] = {
        let groups: [(Int, [UInt16])] = [
            (874, [0x041E]),
            (932, [0x0411]),
            (936, [0x0804, 0x1004]),
            (949, [0x0412]),
            (950, [0x0404, 0x0C04, 0x1404]),
            (1250, [0x0405, 0x040E, 0x0415, 0x0418, 0x041A, 0x041B, 0x041C, 0x0424, 0x0442, 0x081A, 0x101A, 0x141A, 0x181A]),
            (1251, [0x0402, 0x0419, 0x0422, 0x0423, 0x0428, 0x042F, 0x043F, 0x0440, 0x0444, 0x0450, 0x046D, 0x0485, 0x082C, 0x0843, 0x0850, 0x0C1A,
                    0x1C1A, 0x201A]),
            (1253, [0x0408]),
            (1254, [0x041F, 0x042C, 0x0443]),
            (1255, [0x040D]),
            (1256, [0x0401, 0x0420, 0x0429, 0x0480, 0x048C, 0x0801, 0x0C01, 0x1001, 0x1401, 0x1801, 0x1C01, 0x2001, 0x2401, 0x2801, 0x2C01, 0x3001,
                    0x3401, 0x3801, 0x3C01, 0x4001]),
            (1257, [0x0425, 0x0426, 0x0427, 0x0827]),
            (1258, [0x042A]),
            // Locales with no code page of their own: only nchar and nvarchar can use their collations.
            (0, [0x0439, 0x043A, 0x0445, 0x0446, 0x0447, 0x0448, 0x0449, 0x044A, 0x044B, 0x044C, 0x044D, 0x044E, 0x044F, 0x0451, 0x0453, 0x0454,
                 0x0457, 0x045A, 0x045B, 0x0461, 0x0463, 0x0465, 0x0481, 0x0845]),
        ]
        var table: [UInt16: Int] = [:]
        for (codePage, locales) in groups {
            for locale in locales { table[locale] = codePage }
        }
        return table
    }()

    /// The tables made so far: each page's the first time it's needed.
    private static let made = OSAllocatedUnfairLock(initialState: [Int: TDSCodePage]())

    /// Nil for a page SQL Server doesn't use.
    static func page(_ number: Int) -> TDSCodePage? {
        guard [437, 850, 874, 932, 936, 949, 950].contains(number) || (1250...1258).contains(number) else { return nil }
        return made.withLock { made in
            if let page = made[number] { return page }
            let page = TDSCodePage(number)
            made[number] = page
            return page
        }
    }

    /// `varchar` text. What the code page doesn't have reads as "\u{FFFD}", but for the bytes 80 to 9F, which read as SQL Server reads them.
    /// Without a code page it's UTF-8 when it can be, and otherwise 1252.
    static func text(_ bytes: ArraySlice<UInt8>, in collation: TDSCollation?) -> String {
        if bytes.allSatisfy({ $0 < 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        let number = collation.flatMap(codePage)
        if number == utf8 { return String(decoding: bytes, as: UTF8.self) }
        if let number, let page = page(number) { return page.text(bytes) }
        return String(bytes: bytes, encoding: .utf8) ?? page(1252)?.text(bytes) ?? ""
    }
}

/// One Windows code page's tables, from macOS' own converters and what SQL Server does otherwise.
struct TDSCodePage: Sendable {
    /// Each byte's character; 0 for a byte that starts a pair.
    private let singles: [UInt16]
    /// The bytes that start a pair; empty for a page without pairs.
    private let leads: [Bool]
    /// The bytes that may end one.
    private let trails: [Bool]
    /// Each pair's character at (first byte - 0x80) × 256 + second byte: 0 when there's none, 0xFFFF when it's in `extras`.
    private let pairs: [UInt16]
    /// The pairs whose character takes more than one UTF-16 unit.
    private let extras: [UInt16: String]

    private static let unknown: UInt16 = 0xFFFD

    fileprivate init(_ number: Int) {
        let encoding = CFStringConvertWindowsCodepageToEncoding(UInt32(number))
        let hasPairs = [932, 936, 949, 950].contains(number)
        var leads = [Bool](repeating: false, count: 256), trails = leads
        if hasPairs {
            for byte in 0x81...0xFE where number != 932 || byte <= 0x9F || (0xE0...0xFC).contains(byte) { leads[byte] = true }
            let ranges: [ClosedRange<Int>] = switch number {
            case 932: [0x40...0x7E, 0x80...0xFC]
            case 936: [0x40...0x7E, 0x80...0xFE]
            case 949: [0x41...0x5A, 0x61...0x7A, 0x81...0xFE]
            default: [0x40...0x7E, 0xA1...0xFE]
            }
            for byte in ranges.joined() { trails[byte] = true }
        }

        var singles = [UInt16](repeating: Self.unknown, count: 256)
        for byte in 0..<256 {
            if byte < 0x80 {
                singles[byte] = UInt16(byte)
            } else if leads[byte] {
                singles[byte] = 0
            } else if let unit = Self.singleOverrides[number]?[UInt8(byte)] {
                singles[byte] = unit
            } else if let units = Self.units([UInt8(byte)], in: encoding), units.count == 1, units[0] != Self.unknown {
                singles[byte] = units[0]
            } else if !hasPairs, byte <= 0x9F {
                singles[byte] = UInt16(byte)
            }
        }

        var pairs = [UInt16](repeating: 0, count: hasPairs ? 128 * 256 : 0), extras: [UInt16: String] = [:]
        for lead in 0x81...0xFE where leads[lead] {
            for trail in 0x40...0xFE where trails[trail] {
                // macOS adds hints from a private area to a few characters.
                guard let units = Self.units([UInt8(lead), UInt8(trail)], in: encoding)?.filter({ !(0xF860...0xF87F).contains($0) }),
                      !units.isEmpty, !units.contains(Self.unknown) else { continue }
                if units.count == 1, units[0] != 0xFFFF {
                    pairs[(lead - 0x80) * 256 + trail] = units[0]
                } else {
                    pairs[(lead - 0x80) * 256 + trail] = 0xFFFF
                    extras[UInt16(lead << 8 | trail)] = String(decoding: units, as: UTF16.self)
                }
            }
        }
        for (lead, first, last, start) in Self.pairOverrides[number] ?? [] {
            var unit = start
            for trail in first...last where trails[trail] {
                pairs[(lead - 0x80) * 256 + trail] = unit
                if start != 0 { unit += 1 }
            }
        }
        self.singles = singles
        self.leads = hasPairs ? leads : []
        self.trails = trails
        self.pairs = pairs
        self.extras = extras
    }

    func text(_ bytes: ArraySlice<UInt8>) -> String {
        var units: [UInt16] = [], text = "", index = bytes.startIndex
        units.reserveCapacity(bytes.count)
        while index < bytes.endIndex {
            let byte = Int(bytes[index])
            index += 1
            guard !leads.isEmpty, leads[byte] else {
                units.append(singles[byte])
                continue
            }
            // Without the byte that ends the pair, the next one starts afresh.
            guard index < bytes.endIndex, trails[Int(bytes[index])] else {
                units.append(Self.unknown)
                continue
            }
            let trail = Int(bytes[index]), unit = pairs[(byte - 0x80) * 256 + trail]
            index += 1
            if unit == 0xFFFF {
                text += String(decoding: units, as: UTF16.self) + (extras[UInt16(byte << 8 | trail)] ?? "")
                units.removeAll(keepingCapacity: true)
            } else {
                units.append(unit == 0 ? Self.unknown : unit)
            }
        }
        return text + String(decoding: units, as: UTF16.self)
    }

    private static func units(_ bytes: [UInt8], in encoding: CFStringEncoding) -> [UInt16]? {
        CFStringCreateWithBytes(kCFAllocatorDefault, bytes, bytes.count, encoding, false).map { Array(($0 as String).utf16) }
    }

    /// The bytes SQL Server reads differently from macOS: Windows gives each byte a page leaves out a private character.
    private static let singleOverrides: [Int: [UInt8: UInt16]] = [
        874: [0xDB: 0xF8C1, 0xDC: 0xF8C2, 0xDD: 0xF8C3, 0xDE: 0xF8C4, 0xFC: 0xF8C5, 0xFD: 0xF8C6, 0xFE: 0xF8C7, 0xFF: 0xF8C8],
        932: [0x80: 0x0080, 0xA0: 0xF8F0, 0xFD: 0xF8F1, 0xFE: 0xF8F2, 0xFF: 0xF8F3],
        936: [0x80: 0x20AC, 0xFF: 0xF8F5],
        949: [0x80: 0x0080, 0xFF: 0xF8F7],
        950: [0x80: 0x0080, 0xFF: 0xF8F8],
        1253: [0xAA: 0xF8F9, 0xD2: 0xF8FA, 0xFF: 0xF8FB],
        1255: [0xCA: 0x05BA, 0xD9: 0xF88D, 0xDA: 0xF88E, 0xDB: 0xF88F, 0xDC: 0xF890, 0xDD: 0xF891, 0xDE: 0xF892, 0xDF: 0xF893, 0xFB: 0xF894,
               0xFC: 0xF895, 0xFF: 0xF896],
        1256: [0x8A: 0x0679, 0x8F: 0x0688, 0x98: 0x06A9, 0x9A: 0x0691, 0x9F: 0x06BA, 0xAA: 0x06BE, 0xC0: 0x06C1, 0xFF: 0x06D2],
        1257: [0xA1: 0xF8FC, 0xA5: 0xF8FD],
    ]

    /// The pairs SQL Server reads differently from macOS, in runs: the first byte, the first and the last second byte, and the first character, from
    /// which they count up; 0 when none of them is a character. They're the areas for characters people make themselves, a few that Windows maps in
    /// its own way, and rows that only macOS fills.
    private static let pairOverrides: [Int: [(Int, Int, Int, UInt16)]] = [
        932: [(0x85, 0x40, 0x53, 0), (0x85, 0x5E, 0x71, 0), (0x85, 0x7C, 0x85, 0), (0x85, 0x92, 0x9A, 0), (0x85, 0x9F, 0xAA, 0), (0x85, 0xB3, 0xBE, 0),
              (0x85, 0xDB, 0xF4, 0), (0x86, 0x40, 0x44, 0), (0x86, 0x46, 0x4A, 0), (0x86, 0x4C, 0x5C, 0), (0x86, 0x9B, 0x9D, 0), (0x86, 0x9F, 0xA6, 0),
              (0x86, 0xB3, 0xB5, 0), (0x86, 0xC7, 0xCD, 0), (0x86, 0xCF, 0xD2, 0), (0x87, 0x9E, 0xB5, 0), (0x87, 0xBD, 0xC1, 0), (0x87, 0xE5, 0xE8, 0),
              (0x87, 0xFA, 0xFA, 0), (0x88, 0x40, 0x42, 0), (0x88, 0x54, 0x55, 0), (0x88, 0x68, 0x68, 0), (0x88, 0x6A, 0x6D, 0), (0xEB, 0x51, 0x51, 0),
              (0xEB, 0x5C, 0x5C, 0), (0xEB, 0x64, 0x64, 0), (0xEB, 0x69, 0x6C, 0), (0xEB, 0x6F, 0x7A, 0)],
        936: [(0xA1, 0x40, 0xA0, 0xE4C6), (0xA2, 0x40, 0xA0, 0xE526), (0xA2, 0xE3, 0xE3, 0xE76C), (0xA3, 0x40, 0x9F, 0xE586), (0xA4, 0x40, 0xA0, 0xE5E6),
              (0xA5, 0x40, 0xA0, 0xE646), (0xA6, 0x40, 0xA0, 0xE6A6), (0xA7, 0x40, 0xA0, 0xE706), (0xA8, 0xBC, 0xBC, 0xE7C7), (0xA8, 0xBF, 0xBF, 0xE7C8),
              (0xAA, 0xA1, 0xFE, 0xE000), (0xAB, 0xA1, 0xFE, 0xE05E), (0xAC, 0xA1, 0xFE, 0xE0BC), (0xAD, 0xA1, 0xFE, 0xE11A), (0xAE, 0xA1, 0xFE, 0xE178),
              (0xAF, 0xA1, 0xFE, 0xE1D6), (0xF8, 0xA1, 0xFE, 0xE234), (0xF9, 0xA1, 0xFE, 0xE292), (0xFA, 0xA1, 0xFE, 0xE2F0), (0xFB, 0xA1, 0xFE, 0xE34E),
              (0xFC, 0xA1, 0xFE, 0xE3AC), (0xFD, 0xA1, 0xFE, 0xE40A), (0xFE, 0x50, 0xA0, 0xE815), (0xFE, 0xA1, 0xFE, 0xE468)],
        949: [(0xA2, 0xE6, 0xE6, 0x20AC), (0xA2, 0xE7, 0xE7, 0x00AE), (0xFE, 0xA1, 0xFE, 0xE05E)],
        950: [(0x81, 0x40, 0xFE, 0xEEB8), (0x82, 0x40, 0xFE, 0xEF55), (0x83, 0x40, 0xFE, 0xEFF2), (0x84, 0x40, 0xFE, 0xF08F), (0x85, 0x40, 0xFE, 0xF12C),
              (0x86, 0x40, 0xFE, 0xF1C9), (0x87, 0x40, 0xFE, 0xF266), (0x88, 0x40, 0xFE, 0xF303), (0x89, 0x40, 0xFE, 0xF3A0), (0x8A, 0x40, 0xFE, 0xF43D),
              (0x8B, 0x40, 0xFE, 0xF4DA), (0x8C, 0x40, 0xFE, 0xF577), (0x8D, 0x40, 0xFE, 0xF614), (0x8E, 0x40, 0xFE, 0xE311), (0x8F, 0x40, 0xFE, 0xE3AE),
              (0x90, 0x40, 0xFE, 0xE44B), (0x91, 0x40, 0xFE, 0xE4E8), (0x92, 0x40, 0xFE, 0xE585), (0x93, 0x40, 0xFE, 0xE622), (0x94, 0x40, 0xFE, 0xE6BF),
              (0x95, 0x40, 0xFE, 0xE75C), (0x96, 0x40, 0xFE, 0xE7F9), (0x97, 0x40, 0xFE, 0xE896), (0x98, 0x40, 0xFE, 0xE933), (0x99, 0x40, 0xFE, 0xE9D0),
              (0x9A, 0x40, 0xFE, 0xEA6D), (0x9B, 0x40, 0xFE, 0xEB0A), (0x9C, 0x40, 0xFE, 0xEBA7), (0x9D, 0x40, 0xFE, 0xEC44), (0x9E, 0x40, 0xFE, 0xECE1),
              (0x9F, 0x40, 0xFE, 0xED7E), (0xA0, 0x40, 0xFE, 0xEE1B), (0xA1, 0xF3, 0xF3, 0x2299), (0xA2, 0xCC, 0xCC, 0x5341), (0xA2, 0xCE, 0xCE, 0x5345),
              (0xA3, 0xE1, 0xE1, 0x20AC), (0xC6, 0xA1, 0xFE, 0xF6B1), (0xC7, 0x40, 0xFE, 0xF70F), (0xC8, 0x40, 0xFE, 0xF7AC), (0xF9, 0xE9, 0xE9, 0x255E),
              (0xF9, 0xEA, 0xEA, 0x256A), (0xF9, 0xEB, 0xEB, 0x2561), (0xF9, 0xF9, 0xF9, 0x2550), (0xF9, 0xFA, 0xFB, 0x256D), (0xF9, 0xFC, 0xFC, 0x2570),
              (0xF9, 0xFD, 0xFD, 0x256F), (0xFA, 0x40, 0xFE, 0xE000), (0xFB, 0x40, 0xFE, 0xE09D), (0xFC, 0x40, 0xFE, 0xE13A), (0xFD, 0x40, 0xFE, 0xE1D7),
              (0xFE, 0x40, 0xFE, 0xE274)],
    ]
}
