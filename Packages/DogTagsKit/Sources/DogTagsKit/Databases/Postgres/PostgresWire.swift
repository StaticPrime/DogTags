import Foundation

// PostgreSQL's protocol, version 3.0. Every message but the first ones is a letter, four bytes with its length (themselves counted, the letter
// not), and what it says. Text ends with a zero byte.

/// Why what a server sent couldn't be read.
struct PostgresGarble: Error {}

/// Puts together a message to a server.
struct PostgresWriter {
    private var bytes: [UInt8]
    private let start: Int

    /// Nil for the first messages, which have no letter.
    init(_ letter: Character?) {
        bytes = letter?.asciiValue.map { [$0] } ?? []
        start = bytes.count
        bytes += [0, 0, 0, 0]
    }

    mutating func number(_ value: Int32) { withUnsafeBytes(of: value.bigEndian) { bytes += $0 } }
    mutating func short(_ value: Int16) { withUnsafeBytes(of: value.bigEndian) { bytes += $0 } }

    mutating func text(_ text: String) {
        bytes += text.utf8
        bytes.append(0)
    }

    mutating func raw(_ data: some Sequence<UInt8>) { bytes += data }

    /// The message, its length filled in.
    var message: [UInt8] {
        var message = bytes
        withUnsafeBytes(of: UInt32(clamping: message.count - start).bigEndian) { message.replaceSubrange(start..<(start + 4), with: $0) }
        return message
    }
}

/// The messages DogTags sends.
enum PostgresRequest {
    /// Asks whether the server encrypts, which it answers with one letter.
    static var encryption: [UInt8] {
        var writer = PostgresWriter(nil)
        writer.number(80_877_103)
        return writer.message
    }

    /// Asks it to stop what another connection has it doing. It's sent alone, on a connection of its own.
    static func stop(_ key: PostgresKey) -> [UInt8] {
        var writer = PostgresWriter(nil)
        writer.number(80_877_102)
        writer.number(key.process)
        writer.raw(key.secret)
        return writer.message
    }

    static func start(_ settings: [(String, String)]) -> [UInt8] {
        var writer = PostgresWriter(nil)
        writer.number(196_608)
        for (name, value) in settings {
            writer.text(name)
            writer.text(value)
        }
        writer.raw([0])
        return writer.message
    }

    static func password(_ text: String) -> [UInt8] {
        var writer = PostgresWriter("p")
        writer.text(text)
        return writer.message
    }

    /// The first step of a sign-in in several.
    static func signIn(with way: String, _ words: String) -> [UInt8] {
        var writer = PostgresWriter("p")
        writer.text(way)
        writer.number(Int32(clamping: words.utf8.count))
        writer.raw(words.utf8)
        return writer.message
    }

    static func signIn(_ words: String) -> [UInt8] {
        var writer = PostgresWriter("p")
        writer.raw(words.utf8)
        return writer.message
    }

    /// Statements whose rows, if any, come as text. Only for DogTags' own: a server runs all that's in one.
    static func run(_ statements: String) -> [UInt8] {
        var writer = PostgresWriter("Q")
        writer.text(statements)
        return writer.message
    }

    /// Has a query looked at, one statement at most, and asks what columns it gives.
    static func describe(_ query: String) -> [UInt8] {
        var parse = PostgresWriter("P")
        parse.text("")
        parse.text(query)
        parse.short(0)
        var describe = PostgresWriter("D")
        describe.raw([UInt8(ascii: "S"), 0])
        return parse.message + describe.message + sync
    }

    /// Runs a query, one statement at most, and asks for its columns and up to `mostRows` rows, all as text.
    static func rows(of query: String, mostRows: Int) -> [UInt8] {
        var parse = PostgresWriter("P")
        parse.text("")
        parse.text(query)
        parse.short(0)
        var bind = PostgresWriter("B")
        bind.raw([0, 0])
        for _ in 0..<3 { bind.short(0) }
        var describe = PostgresWriter("D")
        describe.raw([UInt8(ascii: "P"), 0])
        var execute = PostgresWriter("E")
        execute.text("")
        // 0 would be all of them.
        execute.number(Int32(clamping: max(mostRows, 1)))
        return parse.message + bind.message + describe.message + execute.message + sync
    }

    static let sync = PostgresWriter("S").message
    static let goodbye = PostgresWriter("X").message
    /// Refuses to send what a COPY asks for.
    static var noCopy: [UInt8] {
        var writer = PostgresWriter("f")
        writer.text("")
        return writer.message
    }
}

/// What a connection has to show to have what it's doing stopped.
struct PostgresKey: Hashable, Sendable {
    var process: Int32
    var secret: [UInt8]
}

/// How the server wants somebody to sign in.
enum PostgresSignInRequest: Hashable, Sendable {
    /// They're in.
    case done
    case plainPassword
    case md5(salt: [UInt8])
    case steps(ways: [String])
    case nextStep(String)
    case lastStep(String)
    case other(Int32)
}

/// A column of an answer: its name, and its type by number.
struct PostgresColumn: Hashable, Sendable {
    var name: String
    var type: UInt32
    /// What's between the parentheses in "bit(1)"; -1 without any.
    var modifier: Int32
}

/// What a server says is wrong, or worth knowing.
struct PostgresNotice: Hashable, Sendable {
    /// Five letters and digits that say what kind of thing it is, the same on every server.
    var code = ""
    var message = ""
    var hint = ""
    /// It ends the connection.
    var isFatal = false
}

/// A message from a server.
enum PostgresMessage {
    case signIn(PostgresSignInRequest)
    case key(PostgresKey)
    case setting(name: String, value: String)
    case columns([PostgresColumn])
    case noColumns
    /// How many values a query leaves open, as "$1", to be sent along with it.
    case blanks(Int)
    /// A row's cells, to be read with `PostgresReader.cell()`.
    case row(PostgresReader)
    /// All the rows have come, or as many as were asked for.
    case finished
    case refusal(PostgresNotice)
    /// It's done with everything it was asked.
    case ready
    /// It waits for data to be sent.
    case wantsData
    /// Anything that needs no answer.
    case other
}

/// Takes what a server sends apart into messages.
struct PostgresInbox: Sendable {
    /// The longest message with a row: more than an import takes altogether.
    static let longestRow = TableLimits.text + (4 << 20)
    /// The longest of any other, in which there may be 1,664 columns' names.
    static let longest = 1 << 20

    private var bytes: [UInt8] = []
    private var start = 0

    /// Whether there's nothing in it.
    var isEmpty: Bool { start == bytes.count }

    mutating func add(_ more: [UInt8]) {
        if isEmpty {
            bytes = more
            start = 0
            return
        }
        if start >= bytes.count / 2 {
            bytes.removeFirst(start)
            start = 0
        }
        bytes += more
    }

    /// The next message, or nil when it hasn't all come.
    mutating func next() throws -> PostgresMessage? {
        guard bytes.count - start >= 5 else { return nil }
        let letter = bytes[start]
        var head = PostgresReader(bytes[(start + 1)..<(start + 5)])
        let length = Int(try head.number())
        guard length >= 4 else { throw PostgresGarble() }
        guard length <= (letter == UInt8(ascii: "D") ? Self.longestRow : Self.longest) else { throw letter == UInt8(ascii: "D") ? DatabaseError.tooLarge : PostgresGarble() }
        guard bytes.count - start > length else { return nil }
        let body = bytes[(start + 5)..<(start + 1 + length)]
        start += 1 + length
        return try Self.message(letter, PostgresReader(body))
    }

    private static func message(_ letter: UInt8, _ body: PostgresReader) throws -> PostgresMessage {
        var body = body
        switch letter {
        case UInt8(ascii: "D"): return .row(body)
        case UInt8(ascii: "R"): return .signIn(try signIn(&body))
        case UInt8(ascii: "K"): return .key(PostgresKey(process: try body.number(), secret: Array(body.rest)))
        case UInt8(ascii: "S"): return .setting(name: try body.text(), value: try body.text())
        case UInt8(ascii: "T"): return .columns(try columns(&body))
        case UInt8(ascii: "n"): return .noColumns
        case UInt8(ascii: "t"): return .blanks(try body.count())
        // The end of a statement, an empty one, or as many rows as were asked for.
        case UInt8(ascii: "C"), UInt8(ascii: "I"), UInt8(ascii: "s"): return .finished
        case UInt8(ascii: "E"): return .refusal(try notice(&body))
        case UInt8(ascii: "Z"): return .ready
        case UInt8(ascii: "G"), UInt8(ascii: "W"): return .wantsData
        default: return .other
        }
    }

    private static func signIn(_ body: inout PostgresReader) throws -> PostgresSignInRequest {
        switch try body.number() {
        case 0: return .done
        case 3: return .plainPassword
        case 5: return .md5(salt: Array(try body.bytes(4)))
        case 10:
            var ways: [String] = []
            while !body.rest.isEmpty {
                let way = try body.text()
                if way.isEmpty { break }
                ways.append(way)
            }
            return .steps(ways: ways)
        case 11: return .nextStep(String(decoding: body.rest, as: UTF8.self))
        case 12: return .lastStep(String(decoding: body.rest, as: UTF8.self))
        case let other: return .other(other)
        }
    }

    private static func columns(_ body: inout PostgresReader) throws -> [PostgresColumn] {
        try (0..<body.count()).map { _ in
            let name = try body.text()
            // The table it's from, and its place there.
            _ = try body.bytes(6)
            let type = UInt32(bitPattern: try body.number())
            _ = try body.bytes(2)
            let modifier = try body.number()
            _ = try body.bytes(2)
            return PostgresColumn(name: name, type: type, modifier: modifier)
        }
    }

    static func notice(_ body: inout PostgresReader) throws -> PostgresNotice {
        var notice = PostgresNotice()
        while let field = body.rest.first, field != 0 {
            _ = try body.bytes(1)
            let text = try body.text()
            switch field {
            case UInt8(ascii: "C"): notice.code = text
            case UInt8(ascii: "M"): notice.message = text
            case UInt8(ascii: "H"): notice.hint = text
            // "V" is never translated; servers older than 9.6 only have "S".
            case UInt8(ascii: "V"), UInt8(ascii: "S"): notice.isFatal = notice.isFatal || text == "FATAL" || text == "PANIC"
            default: break
            }
        }
        return notice
    }
}

/// Reads what's in a message, never past its end.
struct PostgresReader {
    private(set) var rest: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) { rest = bytes }

    mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= rest.count else { throw PostgresGarble() }
        let end = rest.startIndex + count
        defer { rest = rest[end...] }
        return rest[..<end]
    }

    mutating func number() throws -> Int32 { Int32(bitPattern: try bytes(4).reduce(0) { $0 << 8 | UInt32($1) }) }

    /// How many of something follow.
    mutating func count() throws -> Int {
        let count = Int16(bitPattern: try bytes(2).reduce(0) { $0 << 8 | UInt16($1) })
        guard count >= 0 else { throw PostgresGarble() }
        return Int(count)
    }

    mutating func text() throws -> String {
        guard let end = rest.firstIndex(of: 0) else { throw PostgresGarble() }
        defer { rest = rest[(end + 1)...] }
        return String(decoding: rest[..<end], as: UTF8.self)
    }

    /// A row's next cell; nil when there's nothing in it.
    mutating func cell() throws -> ArraySlice<UInt8>? {
        let count = try number()
        return count < 0 ? nil : try bytes(Int(count))
    }
}
