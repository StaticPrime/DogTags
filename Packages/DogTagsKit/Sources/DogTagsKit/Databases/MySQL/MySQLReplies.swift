import Foundation

/// What a server says when something's done, and at the end of rows.
struct MySQLDone: Hashable, Sendable {
    private var status: UInt16

    /// More results follow. DogTags never asks for more than one.
    var hasMore: Bool { status & 0x0008 != 0 }

    /// An OK packet, with either of its first bytes.
    init(ok payload: [UInt8]) throws(MySQLProtocolError) {
        var reader = MySQLReader(payload, offset: 1)
        _ = try reader.length()
        _ = try reader.length()
        status = UInt16(try reader.integer(2))
    }

    /// The packet that ends rows for a server that has no OK there.
    init(eof payload: [UInt8]) throws(MySQLProtocolError) {
        var reader = MySQLReader(payload, offset: 1)
        try reader.skip(min(2, reader.remaining))
        status = reader.isAtEnd ? 0 : UInt16(try reader.integer(2))
    }
}

/// An error a server sent.
struct MySQLRefusal: Error, Hashable, Sendable {
    var code: Int
    var message: String

    init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    init(_ payload: [UInt8]) throws(MySQLProtocolError) {
        var reader = MySQLReader(payload, offset: 1)
        code = Int(try reader.integer(2))
        // "#42S02", which errors before the sign-in don't have.
        var rest = reader.rest()
        if rest.first == UInt8(ascii: "#"), rest.count >= 6 { rest.removeFirst(6) }
        message = String(decoding: rest.prefix(2_000), as: UTF8.self)
    }
}

/// A result's column, as the server describes it.
struct MySQLColumn: Hashable, Sendable {
    /// The types as they go over the wire. A text column's is often "blob": its character set says which it is.
    enum WireType: UInt8, Sendable {
        case decimal = 0, tiny, short, long, float, double, null, timestamp, longLong, int24, date, time, dateTime, year, newDate, varchar, bit
        case vector = 242
        case json = 245, newDecimal, enumeration, set, tinyBlob, mediumBlob, longBlob, blob, varString, string, geometry
    }

    let name: String
    /// Its collation's number. 63 is for bytes that aren't text, and for numbers and dates.
    let characterSet: UInt16
    /// The most bytes its values take: 1 for `tinyint(1)`, which is how a yes or no is kept.
    let length: UInt32
    let type: WireType
    let flags: UInt16
    /// MariaDB's name for a type of its own ("uuid", "inet6").
    let typeName: String?
    let kind: Kind

    static let binary: UInt16 = 63

    init(name: String, type: WireType, characterSet: UInt16 = 45, length: UInt32 = 0, flags: UInt16 = 0, typeName: String? = nil) {
        self.name = name
        self.type = type
        self.characterSet = characterSet
        self.length = length
        self.flags = flags
        self.typeName = typeName
        kind = Self.kind(type, characterSet: characterSet, length: length, isZeroFilled: flags & 0x40 != 0, typeName: typeName)
    }

    init(_ payload: [UInt8], capabilities: MySQLCapabilities) throws(MySQLProtocolError) {
        var reader = MySQLReader(payload)
        // "def", the database, and the table by both its names.
        for _ in 0..<4 { _ = try reader.passString() }
        let name = try reader.text() ?? ""
        _ = try reader.passString()
        var typeName: String?
        if capabilities.contains(.typeNames) {
            var extra = MySQLReader(try reader.string() ?? [])
            while !extra.isAtEnd {
                let what = try extra.byte(), value = try extra.text()
                if what == 0 { typeName = value }
            }
        }
        guard try reader.length() ?? 0 >= 10 else { throw MySQLProtocolError("a column's description is too short") }
        let characterSet = UInt16(try reader.integer(2)), length = UInt32(try reader.integer(4))
        // One that isn't known here is left out, as shapes on a map are.
        let type = WireType(rawValue: try reader.byte()) ?? .geometry
        self.init(name: name, type: type, characterSet: characterSet, length: length, flags: UInt16(try reader.integer(2)), typeName: typeName)
    }

    var isUnsigned: Bool { flags & 0x20 != 0 }
    /// Numbers are shown with zeros in front, up to the column's length: "00042".
    var isZeroFilled: Bool { flags & 0x40 != 0 }
}
