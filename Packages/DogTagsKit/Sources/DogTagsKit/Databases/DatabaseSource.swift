import Foundation

/// The kinds of database people's records can come from. DogTags only ever reads from one.
public enum DatabaseKind: String, Codable, CaseIterable, Sendable {
    case postgreSQL
    /// MySQL and MariaDB.
    case mySQL
    case sqlServer
    /// A file on this Mac.
    case sqlite

    public var title: String {
        switch self {
        case .postgreSQL: "PostgreSQL"
        case .mySQL: "MySQL or MariaDB"
        case .sqlServer: "SQL Server"
        case .sqlite: "SQLite File"
        }
    }

    /// The port its servers usually listen on; nil for a file.
    public var usualPort: Int? {
        switch self {
        case .postgreSQL: 5432
        case .mySQL: 3306
        case .sqlServer: 1433
        case .sqlite: nil
        }
    }
}

/// How what's sent to a database server and comes back is kept private.
public enum DatabaseSecurity: String, Codable, CaseIterable, Sendable {
    /// Encrypted, and the server has to prove it's the one asked for, with a certificate this Mac trusts.
    case checked
    /// Encrypted, whoever answers.
    case unchecked
    /// Not encrypted: anybody on the network between can read it, the password too.
    case none
}

/// Where a database server is and who signs in to it. The password isn't in it, and nothing that prints one has it.
public struct DatabaseAddress: Hashable, Codable, Sendable {
    public var kind: DatabaseKind
    /// A name or an IP address. For SQL Server, a named instance goes after a backslash: "db.example.com\\HR".
    public var host: String
    public var port: Int
    public var database: String
    public var user: String
    public var security: DatabaseSecurity

    public init(kind: DatabaseKind, host: String = "", port: Int? = nil, database: String = "", user: String = "", security: DatabaseSecurity = .checked) {
        self.kind = kind
        self.host = host
        self.port = port ?? kind.usualPort ?? 0
        self.database = database
        self.user = user
        self.security = security
    }
}

/// A table or a view.
public struct DatabaseTable: Hashable, Codable, Sendable {
    /// The schema it's in, for databases that have them.
    public var schema: String?
    public var name: String
    public var isView: Bool

    public init(schema: String? = nil, name: String, isView: Bool = false) {
        self.schema = schema
        self.name = name
        self.isView = isView
    }
}

/// What's read from a database.
public enum DatabaseContent: Hashable, Codable, Sendable {
    /// All of a table's or a view's rows.
    case table(DatabaseTable)
    /// The rows one SELECT gives.
    case query(String)
}

/// The rows of a table or a query, with what couldn't be brought along.
public struct DatabaseRows: Hashable, Sendable {
    /// The columns' names are its first row.
    public var table: DataTable
    /// The names of columns left out because they hold pictures or other data that isn't text.
    public var skippedColumns: [String]

    public init(table: DataTable, skippedColumns: [String] = []) {
        self.table = table
        self.skippedColumns = skippedColumns
    }
}

/// A database that's open, to read from. It never changes anything there: where the database has a way to say so, it's opened for reading
/// only, and a query that isn't one SELECT is refused before it's sent.
public protocol DatabaseSession: Sendable {
    /// The tables and views this person can read, the database's own left out, by schema and name.
    func tables() async throws -> [DatabaseTable]
    /// Reads rows, up to `mostRows` of them or as many as an import takes. Canceling the task stops the server's work as well.
    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows
    /// Signs out. Nothing's thrown, and it can be called twice.
    func close() async
}

/// Opens databases.
public enum Databases {
    /// Signs in to a server. It gives up after `timeout` seconds.
    public static func open(_ address: DatabaseAddress, password: String, timeout: Double = 15) async throws -> any DatabaseSession {
        switch address.kind {
        case .postgreSQL: try await PostgresDatabase.open(address, password: password, timeout: timeout)
        case .mySQL: try await MySQLDatabase.open(address, password: password, timeout: timeout)
        case .sqlServer: try await SQLServerDatabase.open(address, password: password, timeout: timeout)
        case .sqlite: throw DatabaseError.notADatabase
        }
    }

    /// Opens a SQLite file, which has to be readable already (the app has been let in to it).
    public static func open(file: URL) async throws -> any DatabaseSession { try await SQLiteDatabase.open(file) }
}

/// Why a database couldn't be read, in words for the person. No password, and nothing out of the rows, is ever in one.
public enum DatabaseError: Error, Hashable, Sendable {
    /// No server answered there, with macOS's reason.
    case cantReach(String)
    case timedOut
    /// The name or the password isn't right, with what the server said.
    case signInRefused(String)
    /// The server doesn't encrypt, and the address says it has to.
    case notEncrypted
    /// Its certificate isn't one this Mac trusts, or is another server's.
    case untrusted(String)
    /// It wants a way of signing in, or a version, DogTags doesn't have, or a file can't be read. It's in sentences of its own.
    case unsupported(String)
    case noSuchDatabase(String)
    /// The query was refused, with what the server said.
    case refused(String)
    /// What was typed isn't a single SELECT.
    case notASelect
    case tooLarge
    case notADatabase
    /// The connection was lost, or what came back made no sense.
    case lost
}
