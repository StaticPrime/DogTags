import Foundation

/// What a client and a server agree they can do, as the greeting and its answer say it.
struct MySQLCapabilities: OptionSet, Hashable, Sendable {
    let rawValue: UInt64

    /// Clear in MariaDB's greeting, which then has capabilities of its own past the first 32 bits.
    static let isMySQL = Self(rawValue: 1 << 0)
    static let longFlag = Self(rawValue: 1 << 2)
    static let connectWithDatabase = Self(rawValue: 1 << 3)
    static let localFiles = Self(rawValue: 1 << 7)
    static let protocol41 = Self(rawValue: 1 << 9)
    static let tls = Self(rawValue: 1 << 11)
    static let transactions = Self(rawValue: 1 << 13)
    static let secureConnection = Self(rawValue: 1 << 15)
    static let multiStatements = Self(rawValue: 1 << 16)
    static let multiResults = Self(rawValue: 1 << 17)
    static let pluginSignIn = Self(rawValue: 1 << 19)
    static let attributes = Self(rawValue: 1 << 20)
    static let longSignInAnswers = Self(rawValue: 1 << 21)
    /// Rows end with an OK packet, and nothing comes between the columns and the rows.
    static let noEOF = Self(rawValue: 1 << 24)
    /// MariaDB's: columns say which of its own types they have ("uuid", "inet6").
    static let typeNames = Self(rawValue: 1 << 35)

    /// All DogTags asks for. Never `multiStatements` (one statement at a time is all a server is sent), and never `localFiles`: a server that
    /// may ask for files can ask for any.
    static let wanted: Self = [.isMySQL, .longFlag, .connectWithDatabase, .protocol41, .transactions, .secureConnection, .pluginSignIn, .attributes,
                               .longSignInAnswers, .noEOF, .typeNames]
}

/// Bytes that aren't what the protocol has there. It's told as a lost connection; the reason is for tests.
struct MySQLProtocolError: Error, Hashable, Sendable {
    var reason: String

    init(_ reason: String) { self.reason = reason }
}

// MARK: Reading and writing

/// Reads a packet's fields in order, and throws where it ends too early.
struct MySQLReader {
    let bytes: [UInt8]
    private(set) var offset: Int

    init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = min(offset, bytes.count)
    }

    var remaining: Int { bytes.count - offset }
    var isAtEnd: Bool { remaining == 0 }

    private func need(_ count: Int) throws(MySQLProtocolError) {
        guard count >= 0, count <= remaining else { throw MySQLProtocolError("a packet ended early") }
    }

    mutating func skip(_ count: Int) throws(MySQLProtocolError) {
        try need(count)
        offset += count
    }

    mutating func byte() throws(MySQLProtocolError) -> UInt8 {
        try need(1)
        defer { offset += 1 }
        return bytes[offset]
    }

    /// A number of `count` bytes, the lowest first.
    mutating func integer(_ count: Int) throws(MySQLProtocolError) -> UInt64 {
        try need(count)
        var value: UInt64 = 0
        for index in 0..<count { value |= UInt64(bytes[offset + index]) << (8 * UInt64(index)) }
        offset += count
        return value
    }

    /// A number that says how long it is itself; nil for the mark rows have for nothing.
    mutating func length() throws(MySQLProtocolError) -> UInt64? {
        switch try byte() {
        case 0xFB: nil
        case 0xFC: try integer(2)
        case 0xFD: try integer(3)
        case 0xFE: try integer(8)
        case 0xFF: throw MySQLProtocolError("a length begins with 0xFF")
        case let short: UInt64(short)
        }
    }

    /// How long the string is that follows, after its length; nil for nothing.
    private mutating func stringLength() throws(MySQLProtocolError) -> Int? {
        guard let length = try length() else { return nil }
        guard length <= UInt64(remaining) else { throw MySQLProtocolError("a packet ended inside a string") }
        return Int(length)
    }

    mutating func string() throws(MySQLProtocolError) -> [UInt8]? {
        guard let count = try stringLength() else { return nil }
        return try take(count)
    }

    /// The string that follows, as text. Bytes that aren't UTF-8 become "�".
    mutating func text() throws(MySQLProtocolError) -> String? {
        guard let count = try stringLength() else { return nil }
        defer { offset += count }
        return String(decoding: bytes[offset..<offset + count], as: UTF8.self)
    }

    /// Passes a string over without making anything of it; whether there was one.
    mutating func passString() throws(MySQLProtocolError) -> Bool {
        guard let count = try stringLength() else { return false }
        offset += count
        return true
    }

    mutating func take(_ count: Int) throws(MySQLProtocolError) -> [UInt8] {
        try need(count)
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }

    /// Up to the next zero byte, which is passed over, or to the end.
    mutating func terminated() -> [UInt8] {
        let end = bytes[offset...].firstIndex(of: 0) ?? bytes.count
        defer { offset = min(end + 1, bytes.count) }
        return Array(bytes[offset..<end])
    }

    mutating func rest() -> [UInt8] {
        defer { offset = bytes.count }
        return Array(bytes[offset...])
    }
}

/// Builds a packet.
struct MySQLWriter {
    private(set) var bytes: [UInt8] = []

    mutating func add(_ more: [UInt8]) { bytes += more }

    mutating func add(_ value: UInt64, bytes count: Int) {
        for index in 0..<count { bytes.append(UInt8(truncatingIfNeeded: value >> (8 * UInt64(index)))) }
    }

    mutating func addString(_ string: [UInt8]) {
        switch string.count {
        case 0..<0xFB: bytes.append(UInt8(string.count))
        case 0xFB..<0x1_0000:
            bytes.append(0xFC)
            add(UInt64(string.count), bytes: 2)
        case 0x1_0000..<0x100_0000:
            bytes.append(0xFD)
            add(UInt64(string.count), bytes: 3)
        default:
            bytes.append(0xFE)
            add(UInt64(string.count), bytes: 8)
        }
        bytes += string
    }

    /// Text with a zero byte after it. One inside it would end it early, so text that has one is cut there.
    mutating func addTerminated(_ text: String) {
        bytes += text.utf8.prefix { $0 != 0 }
        bytes.append(0)
    }
}

// MARK: Packets

/// One packet, put together again when it came in pieces of 16 MB.
struct MySQLPacket: Hashable, Sendable {
    /// The number of its last piece. The next packet either side sends has the one after.
    var number: UInt8
    var payload: [UInt8]

    /// A payload longer than this goes on in the next piece, and one of exactly this length has an empty piece after it.
    static let fullPiece = 0xFF_FFFF

    var first: UInt8? { payload.first }
    var isError: Bool { first == 0xFF }
    /// What ends a result's rows. A row that begins with this byte has a cell of 16 MB or more.
    var endsRows: Bool { first == 0xFE && payload.count < Self.fullPiece }
    var firstNumber: UInt8 { number &- UInt8(truncatingIfNeeded: payload.count / Self.fullPiece) }

    /// A payload as it goes over the wire, numbered from `number`, and the number after its last piece.
    static func framed(_ payload: [UInt8], from number: UInt8) -> (bytes: [UInt8], next: UInt8) {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(payload.count + 4 * (payload.count / fullPiece + 1))
        var number = number, offset = 0
        while true {
            let count = min(payload.count - offset, fullPiece)
            bytes += [UInt8(count & 0xFF), UInt8(count >> 8 & 0xFF), UInt8(count >> 16 & 0xFF), number]
            bytes += payload[offset..<offset + count]
            number &+= 1
            offset += count
            if count < fullPiece { return (bytes, number) }
        }
    }
}

/// Collects what's received and hands out whole packets. One that's too long is refused as soon as it says how long it is.
struct MySQLPackets: Sendable {
    /// The longest packet taken: a row, with whatever pictures a query has in it.
    static let longest = 128 << 20
    /// While signing in, from a server that hasn't shown who it is yet.
    static let longestSigningIn = 1 << 20

    var limit: Int
    private var received: [UInt8] = []
    private var head = 0
    /// The pieces so far of a packet that isn't whole yet, and the last one's number.
    private var pieces: [UInt8]?
    private var lastPiece: UInt8 = 0

    init(limit: Int = Self.longest) { self.limit = limit }

    mutating func add(_ bytes: [UInt8]) {
        if head > 0, head >= received.count / 2 {
            received.removeFirst(head)
            head = 0
        }
        received += bytes
    }

    /// The next whole packet; nil until more has come. `DatabaseError.tooLarge` for one past the limit.
    mutating func next() throws -> MySQLPacket? {
        while received.count - head >= 4 {
            let count = Int(received[head]) | Int(received[head + 1]) << 8 | Int(received[head + 2]) << 16, number = received[head + 3]
            guard (pieces?.count ?? 0) + count <= limit else { throw DatabaseError.tooLarge }
            guard received.count - head >= 4 + count else { return nil }
            guard pieces == nil || number == lastPiece &+ 1 else { throw MySQLProtocolError("a long packet's pieces came out of order") }
            // Taken out, so the pieces before this one aren't copied to add it to them.
            var payload = pieces ?? []
            pieces = nil
            payload += received[head + 4..<head + 4 + count]
            head += 4 + count
            if head == received.count {
                received.removeAll(keepingCapacity: received.capacity <= 1 << 20)
                head = 0
            }
            guard count == MySQLPacket.fullPiece else { return MySQLPacket(number: number, payload: payload) }
            pieces = payload
            lastPiece = number
        }
        return nil
    }
}
