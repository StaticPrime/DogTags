import Foundation

/// The first packet, which the server sends: what it is, what it can do, and the random bytes a sign-in mixes with the password.
struct MySQLGreeting: Hashable, Sendable {
    /// "8.4.7", or "5.5.5-11.4.2-MariaDB".
    var version: String
    /// The number the server knows the connection by, unless something in between numbers them its own way.
    var connection: UInt32
    var scramble: [UInt8]
    var capabilities: MySQLCapabilities
    /// The way of signing in the server tries first.
    var plugin: String

    init(version: String, connection: UInt32 = 1, scramble: [UInt8], capabilities: MySQLCapabilities, plugin: String) {
        self.version = version
        self.connection = connection
        self.scramble = scramble
        self.capabilities = capabilities
        self.plugin = plugin
    }

    /// Throws the server's refusal when it sent one instead.
    init(_ payload: [UInt8]) throws {
        if payload.first == 0xFF { throw try MySQLRefusal(payload) }
        guard payload.first == 10 else { throw MySQLProtocolError("the greeting isn't MySQL's") }
        var reader = MySQLReader(payload, offset: 1)
        version = String(decoding: reader.terminated().prefix(200), as: UTF8.self)
        connection = UInt32(try reader.integer(4))
        scramble = try reader.take(8)
        try reader.skip(1)
        var able = try reader.integer(2)
        // The server's own character set, and its state.
        try reader.skip(3)
        able |= try reader.integer(2) << 16
        let scrambleLength = Int(try reader.byte())
        try reader.skip(6)
        let more = try reader.integer(4)
        if able & MySQLCapabilities.isMySQL.rawValue == 0 { able |= more << 32 }
        capabilities = MySQLCapabilities(rawValue: able)
        guard capabilities.isSuperset(of: [.protocol41, .secureConnection, .pluginSignIn]) else {
            throw MySQLProtocolError("the server is too old to sign in to")
        }
        scramble += try reader.take(min(max(13, scrambleLength - 8), reader.remaining))
        if scramble.last == 0 { scramble.removeLast() }
        plugin = String(decoding: reader.terminated(), as: UTF8.self)
    }

    /// utf8mb4_general_ci, which every server since 5.5 knows. What's sent and what comes back is UTF-8.
    static let collation: UInt8 = 45

    /// Asks for TLS, before anything about the person is sent: the beginning of the answer, and no more.
    static func askForTLS(_ capabilities: MySQLCapabilities) -> [UInt8] { answerHead(capabilities) }

    /// The answer to the greeting: who's signing in, to which database, and the first proof of the password.
    static func answer(_ capabilities: MySQLCapabilities, user: String, proof: [UInt8], database: String, plugin: String) -> [UInt8] {
        var writer = MySQLWriter()
        writer.add(answerHead(capabilities))
        writer.addTerminated(user)
        if capabilities.contains(.longSignInAnswers) {
            writer.addString(proof)
        } else {
            // Longer proofs than this are only sent when they're asked for.
            writer.add([UInt8(min(proof.count, 255))] + proof.prefix(255))
        }
        if capabilities.contains(.connectWithDatabase) { writer.addTerminated(database) }
        writer.addTerminated(plugin)
        if capabilities.contains(.attributes) {
            // What the server's administrator sees in its list of connections.
            var pairs = MySQLWriter()
            for text in ["program_name", "DogTags"] { pairs.addString(Array(text.utf8)) }
            writer.addString(pairs.bytes)
        }
        return writer.bytes
    }

    private static func answerHead(_ capabilities: MySQLCapabilities) -> [UInt8] {
        var writer = MySQLWriter()
        writer.add(capabilities.rawValue, bytes: 4)
        writer.add(UInt64(MySQLPackets.longest), bytes: 4)
        writer.add([collation])
        writer.add([UInt8](repeating: 0, count: 19))
        // MariaDB's own capabilities; zeros otherwise.
        writer.add(capabilities.rawValue >> 32, bytes: 4)
        return writer.bytes
    }
}

/// A server's version, to refuse one that's older than what DogTags has been made for.
struct MySQLVersion: Hashable, Sendable {
    var isMariaDB: Bool
    var major: Int, minor: Int

    /// Nil when the text doesn't begin with one.
    init?(_ text: String) {
        isMariaDB = text.localizedCaseInsensitiveContains("mariadb")
        // MariaDB says it's MySQL 5.5.5 first, for clients that would refuse a version from 10.
        let text = isMariaDB && text.hasPrefix("5.5.5-") ? text.dropFirst(6) : text[...]
        let numbers = text.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }.split(separator: ".").compactMap { Int($0) }
        guard numbers.count >= 2 else { return nil }
        (major, minor) = (numbers[0], numbers[1])
    }

    var isOldEnoughToRefuse: Bool { (major, minor) < (isMariaDB ? (10, 5) : (5, 7)) }

    var refusal: DatabaseError {
        .unsupported("The server is \(isMariaDB ? "MariaDB" : "MySQL") \(major).\(minor). DogTags reads MySQL 5.7 and later, and MariaDB 10.5 and later.")
    }
}
