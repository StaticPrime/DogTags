import Foundation

/// What a server's answer is made of. What DogTags has no use for is `other`.
enum TDSToken: Hashable, Sendable {
    /// A result begins; without columns, it's one that has none.
    case columns([TDSColumn])
    /// A row, with a cell for every column: an empty one for those that can't be read as text.
    case row([TableCell])
    /// A row that nobody wants any more.
    case passedRow
    /// The end of a statement.
    case done(TDSDone)
    case message(TDSServerMessage)
    /// Requests go in packets of this many bytes from now on.
    case packetSize(Int)
    /// The transaction every later request belongs to; 0 when it has ended.
    case transaction(UInt64)
    /// The server wants DogTags to go elsewhere, and maybe for another database there.
    case route(host: String, port: Int, database: String?)
    /// The server let the user in, speaking this version of TDS.
    case signedIn(version: UInt32)
    /// What a Windows sign-in is asked next.
    case challenge([UInt8])
    case other
}

struct TDSDone: Hashable, Sendable {
    var status: UInt16

    /// Another result follows.
    var hasMore: Bool { status & 0x01 != 0 }
    /// The statement failed; the reason came before.
    var failed: Bool { status & 0x102 != 0 }
    /// The server has stopped, as it was asked to.
    var isStopped: Bool { status & 0x20 != 0 }
}

struct TDSServerMessage: Hashable, Sendable {
    var number: Int
    var isError: Bool
    /// How bad it is, from 0 to 25: 15 when the server couldn't make sense of what was asked.
    var severity = 16
    var text: String
}

/// Reads an answer's tokens from its packets as they arrive. Tokens go on from one packet to the next, and most don't say how long they are: one
/// that isn't all there yet is read again when there's more.
struct TDSTokenReader {
    /// The most one token may take. A row with more in it than that is more than an import takes as well.
    static let mostBytes = 64 << 20

    private var bytes: [UInt8] = []
    private var position = 0
    /// How many bytes there should be before the next token is tried again.
    private var needed = 1
    /// The answer's last packet is here.
    private(set) var isWhole = false
    private var columns: [TDSColumn] = []
    /// Rows are read past from now on.
    var passesRows = false

    mutating func add(_ packet: TDSPacket) {
        if position == bytes.count {
            bytes = packet.payload
        } else {
            bytes.removeFirst(position)
            bytes += packet.payload
        }
        position = 0
        isWhole = packet.isLast
    }

    /// The next token, or nil when another packet has to come first or there's nothing left of an answer that `isWhole`.
    mutating func next() throws -> TDSToken? {
        let count = bytes.count - position
        guard count > 0, count >= needed || isWhole else { return nil }
        var reader = TDSReader(bytes, from: position)
        do {
            let token = try token(&reader)
            position = reader.offset
            needed = 1
            return token
        } catch TDSError.short(let least) {
            guard !isWhole else { throw TDSError.nonsense }
            guard least <= Self.mostBytes, count <= Self.mostBytes else { throw DatabaseError.tooLarge }
            // A long one isn't read from its start again for every packet.
            needed = max(least, count + count / 2)
            return nil
        }
    }

    private mutating func token(_ reader: inout TDSReader) throws -> TDSToken {
        switch try reader.byte() {
        case 0x81:
            columns = try Self.columns(&reader)
            return .columns(columns)
        case 0xD1: return try row(&reader, hasBitmap: false)
        case 0xD2: return try row(&reader, hasBitmap: true)
        case 0xFD, 0xFE, 0xFF:
            let status: UInt16 = try reader.number()
            try reader.skip(10)
            return .done(TDSDone(status: status))
        case 0xAA: return .message(try Self.message(&reader, isError: true))
        case 0xAB: return .message(try Self.message(&reader, isError: false))
        case 0xE3: return try Self.change(&reader)
        case 0xAD:
            var body = TDSReader(Array(try reader.slice(try reader.length16())))
            return .signedIn(version: try Self.whole { () throws(TDSError) in
                try body.skip(1)
                return try body.bigEndian()
            })
        case 0xED: return .challenge(Array(try reader.slice(try reader.length16())))
        case 0xAE:
            while try reader.byte() != 0xFF { try reader.skip(try reader.length32()) }
            return .other
        case 0x79:
            try reader.skip(4)
            return .other
        case 0xAC:
            // A value a procedure gives back.
            try reader.skip(2)
            _ = try reader.shortText()
            try reader.skip(7)
            try Self.pass(TDSType(&reader), &reader)
            return .other
        case 0xE4, 0xEE:
            try reader.skip(try reader.length32())
            return .other
        case 0xA4, 0xA5, 0xA9:
            try reader.skip(try reader.length16())
            return .other
        default: throw TDSError.nonsense
        }
    }

    /// Reads from a token that's all there: when it ends too soon, no more of it is coming.
    private static func whole<Value>(_ read: () throws(TDSError) -> Value) throws(TDSError) -> Value {
        do { return try read() } catch { throw .nonsense }
    }

    // MARK: Columns and rows

    private static func columns(_ reader: inout TDSReader) throws(TDSError) -> [TDSColumn] {
        let count = try reader.length16()
        guard count != 0xFFFF else { return [] }
        var columns: [TDSColumn] = []
        for _ in 0..<count {
            try reader.skip(6)
            let type = try TDSType(&reader)
            if type.layout == .pointer {
                // The table it's in.
                for _ in 0..<(try reader.byte()) { _ = try reader.longText() }
            }
            columns.append(TDSColumn(name: try reader.shortText(), type: type))
        }
        return columns
    }

    private func row(_ reader: inout TDSReader, hasBitmap: Bool) throws(TDSError) -> TDSToken {
        guard !columns.isEmpty else { throw .nonsense }
        let empty = hasBitmap ? try reader.slice((columns.count + 7) / 8) : []
        var cells: [TableCell] = []
        if !passesRows { cells.reserveCapacity(columns.count) }
        for (index, column) in columns.enumerated() {
            if hasBitmap, empty[empty.startIndex + index / 8] & 1 << (index % 8) != 0 {
                if !passesRows { cells.append(.empty) }
            } else if passesRows || !column.type.isText {
                try Self.pass(column.type, &reader)
                if !passesRows { cells.append(.empty) }
            } else {
                cells.append(try Self.value(column.type, &reader).map { value throws(TDSError) in try TDSValues.cell(value, column.type) } ?? .empty)
            }
        }
        return passesRows ? .passedRow : .row(cells)
    }

    /// A value's bytes, nil when there's none.
    private static func value(_ type: TDSType, _ reader: inout TDSReader) throws(TDSError) -> ArraySlice<UInt8>? {
        guard type.layout == .pieces else { return try length(type, &reader).map { length throws(TDSError) in try reader.slice(length) } }
        guard try reader.number(UInt64.self) != .max else { return nil }
        // Most come in one piece, which isn't copied. Others are added to in place, since there may be millions.
        var first: ArraySlice<UInt8> = [], joined: [UInt8] = []
        while true {
            let length = try reader.length32()
            guard length > 0 else { return joined.isEmpty ? first : joined[...] }
            let piece = try reader.slice(length)
            if first.isEmpty { first = piece } else {
                if joined.isEmpty { joined += first }
                joined += piece
            }
        }
    }

    /// Reads past a value.
    private static func pass(_ type: TDSType, _ reader: inout TDSReader) throws(TDSError) {
        guard type.layout == .pieces else { return try reader.skip(try length(type, &reader) ?? 0) }
        guard try reader.number(UInt64.self) != .max else { return }
        while true {
            let length = try reader.length32()
            guard length > 0 else { return }
            try reader.skip(length)
        }
    }

    /// How long a value is that comes in one piece, nil when there's none.
    private static func length(_ type: TDSType, _ reader: inout TDSReader) throws(TDSError) -> Int? {
        let length: Int
        switch type.layout {
        case let .fixed(size): return size
        case .byte: length = Int(try reader.byte())
        case .short:
            length = try reader.length16()
            return length == 0xFFFF ? nil : length
        case .pointer:
            let pointer = Int(try reader.byte())
            guard pointer > 0 else { return nil }
            try reader.skip(pointer + 8)
            return try reader.length32()
        case .variant: length = try reader.length32()
        case .pieces: throw .nonsense
        }
        return length == 0 ? nil : length
    }

    // MARK: Messages and changes

    private static func message(_ reader: inout TDSReader, isError: Bool) throws(TDSError) -> TDSServerMessage {
        var body = TDSReader(Array(try reader.slice(try reader.length16())))
        return try whole { () throws(TDSError) in
            let number = Int(try body.number(Int32.self))
            try body.skip(1)
            return TDSServerMessage(number: number, isError: isError, severity: Int(try body.byte()), text: try body.longText())
        }
    }

    private static func change(_ reader: inout TDSReader) throws(TDSError) -> TDSToken {
        let length = try reader.length16()
        var body = TDSReader(Array(try reader.slice(length)))
        return try whole { () throws(TDSError) in
            switch try body.byte() {
            case 4:
                guard let size = Int(try body.shortText()), TDSPackets.sizes.contains(size) else { throw .nonsense }
                return .packetSize(size)
            case 8:
                guard try body.byte() == 8 else { throw .nonsense }
                return .transaction(try body.number())
            case 9, 10, 17: return .transaction(0)
            case let kind where kind == 20 || kind == 21:
                try body.skip(2)
                // 0 stands for TCP.
                guard try body.byte() == 0 else { throw .nonsense }
                let port = try body.length16(), host = try body.longText()
                guard port > 0, !host.isEmpty else { throw .nonsense }
                return .route(host: host, port: port, database: kind == 21 ? try body.longText() : nil)
            default: return .other
            }
        }
    }
}
