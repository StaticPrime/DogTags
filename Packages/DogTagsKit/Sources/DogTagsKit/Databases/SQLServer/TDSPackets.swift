import Foundation

// SQL Server's protocol, TDS, carries every message in packets: a header of 8 bytes and a payload. Whole numbers are little-endian, but for the
// header's length, PRELOGIN's offsets and the version in LOGINACK. Text is UTF-16LE, and its lengths count UTF-16 units.

/// Why something a server sent can't be read. The person only hears that the connection was lost.
enum TDSError: Error, Hashable {
    /// It ends too soon: there have to be at least this many bytes from where reading began.
    case short(Int)
    /// It makes no sense.
    case nonsense
}

/// The kinds of message, by the first byte of each packet.
enum TDSMessage: UInt8, Sendable {
    case batch = 0x01
    /// Everything a server says.
    case answer = 0x04
    /// Asks the server to stop what it's doing.
    case attention = 0x06
    case login = 0x10
    case windowsSignIn = 0x11
    /// The first message there is, and the TLS handshake that travels in the same kind of packet.
    case prelogin = 0x12
}

struct TDSPacket: Hashable, Sendable {
    var type: UInt8
    /// The last one of its message.
    var isLast: Bool
    var payload: [UInt8]
}

enum TDSPackets {
    static let headerSize = 8
    /// How long packets are until the server has agreed to something else.
    static let firstSize = 4096
    /// What's asked for: a packet then fits in one TLS record.
    static let askedSize = 8000
    /// The sizes a server may agree to.
    static let sizes = 512...32_767
    static let attention = split([], as: .attention, size: firstSize)

    /// The packets that carry `payload` as one message, all of them `size` bytes long but the last.
    static func split(_ payload: [UInt8], as type: TDSMessage, size: Int) -> [[UInt8]] {
        let room = max(size, sizes.lowerBound) - headerSize
        var packets: [[UInt8]] = []
        var start = 0
        repeat {
            let end = min(start + room, payload.count), length = headerSize + end - start
            let header = [type.rawValue, end == payload.count ? 1 : 0, UInt8(length >> 8), UInt8(length & 0xFF), 0, 0,
                          UInt8(truncatingIfNeeded: packets.count + 1), 0]
            packets.append(header + payload[start..<end])
            start = end
        } while start < payload.count
        return packets
    }
}

/// Cuts the bytes a server sends into packets.
struct TDSPacketSplitter: Sendable {
    private var bytes: [UInt8] = []
    private var start = 0

    mutating func add(_ more: [UInt8]) {
        if start == bytes.count {
            bytes = more
            start = 0
        } else {
            if start > 1 << 16 {
                bytes.removeFirst(start)
                start = 0
            }
            bytes += more
        }
    }

    /// The next whole packet; nil when more has to come first.
    mutating func next() throws(TDSError) -> TDSPacket? {
        guard bytes.count - start >= TDSPackets.headerSize else { return nil }
        let length = Int(bytes[start + 2]) << 8 | Int(bytes[start + 3])
        // Something else altogether isn't waited for.
        guard length >= TDSPackets.headerSize, TDSMessage(rawValue: bytes[start]) != nil else { throw .nonsense }
        guard bytes.count - start >= length else { return nil }
        defer { start += length }
        return TDSPacket(type: bytes[start], isLast: bytes[start + 1] & 1 != 0, payload: Array(bytes[(start + TDSPackets.headerSize)..<(start + length)]))
    }
}

// MARK: Writing

struct TDSWriter: Sendable {
    private(set) var bytes: [UInt8] = []

    mutating func byte(_ value: UInt8) { bytes.append(value) }
    mutating func raw(_ more: some Sequence<UInt8>) { bytes.append(contentsOf: more) }

    mutating func number<Number: FixedWidthInteger>(_ value: Number) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func bigEndian<Number: FixedWidthInteger>(_ value: Number) {
        withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
    }

    /// Text without its length.
    mutating func text(_ text: String) { bytes += TDSText.utf16(text) }

    /// Text after its length in one byte, cut at 255 units.
    mutating func shortText(_ text: String) {
        let units = Array(text.utf16.prefix(255))
        byte(UInt8(units.count))
        for unit in units { number(unit) }
    }

    /// Text after its length in two bytes.
    mutating func longText(_ text: String) {
        let units = Array(text.utf16.prefix(Int(UInt16.max)))
        number(UInt16(units.count))
        for unit in units { number(unit) }
    }
}

// MARK: Reading

/// Reads what a server sent, from memory. Nothing in it is believed: what lies outside is an error, never a trap.
struct TDSReader {
    let bytes: [UInt8]
    private let start: Int
    private(set) var offset: Int

    init(_ bytes: [UInt8], from start: Int = 0) {
        self.bytes = bytes
        self.start = start
        offset = start
    }

    var remaining: Int { bytes.count - offset }

    /// The next `count` bytes, where they are.
    mutating func slice(_ count: Int) throws(TDSError) -> ArraySlice<UInt8> {
        guard count >= 0 else { throw .nonsense }
        guard remaining >= count else { throw .short(offset - start + count) }
        defer { offset += count }
        return bytes[offset..<(offset + count)]
    }

    mutating func skip(_ count: Int) throws(TDSError) { _ = try slice(count) }

    mutating func byte() throws(TDSError) -> UInt8 {
        guard remaining >= 1 else { throw .short(offset - start + 1) }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func number<Number: FixedWidthInteger>(_ type: Number.Type = Number.self) throws(TDSError) -> Number {
        let value = try slice(MemoryLayout<Number>.size)
        return value.reversed().reduce(0) { $0 << 8 | Number(truncatingIfNeeded: $1) }
    }

    mutating func bigEndian<Number: FixedWidthInteger>(_ type: Number.Type = Number.self) throws(TDSError) -> Number {
        try number(type).byteSwapped
    }

    /// A length of two or of four bytes.
    mutating func length16() throws(TDSError) -> Int { Int(try number(UInt16.self)) }
    mutating func length32() throws(TDSError) -> Int { Int(try number(UInt32.self)) }

    /// Text after its length in one byte, or in two.
    mutating func shortText() throws(TDSError) -> String { TDSText.utf16(try slice(Int(try byte()) * 2)) }
    mutating func longText() throws(TDSError) -> String { TDSText.utf16(try slice(try length16() * 2)) }
}
