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

    public var errorDescription: String? {
        switch self {
        case .empty: "There’s no value to encode."
        case let .unsupportedCharacters(characters, symbology): "\(symbology.title) can’t encode “\(Self.visible(characters))”."
        case let .wrongLength(expected, symbology): "\(symbology.title) needs \(expected)."
        case let .wrongCheckDigit(expected, symbology): "The check digit is wrong: \(symbology.title) expects \(expected)."
        case let .tooLong(symbology): "The value is too long for \(symbology.title)."
        }
    }

    /// The first few of `characters`, set apart so they don't read as a word, with stand-ins for those that can't be seen:
    /// spaces, tabs, line breaks.
    private static func visible(_ characters: String) -> String {
        let shown = characters.prefix(8).map { character -> String in
            let scalars = character.unicodeScalars
            // Any number of accents can be piled on one letter.
            guard let scalar = scalars.first, scalars.count <= 10 else { return "\u{FFFD}" }
            switch scalar.value {
            case 0..<32: return Unicode.Scalar(0x2400 + scalar.value).map { String(Character($0)) } ?? "\u{FFFD}"
            case 32, 0xA0: return "\u{2423}"
            case 127: return "\u{2421}"
            default: return String(character)
            }
        }
        return shown.joined(separator: " ") + (characters.count > 8 ? " …" : "")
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
        case .ean13: "4006381333931"
        case .ean8: "96385074"
        case .upcA: "036000291452"
        case .upcE: "01234565"
        }
    }
}
