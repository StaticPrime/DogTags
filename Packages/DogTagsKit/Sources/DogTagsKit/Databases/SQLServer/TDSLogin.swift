import Foundation

/// The message that signs in.
struct TDSLogin: Hashable, Sendable {
    static let version74: UInt32 = 0x7400_0004, version80: UInt32 = 0x0800_0000

    var version = Self.version74
    var user = ""
    var password = ""
    /// The account's domain when it's one of Windows', empty for one of the server's own.
    var domain: String?
    /// The address as the person typed it.
    var server = ""
    /// Empty for the one the user starts in.
    var database = ""
    /// Asks for a copy of the database that's only read, where there is one.
    var isReadOnly = true

    /// A user name with a backslash is a Windows account's: the domain comes before it, and "." stands for the server itself.
    init(user: String, password: String) {
        self.password = password
        // A character that joins the backslash would hide it.
        let scalars = user.unicodeScalars
        guard let slash = scalars.firstIndex(of: "\\") else {
            self.user = user
            return
        }
        let domain = String(scalars[..<slash])
        self.user = String(scalars[scalars.index(after: slash)...])
        self.domain = domain == "." ? "" : domain
    }

    /// What this Mac calls itself.
    static let computer: String = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return "Mac" }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name.hasSuffix(".local") ? String(name.dropLast(6)) : name
    }()

    /// The whole message, with the first of Windows' own messages in it when it's their account.
    func message(windows token: [UInt8] = []) -> [UInt8] {
        let fixedSize = 94
        var table = TDSWriter(), data = TDSWriter()
        func field(_ text: String, isPassword: Bool = false) {
            let bytes = TDSText.utf16(String(decoding: text.utf16.prefix(128), as: UTF16.self))
            table.number(UInt16(fixedSize + data.bytes.count))
            table.number(UInt16(bytes.count / 2))
            data.raw(isPassword ? Self.scrambled(bytes) : bytes)
        }
        func place(_ count: Int) {
            table.number(UInt16(fixedSize + data.bytes.count))
            table.number(UInt16(count))
        }
        let isOwn = domain == nil
        field(Self.computer)
        field(isOwn ? user : "")
        field(isOwn ? password : "", isPassword: true)
        field("DogTags")
        field(server)
        // Where the features are; they come last.
        place(4)
        let afterServer = data.bytes
        data = TDSWriter()
        data.raw(afterServer + [0, 0, 0, 0])
        field("DogTags")
        field("")
        field(database)
        table.raw([0, 0, 0, 0, 0, 0]) // The network card's number, which is nobody's business.
        place(token.count)
        data.raw(token)
        place(0) // A file to attach.
        place(0) // A new password.
        table.number(UInt32(0))

        // UTF-8 in columns that have it, and being sent on to a copy that's only read.
        let features: [UInt8] = [0x0A, 1, 0, 0, 0, 1] + (isReadOnly ? [0x08, 1, 0, 0, 0, 1] : []) + [0xFF]
        var place = TDSWriter()
        place.number(UInt32(fixedSize + data.bytes.count))
        var body = data.bytes
        body.replaceSubrange(afterServer.count..<(afterServer.count + 4), with: place.bytes)

        var writer = TDSWriter()
        writer.number(UInt32(fixedSize + body.count + features.count))
        writer.number(version)
        writer.number(UInt32(TDSPackets.askedSize))
        writer.number(UInt32(0x0100_0000)) // DogTags' version.
        writer.number(UInt32(truncatingIfNeeded: getpid()))
        writer.number(UInt32(0))
        // It's an error when the database can't be opened, and the usual settings for clients hold.
        writer.byte(0xE0)
        writer.byte(isOwn ? 0x03 : 0x83)
        writer.byte(isReadOnly ? 0x20 : 0)
        writer.byte(0x10)
        writer.number(UInt64(0)) // The time zone and language, which no server minds.
        writer.raw(table.bytes + body + features)
        return writer.bytes
    }

    /// Passwords go with each byte's halves swapped and some bits turned over. That hides nothing: the encryption of the connection does.
    static func scrambled(_ bytes: [UInt8]) -> [UInt8] { bytes.map { ($0 << 4 | $0 >> 4) ^ 0xA5 } }

    // MARK: Refusals

    /// What to tell a person whom the server didn't let in.
    static func error(for messages: [TDSServerMessage], database: String) -> DatabaseError {
        // A database that can't be opened is said first, and then that the sign-in failed.
        if messages.contains(where: { $0.number == 4060 }) { return .noSuchDatabase(database) }
        guard let message = messages.first(where: { $0.number != 18456 }) ?? messages.first else { return .signInRefused("") }
        return [18452, 18456, 18470, 18486, 18487, 18488].contains(message.number) ? .signInRefused(message.text) : .refused(message.text)
    }

    /// Azure is moving the database, waking it up or has too much to do: a moment later it may work.
    static func isPassing(_ messages: [TDSServerMessage]) -> Bool {
        messages.contains { [4221, 10928, 10929, 40020, 40143, 40166, 40197, 40501, 40540, 40613, 42109, 49918, 49919, 49920].contains($0.number) }
    }

    /// The database is one of several copies, and this one isn't for those who only read.
    static func isForWriters(_ messages: [TDSServerMessage]) -> Bool { messages.contains { $0.number == 979 } }
}
