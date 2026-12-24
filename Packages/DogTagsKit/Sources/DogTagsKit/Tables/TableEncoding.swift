import Foundation

/// The ways a text file's characters are stored. Files say nothing about it, so it's worked out from what's in them, which
/// can go wrong for a short list from an older app: `TableFile.read` can be told which to use instead.
public enum TableEncoding: String, Codable, CaseIterable, Sendable {
    case utf8, utf16
    case westernWindows, westernMac, centralEuropeanWindows, cyrillicWindows, greekWindows, turkishWindows
    case japanese, korean, simplifiedChinese, traditionalChinese
    /// These are never worked out, only chosen.
    case balticWindows, hebrewWindows, arabicWindows, thai

    public var title: String {
        switch self {
        case .utf8: "Unicode (UTF-8)"
        case .utf16: "Unicode (UTF-16)"
        case .westernWindows: "Western European (Windows)"
        case .westernMac: "Western European (Mac)"
        case .centralEuropeanWindows: "Central European (Windows)"
        case .cyrillicWindows: "Cyrillic (Windows)"
        case .greekWindows: "Greek (Windows)"
        case .turkishWindows: "Turkish (Windows)"
        case .japanese: "Japanese (Shift JIS)"
        case .korean: "Korean (EUC-KR)"
        case .simplifiedChinese: "Simplified Chinese (GB 18030)"
        case .traditionalChinese: "Traditional Chinese (Big5)"
        case .balticWindows: "Baltic (Windows)"
        case .hebrewWindows: "Hebrew (Windows)"
        case .arabicWindows: "Arabic (Windows)"
        case .thai: "Thai (Windows)"
        }
    }

    /// Foundation's own. For the East Asian ones it's the kind Windows uses, which has more characters than the standard.
    var foundation: String.Encoding {
        func converted(_ encoding: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
        }
        return switch self {
        case .utf8: .utf8
        case .utf16: .utf16
        case .westernWindows: .windowsCP1252
        case .westernMac: .macOSRoman
        case .centralEuropeanWindows: .windowsCP1250
        case .cyrillicWindows: .windowsCP1251
        case .greekWindows: .windowsCP1253
        case .turkishWindows: .windowsCP1254
        case .japanese: .shiftJIS
        case .korean: converted(.dosKorean)
        case .simplifiedChinese: converted(.GB_18030_2000)
        case .traditionalChinese: converted(.dosChineseTrad)
        case .balticWindows: converted(.windowsBalticRim)
        case .hebrewWindows: converted(.windowsHebrew)
        case .arabicWindows: converted(.windowsArabic)
        case .thai: converted(.dosThai)
        }
    }

    /// Whether some characters take more than one byte, other than in Unicode.
    var isMultiByte: Bool {
        switch self {
        case .japanese, .korean, .simplifiedChinese, .traditionalChinese: true
        default: false
        }
    }
}
