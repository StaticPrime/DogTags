import Foundation

/// What a query gives: its columns, then its rows one after another as they come.
struct MySQLResult {
    let columns: [MySQLColumn]
    /// Its values come as bytes rather than as text.
    let isBinary: Bool
    fileprivate let line: MySQLLine
    private(set) var isOver = false

    fileprivate init(columns: [MySQLColumn], isBinary: Bool, line: MySQLLine) {
        self.columns = columns
        self.isBinary = isBinary
        self.line = line
    }

    /// The next row; nil after the last. Throws the server's refusal when it stops partway.
    mutating func next() async throws -> [UInt8]? {
        guard !isOver else { return nil }
        let packet = try await line.next()
        if packet.isError {
            isOver = true
            throw try MySQLRefusal(packet.payload)
        }
        guard packet.endsRows else { return packet.payload }
        isOver = true
        try line.end(packet)
        return nil
    }

    func texts(_ row: [UInt8]) throws -> [String?] {
        isBinary ? try MySQLRow.texts(binary: row, columns) : try MySQLRow.texts(row, columns)
    }
}

/// A query a server has taken in and not begun yet, with the columns it'll give.
struct MySQLPrepared: Sendable {
    var id: UInt32
    var columns: [MySQLColumn]
    /// Values it's waiting to be given: a "?" in what was typed.
    var blanks: Int
}

extension MySQLLine {
    /// The most columns a result can have. Far more than an import takes.
    private static let mostColumns = 4096
    /// The most that all the columns' descriptions take together, or all the rows of a query of DogTags' own. Without a limit, a server that
    /// means harm could fill this Mac's memory.
    private static let mostBytes = 64 << 20

    private var endsWithoutEOF: Bool { stream.capabilities.contains(.noEOF) }

    /// Runs something that gives no rows.
    func run(_ sql: String) async throws {
        try await ask(.query, Array(sql.utf8))
        let packet = try await next()
        if packet.isError { throw try MySQLRefusal(packet.payload) }
        guard packet.first == 0, try !MySQLDone(ok: packet.payload).hasMore else { throw MySQLProtocolError("an answer makes no sense") }
    }

    /// Begins a query whose values come as text.
    func query(_ sql: String) async throws -> MySQLResult {
        try await ask(.query, Array(sql.utf8))
        return try await result(isBinary: false)
    }

    /// The rows of a small query of DogTags' own.
    func rows(_ sql: String, atMost most: Int) async throws -> [[String?]] {
        var result = try await query(sql), rows: [[String?]] = [], size = 0
        while let row = try await result.next() {
            size += row.count
            guard rows.count < most, size <= Self.mostBytes else { throw DatabaseError.tooLarge }
            rows.append(try result.texts(row))
        }
        return rows
    }

    /// Has the server take a query in, without running it.
    func prepare(_ sql: String) async throws -> MySQLPrepared {
        try await ask(.prepare, Array(sql.utf8))
        let packet = try await next()
        if packet.isError { throw try MySQLRefusal(packet.payload) }
        var reader = MySQLReader(packet.payload)
        guard try reader.byte() == 0 else { throw MySQLProtocolError("an answer makes no sense") }
        let id = UInt32(try reader.integer(4)), columnCount = Int(try reader.integer(2)), blanks = Int(try reader.integer(2))
        if blanks > 0 { _ = try await columns(blanks) }
        return MySQLPrepared(id: id, columns: columnCount > 0 ? try await columns(columnCount) : [], blanks: blanks)
    }

    /// Runs a query the server has taken in. Its values come as bytes, so no FLOAT is rounded on the way.
    func execute(_ prepared: MySQLPrepared) async throws -> MySQLResult {
        var body = MySQLWriter()
        body.add(UInt64(prepared.id), bytes: 4)
        body.add([0, 1, 0, 0, 0])
        try await ask(.execute, body.bytes)
        return try await result(isBinary: true)
    }

    /// Has the server forget a query. It doesn't answer.
    func forget(_ prepared: MySQLPrepared) async throws {
        var body = MySQLWriter()
        body.add(UInt64(prepared.id), bytes: 4)
        try await ask(.closeStatement, body.bytes)
    }

    private func result(isBinary: Bool) async throws -> MySQLResult {
        let packet = try await next()
        switch packet.first {
        case 0xFF: throw try MySQLRefusal(packet.payload)
        // It ran and gave no rows: it put them somewhere else.
        case 0x00: throw DatabaseError.notASelect
        // The server asks for a file of this Mac's, which it's never given.
        case nil, 0xFB: throw MySQLProtocolError("the server asked for a file")
        default:
            var reader = MySQLReader(packet.payload)
            guard let count = try reader.length(), (1...UInt64(Self.mostColumns)).contains(count), reader.isAtEnd else {
                throw MySQLProtocolError("a result has no sensible number of columns")
            }
            return MySQLResult(columns: try await columns(Int(count)), isBinary: isBinary, line: self)
        }
    }

    private func columns(_ count: Int) async throws -> [MySQLColumn] {
        var columns: [MySQLColumn] = [], size = 0
        for _ in 0..<count {
            let packet = try await next()
            if packet.isError { throw try MySQLRefusal(packet.payload) }
            size += packet.payload.count
            guard size <= Self.mostBytes else { throw DatabaseError.tooLarge }
            columns.append(try MySQLColumn(packet.payload, capabilities: stream.capabilities))
        }
        if !endsWithoutEOF {
            let packet = try await next()
            guard packet.endsRows else { throw MySQLProtocolError("nothing ended the columns") }
        }
        return columns
    }

    fileprivate func end(_ packet: MySQLPacket) throws {
        let done = endsWithoutEOF ? try MySQLDone(ok: packet.payload) : try MySQLDone(eof: packet.payload)
        guard !done.hasMore else { throw MySQLProtocolError("more came than was asked for") }
    }
}
