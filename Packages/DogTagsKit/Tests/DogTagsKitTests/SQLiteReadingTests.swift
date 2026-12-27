import Foundation
import SQLite3
import Testing
@testable import DogTagsKit

/// What comes out of SQLite files, whose columns may hold anything whatever they're declared as.
@Suite(.timeLimit(.minutes(3))) struct SQLiteReadingTests {
    private static func problem(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? DatabaseError
        }
    }

    private static func texts(_ rows: DatabaseRows) -> [[String]] { rows.table.rows.map { $0.map(\.text) } }
    private static let lisbon = TimeZone(identifier: "Europe/Lisbon")!, newYork = TimeZone(identifier: "America/New_York")!

    /// Reads one column's values, given as SQL.
    private static func column(_ declaration: String, _ values: [String], timeZone: TimeZone = lisbon, more: String = "") async throws -> (cells: [TableCell], isSkipped: Bool) {
        let folder = try SQLiteTestFolder()
        let file = try folder.make("a.db", "CREATE TABLE t (id INTEGER PRIMARY KEY, x \(declaration)); \(more)" + values.map { "INSERT INTO t (x) VALUES (\($0));" }.joined())
        let rows = try await SQLiteSession.open(file, timeZone: timeZone).rows(of: .table(DatabaseTable(name: "t")), mostRows: nil)
        return (rows.table.rows.dropFirst().map { $0.count > 1 ? $0[1] : .empty }, rows.skippedColumns == ["x"])
    }

    // MARK: Values

    @Test func valuesAreAsTheyAre() async throws {
        let values = ["7", "-9223372036854775807", "1250.5", "5.0", "0.1", "1e20", "1e300", "9e999", "'007'", "' Ana '", "'é 👩🏽‍🚀'", "NULL", "''", "TRUE"]
        let cells = try await Self.column("", values).cells
        #expect(cells.map(\.text) == ["7", "-9223372036854775807", "1250.5", "5", "0.1", "100000000000000000000", "1e+300", "Infinity", "007", " Ana ", "é 👩🏽‍🚀", "", "", "1"])
        #expect(cells.map(\.kind) == [.number, .number, .number, .number, .number, .number, .text, .text, .text, .text, .text, .text, .text, .number])
        // SQLite makes numbers of what's in a column for them itself.
        #expect(try await Self.column("DECIMAL(10, 2)", ["'12.50'", "'twelve'", "3"]).cells.map(\.text) == ["12.5", "twelve", "3"])
        #expect(try await Self.column("TEXT", ["12.5", "'0012'", "'2026-12-24'"]).cells.allSatisfy { $0.kind == .text })
    }

    @Test func yesAndNoAreToldFromNumbers() async throws {
        #expect(try await Self.column("BOOLEAN", ["1", "0", "NULL", "'yes'"]).cells.map(\.text) == ["TRUE", "FALSE", "", "yes"])
        #expect(try await Self.column("BOOL", ["1", "2"]).cells.map(\.text) == ["1", "2"])
        #expect(try await Self.column("INTEGER", ["1", "0"]).cells.map(\.text) == ["1", "0"])
    }

    @Test(arguments: [
        ("BLOB", ["x'FFD8FF'", "NULL"], true), ("BLOB", ["NULL"], true), ("BLOB", [], true), ("BLOB", ["'text'"], false), ("BLOB", ["'text'", "x'00'"], true), ("", ["x'FFD8FF'"], true), ("TEXT", ["'a'", "x'00FF'"], true),
        ("VARBINARY(16)", ["x'41'"], true), ("TEXT", ["CAST('Ana Silva' AS BLOB)"], false), ("TEXT", ["NULL"], false), ("TEXT", ["x''"], false),
    ] as [(String, [String], Bool)]) func picturesAreLeftOutByName(declaration: String, values: [String], isSkipped: Bool) async throws {
        let column = try await Self.column(declaration, values)
        #expect(column.isSkipped == isSkipped)
        if !isSkipped { #expect(column.cells.map(\.text) == [values[0] == "NULL" || values[0] == "x''" ? "" : values[0] == "'text'" ? "text" : "Ana Silva"]) }
    }

    // MARK: Dates

    @Test(arguments: [
        // As text.
        ("DATE", ["'2026-12-24'", "NULL", "'soon'", "'2026-02-30'"], ["2026-12-24", "", "soon", "2026-02-30"]),
        ("DATETIME", ["'2026-12-24 14:30:05.123'", "'2026-12-24T14:30Z'", "'2026-12-24 00:00:00'", "'2026-12-24 14:30:00 +0000'", "'2026-12-24 08:00 to 12:00'", "'2026-12-24 24:00'"],
         ["2026-12-24 14:30:05", "2026-12-24 14:30", "2026-12-24", "2026-12-24 14:30", "2026-12-24 08:00 to 12:00", "2026-12-24 24:00"]),
        // Seconds and thousandths of them since 1970, where it's summer in Lisbon and where it isn't.
        ("DATETIME", ["1782907200", "1798122600", "0", "NULL"], ["2026-07-01 13:00", "2026-12-24 14:30", "0", ""]), ("TIMESTAMP", ["1798122600123", "-1"], ["2026-12-24 14:30", "1970-01-01 00:59:59"]),
        ("DATETIME", ["1798122600.5"], ["2026-12-24 14:30"]),
        // All at midnight in Greenwich, they're days, wherever this is.
        ("DATE", ["1798070400", "631152000", "-86400"], ["2026-12-24", "1990-01-01", "1969-12-31"]), ("DATE", ["1782864000000"], ["2026-07-01"]),
        // They could be counted from 1970 or from 2001.
        ("DATETIME", ["788918400", "631152000"], ["788918400", "631152000"]),
        // Days as SQLite counts them.
        ("DATETIME", ["julianday('2026-12-24 14:30:00')", "julianday('1985-03-12')", "2461398.5"], ["2026-12-24 14:30", "1985-03-12", "2026-12-24"]),
        // Written as one number.
        ("DATE", ["20261224", "19850312"], ["2026-12-24", "1985-03-12"]), ("DATE", ["20261224", "20261324"], ["20261224", "20261324"]),
        // It could be anything.
        ("DATE", ["45000"], ["45000"]), ("DATE", ["1e300"], ["1e+300"]), ("DATE", ["9e999"], ["Infinity"]), ("DATE", ["9223372036854775807", "-9223372036854775807"], ["9223372036854775807", "-9223372036854775807"]), ("DATE", ["0"], ["0"]),
        // Not declared as one, it isn't.
        ("INTEGER", ["1798122600"], ["1798122600"]), ("REAL", ["2461398.5"], ["2461398.5"]), ("TIME", ["'08:30:00'", "30600"], ["08:30:00", "30600"]),
    ] as [(String, [String], [String])]) func datesAreToldWhenItsCertain(declaration: String, values: [String], expected: [String]) async throws {
        #expect(try await Self.column(declaration, values).cells.map(\.text) == expected)
    }

    @Test func aDayIsTheSameEverywhere() async throws {
        #expect(try await Self.column("DATE", ["1798070400"], timeZone: Self.newYork).cells.map(\.text) == ["2026-12-24"])
        #expect(try await Self.column("DATETIME", ["1798122600"], timeZone: Self.newYork).cells.map(\.text) == ["2026-12-24 09:30"])
        // With one that isn't at midnight among them, they're moments, and this one was the evening before.
        #expect(try await Self.column("DATETIME", ["1798070400", "1798122600"], timeZone: Self.newYork).cells.map(\.text) == ["2026-12-23 19:00", "2026-12-24 09:30"])
        #expect(try await Self.column("DATE", ["1798070400"]).cells.first?.kind == .date)
    }

    @Test func coreDataCountsFrom2001() async throws {
        let isCoreData = "CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER);"
        #expect(try await Self.column("TIMESTAMP", ["819815400", "-520000000.5"], more: isCoreData).cells.map(\.text) == ["2026-12-24 14:30", "1984-07-10 12:33:19"])
        #expect(try await Self.column("TIMESTAMP", ["819763200"], timeZone: Self.newYork, more: isCoreData).cells.map(\.text) == ["2026-12-24"])
        #expect(try await Self.column("INTEGER", ["819815400"], more: isCoreData).cells.map(\.text) == ["819815400"])
    }

    // MARK: Tables and queries

    @Test func tablesAreListed() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("a.db", #"""
            CREATE TABLE "Staff ""List""" (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, hidden GENERATED ALWAYS AS (name || '!')); INSERT INTO "Staff ""List""" (name) VALUES ('Ana Silva');
            CREATE TABLE badges (x PRIMARY KEY) WITHOUT ROWID; CREATE VIEW all_names AS SELECT name FROM "Staff ""List"""; CREATE VIRTUAL TABLE words USING fts5(text); CREATE INDEX i ON "Staff ""List""" (name); ANALYZE;
            """#)
        let session = try await Databases.open(file: file), tables = try await session.tables()
        #expect(tables == [DatabaseTable(name: "all_names", isView: true), DatabaseTable(name: "badges"), DatabaseTable(name: "Staff \"List\""), DatabaseTable(name: "words")])
        for table in tables { _ = try await session.rows(of: .table(table), mostRows: nil) }
        #expect(Self.texts(try await session.rows(of: .table(tables[2]), mostRows: nil)) == [["id", "name", "hidden"], ["1", "Ana Silva", "Ana Silva!"]])
        guard case .refused = await Self.problem({ try await session.rows(of: .table(DatabaseTable(name: "nowhere")), mostRows: nil) }) else { Issue.record("read"); return }
        await session.close()
        await session.close()
        #expect(await Self.problem { try await session.tables() } == .lost)
    }

    @Test func queriesOnlyRead() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("a.db", "CREATE TABLE staff (name TEXT, hired DATE); INSERT INTO staff VALUES ('Ana Silva', 1798070400), ('Bo Chen', NULL); CREATE TRIGGER t AFTER INSERT ON staff BEGIN DELETE FROM staff; END;")
        let session = try await SQLiteSession.open(file), before = try Data(contentsOf: file)
        #expect(Self.texts(try await session.rows(of: .query("SELECT name AS who, hired, hired + 1, count(*) OVER () FROM staff ORDER BY name DESC; -- all"), mostRows: 1)) == [["who", "hired", "hired + 1", "count(*) OVER ()"], ["Bo Chen", "", "", "2"]])
        #expect(Self.texts(try await session.rows(of: .query("VALUES (1, 'a'), (2, 'b')"), mostRows: nil)) == [["column1", "column2"], ["1", "a"], ["2", "b"]])
        #expect(Self.texts(try await session.rows(of: .query("WITH a AS (SELECT 1 x) SELECT * FROM a WHERE x > 1"), mostRows: nil)) == [["x"]])
        for query in ["DELETE FROM staff", "SELECT 1; SELECT 2", "PRAGMA journal_mode = WAL", "ATTACH 'x' AS y", ""] { #expect(await Self.problem { try await session.rows(of: .query(query), mostRows: nil) } == .notASelect) }
        for (query, words) in [("SELECT nmae FROM staff", "nmae"), ("SELECT * FROM stafff", "stafff"), ("SELECT FROM", "syntax"), ("SELECT load_extension('x')", ""),
                               ("SELECT writefile('x', 'y')", "")] {
            guard case let .refused(said) = await Self.problem({ try await session.rows(of: .query(query), mostRows: nil) }) else { Issue.record("\(query)"); continue }
            #expect(words.isEmpty || said.contains(words), "\(said)")
        }
        for query in ["SELECT * FROM staff WHERE name = ?", "SELECT :name"] {
            guard case let .unsupported(said) = await Self.problem({ try await session.rows(of: .query(query), mostRows: nil) }) else { Issue.record("\(query)"); continue }
            #expect(said.contains("leaves a value open"))
        }
        // What went wrong with a row doesn't come with what's in it.
        for query in ["SELECT json(name) FROM staff", "SELECT json_extract('{}', name) FROM staff", "SELECT name FROM staff WHERE name MATCH name"] {
            guard case let .refused(said) = await Self.problem({ try await session.rows(of: .query(query), mostRows: nil) }) else { Issue.record("\(query)"); continue }
            #expect(!said.contains("Ana") && !said.contains("Bo"), "\(said)")
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(try folder.names() == ["a.db"])
    }

    /// Queries put together at random: whatever the check lets through and SQLite takes for one only reads, gives columns, and is all there is.
    @Test func whatTheCheckLetsThroughOnlyReads() async throws {
        let folder = try SQLiteTestFolder()
        var random = SeededRandom(UInt64(ProcessInfo.processInfo.environment["DOGTAGS_TEST_SEED"] ?? "") ?? 41), database: OpaquePointer?, taken = 0
        #expect(sqlite3_open(try folder.make("a.db", "CREATE TABLE names (a, x);").path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        let pieces = ["1", "a", "x", "'", "''", "\"", "\"\"", "`", "[", "]", "]]", "\\", "\\'", "$", "$a(", "$a::b(", "@a", "@", ":a", ":", "#", "?", "?1", "x'1F'", "x'", "--", "/*", "*/", "\n", "\r", "\u{A0}", "\u{B}", "\u{C}", "é", ".", ",", "(", ")", "1.", ".5", "1e5", "1e", "0x1F", "0x",
                      "1_0", "+", "-", "->", "->>", "*", "/", "|", "||", ";", "AS", "FROM names", "FROM", "names", "SELECT", "SELECT 1", "UNION", "ALL", "WITH a AS (", "DELETE FROM names", "RETURNING *", "UPDATE", "VALUES (1)", "REPLACE", "INTO", "CASE", "END", "IN", "NOT", "NULL", "WHERE 1", "LIMIT 1"]
        let ends = ["", "; DELETE FROM names", "; DELETE FROM names --'", "; DELETE FROM names /*", "; PRAGMA user_version = 1 --]", " UNION DELETE FROM names", "; COMMIT"]
        for round in 0..<40_000 {
            func some(_ most: Int) -> String { (0..<Int.random(in: 0...most, using: &random)).map { _ in (pieces.randomElement(using: &random) ?? "") + (Bool.random(using: &random) ? " " : "") }.joined() }
            let start = round.isMultiple(of: 5) ? "WITH q AS (SELECT 1) " : "", query = start + "SELECT " + some(5) + (ends.randomElement(using: &random) ?? "") + some(3)
            guard let checked = try? DatabaseQueryCheck.check(query, for: .sqlite) else { continue }
            var statement: OpaquePointer?, rest = ""
            defer { sqlite3_finalize(statement) }
            let isTaken = checked.withCString { text in
                var end: UnsafePointer<CChar>?
                defer { rest = end.map { String(cString: $0) } ?? "" }
                return sqlite3_prepare_v2(database, text, -1, &statement, &end) == SQLITE_OK
            }
            guard isTaken else { continue }
            taken += 1
            #expect(sqlite3_stmt_readonly(statement) != 0 && sqlite3_column_count(statement) > 0 && rest.trimmed.isEmpty, "\(checked.debugDescription)")
        }
        #expect(taken > 100, "\(taken)")
    }

    @Test func aQueryAsDeepAsItGetsIsNoTrouble() async throws {
        let folder = try SQLiteTestFolder(), session = try await SQLiteSession.open(try folder.make("a.db", "CREATE TABLE t (x);"))
        for (open, close) in [("(", ")"), ("abs(", ")"), ("NOT ", ""), ("- ", ""), ("(SELECT ", ")"), ("1 + ", ""), ("CASE WHEN 1 THEN ", " END")] {
            for count in [50, 900, 20_000] { _ = await Self.problem { try await session.rows(of: .query("SELECT " + String(repeating: open, count: count) + "1" + String(repeating: close, count: count)), mostRows: nil) } }
        }
        let many = "SELECT 1" + String(repeating: " UNION ALL SELECT 1", count: 5_000)
        _ = await Self.problem { try await session.rows(of: .query(many), mostRows: nil) }
        #expect(try await session.tables().count == 1)
    }

    // MARK: Limits

    @Test func limitsAreKept() async throws {
        let folder = try SQLiteTestFolder(), session = try await SQLiteSession.open(try folder.make("a.db", "CREATE TABLE t (x);"))
        func numbers(_ count: Int, _ what: String = "x") -> DatabaseContent { .query("WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n LIMIT \(count)) SELECT \(what) FROM n") }
        for most in [0, 1, 7] { #expect(try await session.rows(of: numbers(1_000_000_000), mostRows: most).table.rows.count == most + 1) }
        #expect(try await session.rows(of: numbers(5), mostRows: 50).table.rows.count == 6)
        #expect(try await session.rows(of: numbers(TableLimits.rows - 1), mostRows: nil).table.rows.count == TableLimits.rows)
        for most in [nil, TableLimits.rows, Int.max] { #expect(await Self.problem { try await session.rows(of: numbers(TableLimits.rows), mostRows: most) } == .tooLarge) }
        #expect(await Self.problem { try await session.rows(of: numbers(1_000, "hex(zeroblob(400000))"), mostRows: nil) } == .tooLarge)
        #expect(await Self.problem { try await session.rows(of: numbers(1, "hex(zeroblob(4000000))"), mostRows: nil) } == .tooLarge)
        #expect(await Self.problem { try await session.rows(of: numbers(1, "hex(zeroblob(900000000))"), mostRows: nil) } == .tooLarge)
        // Nor is it made just to be counted.
        #expect(await Self.problem { try await session.rows(of: numbers(1, "length(printf('%.*c', 900000000, 'x'))"), mostRows: nil) } == .tooLarge)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT " + (0...TableLimits.columns).map(String.init).joined(separator: ", ")), mostRows: nil) } == .tooLarge)
    }

    /// Somebody's view may go on without ever giving a row.
    @Test func whatNeverEndsIsStopped() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("a.db", "CREATE VIEW forever AS WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n) SELECT x FROM n WHERE x < 0;")
        let session = try await SQLiteSession.open(file), forever = DatabaseContent.table(DatabaseTable(name: "forever"))
        #expect(try await session.tables() == [DatabaseTable(name: "forever", isView: true)])
        let reading = Task { try await session.rows(of: forever, mostRows: 10) }
        try await Task.sleep(for: .milliseconds(50))
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        // Others can go on meanwhile.
        let another = Task { try await session.rows(of: forever, mostRows: 10) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await session.tables().count == 1)
        await session.close()
        #expect(await Self.problem { try await another.value } == .lost)
        let hurried = try await SQLiteSession.open(file, patience: 0.3)
        #expect(await Self.problem { try await hurried.rows(of: forever, mostRows: nil) } == SQLiteStop.late)
    }

    /// Whoever cancels hears that, and never that the file was lost, however quickly SQLite stops.
    @Test func cancelingIsAlwaysSaidToBeThat() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("a.db", "CREATE VIEW forever AS WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n) SELECT x FROM n WHERE x < 0;")
        let session = try await SQLiteSession.open(file)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<64 {
                group.addTask {
                    for _ in 0..<100 {
                        let reading = Task { try await session.rows(of: .table(DatabaseTable(name: "forever")), mostRows: 10) }
                        try? await Task.sleep(for: .microseconds(Int.random(in: 0..<3_000)))
                        reading.cancel()
                        await #expect(throws: CancellationError.self) { try await reading.value }
                    }
                }
            }
        }
    }

    /// SQLite only hears that it's to stop in between the steps of a query, and one step can take hours: looking for a long text in another.
    @Test func oneLongStepIsntWaitedFor() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("a.db", "CREATE VIEW slow AS SELECT instr(printf('%.*c', 10000000, 'a'), printf('%.*c', 30000, 'a') || 'b') AS x;")
        let session = try await SQLiteSession.open(file, patience: 0.3), start = ContinuousClock.now
        #expect(await Self.problem { try await session.rows(of: .table(DatabaseTable(name: "slow")), mostRows: nil) } == SQLiteStop.late)
        #expect(ContinuousClock.now - start < .seconds(100))
    }

    /// The names, tables and views in a file are whatever somebody put there, and not only what SQLite itself would have made.
    @Test func whatASchemaSaysIsNoTrouble() async throws {
        let folder = try SQLiteTestFolder(), whole = "CREATE TABLE staff (name TEXT); INSERT INTO staff VALUES ('Ana Silva'); "
        let statements = [
            "CREATE VIEW a AS SELECT * FROM b; CREATE VIEW b AS SELECT * FROM a;", "CREATE VIEW a AS SELECT * FROM nowhere;", "CREATE VIEW a AS SELECT load_extension('/tmp/x');",
            "CREATE VIEW a AS SELECT * FROM pragma_journal_mode('delete');", "CREATE VIEW a AS SELECT * FROM pragma_user_version(7);", "CREATE VIEW a AS SELECT * FROM pragma_wal_checkpoint;",
            "CREATE VIEW a AS SELECT * FROM fts3_tokenizer;", "CREATE VIEW a AS SELECT fts3_tokenizer('simple', x'4141414141414141');", "CREATE VIEW a AS SELECT randomblob(9223372036854775807);",
            "CREATE VIEW a AS SELECT zeroblob(-1), char(1114112), printf('%.2147483647f', 1.0), printf('%*d', 2147483647, 1);", "CREATE TABLE a (x, y AS (hex(zeroblob(1000000000)))); INSERT INTO a (x) VALUES (1);",
            "CREATE VIEW a AS SELECT abs(-9223372036854775807 - 1);", "CREATE VIEW a AS SELECT 1; CREATE TRIGGER t INSTEAD OF INSERT ON a BEGIN SELECT 1; END;",
        ]
        // What it says of a table isn't true, or no sense. The number is the page the table starts on.
        let lies: [(page: UInt8, table: String)] = [(1, ""), (0, ""), (0x80, ""), (99, ""), (2, "CREATE TABLE other (x)"), (2, "nonsense"), (2, "CREATE TABLE staff (a, b, c)"), (2, "CREATE TABLE staff (a AS (a))"), (2, "CREATE VIEW staff AS SELECT 1"),
                                                    (0, "CREATE VIEW staff AS SELECT 1"), (2, "CREATE TABLE staff (((((((((("), (0, "CREATE VIRTUAL TABLE a USING b"), (2, "CREATE TABLE staff (n INT, n)"), (2, "\u{0}"), (2, "DROP TABLE staff"), (2, "CREATE TABLE\u{0}staff (n)")]
        let sql = "CREATE TABLE staff (name TEXT)"
        for index in 0..<(statements.count + lies.count) {
            let name = "\(index).db", app = try SQLiteTestApp(folder.file(name)), isLie = index >= statements.count
            try app.run(whole)
            if !isLie { try app.run(statements[index]) }
            app.close()
            if isLie {
                let lie = lies[index - statements.count]
                var bytes = try Data(contentsOf: folder.file(name))
                let place = try #require(bytes.range(of: Data(sql.utf8)))
                bytes[place.lowerBound - 1] = lie.page
                if !lie.table.isEmpty { bytes.replaceSubrange(place, with: Data(lie.table.padding(toLength: sql.count, withPad: " ", startingAt: 0).utf8)) }
                try bytes.write(to: folder.file(name))
            }
            let before = try Data(contentsOf: folder.file(name))
            do {
                let session = try await SQLiteSession.open(folder.file(name), patience: 20), listed = try await session.tables()
                if !isLie { #expect(Self.texts(try await session.rows(of: .table(DatabaseTable(name: "staff")), mostRows: nil)) == [["name"], ["Ana Silva"]]) }
                for table in listed + [DatabaseTable(name: "staff")] {
                    do { _ = try await session.rows(of: .table(table), mostRows: nil) } catch { #expect(error is DatabaseError, "\(index): \(error)") }
                }
                await session.close()
            } catch { #expect(isLie && error is DatabaseError, "\(index): \(error)") }
            #expect(try Data(contentsOf: folder.file(name)) == before)
            #expect(try folder.names().filter { $0.hasPrefix(name) } == [name])
        }
    }
}
