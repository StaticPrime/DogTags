import Foundation

/// The kinds of value TDS carries, by the byte that names each. A column that's never empty may come as the plain kind, and one that can be as
/// the kind with an "N".
enum TDSTypeID: UInt8, Sendable {
    case int1 = 0x30, int2 = 0x34, int4 = 0x38, int8 = 0x7F, intN = 0x26
    case bit = 0x32, bitN = 0x68
    case float4 = 0x3B, float8 = 0x3E, floatN = 0x6D
    case money4 = 0x7A, money = 0x3C, moneyN = 0x6E
    case decimal = 0x37, numeric = 0x3F, decimalN = 0x6A, numericN = 0x6C
    case datetime4 = 0x3A, datetime = 0x3D, datetimeN = 0x6F
    case date = 0x28, time = 0x29, datetime2 = 0x2A, datetimeOffset = 0x2B
    case guid = 0x24
    case oldChar = 0x2F, oldVarChar = 0x27, char = 0xAF, varChar = 0xA7, text = 0x23
    case nChar = 0xEF, nVarChar = 0xE7, nText = 0x63, xml = 0xF1
    case oldBinary = 0x2D, oldVarBinary = 0x25, binary = 0xAD, varBinary = 0xA5, image = 0x22
    /// geometry, geography, hierarchyid and what people make themselves.
    case clr = 0xF0
    /// A value that says what kind it is.
    case variant = 0x62
}

/// The collation of a column with text in a code page.
struct TDSCollation: Hashable, Sendable {
    /// The Windows locale in the low 20 bits, then how it compares and which version it is.
    var info: UInt32
    /// Which of SQL Server's own collations (SQL_…) it is; 0 for one of Windows'.
    var sortID: UInt8

    init(info: UInt32, sortID: UInt8) {
        self.info = info
        self.sortID = sortID
    }

    init(_ reader: inout TDSReader) throws(TDSError) {
        info = try reader.number()
        sortID = try reader.byte()
    }

    /// One whose name ends in _UTF8.
    var isUTF8: Bool { info & 1 << 26 != 0 }
}

/// A column's type, as the server describes it.
struct TDSType: Hashable, Sendable {
    /// How a value's length is written.
    enum Layout: Hashable, Sendable {
        /// It always has as many bytes.
        case fixed(Int)
        /// A length of one byte, 0 for no value.
        case byte
        /// A length of two bytes, 0xFFFF for no value.
        case short
        /// Pieces with a length each: (max), xml and CLR types.
        case pieces
        /// The old types for much text: a pointer, 0 bytes long for no value, then a length of four bytes.
        case pointer
        /// A length of four bytes, 0 for no value.
        case variant
    }

    var id: TDSTypeID
    var layout: Layout
    /// How many digits come after the decimal point, in numbers and in seconds.
    var scale = 0
    var collation: TDSCollation?

    init(_ id: TDSTypeID, layout: Layout, scale: Int = 0, collation: TDSCollation? = nil) {
        self.id = id
        self.layout = layout
        self.scale = scale
        self.collation = collation
    }

    /// Reads what a column's description says about its type.
    init(_ reader: inout TDSReader) throws(TDSError) {
        guard let id = TDSTypeID(rawValue: try reader.byte()) else { throw .nonsense }
        self.id = id
        switch id {
        case .int1, .bit: layout = .fixed(1)
        case .int2: layout = .fixed(2)
        case .int4, .datetime4, .float4, .money4: layout = .fixed(4)
        case .int8, .datetime, .float8, .money: layout = .fixed(8)
        case .guid, .intN, .bitN, .floatN, .moneyN, .datetimeN, .oldBinary, .oldVarBinary:
            try reader.skip(1)
            layout = .byte
        case .oldChar, .oldVarChar:
            try reader.skip(1)
            collation = try TDSCollation(&reader)
            layout = .byte
        case .decimal, .numeric, .decimalN, .numericN:
            try reader.skip(2)
            scale = Int(try reader.byte())
            guard scale <= 38 else { throw .nonsense }
            layout = .byte
        case .date: layout = .byte
        case .time, .datetime2, .datetimeOffset:
            scale = Int(try reader.byte())
            guard scale <= 7 else { throw .nonsense }
            layout = .byte
        case .char, .varChar, .nChar, .nVarChar:
            layout = try reader.length16() == 0xFFFF ? .pieces : .short
            collation = try TDSCollation(&reader)
        case .binary, .varBinary: layout = try reader.length16() == 0xFFFF ? .pieces : .short
        case .text, .nText:
            try reader.skip(4)
            collation = try TDSCollation(&reader)
            layout = .pointer
        case .image:
            try reader.skip(4)
            layout = .pointer
        case .variant:
            try reader.skip(4)
            layout = .variant
        case .xml:
            if try reader.byte() & 1 != 0 {
                _ = try reader.shortText()
                _ = try reader.shortText()
                _ = try reader.longText()
            }
            layout = .pieces
        case .clr:
            try reader.skip(2)
            for _ in 0..<3 { _ = try reader.shortText() }
            _ = try reader.longText()
            layout = .pieces
        }
    }

    /// Whether what it holds can be read as text: pictures, other data and shapes can't.
    var isText: Bool { ![.oldBinary, .oldVarBinary, .binary, .varBinary, .image, .clr].contains(id) }
}

struct TDSColumn: Hashable, Sendable {
    var name: String
    var type: TDSType
}
