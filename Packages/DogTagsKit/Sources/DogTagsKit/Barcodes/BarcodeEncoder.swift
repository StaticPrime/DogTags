import Foundation

/// A barcode as its modules, before it's drawn: rows of dark and light, top to bottom. A one-dimensional code is a single row,
/// drawn as tall as its layer.
public struct BarcodeSymbol: Hashable, Sendable {
    public var columns: Int
    public var rows: Int
    /// Row by row, `columns` to a row; true is dark. Without the quiet zone.
    public var modules: [Bool]
    /// The clear space scanners need on each side, in modules.
    public var quietZone: QuietZone
    /// How many times taller than it is wide a module is, for a code of stacked rows (PDF417's are 3).
    public var moduleHeight: Double
    /// What's written under the bars, check digits included, in groups with the columns each is centered on; empty for codes
    /// that show none.
    public var text: [TextRun]
    /// Columns whose bars reach down past the others, between the digits (EAN and UPC guard bars).
    public var tallColumns: [Range<Int>]

    public struct QuietZone: Hashable, Sendable {
        public var left: Int
        public var right: Int
        public var top: Int
        public var bottom: Int

        public init(left: Int, right: Int, top: Int = 0, bottom: Int = 0) {
            self.left = left
            self.right = right
            self.top = top
            self.bottom = bottom
        }

        public init(all: Int) { self.init(left: all, right: all, top: all, bottom: all) }
    }

    public struct TextRun: Hashable, Sendable {
        public var string: String
        /// The columns it's centered over. They may reach into the quiet zone (EAN-13's first digit).
        public var columns: Range<Int>

        public init(string: String, columns: Range<Int>) {
            self.string = string
            self.columns = columns
        }
    }

    public init(columns: Int, rows: Int, modules: [Bool], quietZone: QuietZone, moduleHeight: Double = 1, text: [TextRun] = [],
                tallColumns: [Range<Int>] = []) {
        self.columns = columns
        self.rows = rows
        self.modules = modules
        self.quietZone = quietZone
        self.moduleHeight = moduleHeight
        self.text = text
        self.tallColumns = tallColumns
    }

    public subscript(column: Int, row: Int) -> Bool { modules[row * columns + column] }
}

/// Why a value can't be a barcode of a kind.
public enum BarcodeError: Error, LocalizedError, Hashable, Sendable {
    /// There's nothing to encode.
    case empty
    /// Characters the kind has no code for, in the order they come up.
    case unsupportedCharacters(String, Symbology)
    /// The kind takes only so many digits: "12 or 13 digits".
    case wrongLength(expected: String, Symbology)
    /// The value's own check digit is wrong.
    case wrongCheckDigit(expected: String, Symbology)
    /// More than the kind can hold.
    case tooLong(Symbology)
    /// It's to be signed, and can't be.
    case cannotSign(SigningProblem)

    public enum SigningProblem: Hashable, Sendable {
        /// This Mac doesn't have the private half of the key called this.
        case noKey(String)
        /// The kind has no room for a signature.
        case kind(Symbology)
        /// The day it's to expire isn't a date.
        case noExpiry
        /// The day it's to expire, as records keep it, is one that a signed code has no room for.
        case expiryOutOfRange(String)

        /// What to do about it, as a sentence.
        public var remedy: String {
            switch self {
            case .noKey: "Restore the key from its backup in File ▸ Signing Keys, or choose another for the barcode."
            case .kind: "Make it a QR Code, or don’t sign it."
            case .noExpiry, .expiryOutOfRange: "Put the date right, or let the code be good forever."
            }
        }
    }

    public var errorDescription: String? {
        switch self {
        case .empty: "There’s no value to encode."
        case let .unsupportedCharacters(characters, symbology): "\(symbology.title) can’t encode \(Self.listed(characters))."
        case let .wrongLength(expected, symbology): "\(symbology.title) needs \(expected)."
        case let .wrongCheckDigit(expected, symbology): "The check digit is wrong: \(symbology.title) expects \(expected)."
        case let .tooLong(symbology): "The value is too long for \(symbology.title)."
        // True as well of a Mac that has the key's public half, and can check codes with it.
        case let .cannotSign(.noKey(name)):
            name.trimmed.isEmpty ? "This Mac can’t sign with the key it’s set to use." : "This Mac can’t sign with the key “\(name.shortened(to: 40))”."
        case let .cannotSign(.kind(symbology)): "\(symbology.title) has no room for a signature."
        case .cannotSign(.noExpiry): "There’s no date for it to expire."
        case let .cannotSign(.expiryOutOfRange(day)):
            "It can’t expire on \(day): a signed code’s last day is from \(SignedCode.firstExpiry) to \(SignedCode.lastExpiry)."
        }
    }

    /// `characters` as a list: “a”, “b” or “c”. The ones that can't be seen are named, and only the first few of many are
    /// written out.
    private static func listed(_ characters: String) -> String {
        var names: [String] = []
        for character in characters {
            let name = name(of: character)
            if !names.contains(name) { names.append(name) }
        }
        // Never just "1 more", which could as well be the character.
        let shown = names.count > 6 ? 5 : names.count - 1
        guard shown > 0 else { return names.first ?? "it" }
        let last = names.count > 6 ? "\(names.count - shown) more" : names[shown]
        return names.prefix(shown).joined(separator: ", ") + " or " + last
    }

    /// A character in quotes, or what it's called when there's nothing of it to see.
    static func name(of character: Character) -> String {
        let scalars = character.unicodeScalars
        // Any number of accents can be piled on one letter.
        guard let first = scalars.first, scalars.count <= 10 else { return "“\u{FFFD}”" }
        if character.isNewline { return "line breaks" }
        switch first.value {
        case 9: return "tabs"
        case 32: return "spaces"
        case 0xA0, 0x202F: return "nonbreaking spaces"
        default: break
        }
        switch first.properties.generalCategory {
        case .control: return "control characters"
        case .spaceSeparator: return "special spaces"
        default: break
        }
        // By itself, or after a plain letter that isn't what's wrong.
        let isUnseen = scalars.drop { $0.isASCII }.allSatisfy { $0.properties.isDefaultIgnorableCodePoint }
        return isUnseen && !character.isASCII ? "invisible characters" : "“\(character)”"
    }
}

/// Makes barcodes. Every kind is DogTags' own code but QR, Aztec and PDF417, which Core Image makes and this reads back
/// module by module, so all of them are drawn alike, as sharp shapes.
public enum BarcodeEncoder {
    /// The symbol for `value`, or a `BarcodeError` saying why there can't be one. The value is encoded just as it's given:
    /// nothing is trimmed, and lower case isn't changed for a kind without it.
    public static func encode(_ value: String, as symbology: Symbology, correction: ErrorCorrection = .medium) throws -> BarcodeSymbol {
        guard !value.isEmpty else { throw BarcodeError.empty }
        return switch symbology {
        case .qr: try CoreImageCodes.qr(value, correction: correction)
        case .aztec: try CoreImageCodes.aztec(value, correction: correction)
        case .pdf417: try CoreImageCodes.pdf417(value, correction: correction)
        case .dataMatrix: try DataMatrix.symbol(for: value)
        case .code128: try Code128.symbol(for: value)
        case .code39: try Code39.symbol(for: value)
        case .code93: try Code93.symbol(for: value)
        case .codabar: try Codabar.symbol(for: value)
        case .interleaved2of5: try Interleaved2of5.symbol(for: value)
        case .ean13: try RetailCodes.ean13(value)
        case .ean8: try RetailCodes.ean8(value)
        case .upcA: try RetailCodes.upcA(value)
        case .upcE: try RetailCodes.upcE(value)
        }
    }

    /// A value that makes a valid code of this kind, for a new layer and for a design shown without a record.
    public static func sample(for symbology: Symbology) -> String {
        switch symbology {
        case .qr, .dataMatrix, .aztec, .pdf417, .code128, .code39, .code93: "000123"
        case .codabar, .interleaved2of5: "123456"
        case .ean13: "2000000001234"
        case .ean8: "20001230"
        case .upcA: "400000001234"
        case .upcE: "01234565"
        }
    }
}
