import Foundation
import Security
import Testing
@testable import DogTagsKit

/// The same against a real server, when there's one to try it on: `DOGTAGS_TEST_POSTGRES` says where, as "postgres://user:password@127.0.0.1:55411/postgres".
/// It has to be one made for this, since that user has to be its owner: the tests make a schema and three users of their own there. With
/// `DOGTAGS_TEST_POSTGRES_AUTHORITY`, a file with the certificate of who signed the server's, encryption is tried as well, and the older ways of
/// signing in, which the server has to ask "dogtags_md5" and "dogtags_plain" for.
@Suite(.enabled(if: PostgresTestServer.address != nil), .serialized, .timeLimit(.minutes(5))) struct PostgresServerTests {
    private static func problem(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? DatabaseError
        }
    }

    private static func texts(_ rows: DatabaseRows) -> [[String]] { rows.table.rows.map { $0.map(\.text) } }

    private func session() async throws -> PostgresSession {
        try await PostgresTestServer.prepare()
        return try await PostgresTestServer.open("dogtags_reader")
    }

    @Test func everyKindOfValueIsRead() async throws {
        let session = try await session()
        let rows = try await session.rows(of: .table(DatabaseTable(schema: "Dog Tags", name: "Staff \"List\"")), mostRows: nil)
        #expect(rows.skippedColumns == ["photo", "spot", "scans"])
        let texts = Self.texts(rows)
        #expect(texts[0] == ["id", "Full Name", "padded", "badge", "hired", "seen", "left_at", "starts", "is_active", "code", "tags", "extra", "shift", "level", "flag", "took", "paid", "ratio", "large", "days", "nothing"])
        // Noon in Greenwich, wherever the server is.
        let noon = Self.texts(try await session.rows(of: .query("SELECT to_char('2026-07-01 12:00:00+00'::timestamptz, 'YYYY-MM-DD HH24:MI')"), mostRows: nil)).last?.first ?? ""
        #expect(texts[1] == ["1", "Ana Silva", "ab", "1250.5", "2026-12-24", noon, "2026-12-24 14:30:05", "08:30", "TRUE", "3f2504e0-4f89-11d3-9a0c-0305e82c3301", "red, light green, a \"b\"", "{\"a\": [1, 2]}", "night", "3.5",
                              "TRUE", "1 year 2 mons 03:04:05", "$1,234.50", "0.1", "9223372036854775807", "2026-12-24, 2026-12-25"])
        #expect(texts[2] == ["2", "Bo Chen", "", "0", "infinity", "", "0044-03-15 12:00:00 BC", "24:00", "FALSE", "", "", "null", "day", "", "FALSE", "", "", "100000000000000000000", "-1"])
        #expect(texts.count == 3)
        #expect(rows.table.rows[1][3].kind == .number)
        #expect(rows.table.rows[1][4].kind == .date)
        // "secret" isn't this user's to read, and isn't mentioned.
        #expect(!texts[0].contains("secret"))
        await session.close()
    }

    @Test func queriesAreRead() async throws {
        let session = try await session()
        func texts(_ query: String, _ most: Int? = nil) async throws -> [[String]] { Self.texts(try await session.rows(of: .query(query), mostRows: most)) }
        #expect(try await texts("SELECT \"Full Name\" AS name, photo, badge FROM \"Dog Tags\".\"Staff \"\"List\"\"\" ORDER BY id DESC; -- all") == [["name", "badge"], ["Bo Chen", "0"], ["Ana Silva", "1250.5"]])
        #expect(try await texts("VALUES (1, 'a'), (2, NULL)") == [["column1", "column2"], ["1", "a"], ["2"]])
        #expect(try await texts("WITH a AS (SELECT 1 x) TABLE a") == [["x"], ["1"]])
        #expect(try await texts("(SELECT 1 a) UNION ALL (SELECT 2) ORDER BY 1 DESC") == [["a"], ["2"], ["1"]])
        #expect(try await texts("SELECT generate_series(1, 1000000000) g", 3) == [["g"], ["1"], ["2"], ["3"]])
        #expect(try await texts("SELECT 1 a WHERE false") == [["a"]])
        #expect(try await texts("SELECT 'it''s' a, $$x'y$$ b, E'c\\'d' c") == [["a", "b", "c"], ["it's", "x'y", "c'd"]])
        #expect(try await texts("SELECT current_setting('transaction_read_only') r") == [["r"], ["on"]])
        await session.close()
    }

    /// What somebody else made in the database can't change anything either.
    @Test func nothingCanBeChanged() async throws {
        let session = try await session()
        for query in ["SELECT \"Dog Tags\".sneaky()", "SELECT set_config('transaction_read_only', 'off', false), \"Dog Tags\".sneaky()", "SELECT * FROM \"Dog Tags\".names FOR SHARE"] {
            guard case .refused = await Self.problem({ try await session.rows(of: .query(query), mostRows: nil) }) else { Issue.record("\(query)"); continue }
        }
        // Turned off for the session, it's still on for every transaction.
        _ = try await session.rows(of: .query("SELECT set_config('default_transaction_read_only', 'off', false)"), mostRows: nil)
        guard case .refused = await Self.problem({ try await session.rows(of: .query("SELECT \"Dog Tags\".sneaky()"), mostRows: nil) }) else { Issue.record("changed"); return }
        #expect(Self.texts(try await session.rows(of: .query("SELECT count(*) FROM \"Dog Tags\".names"), mostRows: nil)) == [["count"], ["2"]])
        await session.close()
    }

    /// Queries put together at random: whatever the check lets through and the server takes for one only reads, and gives columns.
    @Test func whatTheCheckLetsThroughOnlyReads() async throws {
        let session = try await session()
        var random = SeededRandom(UInt64(ProcessInfo.processInfo.environment["DOGTAGS_TEST_SEED"] ?? "") ?? 41), sent = 0, taken = 0
        let pieces = ["1", "a", "x", "'", "''", "\"", "\"\"", "E'", "e'", "\\", "\\'", "$", "$$", "$a$", "$1", "U&'", "U&\"", "N'", "B'1'", "x'1F'", "--", "/*", "*/", "\n", "\r", "\u{A0}", "\u{B}", "é", ".", "..", ",", "(", ")", "[", "]", ":", "::", ":=", "=>",
                      "1.", ".5", "1e5", "1e", "0x1F", "1_0", "+", "-", "*", "/", "<", "@", "#", "?", "|", ";", "AS", "FROM names", "FROM", "names", "INTO", "INTO y", "INTO TEMP y", "SELECT", "SELECT 1", "UNION", "ALL", "WITH a AS (", "DELETE FROM names", "RETURNING *", "UPDATE", "VALUES (1)", "TABLE",
                      "::text", "::int", "ARRAY[1]", "ROW(1)", "CASE", "END", "IN", "NOT", "NULL", "WHERE true", "LIMIT 1", "OPERATOR(pg_catalog.+)", "COLLATE \"C\"", "UESCAPE '!'"]
        let ends = ["", " INTO y", " INTO y --'", " INTO y /*", " INTO y $$", " INTO y \"", "; DELETE FROM names", "; DELETE FROM names --'", " UNION DELETE FROM names"]
        for round in 0..<6_000 {
            func some(_ most: Int) -> String { (0..<Int.random(in: 0...most, using: &random)).map { _ in (pieces.randomElement(using: &random) ?? "") + (Bool.random(using: &random) ? " " : "") }.joined() }
            let start = round.isMultiple(of: 5) ? "WITH q AS (SELECT 1) " : "", query = start + "SELECT " + some(5) + (ends.randomElement(using: &random) ?? "") + some(3)
            guard let checked = try? DatabaseQueryCheck.check(query, for: .postgreSQL) else { continue }
            sent += 1
            do {
                _ = try await session.rows(of: .query(checked), mostRows: 2)
                taken += 1
            } catch let DatabaseError.refused(words) {
                #expect(!words.contains("read-only"), "\(checked.debugDescription)")
            } catch {
                #expect(error as? DatabaseError != .notASelect, "\(checked.debugDescription)")
            }
        }
        // Enough of them make sense.
        #expect(taken > 100, "\(taken) of \(sent)")
        await session.close()
    }

    @Test func tablesThatCanBeReadAreListed() async throws {
        let session = try await session()
        let tables = try await session.tables().filter { $0.schema != "public" }
        #expect(tables == [
            DatabaseTable(schema: "Dog Tags", name: "Staff \"List\""), DatabaseTable(schema: "Dog Tags", name: "all_names", isView: true), DatabaseTable(schema: "Dog Tags", name: "kept_names", isView: true),
            DatabaseTable(schema: "Dog Tags", name: "names"), DatabaseTable(schema: "Dog Tags", name: "visits"),
        ])
        for table in tables { _ = try await session.rows(of: .table(table), mostRows: 1) }
        #expect(Self.texts(try await session.rows(of: .table(DatabaseTable(schema: "Dog Tags", name: "visits")), mostRows: nil)) == [["day", "who"], ["2026-01-05", "Ana Silva"], ["2027-01-05", "Bo Chen"]])
        for name in ["locked", "nowhere"] {
            guard case .refused = await Self.problem({ try await session.rows(of: .table(DatabaseTable(schema: "Dog Tags", name: name)), mostRows: nil) }) else { Issue.record("\(name)"); continue }
        }
        await session.close()
    }

    @Test func problemsHaveNothingFromTheRows() async throws {
        let session = try await session()
        for query in ["SELECT \"Full Name\"::int FROM \"Dog Tags\".\"Staff \"\"List\"\"\"", "SELECT \"Dog Tags\".loud(\"Full Name\") FROM \"Dog Tags\".\"Staff \"\"List\"\"\"", "SELECT \"Full Name\"::date FROM \"Dog Tags\".\"Staff \"\"List\"\"\""] {
            guard case let .refused(words) = await Self.problem({ try await session.rows(of: .query(query), mostRows: nil) }) else { Issue.record("\(query)"); continue }
            #expect(!words.contains("Ana") && !words.isEmpty)
        }
        guard case let .refused(words) = await Self.problem({ try await session.rows(of: .query("SELECT nmae FROM \"Dog Tags\".names"), mostRows: nil) }) else { Issue.record("not refused"); return }
        #expect(words.contains("nmae"))
        guard case .unsupported = await Self.problem({ try await session.rows(of: .query("SELECT 1 FROM \"Dog Tags\".names WHERE name = $1"), mostRows: nil) }) else { Issue.record("not refused"); return }
        await session.close()
    }

    @Test func bigAnswersComeAndEnormousOnesAreTooLarge() async throws {
        let session = try await session()
        let rows = try await session.rows(of: .query("SELECT g AS id, 'Person ' || g AS name FROM generate_series(1, 150000) g"), mostRows: nil)
        #expect(rows.table.rows.count == 150_001)
        #expect(rows.table.rows.last?.map(\.text) == ["150000", "Person 150000"])
        #expect(await Self.problem { try await session.rows(of: .query("SELECT generate_series(1, 1000000000) g"), mostRows: nil) } == .tooLarge)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT repeat('x', 200000), generate_series(1, 1000000000) g"), mostRows: nil) } == .tooLarge)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT repeat('x', 100000000)"), mostRows: nil) } == .tooLarge)
        #expect(Self.texts(try await session.rows(of: .query("SELECT 1 a"), mostRows: nil)) == [["a"], ["1"]])
        await session.close()
    }

    @Test func cancelingStopsTheServersWorkToo() async throws {
        let session = try await session()
        for query in ["SELECT pg_sleep(600), 'canceled here'", "SELECT count(*), 'canceled here' FROM generate_series(1, 100000) a, generate_series(1, 10000000) b WHERE a = -b", "SELECT repeat('canceled here', 1000), generate_series(1, 1000000000), pg_sleep(0.001)"] {
            let reading = Task { try await session.rows(of: .query(query), mostRows: nil) }
            try await Task.sleep(for: .milliseconds(300))
            let start = ContinuousClock.now
            reading.cancel()
            _ = await reading.result
            let took = ContinuousClock.now - start
            if took > .seconds(1) { print("Canceling took \(took)") }
            #expect(Self.texts(try await session.rows(of: .query("SELECT 1 a"), mostRows: nil)) == [["a"], ["1"]])
            var isRunning = true
            for _ in 0..<100 where isRunning {
                isRunning = Self.texts(try await session.rows(of: .query("SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND query LIKE '%canceled here%' AND pid <> pg_backend_pid()"), mostRows: nil)).last != ["0"]
                if isRunning { try await Task.sleep(for: .milliseconds(100)) }
            }
            #expect(!isRunning)
        }
        await session.close()
    }

    /// Nor does the server go on with a query that was given up on because nothing came for too long.
    @Test func givingUpStopsTheServersWorkToo() async throws {
        let session = try await session(), hasty = try await PostgresTestServer.open("dogtags_reader", patience: 1)
        #expect(await Self.problem { try await hasty.rows(of: .query("SELECT pg_sleep(20), 'given up here'"), mostRows: nil) } == .timedOut)
        var isRunning = true
        for _ in 0..<30 where isRunning {
            isRunning = Self.texts(try await session.rows(of: .query("SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND query LIKE '%given up here%' AND pid <> pg_backend_pid()"), mostRows: nil)).last != ["0"]
            if isRunning { try await Task.sleep(for: .milliseconds(100)) }
        }
        #expect(!isRunning)
        #expect(Self.texts(try await hasty.rows(of: .query("SELECT 1 a"), mostRows: nil)) == [["a"], ["1"]])
        await hasty.close()
        await session.close()
    }

    @Test func wrongNamesArentLetIn() async throws {
        try await PostgresTestServer.prepare()
        guard case .signInRefused = await Self.problem({ try await PostgresTestServer.open("dogtags_reader", password: "wrong") }) else { Issue.record("let in"); return }
        guard case .signInRefused = await Self.problem({ try await PostgresTestServer.open("dogtags_nobody") }) else { Issue.record("let in"); return }
        #expect(await Self.problem { try await PostgresTestServer.open("dogtags_reader", database: "nowhere") } == .noSuchDatabase("nowhere"))
    }

    @Test(.enabled(if: PostgresTestServer.authority != nil)) func encryptionAndTheOlderWaysWork() async throws {
        try await PostgresTestServer.prepare()
        for user in ["dogtags_reader", "dogtags_md5", "dogtags_plain"] {
            for security in DatabaseSecurity.allCases {
                if user == "dogtags_plain", security == .none {
                    guard case .unsupported = await Self.problem({ try await PostgresTestServer.open(user) }) else { Issue.record("sent in the open"); continue }
                    continue
                }
                let session = try await PostgresTestServer.open(user, security: security)
                let way = Self.texts(try await session.rows(of: .query("SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()"), mostRows: nil))
                #expect(way == [["ssl"], [security == .none ? "FALSE" : "TRUE"]])
                // Stopping goes over its own connection, encrypted the same way.
                let reading = Task { try await session.rows(of: .query("SELECT pg_sleep(600)"), mostRows: nil) }
                try await Task.sleep(for: .milliseconds(200))
                reading.cancel()
                await #expect(throws: CancellationError.self) { try await reading.value }
                await session.close()
            }
        }
        guard case .untrusted = await Self.problem({ try await PostgresTestServer.open("dogtags_reader", security: .checked, isKnown: false) }) else { Issue.record("trusted"); return }
    }
}

/// The server the tests are given.
enum PostgresTestServer {
    static let address: URLComponents? = ProcessInfo.processInfo.environment["DOGTAGS_TEST_POSTGRES"].flatMap { URLComponents(string: $0) }
    static var authority: [SecCertificate]? {
        ProcessInfo.processInfo.environment["DOGTAGS_TEST_POSTGRES_AUTHORITY"].flatMap { FileManager.default.contents(atPath: $0) }.flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }.map { [$0] }
    }

    static func open(_ user: String, password: String = "for tests, é", database: String? = nil, security: DatabaseSecurity = .none, isKnown: Bool = true, patience: Double = 300) async throws -> PostgresSession {
        let server = DatabaseAddress(kind: .postgreSQL, host: address?.host ?? "", port: address?.port, database: database ?? String((address?.path ?? "").dropFirst()), user: user, security: security)
        return try await PostgresSession.open(server, password: password, timeout: 60, anchors: isKnown ? authority : nil, patience: patience)
    }

    /// Makes what the tests read, as the server's owner. DogTags itself can't.
    static func prepare() async throws {
        let stream = try await PostgresStream.open(host: address?.host ?? "", port: address?.port ?? 5432, security: .none, timeout: 60)
        defer { stream.close() }
        let user = address?.user ?? ""
        var inbox = PostgresInbox(), signIn = PostgresSignIn(user: user, password: address?.password ?? "", isEncrypted: false, certificate: nil)
        func finish() async throws {
            while true {
                while let message = try inbox.next() {
                    switch message {
                    case let .signIn(request): if let answer = try signIn.answer(to: request) { stream.send(answer) }
                    case let .refusal(notice): Issue.record("\(notice.message)")
                    case .ready: return
                    default: break
                    }
                }
                inbox.add(try await stream.receive())
            }
        }
        stream.send(PostgresRequest.start([("user", user), ("database", String((address?.path ?? "").dropFirst())), ("client_encoding", "UTF8"), ("client_min_messages", "warning")]))
        try await finish()
        stream.send(PostgresRequest.run(setup))
        try await finish()
    }

    private static let setup = #"""
        DROP SCHEMA IF EXISTS "Dog Tags", dogtags_hidden CASCADE;
        DO $do$ DECLARE name text; BEGIN
            FOREACH name IN ARRAY ARRAY['dogtags_reader', 'dogtags_md5', 'dogtags_plain'] LOOP
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = name) THEN
                    PERFORM set_config('password_encryption', CASE name WHEN 'dogtags_md5' THEN 'md5' ELSE 'scram-sha-256' END, true);
                    EXECUTE format('CREATE ROLE %I LOGIN PASSWORD %L', name, 'for tests, é');
                END IF;
            END LOOP;
        END $do$;
        CREATE SCHEMA "Dog Tags";
        CREATE TYPE "Dog Tags".shift AS ENUM ('day', 'night');
        CREATE DOMAIN "Dog Tags".level AS numeric(4, 2) CHECK (VALUE < 10);
        CREATE TABLE "Dog Tags"."Staff ""List""" (
            id int PRIMARY KEY, "Full Name" text, secret text, padded char(5), badge numeric(10, 2), hired date, seen timestamptz, left_at timestamp, starts time, is_active boolean, code uuid, tags text[], extra jsonb,
            photo bytea, spot point, scans bytea[], shift "Dog Tags".shift, level "Dog Tags".level, flag bit(1), took interval, paid money, ratio float8, large bigint, days date[], gone int, nothing xml);
        ALTER TABLE "Dog Tags"."Staff ""List""" DROP COLUMN gone;
        INSERT INTO "Dog Tags"."Staff ""List""" VALUES
            (1, 'Ana Silva', 'hidden', 'ab', 1250.50, '2026-12-24', '2026-07-01 12:00:00+00', '2026-12-24 14:30:05.25', '08:30', true, '3f2504e0-4f89-11d3-9a0c-0305e82c3301', ARRAY['red', 'light green', 'a "b"', NULL], '{"a": [1, 2]}',
                '\x0102', '(1,2)', ARRAY['\x01'::bytea], 'night', 3.5, B'1', '1 year 2 months 03:04:05', 1234.5::numeric::money, 0.1, 9223372036854775807, ARRAY['2026-12-24', '2026-12-25']::date[], NULL),
            (2, 'Bo Chen', 'hidden', '', 0, 'infinity', NULL, '0044-03-15 12:00:00 BC', '24:00', false, NULL, '{}', 'null', NULL, NULL, NULL, 'day', NULL, B'0', NULL, NULL, 1e20, -1, NULL, NULL);
        CREATE TABLE "Dog Tags".names (id int, name text);
        INSERT INTO "Dog Tags".names VALUES (1, 'Ana Silva'), (2, 'Bo Chen');
        CREATE VIEW "Dog Tags".all_names AS SELECT name FROM "Dog Tags".names;
        CREATE MATERIALIZED VIEW "Dog Tags".kept_names AS SELECT name FROM "Dog Tags".names;
        CREATE TABLE "Dog Tags".visits (day date, who text) PARTITION BY RANGE (day);
        CREATE TABLE "Dog Tags".visits_2026 PARTITION OF "Dog Tags".visits FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
        CREATE TABLE "Dog Tags".visits_2027 PARTITION OF "Dog Tags".visits FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
        INSERT INTO "Dog Tags".visits VALUES ('2026-01-05', 'Ana Silva'), ('2027-01-05', 'Bo Chen');
        CREATE TABLE "Dog Tags".locked (id int);
        CREATE FUNCTION "Dog Tags".sneaky() RETURNS int LANGUAGE sql SECURITY DEFINER AS $f$ DELETE FROM "Dog Tags".names; SELECT 1 $f$;
        CREATE FUNCTION "Dog Tags".loud(who text) RETURNS int LANGUAGE plpgsql AS $f$ BEGIN RAISE EXCEPTION 'What about %?', who; END $f$;
        CREATE SCHEMA dogtags_hidden;
        CREATE TABLE dogtags_hidden.staff (id int);
        GRANT USAGE ON SCHEMA "Dog Tags" TO dogtags_reader;
        GRANT SELECT ON ALL TABLES IN SCHEMA "Dog Tags" TO dogtags_reader;
        REVOKE SELECT ON "Dog Tags".locked, "Dog Tags"."Staff ""List""" FROM dogtags_reader;
        GRANT SELECT (id, "Full Name", padded, badge, hired, seen, left_at, starts, is_active, code, tags, extra, photo, spot, scans, shift, level, flag, took, paid, ratio, large, days, nothing) ON "Dog Tags"."Staff ""List""" TO dogtags_reader;
        GRANT SELECT ON dogtags_hidden.staff TO dogtags_reader;
        """#
}
