import Foundation

extension DatabaseError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .cantReach(why): "The server didn’t answer. Check its address and port, and that this Mac is on the right network.\(Self.said(why))"
        case .timedOut: "The server took too long to answer. Check its address and port, and try again."
        case let .signInRefused(why): "The server didn’t accept the user name and password.\(Self.said(why))"
        // Somebody in between could say so as well, to have the rest sent in the open.
        case .notEncrypted: "The server says that it doesn’t encrypt its connections. Ask whoever looks after it to turn encryption on. Without it, anybody on the network in between can read what’s sent, and may get hold of the password."
        case let .untrusted(why): "This Mac doesn’t trust the server’s certificate, so somebody else could be answering for it.\(Self.said(why))"
        case let .unsupported(what): what
        case let .noSuchDatabase(name): "There’s no database called “\(name.shortened(to: 60))” there, or this user can’t open it."
        case let .refused(why): "The database couldn’t do that.\(Self.said(why))"
        case .notASelect: "Type one SELECT, and nothing else. DogTags only reads from databases, so it turns down functions and hints that do more than that too."
        case .tooLarge: "There’s too much to bring in: DogTags reads up to 200,000 rows and 1,000 columns. Use a query that picks out fewer."
        case .notADatabase: "The file isn’t a SQLite database, or it’s damaged or protected with a password."
        case .lost: "The connection to the database was lost. Try again."
        }
    }

    /// What a server or macOS said, on one line and not too long.
    private static func said(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmed.shortened(to: 300)
        return line.isEmpty ? "" : " (\(line))"
    }
}
