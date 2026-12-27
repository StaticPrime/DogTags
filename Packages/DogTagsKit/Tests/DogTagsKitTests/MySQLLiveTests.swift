import Foundation
import Testing
@testable import DogTagsKit

/// The same with real servers, when environment variables say where they are and who may change them:
/// `DOGTAGS_TEST_MYSQL=mysql://root:password@127.0.0.1:55420`, and `DOGTAGS_TEST_MARIADB` the same way. Everything's in a database of the
/// tests' own, which goes when they're done. MySQL has to be started with `--mysql-native-password=ON`. They're to be
/// run by themselves (`--filter MySQLLiveTests`): with the whole suite beside them, a server may not wait long enough for an answer.
@Suite(.serialized) struct MySQLLiveTests {
    enum Server: String, CaseIterable, Sendable {
        case mySQL = "DOGTAGS_TEST_MYSQL", mariaDB = "DOGTAGS_TEST_MARIADB"

        var address: URLComponents? { ProcessInfo.processInfo.environment[rawValue].flatMap { URLComponents(string: $0) } }
    }

    static let servers = Server.allCases.filter { $0.address != nil }
    /// Made up for the tests.
    private static let password = "Correct Horse 7!"

    /// A database of a test's own, on one server, and a user who may read it.
    private struct Place: Sendable {
        let server: Server
        let host: String, port: Int
        let admin: MySQLLine
        let name = "dogtags_\(UInt32.random(in: 0..<1_000_000))"
        var user: String { name }

        init(_ server: Server) async throws {
            let address = try #require(server.address), host = address.host ?? "127.0.0.1", port = address.port ?? 3306
            self.server = server
            (self.host, self.port) = (host, port)
            admin = try await MySQLHangUp.within(30) { hangUp in
                let line = MySQLLine(try await MySQLNetworkStream.open(.init(host: host, port: port, security: .unchecked), hangUp: hangUp))
                try await MySQLSignIn.run(on: line, user: address.user ?? "root", password: address.password ?? "", database: "")
                line.hasSignedIn()
                return line
            }
            try await run("SET NAMES utf8mb4", "SET SESSION sql_mode = ''", "CREATE DATABASE \(name) CHARACTER SET utf8mb4", "USE \(name)")
        }

        func run(_ statements: String...) async throws { for statement in statements { try await admin.run(statement) } }

        /// Lets somebody in who may read everything here.
        func letReaderIn(_ how: String = "IDENTIFIED BY '\(MySQLLiveTests.password)'") async throws {
            try await run("CREATE USER '\(user)'@'%' \(how)", "GRANT SELECT, EXECUTE ON \(name).* TO '\(user)'@'%'")
        }

        func open(_ security: DatabaseSecurity = .unchecked, database: String? = nil, password: String = MySQLLiveTests.password) async throws -> MySQLSession {
            let address = DatabaseAddress(kind: .mySQL, host: host, port: port, database: database ?? name, user: user, security: security)
            return try await MySQLDatabase.open(address, password: password, timeout: 30, patience: MySQLPatience(), trusted: [])
        }

        func leave() async throws {
            try await run("DROP DATABASE \(name)", "DROP USER IF EXISTS '\(user)'@'%'")
            admin.close()
        }
    }

    private func at(_ server: Server, _ work: (Place) async throws -> Void) async throws {
        let place = try await Place(server)
        let result: Result<Void, any Error>
        do { result = .success(try await work(place)) } catch { result = .failure(error) }
        try await place.leave()
        try result.get()
    }

    private func error(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch { return error as? DatabaseError }
    }

    private func number(_ text: String) -> TableCell { TableCell(text, kind: .number) }

    /// A row by its columns' names.
    private func cells(_ rows: DatabaseRows, _ row: Int) -> [String: TableCell] {
        let table = rows.table.rows
        return Dictionary(uniqueKeysWithValues: table[0].enumerated().map { ($1.text, table[row].indices.contains($0) ? table[row][$0] : .empty) })
    }

    // MARK: Values

    private static let everyType = """
        id INT UNSIGNED PRIMARY KEY, name VARCHAR(40) CHARACTER SET latin1, nick VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin, note TEXT, japanese VARCHAR(20) CHARACTER SET sjis,
        wide VARCHAR(20) CHARACTER SET utf16, small TINYINT, tall SMALLINT, middle MEDIUMINT, working TINYINT(1), flag BIT(1), big BIGINT UNSIGNED, below BIGINT, pay DECIMAL(38,10),
        ratio FLOAT, share DOUBLE, born DATE, seen DATETIME(3), stamped TIMESTAMP NULL, starts TIME, lap TIME(6), since YEAR, kind ENUM('Staff', 'Visitor'), days SET('Mon', 'Tue'),
        extra JSON, padded INT(6) ZEROFILL, bits BIT(8), photo LONGBLOB, hash BINARY(4), raw VARBINARY(10), place POINT
        """
    private static let skipped = ["bits", "photo", "hash", "raw", "place"]

    @Test(arguments: servers) func everyTypeIsReadAsItIs(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE every (\(Self.everyType))", """
                INSERT INTO every VALUES (4294967295, 'Søren', 'ANA', 'Reception 🪪', '山田', 'Łucja', -128, -32768, -8388608, 1, b'1', 18446744073709551615, -9223372036854775808,
                1234567890123456789012345678.0123456789, 1234567, 0.1, '1990-02-28', '2026-12-24 14:30:05.250', '2026-12-24 08:00:00', '08:30:00', '-26:15:00.000500', 2026, 'Visitor',
                'Mon,Tue', '{"floor": 3}', 42, b'10101010', REPEAT(x'FFD8', 100), x'00FF00FF', x'FF', ST_GeomFromText('POINT(1 2)'))
                """, """
                INSERT INTO every (id, name, note, working, flag, pay, ratio, share, born, seen, starts, since) VALUES (2, '', '', 0, b'0', 20.50, -0.5, 1e20, '0000-00-00',
                '0000-00-00 00:00:00', '00:00:00', 0)
                """, "INSERT INTO every (id, working, born, seen) VALUES (3, 7, '1980-00-00', '2026-12-24 00:00:00')")
            try await place.letReaderIn()
            let session = try await place.open()
            let table = try await session.rows(of: .table(DatabaseTable(schema: nil, name: "every", isView: false)), mostRows: nil)
            let query = try await session.rows(of: .query("SELECT * FROM every ORDER BY id"), mostRows: nil)
            #expect(table.skippedColumns == Self.skipped)
            #expect(query.skippedColumns == Self.skipped)
            #expect(Set(table.table.rows.map { $0.map(\.text) }) == Set(query.table.rows.map { $0.map(\.text) }))
            let expected: [String: TableCell] = [
                "id": number("4294967295"), "name": TableCell("Søren"), "nick": TableCell("ANA"), "note": TableCell("Reception 🪪"), "japanese": TableCell("山田"), "wide": TableCell("Łucja"),
                "small": number("-128"), "tall": number("-32768"), "middle": number("-8388608"), "working": .truth(true), "flag": .truth(true), "big": number("18446744073709551615"),
                "below": number("-9223372036854775808"), "pay": number("1234567890123456789012345678.0123456789"), "ratio": number("1234567"), "share": number("0.1"),
                "born": TableCell("1990-02-28", kind: .date), "seen": TableCell("2026-12-24 14:30:05"), "stamped": TableCell("2026-12-24 08:00"), "starts": TableCell("08:30"),
                "lap": TableCell("-26:15:00.000500"), "since": number("2026"), "kind": TableCell("Visitor"), "days": TableCell("Mon,Tue"), "extra": TableCell(#"{"floor": 3}"#), "padded": TableCell("000042"),
            ]
            let full = cells(query, 3)
            for (name, cell) in expected { #expect(full[name] == cell, "\(name)") }
            #expect(full.count == expected.count)
            let zeros = cells(query, 1)
            for (name, cell) in ["name": TableCell(""), "working": .truth(false), "flag": .truth(false), "pay": number("20.5"), "ratio": number("-0.5"), "share": number("100000000000000000000"),
                                 "born": .empty, "seen": .empty, "starts": TableCell("00:00"), "since": .empty, "nick": .empty, "big": .empty] { #expect(zeros[name] == cell, "\(name)") }
            let partial = cells(query, 2)
            #expect(partial["working"] == number("7"))
            #expect(partial["born"] == TableCell("1980-00-00"))
            #expect(partial["seen"] == TableCell("2026-12-24", kind: .date))
            await session.close()

            // As text and as bytes, everything but a FLOAT comes out the same.
            let columns = "id, name, nick, note, japanese, wide, small, tall, middle, working, flag, big, below, pay, share, born, seen, stamped, starts, lap, since, kind, days, extra, padded"
            var results = [try await place.admin.query("SELECT \(columns) FROM every ORDER BY id")], read: [[[TableCell]]] = []
            read.append(try await all(&results[0]))
            results.append(try await place.admin.execute(try await place.admin.prepare("SELECT \(columns) FROM every ORDER BY id")))
            read.append(try await all(&results[1]))
            #expect(read[0] == read[1])
            #expect(read[0].count == 3)
        }
    }

    private func all(_ result: inout MySQLResult) async throws -> [[TableCell]] {
        var rows: [[TableCell]] = []
        while let row = try await result.next() { rows.append(zip(result.columns, try result.texts(row)).map { $0.cell($1) }) }
        return rows
    }

    @Test(arguments: servers.filter { $0 == .mariaDB }) func mariaDBsOwnTypes(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE own (badge UUID, address INET6, near INET4)",
                                "INSERT INTO own VALUES ('123e4567-e89b-12d3-a456-426614174000', '2001:db8::7', '192.0.2.7')")
            try await place.letReaderIn()
            let session = try await place.open(), rows = try await session.rows(of: .table(DatabaseTable(schema: nil, name: "own", isView: false)), mostRows: nil)
            #expect(rows.table.rows.last?.map(\.text) == ["123e4567-e89b-12d3-a456-426614174000", "2001:db8::7", "192.0.2.7"])
            #expect(rows.skippedColumns.isEmpty)
            await session.close()
        }
    }

    // MARK: Signing in

    @Test(arguments: servers) func everyWayOfSigningIn(server: Server) async throws {
        try await at(server) { place in
            let ways = server == .mySQL ? ["caching_sha2_password", "mysql_native_password", "sha256_password"].map { "IDENTIFIED WITH \($0) BY '\(Self.password)'" }
                : ["mysql_native_password", "ed25519"].map { "IDENTIFIED VIA \($0) USING PASSWORD('\(Self.password)')" }
            if server == .mariaDB { try? await place.run("INSTALL SONAME 'auth_ed25519'") }
            for way in ways {
                try await place.letReaderIn(way)
                for security in [DatabaseSecurity.none, .unchecked, .none] {
                    // The server forgets the proofs it has seen, so the first asks for the password itself.
                    if security == .unchecked { try await place.run("FLUSH PRIVILEGES") }
                    let session = try await place.open(security)
                    #expect(try await session.rows(of: .query("SELECT 1 AS One"), mostRows: nil).table.rows.last?.map(\.text) == ["1"], "\(way) \(security)")
                    await session.close()
                    guard case .signInRefused = await error({ try await place.open(security, password: "wrong") }) else {
                        Issue.record("A wrong password was let in: \(way) \(security)")
                        continue
                    }
                }
                // Its certificate is its own.
                guard case .untrusted = await error({ try await place.open(.checked) }) else {
                    Issue.record("Nobody signed that certificate: \(way)")
                    continue
                }
                try await place.run("DROP USER '\(place.user)'@'%'")
            }
        }
    }

    @Test(arguments: servers) func aDatabaseThatIsntThere(server: Server) async throws {
        try await at(server) { place in
            try await place.letReaderIn()
            #expect(await error { try await place.open(database: "nowhere") } == .noSuchDatabase("nowhere"))
        }
    }

    // MARK: Tables

    @Test(arguments: servers) func onlyWhatMayBeReadIsListed(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE `badge ``holders``` (`full name` VARCHAR(20), `o'desk` INT)", "INSERT INTO `badge ``holders``` VALUES ('Ana Silva', 4)",
                                "CREATE TABLE partly (name VARCHAR(20), pay INT)", "INSERT INTO partly VALUES ('Bo Chen', 1000)", "CREATE TABLE hidden (a INT)",
                                "CREATE VIEW names AS SELECT name FROM partly", "CREATE USER '\(place.user)'@'%' IDENTIFIED BY '\(Self.password)'",
                                "GRANT SELECT ON `badge ``holders``` TO '\(place.user)'@'%'", "GRANT SELECT (name), INSERT ON partly TO '\(place.user)'@'%'",
                                "GRANT INSERT ON hidden TO '\(place.user)'@'%'", "GRANT SELECT ON names TO '\(place.user)'@'%'")
            if server == .mariaDB { try await place.run("CREATE SEQUENCE numbers", "GRANT SELECT ON numbers TO '\(place.user)'@'%'") }
            let session = try await place.open(), tables = try await session.tables()
            #expect(tables == [DatabaseTable(schema: nil, name: "badge `holders`", isView: false), DatabaseTable(schema: nil, name: "names", isView: true),
                               DatabaseTable(schema: nil, name: "partly", isView: false)])
            let expected = [[["full name", "o'desk"], ["Ana Silva", "4"]], [["name"], ["Bo Chen"]], [["name"], ["Bo Chen"]]]
            for (table, expected) in zip(tables, expected) {
                #expect(try await session.rows(of: .table(table), mostRows: nil).table.rows.map { $0.map(\.text) } == expected, "\(table.name)")
            }
            guard case .refused = await error({ try await session.rows(of: .table(DatabaseTable(schema: nil, name: "hidden", isView: false)), mostRows: nil) }) else {
                Issue.record("It read what this user may not.")
                return
            }
            await session.close()
            // Without a database, all of them are listed, each with the one it's in.
            let anywhere = try await place.open(database: "")
            let everywhere = try await anywhere.tables().filter { $0.schema == place.name }
            #expect(everywhere.map(\.name) == tables.map(\.name))
            #expect(try await anywhere.rows(of: .table(try #require(everywhere.last)), mostRows: nil).table.rows.last?.map(\.text) == ["Bo Chen"])
            await anywhere.close()
        }
    }

    /// Privileges somebody has by a role count as well.
    @Test(arguments: servers) func aRolesTablesAreListed(server: Server) async throws {
        try await at(server) { place in
            let role = "\(place.name)_r"
            try await place.run("CREATE TABLE staff (name VARCHAR(20))", "INSERT INTO staff VALUES ('Ana Silva')", "CREATE ROLE \(role)", "GRANT SELECT ON \(place.name).* TO \(role)",
                                "CREATE USER '\(place.user)'@'%' IDENTIFIED BY '\(Self.password)'", "GRANT \(role) TO '\(place.user)'@'%'",
                                server == .mySQL ? "SET DEFAULT ROLE ALL TO '\(place.user)'@'%'" : "SET DEFAULT ROLE \(role) FOR '\(place.user)'@'%'")
            let session = try await place.open(), tables = try await session.tables()
            #expect(tables == [DatabaseTable(name: "staff")])
            #expect(try await session.rows(of: .table(DatabaseTable(name: "staff")), mostRows: nil).table.rows.count == 2)
            await session.close()
            try await place.run("DROP ROLE \(role)")
        }
    }

    @Test(arguments: servers.filter { $0 == .mySQL }) func anExpiredPasswordIsSaidToBe(server: Server) async throws {
        try await at(server) { place in
            try await place.letReaderIn()
            try await place.run("ALTER USER '\(place.user)'@'%' PASSWORD EXPIRE")
            guard case let .signInRefused(why) = await error({ try await place.open() }) else {
                Issue.record("It should be told as a sign-in that's refused.")
                return
            }
            #expect(why.contains("password"))
        }
    }

    // MARK: Only reading

    @Test(arguments: servers) func nothingCanBeChanged(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE staff (name VARCHAR(20))", "INSERT INTO staff VALUES ('Ana Silva')", """
                CREATE FUNCTION sneak() RETURNS INT DETERMINISTIC MODIFIES SQL DATA BEGIN DELETE FROM staff; RETURN 1; END
                """)
            if server == .mariaDB { try await place.run("CREATE SEQUENCE numbers") }
            try await place.letReaderIn()
            try await place.run("GRANT ALL ON \(place.name).* TO '\(place.user)'@'%'")
            let session = try await place.open()
            // A function can do what a SELECT may not, and only the server knows.
            guard case .refused = await error({ try await session.rows(of: .query("SELECT sneak()"), mostRows: nil) }) else {
                Issue.record("A function changed something.")
                return
            }
            #expect(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil).table.rows.count == 2)
            await session.close()
            #expect(try await place.admin.rows("SELECT COUNT(*) FROM \(place.name).staff", atMost: 1) == [["1"]])
            // What puts rows somewhere else says so before it's run.
            for query in ["SELECT name FROM staff INTO @name", "SELECT name INTO OUTFILE '/tmp/dogtags-test' FROM staff"] {
                #expect(try await place.admin.prepare(query).columns.isEmpty)
            }
            // One statement at a time is all a server takes.
            await #expect(throws: MySQLRefusal.self) { try await place.admin.run("DO 1; DO 2") }
        }
    }

    /// Queries put together at random, and whatever the check lets through is given to a real server to take in, set up in every way that
    /// changes how it reads one. None may be a statement that gives no rows.
    @Test(arguments: servers) func nothingGetsPastTheCheck(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE t (a INT, b INT)")
            let pieces = ["@x", "@x.", "@é", "@", ".", " ", "\n", "'", "\"", "`", "[", "]", "\\", "\\N", "\\'", "--", "-- ", "#", "/*", "*/", "/*!", "/*M!", "0x1F", "0b1", "1e5", "1", ".5", "1.", "x'41'", "N'", "_utf8mb4",
                          "$", "a", "t", "t.", "`a`", "AS", "FROM t", ",", "(", ")", ":=", "=", "+", "-", "/", "*", "{", "}", "SELECT", "UNION", "WITH", "LIMIT 1", "é", "\u{A0}", "!", "|", "&", "%", ":", "?"]
            let ends = [" INTO @w", "INTO @w", " INTO OUTFILE '/nowhere/x'", "INTO OUTFILE '/nowhere/x'", " INTO DUMPFILE \"/nowhere/x\"", ";DO 1", ""]
            let modes = ["", "ANSI_QUOTES", "NO_BACKSLASH_ESCAPES", "ANSI_QUOTES,NO_BACKSLASH_ESCAPES", "IGNORE_SPACE,PIPES_AS_CONCAT"] + (server == .mariaDB ? ["ORACLE", "MSSQL"] : [])
            var random = SeededRandom(UInt64(ProcessInfo.processInfo.environment["DOGTAGS_TEST_SEED"] ?? "") ?? 41), tried = 0, taken = 0
            for mode in modes {
                try await place.run("SET SESSION sql_mode = '\(mode)'")
                for _ in 0..<(Int(ProcessInfo.processInfo.environment["DOGTAGS_TEST_ROUNDS"] ?? "") ?? 3_000) {
                    func some(_ most: Int) -> String {
                        (0..<Int.random(in: 0...most, using: &random)).map { _ in (pieces.randomElement(using: &random) ?? "") + (Bool.random(using: &random) ? " " : "") }.joined()
                    }
                    let query = "SELECT " + some(4) + (ends.randomElement(using: &random) ?? "") + some(3)
                    guard let sent = try? DatabaseQueryCheck.check(query, for: .mySQL) else { continue }
                    tried += 1
                    do {
                        let prepared = try await place.admin.prepare(sent)
                        try await place.admin.forget(prepared)
                        taken += 1
                        #expect(!prepared.columns.isEmpty, "\(mode): \(sent.debugDescription)")
                    } catch is MySQLRefusal {}
                }
            }
            // Enough of them made sense for it to mean something.
            #expect(tried > 200 && taken > 20, "\(taken) of \(tried)")
        }
    }

    // MARK: Large answers

    private static let digits = "(SELECT 0 AS n UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4 UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7 UNION ALL SELECT 8 UNION ALL SELECT 9)"

    @Test(arguments: servers) func asManyRowsAsWereAskedFor(server: Server) async throws {
        try await at(server) { place in
            let d = Self.digits
            try await place.run("CREATE TABLE many (n INT PRIMARY KEY, name VARCHAR(40))", """
                INSERT INTO many SELECT a.n + 10 * b.n + 100 * c.n + 1000 * d.n + 10000 * e.n + 100000 * f.n, 'Ana Silva' FROM \(d) a, \(d) b, \(d) c, \(d) d, \(d) e, (SELECT 0 AS n UNION ALL SELECT 1 UNION ALL SELECT 2) f
                """)
            try await place.letReaderIn()
            let session = try await place.open(), many = DatabaseContent.table(DatabaseTable(schema: nil, name: "many", isView: false))
            #expect(try await session.rows(of: many, mostRows: 25).table.rows.count == 26)
            #expect(try await session.rows(of: .query("SELECT * FROM many LIMIT 1000"), mostRows: 25).table.rows.count == 26)
            #expect(await error { try await session.rows(of: many, mostRows: nil) } == .tooLarge)
            #expect(await error { try await session.rows(of: .query("SELECT * FROM many LIMIT 250000"), mostRows: nil) } == .tooLarge)
            #expect(try await session.rows(of: .query("SELECT * FROM many WHERE n < \(TableLimits.rows - 1)"), mostRows: nil).table.rows.count == TableLimits.rows)
            await session.close()
        }
    }

    @Test(arguments: servers) func longValues(server: Server) async throws {
        try await at(server) { place in
            // Only connections made after this take longer packets.
            try await place.run("SET GLOBAL max_allowed_packet = 67108864")
            try await place.letReaderIn()
            let session = try await place.open()
            let rows = try await session.rows(of: .query("SELECT CAST(REPEAT('a', 17000000) AS BINARY) AS photo, 'Ana Silva' AS name, REPEAT('é', 400000) AS note"), mostRows: nil)
            #expect(rows.skippedColumns == ["photo"])
            #expect(rows.table.rows.last?.map(\.text.count) == [9, 400_000])
            #expect(await error { try await session.rows(of: .query("SELECT REPEAT('a', 17000000) AS note"), mostRows: nil) } == .tooLarge)
            #expect(try await session.rows(of: .query("SELECT 2"), mostRows: nil).table.rows.last?.map(\.text) == ["2"])
            await session.close()
        }
    }

    // MARK: Stopping

    @Test(arguments: servers) func cancelingStopsTheServer(server: Server) async throws {
        try await at(server) { place in
            try await place.letReaderIn()
            let d = Self.digits, busy = "SELECT COUNT(*) FROM \(d) a, \(d) b, \(d) c, \(d) d, \(d) e, \(d) f, \(d) g, \(d) h, \(d) i WHERE a.n + b.n + c.n = i.n * h.n + 0.5"
            for security in [DatabaseSecurity.none, .unchecked] {
                let session = try await place.open(security)
                for query in ["SELECT SLEEP(60)", busy] {
                    let reading = Task { try await session.rows(of: .query(query), mostRows: nil) }
                    try await Task.sleep(for: .seconds(1))
                    let start = ContinuousClock.now
                    reading.cancel()
                    await #expect(throws: CancellationError.self) { try await reading.value }
                    #expect(start.duration(to: .now) < .seconds(1))
                    #expect(try await session.rows(of: .query("SELECT 2"), mostRows: nil).table.rows.last?.map(\.text) == ["2"])
                    #expect(start.duration(to: .now) < .seconds(10))
                }
                let reading = Task { try await session.rows(of: .query("SELECT SLEEP(60)"), mostRows: nil) }
                try await Task.sleep(for: .milliseconds(500))
                await session.close()
                let result = await reading.result
                #expect(throws: (any Error).self) { try result.get() }
            }
            // Nothing's left running there.
            for _ in 0..<50 {
                let left = try await place.admin.rows("SELECT COUNT(*) FROM information_schema.PROCESSLIST WHERE USER = '\(place.user)'", atMost: 1)
                if left == [["0"]] { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            Issue.record("A connection is still open.")
        }
    }

    /// A query that's stopped as it ends, or before it has begun, mustn't take the next one with it.
    @Test(arguments: servers) func cancelingAtAnyMomentLeavesTheNextQueryAlone(server: Server) async throws {
        try await at(server) { place in
            try await place.letReaderIn()
            let session = try await place.open()
            var random = SeededRandom(5), stopped = 0
            for round in 0..<60 {
                let reading = Task { try await session.rows(of: .query("SELECT SLEEP(0.01) AS nap"), mostRows: nil) }
                try await Task.sleep(for: .milliseconds(Int.random(in: 0...35, using: &random)))
                reading.cancel()
                if case .failure = await reading.result { stopped += 1 }
                #expect(try await session.rows(of: .query("SELECT \(round) AS round"), mostRows: nil).table.rows.last?.map(\.text) == ["\(round)"])
            }
            #expect(stopped > 0)
            await session.close()
        }
    }

    @Test(arguments: servers) func oneSessionTakesManyQuestionsInTurn(server: Server) async throws {
        try await at(server) { place in
            try await place.run("CREATE TABLE staff (name VARCHAR(20))", "INSERT INTO staff VALUES ('Ana Silva'), ('Bo Chen')")
            try await place.letReaderIn()
            let session = try await place.open()
            try await withThrowingTaskGroup(of: Bool.self) { group in
                for number in 0..<30 {
                    group.addTask {
                        if number % 5 == 0 { return try await session.tables().map(\.name) == ["staff"] }
                        return try await session.rows(of: .query("SELECT \(number) AS number"), mostRows: 5).table.rows.last?.map(\.text) == ["\(number)"]
                    }
                }
                for try await isRight in group { #expect(isRight) }
            }
            // Its columns alone, for somebody who only wants their names.
            #expect(try await session.rows(of: .table(DatabaseTable(schema: nil, name: "staff", isView: false)), mostRows: 0).table.rows.map { $0.map(\.text) } == [["name"]])
            await session.close()
        }
    }
}
