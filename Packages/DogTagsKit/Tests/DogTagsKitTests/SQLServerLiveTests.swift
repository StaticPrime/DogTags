import Foundation
import Testing
@testable import DogTagsKit

/// Reading from a real SQL Server, made for this and nothing else: `DOGTAGS_TEST_SQLSERVER` says where it is, as "127.0.0.1:55430:password" for its
/// "sa". The tests make a database called DogTagsTest in it. `DOGTAGS_TEST_SQLSERVER_CERTIFICATE` is the path of its certificate (DER), if it was given one.
@Suite(.enabled(if: SQLServerPlace.given != nil), .serialized, .timeLimit(.minutes(10)))
struct SQLServerLiveTests {
    private static let place = SQLServerPlace.given

    private static func address(_ security: DatabaseSecurity = .unchecked, database: String = "DogTagsTest", user: String = "sa") throws -> DatabaseAddress {
        let place = try #require(place)
        return DatabaseAddress(kind: .sqlServer, host: place.host, port: place.port, database: database, user: user, security: security)
    }

    private static func open(_ security: DatabaseSecurity = .unchecked, database: String = "DogTagsTest", user: String = "sa", password: String? = nil) async throws -> any DatabaseSession {
        try await Databases.open(try address(security, database: database, user: user), password: password ?? place?.password ?? "", timeout: 60)
    }

    /// Runs what DogTags itself never would.
    private static func run(_ sql: String, database: String = "DogTagsTest") async throws {
        let connection = try await TDSConnector(address: try address(database: database), password: place?.password ?? "").open()
        do { try await connection.run(sql) } catch let refusal as TDSRefusal { Issue.record("\(refusal.message.text)") }
        await connection.close()
    }

    private static func query(_ sql: String, mostRows: Int? = nil) async throws -> DatabaseRows {
        let session = try await open()
        do {
            let rows = try await session.rows(of: .query(sql), mostRows: mostRows)
            await session.close()
            return rows
        } catch {
            await session.close()
            throw error
        }
    }

    private static let made: Task<Void, any Error> = Task {
        try await run("IF DB_ID('DogTagsTest') IS NULL CREATE DATABASE DogTagsTest", database: "master")
        for sql in ["""
        DROP VIEW IF EXISTS hr.Present; DROP TABLE IF EXISTS hr.[Every]] one], dbo.Kinds, dbo.Hidden, dbo.Partly, dbo.PhotosOnly, dbo.Many; DROP SEQUENCE IF EXISTS dbo.Numbers;
        IF SCHEMA_ID('hr') IS NULL EXEC ('CREATE SCHEMA hr')
        """, """
        CREATE TABLE hr.[Every]] one] (ID int IDENTITY PRIMARY KEY, [Full Name] nvarchar(80) NOT NULL, Photo varbinary(max), Born date, [Paid?] bit, Place geometry, Changed rowversion, Pay money);
        INSERT hr.[Every]] one] ([Full Name], Photo, Born, [Paid?], Place, Pay) VALUES
            (N'Zoë Müller 🐶', 0xFFD8, '1990-02-28', 1, geometry::Point(1, 2, 0), 1234.5), (N'O''Hara; DROP TABLE x --', NULL, NULL, NULL, NULL, NULL);
        """, "CREATE VIEW hr.Present AS SELECT ID, [Full Name] FROM hr.[Every]] one]", """
        CREATE TABLE dbo.Hidden (a int); CREATE TABLE dbo.Partly (a int, b int, [c]]d.e] int); CREATE TABLE dbo.PhotosOnly (Photo image, Other varbinary(10)); CREATE SEQUENCE dbo.Numbers;
        CREATE TABLE dbo.Many (ID int PRIMARY KEY, Note nvarchar(100));
        INSERT dbo.Many SELECT TOP (250000) ROW_NUMBER() OVER (ORDER BY (SELECT 1)), REPLICATE(N'x', 80) FROM sys.all_columns a CROSS JOIN sys.all_columns b;
        INSERT dbo.Partly VALUES (1, 2, 3);
        """, """
        IF SUSER_ID('dogtags_reader') IS NULL CREATE LOGIN dogtags_reader WITH PASSWORD = 'Read-0nly-Dog', CHECK_POLICY = OFF;
        IF USER_ID('dogtags_reader') IS NULL CREATE USER dogtags_reader FOR LOGIN dogtags_reader;
        GRANT SELECT ON hr.Present TO dogtags_reader; GRANT SELECT ON dbo.Partly (a, [c]]d.e]) TO dogtags_reader; GRANT VIEW DEFINITION TO dogtags_reader;
        IF SUSER_ID('dogtags_guest') IS NULL CREATE LOGIN dogtags_guest WITH PASSWORD = 'Read-0nly-Dog', CHECK_POLICY = OFF;
        IF USER_ID('dogtags_guest') IS NULL CREATE USER dogtags_guest FOR LOGIN dogtags_guest;
        GRANT SELECT ON hr.Present TO dogtags_guest; GRANT SELECT ON dbo.Partly (a, [c]]d.e]) TO dogtags_guest;
        """] { try await run(sql) }
    }

    @Test func tablesOfPeople() async throws {
        try await Self.made.value
        let session = try await Self.open(), tables = try await session.tables()
        #expect(tables == ["Hidden", "Many", "Partly", "PhotosOnly"].map { DatabaseTable(schema: "dbo", name: $0, isView: false) }
            + [DatabaseTable(schema: "hr", name: "Every] one", isView: false), DatabaseTable(schema: "hr", name: "Present", isView: true)])
        let rows = try await session.rows(of: .table(DatabaseTable(schema: "hr", name: "Every] one", isView: false)), mostRows: nil)
        #expect(rows.skippedColumns == ["Photo", "Place", "Changed"])
        #expect(rows.table.rows.map { $0.map(\.text) } == [["ID", "Full Name", "Born", "Paid?", "Pay"], ["1", "Zoë Müller 🐶", "1990-02-28", "TRUE", "1234.5"], ["2", "O'Hara; DROP TABLE x --"]])
        #expect(try await session.rows(of: .table(DatabaseTable(schema: "hr", name: "Every] one", isView: false)), mostRows: 1).table.rows.count == 2)
        #expect(try await session.rows(of: .table(DatabaseTable(schema: "dbo", name: "PhotosOnly", isView: false)), mostRows: 1).skippedColumns == ["Photo", "Other"])
        await session.close()
    }

    /// One user may know of everything there is, but not read it. The other isn't even told.
    @Test(arguments: ["dogtags_reader", "dogtags_guest"]) func onlyWhatTheUserMaySee(user: String) async throws {
        try await Self.made.value
        let session = try await Self.open(user: user, password: "Read-0nly-Dog")
        #expect(try await session.tables().map(\.name) == ["Partly", "Present"])
        #expect(try await session.rows(of: .table(DatabaseTable(schema: "dbo", name: "Partly", isView: false)), mostRows: nil).table.rows.map { $0.map(\.text) } == [["a", "c]d.e"], ["1", "3"]])
        for table in ["Hidden", "Nothing"] {
            await #expect(throws: DatabaseError.self) { try await session.rows(of: .table(DatabaseTable(schema: "dbo", name: table, isView: false)), mostRows: nil) }
        }
        await session.close()
    }

    @Test(arguments: [
        ("CAST(1.50 AS decimal(5,2))", "1.5"), ("CAST(-0.05 AS numeric(38,20))", "-0.05"), ("CAST('99999999999999999999999999999999999999' AS decimal(38,0))", "99999999999999999999999999999999999999"),
        ("CAST(0.1 AS real)", "0.1"), ("CAST(0.1 AS float)", "0.1"), ("CAST(1e16 AS float)", "10000000000000000"), ("CAST(-922337203685477.5808 AS money)", "-922337203685477.5808"),
        ("CAST(1.5 AS smallmoney)", "1.5"), ("CAST(255 AS tinyint)", "255"), ("CAST(-32768 AS smallint)", "-32768"), ("CAST(-9223372036854775808 AS bigint)", "-9223372036854775808"),
        ("CAST(1 AS bit)", "TRUE"), ("CAST('2024-02-29' AS date)", "2024-02-29"), ("CAST('0001-01-01' AS date)", "0001-01-01"), ("CAST('9999-12-31' AS datetime2(0))", "9999-12-31"),
        ("CAST('1753-01-01' AS datetime)", "1753-01-01"), ("CAST('2024-05-08 12:35:29.997' AS datetime)", "2024-05-08 12:35:29"), ("CAST('2024-05-08 12:35' AS smalldatetime)", "2024-05-08 12:35"),
        ("CAST('2024-05-08 23:59:59.9999999' AS datetime2)", "2024-05-08 23:59:59"), ("CAST('2024-05-08 00:30:00 +12:15' AS datetimeoffset)", "2024-05-08 00:30"),
        ("CAST('2024-05-08 23:30:00 -08:00' AS datetimeoffset(0))", "2024-05-08 23:30"), ("CAST('14:30' AS time)", "14:30"), ("CAST('14:30:15.5' AS time(1))", "14:30:15"),
        ("CAST('01020304-0506-0708-090a-0b0c0d0e0f10' AS uniqueidentifier)", "01020304-0506-0708-090A-0B0C0D0E0F10"), ("CAST('ab' AS char(8))", "ab"), ("CAST(N'ab' AS nchar(8))", "ab"),
        ("CAST(N'Příliš' COLLATE Czech_CI_AS AS varchar(20))", "Příliš"), ("CAST(N'日本語' COLLATE Japanese_CI_AS AS varchar(20))", "日本語"), ("CAST(N'Русский' COLLATE Cyrillic_General_CI_AS AS char(20))", "Русский"),
        ("CAST(N'Zoë 日本 🐶' COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS varchar(40))", "Zoë 日本 🐶"), ("CAST(REPLICATE(N'a', 3) + N'🐶' AS nvarchar(max))", "aaa🐶"), ("CAST('Zoë' AS varchar(max))", "Zoë"),
        ("CAST('<a>Zoë</a>' AS xml)", "<a>Zoë</a>"), ("CAST(N'Zoë' AS ntext)", "Zoë"), ("CAST('Zoë' AS text)", "Zoë"), ("CAST(CAST(1.5 AS decimal(5,2)) AS sql_variant)", "1.5"),
        ("CAST(CAST('2024-05-08' AS date) AS sql_variant)", "2024-05-08"), ("CAST(N'Zoë' AS sql_variant)", "Zoë"), ("CAST('Zoë' AS sql_variant)", "Zoë"), ("CAST(NEWID() AS sql_variant)", nil),
        ("CAST(CAST('2024-05-08 00:30:00 +12:15' AS datetimeoffset) AS sql_variant)", "2024-05-08 00:30"), ("CAST(CAST(5 AS money) AS sql_variant)", "5"), ("CAST(CAST(0.1 AS real) AS sql_variant)", "0.1"),
        ("CAST(CAST('14:30' AS time) AS sql_variant)", "14:30"), ("CAST(CAST(1 AS bit) AS sql_variant)", "TRUE"), ("CAST(0x0AFF AS sql_variant)", "0x0AFF"), ("CAST(CAST('2024-05-08' AS smalldatetime) AS sql_variant)", "2024-05-08"),
        ("NULL", ""), ("CAST(NULL AS nvarchar(max))", ""), ("CAST(NULL AS sql_variant)", ""), ("CAST('' AS varchar(5))", ""), ("CAST(NULL AS xml)", ""), ("CAST(NULL AS text)", ""), ("CAST(NULL AS money)", ""),
    ] as [(String, String?)])
    func values(expression: String, text: String?) async throws {
        let rows = try await Self.query("SELECT 1 AS n, \(expression) AS a, 2 AS z").table.rows
        try #require(rows.count == 2 && rows[1].count == 3 && rows[1][2].text == "2")
        #expect(text == nil || rows[1][1].text == text)
        #expect(text != nil || UUID(uuidString: rows[1][1].text) != nil)
    }

    @Test func allRowsUpToTheLimit() async throws {
        try await Self.made.value
        let session = try await Self.open()
        let many = DatabaseTable(schema: "dbo", name: "Many", isView: false)
        await #expect(throws: DatabaseError.tooLarge) { try await session.rows(of: .table(many), mostRows: nil) }
        // The session goes on after that.
        #expect(try await session.rows(of: .query("SELECT * FROM dbo.Many WHERE ID <= 199999"), mostRows: nil).table.rows.count == 200_000)
        #expect(try await session.rows(of: .query("SELECT * FROM dbo.Many ORDER BY ID DESC"), mostRows: 3).table.rows.map { $0[0].text } == ["ID", "250000", "249999", "249998"])
        await session.close()
        await #expect(throws: DatabaseError.tooLarge) { try await Self.query("SELECT REPLICATE(CAST('x' AS varchar(max)), 1048577) AS a") }
        #expect(try await Self.query("SELECT REPLICATE(CAST('x' AS varchar(max)), 1048576) AS a").table.rows[1][0].text.count == 1 << 20)
        await #expect(throws: DatabaseError.tooLarge) { try await Self.query("SELECT REPLICATE(CAST(N'x' AS nvarchar(max)), 9000000) AS a") }
    }

    @Test func cancelingStopsTheServer() async throws {
        try await Self.made.value
        let session = try await Self.open()
        for _ in 0..<3 {
            let slow = Task { try await session.rows(of: .query("SELECT COUNT_BIG(*) FROM dbo.Many a CROSS JOIN dbo.Many b CROSS JOIN dbo.Many c WHERE a.Note + b.Note <> c.Note"), mostRows: nil) }
            try await Task.sleep(for: .milliseconds(500))
            let start = ContinuousClock.now
            slow.cancel()
            await #expect(throws: CancellationError.self) { try await slow.value }
            #expect(ContinuousClock.now - start < .seconds(1))
        }
        #expect(try await session.rows(of: .query("SELECT @@TRANCOUNT AS a"), mostRows: nil).table.rows[1][0].text == "1")
        await session.close()
        // Nothing of it goes on in the server.
        try await Task.sleep(for: .seconds(1))
        #expect(try await Self.query("SELECT COUNT(*) FROM sys.dm_exec_requests WHERE command = 'SELECT' AND session_id <> @@SPID AND session_id > 50").table.rows[1][0].text == "0")
    }

    /// Whenever that is, no transaction stays open.
    @Test func cancelingAtAnyMomentUndoesIt() async throws {
        try await Self.made.value
        let session = try await Self.open(), other = try await Self.open()
        for round in 0..<150 {
            let reading = Task { try await session.rows(of: .query("SELECT TOP (20000) * FROM dbo.Many"), mostRows: nil) }
            try await Task.sleep(for: .microseconds(round * 40))
            reading.cancel()
            _ = await reading.result
            var open = ""
            for _ in 0..<50 where open != "0" {
                open = try await other.rows(of: .query("SELECT COALESCE(SUM(open_transaction_count), 0) FROM sys.dm_exec_sessions WHERE program_name = 'DogTags' AND session_id <> @@SPID"), mostRows: nil).table.rows[1][0].text
                if open != "0" { try await Task.sleep(for: .milliseconds(20)) }
            }
            #expect(open == "0", "round \(round)")
        }
        await session.close()
        await other.close()
    }

    @Test func whatGoesWrong() async throws {
        try await Self.made.value
        await #expect(throws: DatabaseError.noSuchDatabase("Nowhere")) { try await Self.open(database: "Nowhere") }
        for password in ["wrong", ""] {
            do {
                _ = try await Self.open(password: password)
                Issue.record("it was let in")
            } catch let error as DatabaseError {
                guard case .signInRefused = error else { Issue.record("\(error)"); return }
            }
        }
        await #expect(throws: DatabaseError.refused("Invalid object name 'dbo.Nothing'.")) { try await Self.query("SELECT * FROM dbo.Nothing") }
        // The value that couldn't be turned into a number is nobody's business.
        for sql in ["SELECT CAST([Full Name] AS int) FROM hr.[Every]] one]", "SELECT CAST([Full Name] AS date) FROM hr.[Every]] one]", "SELECT CAST([Full Name] AS tinyint) FROM hr.[Every]] one]",
                    "SELECT CAST([Full Name] AS uniqueidentifier) FROM hr.[Every]] one]", "SELECT CAST([Full Name] AS xml) FROM hr.[Every]] one]", "SELECT CAST(ID * 1000 AS tinyint) FROM hr.[Every]] one]"] {
            do {
                _ = try await Self.query(sql)
            } catch let error as DatabaseError {
                #expect(!(error.errorDescription ?? "").contains("Zo") && !(error.errorDescription ?? "").contains("1000"), "\(error)")
            }
        }
    }

    /// Nothing a query does stays, and nothing holds anybody up.
    @Test func onlyReading() async throws {
        try await Self.made.value
        let session = try await Self.open()
        #expect(try await session.rows(of: .query("""
            SELECT transaction_isolation_level, lock_timeout, quoted_identifier, @@TRANCOUNT, @@OPTIONS & 16384, deadlock_priority FROM sys.dm_exec_sessions WHERE session_id = @@SPID
            """), mostRows: nil).table.rows[1].map(\.text) == ["2", "30000", "TRUE", "1", "16384", "-5"])
        #expect(try await session.rows(of: .query("SELECT encrypt_option FROM sys.dm_exec_connections WHERE session_id = @@SPID"), mostRows: nil).table.rows[1][0].text == "TRUE")
        #expect(try await Self.query("SELECT COUNT(*) FROM sys.dm_tran_active_transactions t JOIN sys.dm_tran_session_transactions s ON s.transaction_id = t.transaction_id WHERE s.session_id <> @@SPID").table.rows[1][0].text == "0")
        await session.close()
    }

    /// Nobody this Mac trusts vouches for the server's certificate.
    @Test func howItsEncrypted() async throws {
        do {
            _ = try await Self.open(.checked, database: "master")
            Issue.record("it was trusted")
        } catch let error as DatabaseError {
            guard case .untrusted = error else { Issue.record("\(error)"); return }
        }
        for security in [DatabaseSecurity.unchecked, .none] { try await Self.isEncrypted(security) }
    }

    /// With a certificate that's vouched for, the server can be checked.
    @Test(.enabled(if: SQLServerPlace.given?.certificate != nil)) func withACertificate() async throws {
        let certificate = try Data(contentsOf: URL(filePath: #require(Self.place?.certificate)))
        try await TDSTrust.$anchors.withValue([certificate]) { try await Self.isEncrypted(.checked) }
    }

    private static func isEncrypted(_ security: DatabaseSecurity) async throws {
        let session = try await open(security, database: "")
        let rows = try await session.rows(of: .query("SELECT encrypt_option, DB_NAME() FROM sys.dm_exec_connections WHERE session_id = @@SPID"), mostRows: nil)
        #expect(rows.table.rows[1].map(\.text) == ["TRUE", "master"])
        await session.close()
    }

    /// Everything the check lets through is a query the server takes, or at least one it reads as a single one.
    @Test(arguments: SQLServerQueryTests.fine)
    func theCheckAndTheServerAgree(query: String) async throws {
        try await Self.made.value
        let sent = try DatabaseQueryCheck.check(query, for: .sqlServer)
        let connection = try await TDSConnector(address: try Self.address(), password: Self.place?.password ?? "").open()
        do {
            // Read without running it: only its grammar counts.
            try await connection.run("SET PARSEONLY ON")
            try await connection.run(sent)
        } catch let refusal as TDSRefusal {
            Issue.record("\(sent): \(refusal.message.text)")
        }
        await connection.close()
    }

    /// Were there no check, the server alone would still take nothing but one SELECT.
    @Test func theServerTakesOneSelectOnly() async throws {
        try await Self.made.value
        for (user, password) in [("sa", nil), ("dogtags_guest", "Read-0nly-Dog")] {
            let connection = try await TDSConnector(address: try Self.address(user: user), password: password ?? Self.place?.password ?? "").open()
            // It's there for everybody, or nothing would be looked at.
            try await connection.run("DECLARE @cursor int, @a int = 1, @b int = 1, @c int = 1; EXEC sys.sp_cursorprepare @cursor OUTPUT, NULL, N'SELECT 1 AS a', @a, @b OUTPUT, @c OUTPUT; IF @cursor IS NULL RAISERROR ('No cursor.', 16, 1)")
            for query in SQLServerQueryTests.fine { try await connection.prepare(try DatabaseQueryCheck.check(query, for: .sqlServer)) }
            // This user isn't let near BULK INSERT anyway, and that comes first.
            for statement in SQLServerQueryTests.statements where user == "sa" || !statement.hasPrefix("BULK") {
                // Another user's rights make no difference to what's a SELECT: a few are enough.
                for end in [""] + (user == "sa" ? SQLServerQueryTests.ends : ["SELECT 1 "]) where !(end.isEmpty && statement == "SELECT 2") {
                    await #expect(throws: DatabaseError.self, "\(end + statement)") { try await connection.prepare(end + statement) }
                }
            }
            await connection.close()
        }
    }

    /// One that takes many packets arrives whole.
    @Test(arguments: [1_000, 5_000, 260_000]) func longQueries(count: Int) async throws {
        for security in [DatabaseSecurity.unchecked, .none] {
            let session = try await Self.open(security), note = String(repeating: "🐶", count: count)
            #expect(try await session.rows(of: .query("SELECT LEN(N'\(note)') AS a"), mostRows: nil).table.rows.last?.first?.text == "\(2 * count)")
            await session.close()
        }
    }

    /// Whatever character the server lets another statement follow, the check knows that a word ends there: a word that starts one is refused after it.
    @Test(arguments: ["SELECT 1 AS a", "SELECT 1, ", "SELECT 1", "SELECT 'a'", "SELECT 1 AS [a]"]) func whereAnotherStatementCanStart(first: String) async throws {
        let ends = try await Self.query("""
            SELECT u.n FROM (SELECT TOP (65535) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT 1)) AS int) AS n FROM sys.all_columns AS a CROSS JOIN sys.all_columns AS b) AS u
            CROSS APPLY sys.dm_exec_describe_first_result_set(N'\(first.replacing("'", with: "''"))' + NCHAR(u.n) + N'SELECT 2 AS b', NULL, 0) AS d WHERE d.error_number IS NULL AND d.column_ordinal = 1
            """).table.rows.dropFirst().compactMap { UInt32($0[0].text).flatMap(Unicode.Scalar.init) }
        #expect(ends.count >= 30)
        for scalar in ends {
            #expect(throws: DatabaseError.notASelect, "\(String(scalar.value, radix: 16))") { try DatabaseQueryCheck.check("\(first)\(scalar)DELETE x", for: .sqlServer) }
        }
    }
}

/// Where the server is.
private struct SQLServerPlace: Sendable {
    var host: String, port: Int, password: String, certificate: String?

    static let given: SQLServerPlace? = {
        let environment = ProcessInfo.processInfo.environment
        let parts = environment["DOGTAGS_TEST_SQLSERVER"]?.split(separator: ":", maxSplits: 2).map(String.init) ?? []
        guard parts.count == 3, let port = Int(parts[1]) else { return nil }
        return SQLServerPlace(host: parts[0], port: port, password: parts[2], certificate: environment["DOGTAGS_TEST_SQLSERVER_CERTIFICATE"])
    }()
}
