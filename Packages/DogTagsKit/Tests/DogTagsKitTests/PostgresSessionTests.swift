import CommonCrypto
import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// Signing in to a stand-in for a server, and reading from it.
@Suite(.timeLimit(.minutes(2))) struct PostgresSessionTests {
    private typealias Line = PostgresStandInLine

    private static func open(_ server: PostgresStandIn, security: DatabaseSecurity = .none, password: String = "secret", timeout: Double = 60, anchors: [SecCertificate]? = nil, patience: Double = 300) async throws -> PostgresSession {
        try await PostgresSession.open(server.address(security: security), password: password, timeout: timeout, anchors: anchors, patience: patience)
    }

    private static func problem(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? DatabaseError
        }
    }

    private static func isUnsupported(_ error: DatabaseError?) -> Bool { if case .unsupported = error { true } else { false } }
    private static func isUntrusted(_ error: DatabaseError?) -> Bool { if case .untrusted = error { true } else { false } }

    /// The server's side of SCRAM-SHA-256, written apart from DogTags' own.
    private static func prove(_ line: Line, _ server: PostgresStandIn, ways: [String], password: String, certificate: [UInt8]? = nil, saysProof: Bool = true) async throws {
        try await line.send(Line.signIn(10, ways.flatMap { Array($0.utf8) + [0] } + [0]))
        var body = try await line.message().body
        let way = try body.text()
        _ = try body.number()
        let first = String(decoding: body.rest, as: UTF8.self), bare = first.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)[2]
        let head = first.dropLast(bare.count)
        server.note("way: \(way) \(head)")
        let nonce = String(bare.split(separator: ",")[1].dropFirst(2)) + "SERVER", salt = Data("salt and more".utf8), rounds = 4096
        let challenge = "r=\(nonce),s=\(salt.base64EncodedString()),i=\(rounds)"
        try await line.send(Line.signIn(11, Array(challenge.utf8)))
        let last = String(decoding: try await line.message().body.rest, as: UTF8.self), parts = last.components(separatedBy: ",p=")
        var salted = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: salt + [0, 0, 0, 1], using: SymmetricKey(data: Data(password.utf8)))).withUnsafeBytes { [UInt8]($0) }
        var round = salted
        for _ in 1..<rounds {
            round = Array(HMAC<SHA256>.authenticationCode(for: round, using: SymmetricKey(data: Data(password.utf8))))
            salted = zip(salted, round).map { $0 ^ $1 }
        }
        func sign(_ text: String, _ key: some ContiguousBytes) -> [UInt8] { Array(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key))) }
        let everything = "\(bare),\(challenge),\(parts[0])", clientKey = sign("Client Key", salted), stored = Array(SHA256.hash(data: clientKey))
        let proof = Data(zip(clientKey, sign(everything, stored)).map { $0 ^ $1 }).base64EncodedString()
        let tied = Data(head.utf8) + (certificate.map { Data(SHA256.hash(data: $0)) } ?? Data())
        guard parts.count == 2, parts[1] == proof, parts[0] == "c=\(tied.base64EncodedString()),r=\(nonce)" else {
            return try await line.send(Line.refusal("28P01", "password authentication failed for user \"ana\"", severity: "FATAL"))
        }
        if saysProof { try await line.send(Line.signIn(12, Array("v=\(Data(sign(everything, sign("Server Key", salted))).base64EncodedString())".utf8))) }
        try await line.welcome()
        _ = try? await line.message()
    }

    // MARK: Signing in

    @Test func itSaysWhoItIsAndThatItOnlyReads() async throws {
        let server = try await PostgresStandIn { server, line in
            let (code, body) = try await line.first()
            server.note("\(code)")
            for setting in Line.settings(body) { server.note(setting) }
            try await line.welcome()
            try await line.serve(server) { _ in Line.Answer() }
        }
        let session = try await Self.open(server)
        #expect(server.noted == ["196608", "user=ana", "application_name=DogTags", "client_encoding=UTF8", "DateStyle=ISO", "standard_conforming_strings=on", "database=people", "default_transaction_read_only=on"])
        await session.close()
        try await server.waits(for: "goodbye")
        await session.close()
        #expect(await Self.problem { try await session.tables() } == .lost)
        server.stop()
    }

    /// Some servers' connections are shared out by a program in front of them, which doesn't take every setting.
    @Test func settingsThatArentTakenAreLeftOut() async throws {
        let server = try await PostgresStandIn { server, line in
            let isMarked = Line.settings(try await line.first().body).contains("default_transaction_read_only=on")
            server.note(isMarked ? "marked" : "plain")
            if isMarked { return try await line.send(Line.refusal("08P01", "unsupported startup parameter: default_transaction_read_only", severity: "FATAL")) }
            try await line.welcome()
            try await line.serve(server) { _ in Line.Answer() }
        }
        try await Self.open(server).close()
        try await server.waits(for: "goodbye")
        #expect(server.noted == ["marked", "plain", "goodbye"])
        server.stop()
    }

    @Test func theOlderPasswordWayWorks() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            try await line.send(Line.signIn(5, [1, 2, 3, 4]))
            var body = try await line.message().body
            server.note(try body.text())
            try await line.welcome()
        }
        _ = try await Self.open(server)
        #expect(server.noted == ["md58f8b530763ed9afcdb2cb65189075c56"])
        server.stop()
    }

    @Test func bothSidesProveTheyKnowThePassword() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            try await Self.prove(line, server, ways: ["SCRAM-SHA-256"], password: "secret")
        }
        _ = try await Self.open(server)
        #expect(server.noted == ["way: SCRAM-SHA-256 n,,"])
        #expect(await Self.problem { try await Self.open(server, password: "wrong") } == .signInRefused("password authentication failed for user \"ana\""))
        server.stop()
    }

    @Test func aServerThatDoesntProveItIsLeft() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            try await Self.prove(line, server, ways: ["SCRAM-SHA-256"], password: "secret", saysProof: false)
        }
        guard case let .unsupported(words) = await Self.problem({ try await Self.open(server) }) else { Issue.record("let in"); return }
        // There's no certificate here to speak of.
        #expect(words.contains("password") && !words.contains("certificate"))
        server.stop()
    }

    @Test func aPlainPasswordIsNeverSentInTheOpen() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            try await line.send(Line.signIn(3))
            server.note(await line.isLeft() ? "left" : "told")
        }
        #expect(Self.isUnsupported(await Self.problem { try await Self.open(server) }))
        try await server.waits(for: "left")
        server.stop()
    }

    @Test(arguments: [
        ("28P01", "no", DatabaseError.signInRefused("no")), ("28000", "no entry", .signInRefused("no entry")), ("3D000", "x", .noSuchDatabase("people")), ("42501", "x", .noSuchDatabase("people")),
        ("53300", "sorry, too many clients already", .refused("sorry, too many clients already")), ("57P03", "the database system is starting up", .refused("the database system is starting up")),
    ]) func refusalsAreToldApart(code: String, message: String, expected: DatabaseError) async throws {
        let server = try await PostgresStandIn { _, line in
            _ = try await line.first()
            try await line.send(Line.refusal(code, message, severity: "FATAL"))
        }
        #expect(await Self.problem { try await Self.open(server) } == expected)
        server.stop()
    }

    @Test func whatAnswersMayBeSomethingElse() async throws {
        for security in DatabaseSecurity.allCases {
            let server = try await PostgresStandIn { _, line in
                _ = try? await line.first()
                try await line.send(Array("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n".utf8))
            }
            let problem = await Self.problem { try await Self.open(server, security: security) }
            #expect(problem == PostgresProblem.otherServer, "\(security)")
            server.stop()
        }
    }

    @Test func rowsBeforeSigningInAreGarble() async throws {
        for bytes in [Line.row(["x"]), Line.ready, Line.finished, Line.columns([]), [UInt8(ascii: "R"), 0, 0, 0, 3]] {
            let server = try await PostgresStandIn { _, line in
                _ = try await line.first()
                try await line.send(bytes)
                _ = await line.isLeft()
            }
            #expect(await Self.problem { try await Self.open(server) } == PostgresProblem.otherServer)
            server.stop()
        }
    }

    @Test func aServerThatSaysNothingIsntWaitedForForever() async throws {
        for security in DatabaseSecurity.allCases {
            let server = try await PostgresStandIn { _, line in
                _ = try await line.first()
                _ = await line.isLeft()
            }
            #expect(await Self.problem { try await Self.open(server, security: security, timeout: 0.3) } == .timedOut, "\(security)")
            server.stop()
        }
    }

    @Test func aServerThatHangsUpIsLost() async throws {
        for security in DatabaseSecurity.allCases {
            let server = try await PostgresStandIn { _, line in _ = try await line.first() }
            #expect(await Self.problem { try await Self.open(server, security: security) } == .lost, "\(security)")
            server.stop()
        }
    }

    @Test func nobodyThere() async throws {
        // Many times over: what comes first of what macOS says about it isn't always the same.
        let address = DatabaseAddress(kind: .postgreSQL, host: "127.0.0.1", port: 1, user: "ana", security: .none)
        await withTaskGroup(of: DatabaseError?.self) { group in
            for _ in 0..<300 { group.addTask { await Self.problem { try await PostgresSession.open(address, password: "", timeout: 30) } } }
            for await problem in group { #expect(problem == .cantReach("Connection refused")) }
        }
        for (host, port) in [("", 5432), ("  ", 5432), ("127.0.0.1", 0), ("127.0.0.1", -1), ("127.0.0.1", 70_000)] {
            guard case .cantReach = await Self.problem({ try await PostgresSession.open(DatabaseAddress(kind: .postgreSQL, host: host, port: port), password: "", timeout: 30) }) else { Issue.record("reached"); continue }
        }
    }

    @Test func signingInCanBeCanceled() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            server.note("waiting")
            _ = await line.isLeft()
            server.note("left")
        }
        let opening = Task { try await Self.open(server) }
        try await server.waits(for: "waiting")
        opening.cancel()
        await #expect(throws: CancellationError.self) { try await opening.value }
        try await server.waits(for: "left")
        server.stop()
    }

    // MARK: Encryption

    private static func encrypted(_ identity: SecIdentity) async throws -> PostgresStandIn {
        var given: SecCertificate?
        SecIdentityCopyCertificate(identity, &given)
        let certificate = given.map { [UInt8](SecCertificateCopyData($0) as Data) }
        return try await PostgresStandIn(identity: identity) { server, line in
            _ = try await line.first()
            server.note("started")
            try await prove(line, server, ways: ["SCRAM-SHA-256-PLUS", "SCRAM-SHA-256"], password: "secret", certificate: certificate)
        }
    }

    @Test func aServerWithATrustedCertificateIsTiedToIt() async throws {
        let authority = try PostgresTestAuthority(), server = try await Self.encrypted(try authority.identity(for: "127.0.0.1"))
        _ = try await Self.open(server, security: .checked, anchors: [authority.certificate])
        #expect(server.noted == ["started", "way: SCRAM-SHA-256-PLUS p=tls-server-end-point,,"])
        server.stop()
    }

    @Test func aServersNameIsCheckedToo() async throws {
        let authority = try PostgresTestAuthority(), server = try await Self.encrypted(try authority.identity(for: "localhost"))
        var address = server.address(security: .checked)
        #expect(await Self.problem { try await PostgresSession.open(address, password: "secret", timeout: 60, anchors: [authority.certificate]) } == .untrusted("Its certificate is for another name than “127.0.0.1”."))
        #expect(server.noted.isEmpty)
        address.host = "localhost"
        _ = try await PostgresSession.open(address, password: "secret", timeout: 60, anchors: [authority.certificate])
        #expect(server.noted.first == "started")
        server.stop()
    }

    @Test func certificatesNobodyVouchesForAreRefused() async throws {
        let authority = try PostgresTestAuthority(), another = try PostgresTestAuthority()
        let server = try await Self.encrypted(try authority.identity(for: "127.0.0.1"))
        // Trusted by nobody, by this Mac or by another authority with the same name.
        for anchors in [nil, [another.certificate]] {
            #expect(Self.isUntrusted(await Self.problem { try await Self.open(server, security: .checked, anchors: anchors) }))
        }
        #expect(server.noted.isEmpty)
        let old = try await Self.encrypted(try authority.identity(for: "127.0.0.1", days: -30 ... -2))
        #expect(await Self.problem { try await Self.open(old, security: .checked, anchors: [authority.certificate]) } == .untrusted("Its certificate has expired."))
        #expect(old.noted.isEmpty)
        server.stop()
        old.stop()
    }

    @Test func anyCertificateWillDoWhenItIsntChecked() async throws {
        let server = try await Self.encrypted(try PostgresTestAuthority().identity(for: "somewhere.test", days: -30 ... -2))
        _ = try await Self.open(server, security: .unchecked)
        #expect(server.noted.first == "started")
        // Even so, the next one that's checked is.
        #expect(Self.isUntrusted(await Self.problem { try await Self.open(server, security: .checked) }))
        server.stop()
    }

    /// Somebody in between could take the offer to be tied to the certificate out of what the server says. The server is told it was missing.
    @Test func aMissingOfferIsPointedOut() async throws {
        let server = try await PostgresStandIn(identity: try PostgresTestAuthority().identity(for: "127.0.0.1")) { server, line in
            _ = try await line.first()
            try await Self.prove(line, server, ways: ["SCRAM-SHA-256"], password: "secret")
        }
        _ = try await Self.open(server, security: .unchecked)
        #expect(server.noted == ["way: SCRAM-SHA-256 y,,"])
        server.stop()
    }

    @Test func aPlainPasswordGoesOutEncrypted() async throws {
        let authority = try PostgresTestAuthority()
        let server = try await PostgresStandIn(identity: try authority.identity(for: "127.0.0.1")) { server, line in
            _ = try await line.first()
            try await line.send(Line.signIn(3))
            var body = try await line.message().body
            server.note(try body.text())
            try await line.welcome()
        }
        _ = try await Self.open(server, security: .checked, anchors: [authority.certificate])
        #expect(server.noted == ["secret"])
        server.stop()
    }

    @Test func nothingIsSentInTheOpenToAServerThatDoesntEncrypt() async throws {
        for security in [DatabaseSecurity.checked, .unchecked] {
            for answer in ["N", "Sx", "S\u{16}\u{3}", "x"] {
                let server = try await PostgresStandIn { server, line in
                    let code = try await line.first().code
                    server.note(code == Line.encryption ? "asked" : "told")
                    try await line.send(Array(answer.utf8))
                    server.note(await line.isLeft() ? "left" : "told")
                }
                let problem = await Self.problem { try await Self.open(server, security: security) }
                #expect(problem == (answer == "N" ? .notEncrypted : PostgresProblem.otherServer), "\(answer.debugDescription)")
                try await server.waits(for: "left")
                #expect(server.noted == ["asked", "left"])
                server.stop()
            }
        }
    }

    @Test func aServerMayRefuseBeforeEncrypting() async throws {
        for (answer, words) in [(Line.refusal("53300", "sorry, too many clients already", severity: "FATAL"), "sorry, too many clients already"), (Array("Ecould not fork new process\n\0".utf8), "could not fork new process\n")] {
            let server = try await PostgresStandIn { _, line in
                _ = try await line.first()
                // In two pieces.
                try await line.send(Array(answer.prefix(3)))
                try await Task.sleep(for: .milliseconds(20))
                try await line.send(Array(answer.dropFirst(3)))
                _ = await line.isLeft()
            }
            guard case let .refused(said) = await Self.problem({ try await Self.open(server, security: .checked) }) else { Issue.record("not refused: \(words)"); continue }
            #expect(said.trimmed == words.trimmed)
            server.stop()
        }
    }

    // MARK: Reading

    /// A server that lets anybody in and answers questions, and stops when it's told to on another connection.
    private static func answering(version: String = "16.4", canStop: Bool = true, _ answer: @escaping @Sendable (String) -> Line.Answer) async throws -> PostgresStandIn {
        let stopped = PostgresTestSwitch()
        return try await PostgresStandIn { server, line in
            let (code, body) = try await line.first()
            if code == Line.stop {
                #expect(body == Line.key)
                server.note("stop")
                if canStop { stopped.turnOn() }
                return
            }
            stopped.turnOff()
            server.note("start")
            try await line.welcome(version: version)
            try await line.serve(server, isStopped: { stopped.isOn }, answer)
        }
    }

    private static let staff = Line.Answer(columns: [("name", 25), ("badge", 23), ("since", 1082), ("is_active", 16)], rows: [["Ana Silva", "7", "2026-12-24", "t"], ["Bo Chen", nil, "2026-01-02", "f"]])

    @Test func aQuerysRowsAreRead() async throws {
        let server = try await Self.answering { _ in Self.staff }
        let session = try await Self.open(server)
        let rows = try await session.rows(of: .query("SELECT * FROM staff; -- all"), mostRows: nil)
        #expect(rows.table.rows.map { $0.map(\.text) } == [["name", "badge", "since", "is_active"], ["Ana Silva", "7", "2026-12-24", "TRUE"], ["Bo Chen", "", "2026-01-02", "FALSE"]])
        #expect(rows.skippedColumns.isEmpty)
        _ = try await session.rows(of: .query("SELECT 2"), mostRows: 1)
        await session.close()
        try await server.waits(for: "goodbye")
        let begin = "run: BEGIN READ ONLY; SET LOCAL standard_conforming_strings = on; SET LOCAL DateStyle = 'ISO'; SET LOCAL IntervalStyle = 'postgres'; SET LOCAL extra_float_digits = 1"
        #expect(server.noted == ["start", begin, "describe: SELECT * FROM staff", "rows (\(TableLimits.rows)): SELECT * FROM staff", "run: ROLLBACK", begin, "describe: SELECT 2", "rows (1): SELECT c0, c1, c2, c3 FROM (SELECT 2) AS q (c0, c1, c2, c3) LIMIT 1", "run: ROLLBACK", "goodbye"])
        server.stop()
    }

    @Test func aQueryThatDoesMoreIsntSent() async throws {
        let server = try await Self.answering { _ in Self.staff }
        let session = try await Self.open(server)
        for query in ["DELETE FROM staff", "SELECT 1; DROP TABLE staff", ""] { #expect(await Self.problem { try await session.rows(of: .query(query), mostRows: nil) } == .notASelect) }
        #expect(server.noted == ["start"])
        server.stop()
    }

    @Test func picturesArentAskedFor() async throws {
        let server = try await Self.answering { query in
            if query.contains("AS q") { return Line.Answer(columns: [("c0", 25), ("c2", 23)], rows: [["Ana Silva", "7"]]) }
            return Line.Answer(columns: [("name", 25), ("photo", 17), ("name", 23)])
        }
        let session = try await Self.open(server)
        let rows = try await session.rows(of: .query("SELECT name, photo, badge AS name FROM staff ORDER BY 1"), mostRows: 5)
        #expect(rows.table.rows.map { $0.map(\.text) } == [["name", "name"], ["Ana Silva", "7"]])
        #expect(rows.skippedColumns == ["photo"])
        #expect(server.noted.contains("rows (5): SELECT c0, c2 FROM (SELECT name, photo, badge AS name FROM staff ORDER BY 1) AS q (c0, c1, c2) LIMIT 5"))
        server.stop()
    }

    @Test func nothingButPicturesHasNoRows() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("photo", 17)], rows: [["x"]]) }
        let rows = try await Self.open(server).rows(of: .query("SELECT photo FROM staff"), mostRows: nil)
        #expect(rows.skippedColumns == ["photo"])
        #expect(!server.noted.contains { $0.hasPrefix("rows") })
        server.stop()
    }

    @Test func typesOfTheirOwnAreLookedUp() async throws {
        let server = try await Self.answering { query in
            if query.contains("AS q") { return Line.Answer(columns: [("c1", 20_002), ("c2", 20_003)], rows: [["{1.50,2}", "day"]]) }
            guard query.contains("pg_type") else { return Line.Answer(columns: [("spot", 20_000), ("badges", 20_002), ("shift", 20_003)]) }
            let types: [[String?]] = [["20000", "d", "spot", "0", "20001"], ["20001", "b", "geometry", "0", "0"], ["20002", "b", "_number", "20004", "0"], ["20003", "e", "shift", "0", "0"], ["20004", "d", "number", "0", "1700"]]
            return Line.Answer(columns: [("oid", 26), ("a", 18), ("b", 19), ("c", 26), ("d", 26)], rows: types.filter { query.contains($0[0]!) })
        }
        let rows = try await Self.open(server).rows(of: .query("SELECT * FROM staff"), mostRows: nil)
        #expect(rows.table.rows.map { $0.map(\.text) } == [["badges", "shift"], ["1.5, 2", "day"]])
        #expect(rows.skippedColumns == ["spot"])
        server.stop()
    }

    @Test func aTablesNameIsQuoted() async throws {
        let server = try await Self.answering { query in
            query.contains("pg_attribute") ? Line.Answer(columns: [("attname", 19)], rows: [["name"], ["a \"b\""]]) : Line.Answer(columns: [("name", 25), ("a \"b\"", 25)], rows: [["Ana Silva", "x"]])
        }
        let rows = try await Self.open(server).rows(of: .table(DatabaseTable(schema: "HR; DROP", name: "it's \"staff\"")), mostRows: nil)
        #expect(rows.table.rows.map { $0.map(\.text) } == [["name", "a \"b\""], ["Ana Silva", "x"]])
        #expect(server.noted.contains { $0.contains(#"'"HR; DROP"."it''s ""staff"""'::pg_catalog.regclass"#) })
        #expect(server.noted.contains(#"rows (\#(TableLimits.rows)): SELECT "name", "a ""b""" FROM "HR; DROP"."it's ""staff""""#))
        server.stop()
    }

    @Test func tablesAreListed() async throws {
        let answer = Line.Answer(columns: [("a", 19), ("b", 19), ("c", 16)], rows: [["hr", "staff", "f"], ["public", "names", "t"]])
        for (version, hasParts) in [("16.4 (Test)", true), ("9.6.1", false), ("10beta1", true), ("?", true)] {
            let server = try await Self.answering(version: version) { _ in answer }
            #expect(try await Self.open(server).tables() == [DatabaseTable(schema: "hr", name: "staff"), DatabaseTable(schema: "public", name: "names", isView: true)])
            #expect(server.noted.contains { $0.contains("relispartition") } == hasParts, "\(version)")
            server.stop()
        }
    }

    @Test func tooManyRowsAreStoppedAndNotLeftOutQuietly() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("a", 25)], rows: [[String(repeating: "x", count: 1 << 20)]], isEndless: true) }
        let session = try await Self.open(server)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT 1"), mostRows: nil) } == .tooLarge)
        try await server.waits(for: "stop")
        server.stop()
    }

    @Test func aLimitKeepsTheRestAway() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("a", 23)], rows: (0..<50).map { ["\($0)"] }) }
        let session = try await Self.open(server)
        for most in [0, 1, 7, 49, 50, 51] {
            #expect(try await session.rows(of: .query("SELECT 1"), mostRows: most).table.rows.count == min(most, 50) + 1)
        }
        server.stop()
    }

    /// Only a few rows were asked for, and the server goes on and on.
    @Test func aServerThatDoesntKeepToTheLimitIsLeft() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            try await line.welcome()
            var query = ""
            while true {
                let (letter, _) = try await line.message()
                query.append(letter)
                if letter == "Q" { try await line.send(Line.finished + Line.ready) }
                guard letter == "S" else { continue }
                try await line.send(Line.columns([("a", 25)]))
                guard query.contains("E") else { try await line.send(Line.ready); continue }
                while true { try await line.send(Array(repeating: Line.row(["x"]), count: 100).flatMap(\.self)) }
            }
        }
        let session = try await Self.open(server)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT 1"), mostRows: 5) } == .lost)
        server.stop()
    }

    // MARK: Problems

    @Test(arguments: [
        ("42P01", "relation \"stafff\" does not exist", "Perhaps you meant \"staff\"", "relation \"stafff\" does not exist. Perhaps you meant \"staff\"", false), ("42501", "permission denied for table staff", nil, "permission denied for table staff", true),
        ("25006", "cannot execute UPDATE in a read-only transaction", nil, "cannot execute UPDATE in a read-only transaction", true), ("22P02", "invalid input syntax for type integer: \"Ana Silva\"", nil, nil, true), ("22012", "division by zero", nil, "The query divides by zero.", true),
        ("P0001", "Ana Silva isn't here", nil, nil, true), ("23514", "row (Ana Silva)", "Ana Silva", nil, true), ("XX000", "Ana Silva", nil, nil, true), ("", "Ana Silva", nil, nil, true),
        // What names::regclass, names::tsquery and current_setting(names) are refused for.
        ("42P01", "relation \"Ana Silva\" does not exist", nil, nil, true), ("42601", "syntax error in tsquery: \"Ana Silva\"", nil, nil, true), ("42704", "unrecognized configuration parameter \"Ana Silva\"", nil, nil, true),
    ] as [(String, String, String?, String?, Bool)]) func whatIsInTheRowsIsNeverInAProblem(code: String, message: String, hint: String?, expected: String?, hasStarted: Bool) async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: hasStarted ? [("a", 25)] : [], rows: [["x"]], refusal: Line.refusal(code, message, hint: hint)) }
        let session = try await Self.open(server)
        guard case let .refused(words) = await Self.problem({ try await session.rows(of: .query("SELECT 1"), mostRows: nil) }) else { Issue.record("not refused"); return }
        if let expected { #expect(words == expected) }
        #expect(!words.contains("Ana"))
        // It's still there for the next one.
        #expect(await Self.problem { try await session.rows(of: .query("SELECT 1"), mostRows: nil) } != .lost)
        #expect(server.noted.filter { $0 == "start" }.count == 1)
        server.stop()
    }

    @Test func aValueLeftOpenIsPointedOut() async throws {
        let server = try await PostgresStandIn { _, line in
            _ = try await line.first()
            try await line.welcome()
            while true {
                let (letter, _) = try await line.message()
                if letter == "Q" { try await line.send(Line.finished + Line.ready) }
                if letter == "S" { try await line.send(Line.say("1") + Line.say("t") { $0.short(1); $0.number(23) } + Line.columns([("a", 25)]) + Line.ready) }
            }
        }
        guard case let .unsupported(words)? = await Self.problem({ try await Self.open(server).rows(of: .query("SELECT * FROM staff WHERE id = $1"), mostRows: nil) }) else { Issue.record("not refused"); return }
        #expect(words.contains("$1"))
        server.stop()
    }

    @Test func answersThatMakeNoSenseAreLost() async throws {
        let columns = [("a", 25), ("b", 25)] as [(String, UInt32)]
        for raw in [Line.row(["one"]), Line.row(["1", "2", "3"]), Line.columns([("a", 25)]), [UInt8(ascii: "D"), 0, 0, 0, 2], Line.say("D") { $0.short(2); $0.number(100); $0.raw([1]) }, Line.signIn(0)] {
            let server = try await Self.answering { _ in Line.Answer(columns: columns, raw: raw + Line.finished) }
            #expect(await Self.problem { try await Self.open(server).rows(of: .query("SELECT 1"), mostRows: nil) } == .lost)
            server.stop()
        }
    }

    @Test func aLostConnectionIsMadeAgainForTheNextQuestion() async throws {
        let server = try await PostgresStandIn { server, line in
            _ = try await line.first()
            server.note("start")
            try await line.welcome()
            if server.noted.count == 1 {
                _ = try await line.message()
                return try await line.send(Line.refusal("57P01", "terminating connection due to administrator command", severity: "FATAL"))
            }
            try await line.serve(server) { _ in Self.staff }
        }
        let session = try await Self.open(server)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT 1"), mostRows: nil) } == .lost)
        #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 3)
        server.stop()
    }

    // MARK: Canceling and taking turns

    @Test func cancelingStopsTheServer() async throws {
        for isEndless in [true, false] {
            let server = try await Self.answering { query in
                query.contains("staff") ? Self.staff : Line.Answer(columns: [("a", 25)], rows: isEndless ? [["x"]] : [], isEndless: isEndless, isSilent: !isEndless)
            }
            let session = try await Self.open(server)
            let reading = Task { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
            try await server.waits(for: "rows (\(TableLimits.rows)): SELECT 1")
            reading.cancel()
            await #expect(throws: CancellationError.self) { try await reading.value }
            try await server.waits(for: "stop")
            #expect(try await session.rows(of: .query("SELECT * FROM staff"), mostRows: nil).table.rows.count == 3)
            await session.close()
            server.stop()
        }
    }

    /// The server is asked about a query's columns first. Whoever cancels by then doesn't have the query run any more.
    @Test func whatIsCanceledEarlyIsntRun() async throws {
        let server = try await Self.answering { query in
            if query == "SELECT 1" { Thread.sleep(forTimeInterval: 0.3) }
            return query.contains("staff") ? Self.staff : Line.Answer(columns: [("a", 25)], rows: [["x"]])
        }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
        try await waits(for: "the question before") { server.noted.contains { $0.hasPrefix("run: BEGIN") } }
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        #expect(try await session.rows(of: .query("SELECT * FROM staff"), mostRows: nil).table.rows.count == 3)
        #expect(!server.noted.contains { $0.hasPrefix("rows") && $0.hasSuffix("SELECT 1") })
        server.stop()
    }

    /// A server that doesn't stop is hung up on, and reached again for the next question.
    @Test func aServerThatGoesOnIsHungUpOn() async throws {
        let server = try await Self.answering(canStop: false) { query in
            query.contains("staff") ? Self.staff : Line.Answer(columns: [("a", 25)], isSilent: true)
        }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
        try await server.waits(for: "rows (\(TableLimits.rows)): SELECT 1")
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        #expect(try await session.rows(of: .query("SELECT * FROM staff"), mostRows: nil).table.rows.count == 3)
        #expect(server.noted.filter { $0 == "start" }.count == 2)
        await session.close()
        server.stop()
    }

    @Test func aServerThatFallsSilentIsntWaitedForForever() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("a", 25)], isSilent: true) }
        let session = try await Self.open(server, patience: 0.5)
        #expect(await Self.problem { try await session.rows(of: .query("SELECT 1"), mostRows: nil) } == .timedOut)
        server.stop()
    }

    /// Somebody looks at the list of tables for a while before they choose one. Nothing was asked meanwhile, so the server wasn't silent.
    @Test func aSessionThatWasLeftAloneStillAnswers() async throws {
        let server = try await Self.answering { _ in Self.staff }
        let session = try await Self.open(server, patience: 15)
        try await Task.sleep(for: .seconds(15.5))
        #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 3)
        #expect(server.noted.filter { $0 == "start" }.count == 1)
        server.stop()
    }

    @Test func questionsTakeTurns() async throws {
        let server = try await Self.answering { query in Line.Answer(columns: [("a", 25)], rows: [[query]]) }
        let session = try await Self.open(server)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0..<20 {
                group.addTask {
                    let rows = try await session.rows(of: .query("SELECT \(number)"), mostRows: nil)
                    #expect(rows.table.rows.last?.first?.text == "SELECT \(number)")
                }
            }
            try await group.waitForAll()
        }
        #expect(server.noted.filter { $0 == "start" }.count == 1)
        server.stop()
    }

    @Test func whoeverWaitsInLineCanLeaveIt() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("a", 25)], isSilent: true) }
        let session = try await Self.open(server)
        let first = Task { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
        try await server.waits(for: "rows (\(TableLimits.rows)): SELECT 1")
        let second = Task { try await session.rows(of: .query("SELECT 2"), mostRows: nil) }
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(!server.noted.contains { $0.contains("SELECT 2") })
        server.stop()
    }

    @Test func closingStopsWhatIsGoingOn() async throws {
        let server = try await Self.answering { _ in Line.Answer(columns: [("a", 25)], isSilent: true) }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
        try await server.waits(for: "rows (\(TableLimits.rows)): SELECT 1")
        await session.close()
        #expect(await Self.problem { try await reading.value } == .lost)
        try await server.waits(for: "stop")
        #expect(await Self.problem { try await session.tables() } == .lost)
        server.stop()
    }
}

final class PostgresTestSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool { lock.withLock { value } }
    func turnOn() { lock.withLock { value = true } }
    func turnOff() { lock.withLock { value = false } }
}
