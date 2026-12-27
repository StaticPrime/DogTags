import Foundation
import Testing
import os
@testable import DogTagsKit

/// Whole sessions, with a server in the tests' own process. On a busy Mac anything may take a while, so nothing here says how fast it has to
/// be: what isn't stopped as it should be would never end.
@Suite(.timeLimit(.minutes(10))) struct MySQLServerTests {
    private typealias Column = MySQLColumn
    private static let staff = [MySQLColumn(name: "Name", type: .varString), MySQLColumn(name: "Desk", type: .varString)]
    private static func row(_ texts: String?...) -> [[UInt8]?] { texts.map { $0.map { Array($0.utf8) } } }
    private static let people: ScriptedMySQL.Answer = .rows(staff, [row("Ana Silva", "Reception"), row("Bo Chen", nil)])

    private func texts(_ rows: DatabaseRows) -> [[String]] { rows.table.rows.map { $0.map(\.text) } }

    /// The error something throws, when it's one of a database's.
    private func error(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch { return error as? DatabaseError }
    }

    // MARK: Signing in

    struct Way: Sendable, CustomTestStringConvertible {
        var plugin: String
        var security: DatabaseSecurity
        var hasSeenPassword = true
        var testDescription: String { "\(plugin), \(security), \(hasSeenPassword ? "seen" : "not seen")" }
    }

    static let ways: [Way] = ["caching_sha2_password", "mysql_native_password", "client_ed25519", "sha256_password"].flatMap { plugin in
        [DatabaseSecurity.none, .unchecked, .checked].map { Way(plugin: plugin, security: $0) }
    } + [DatabaseSecurity.none, .unchecked, .checked].map { Way(plugin: "caching_sha2_password", security: $0, hasSeenPassword: false) }
        + [Way(plugin: "mysql_clear_password", security: .unchecked), Way(plugin: "mysql_clear_password", security: .checked)]

    @Test(arguments: ways, ["caching_sha2_password", "mysql_native_password"])
    func everyWayOfSigningInWorks(way: Way, greeting: String) async throws {
        let identity = way.security == .none ? nil : MySQLTestIdentity.localhost
        // Older versions of macOS can't have the server's certificate without a keychain.
        if way.security != .none, identity == nil { return }
        let server = try await ScriptedMySQL {
            $0.plugin = way.plugin
            $0.greetingPlugin = greeting
            $0.hasSeenPassword = way.hasSeenPassword
            $0.identity = identity
            $0.answer = { _ in Self.people }
        }
        let session = try await server.open(way.security, host: "localhost", trusted: identity.map { [$0.certificate] } ?? [])
        let rows = try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)
        #expect(texts(rows) == [["Name", "Desk"], ["Ana Silva", "Reception"], ["Bo Chen"]] || texts(rows) == [["Name", "Desk"], ["Ana Silva", "Reception"], ["Bo Chen", ""]])
        #expect(server.said.first?.hasSuffix(" over TLS") == (way.security != .none))
        await session.close()
        server.stop()
    }

    @Test func aWrongPasswordIsRefused() async throws {
        for plugin in ["caching_sha2_password", "mysql_native_password", "client_ed25519", "sha256_password"] {
            let server = try await ScriptedMySQL { $0.plugin = plugin }
            for password in ["wrong", ""] {
                #expect(await error { try await server.open(password: password) } == .signInRefused("Access denied for user 'reader'@'127.0.0.1' (using password: YES)"))
            }
            #expect(server.signIns == 0)
        }
    }

    @Test func anEmptyPasswordIsAPassword() async throws {
        for plugin in ["caching_sha2_password", "mysql_native_password", "client_ed25519"] {
            let server = try await ScriptedMySQL {
                $0.plugin = plugin
                $0.password = ""
            }
            await (try await server.open(password: "")).close()
            #expect(server.signIns == 1)
        }
    }

    @Test func aPlainPasswordIsntGivenWithoutTLS() async throws {
        let server = try await ScriptedMySQL { $0.plugin = "mysql_clear_password" }
        guard case .unsupported = await error({ try await server.open() }) else {
            Issue.record("It should say that it has to be encrypted.")
            return
        }
        #expect(server.signIns == 0)
    }

    @Test func aDatabaseThatIsntThereIsNamed() async throws {
        let server = try await ScriptedMySQL()
        #expect(await error { try await server.open(database: "poeple") } == .noSuchDatabase("poeple"))
        // Without one, there's nothing to miss.
        await (try await server.open(database: "")).close()
    }

    @Test func serversThatAreTooOldAreRefused() async throws {
        for version in ["5.6.51-log", "5.5.5-10.4.34-MariaDB"] {
            let server = try await ScriptedMySQL {
                $0.version = version
                $0.plugin = "mysql_native_password"
            }
            guard case let .unsupported(why) = await error({ try await server.open() }) else {
                Issue.record("\(version) should be refused.")
                continue
            }
            #expect(why.contains(version.contains("Maria") ? "MariaDB 10.4" : "MySQL 5.6"))
        }
    }

    // MARK: Encrypting

    @Test func aServerWithoutTLSIsntSignedInToWhenItWasAskedFor() async throws {
        let server = try await ScriptedMySQL()
        for security in [DatabaseSecurity.checked, .unchecked] { #expect(await error { try await server.open(security) } == .notEncrypted) }
        #expect(server.said.isEmpty)
    }

    @Test func aCertificateIsCheckedWhenItsToBe() async throws {
        guard let identity = MySQLTestIdentity.localhost, let elsewhere = MySQLTestIdentity.elsewhere else { return }
        let server = try await ScriptedMySQL { $0.identity = identity }, other = try await ScriptedMySQL { $0.identity = elsewhere }
        // Nobody has signed it.
        guard case .untrusted = await error({ try await server.open(.checked, host: "localhost") }) else {
            Issue.record("A certificate nobody trusts was taken.")
            return
        }
        // Signed, but for another machine.
        guard case let .untrusted(why) = await error({ try await other.open(.checked, host: "localhost", trusted: [elsewhere.certificate]) }) else {
            Issue.record("Another machine's certificate was taken.")
            return
        }
        #expect(why.contains("localhost"))
        // Neither has been told anything.
        #expect(server.said.isEmpty && other.said.isEmpty)
        // Without checking, both do, and that doesn't make the next one trusted.
        await (try await other.open(.unchecked, host: "localhost")).close()
        guard case .untrusted = await error({ try await other.open(.checked, host: "localhost", trusted: [elsewhere.certificate]) }) else {
            Issue.record("An earlier connection made it trusted.")
            return
        }
    }

    @Test func aServerThatWantsEncryptingSaysSo() async throws {
        let server = try await ScriptedMySQL { $0.needsTLS = true }
        guard case let .unsupported(why) = await error({ try await server.open() }) else {
            Issue.record("It should say what the server wants.")
            return
        }
        #expect(why.contains("encrypt"))
    }

    // MARK: Not getting there

    @Test func nobodyThere() async throws {
        // Many times over: what comes first of what macOS says about it isn't always the same.
        let address = DatabaseAddress(kind: .mySQL, host: "127.0.0.1", port: 1, database: "", user: "a", security: .none)
        await withTaskGroup(of: DatabaseError?.self) { group in
            for _ in 0..<300 { group.addTask { await error { try await MySQLDatabase.open(address, password: "", timeout: 30) } } }
            for await problem in group { #expect(problem == .cantReach("Connection refused")) }
        }
        for port in [0, -1, 65_536] {
            let nowhere = DatabaseAddress(kind: .mySQL, host: "127.0.0.1", port: port, database: "", user: "a", security: .none)
            guard case .cantReach = await error({ try await MySQLDatabase.open(nowhere, password: "", timeout: 10) }) else {
                Issue.record("There's no port \(port).")
                continue
            }
        }
    }

    @Test func aServerThatSaysNothingIsLeft() async throws {
        let server = try await ScriptedMySQL { $0.isSilent = true }
        #expect(await error { try await server.open(timeout: 0.5) } == .timedOut)
        let opening = Task { try await server.open(timeout: 3_600) }
        try await Task.sleep(for: .milliseconds(200))
        opening.cancel()
        await #expect(throws: CancellationError.self) { try await opening.value }
    }

    @Test func whatIsntMySQLIsSaidNotToBe() async throws {
        for greeting in [Array("HTTP/1.1 400 Bad Request\r\n\r\n".utf8), Array("SSH-2.0-OpenSSH_9.9\r\n".utf8), [0, 0, 0, 0], [4, 0, 0, 0, 9, 9, 9, 9]] {
            let server = try await ScriptedMySQL { $0.greeting = greeting }
            #expect(await error { try await server.open() } == .unsupported(MySQLOpening.notMySQL))
        }
    }

    @Test func aMacThatIsntLetInIsToldSo() async throws {
        let why = "Host '192.0.2.7' is not allowed to connect to this MySQL server"
        let server = try await ScriptedMySQL { $0.greeting = MySQLPacket.framed([0xFF, 0x6A, 0x04] + Array(why.utf8), from: 0).bytes }
        #expect(await error { try await server.open() } == .refused(why))
    }

    // MARK: Reading

    /// Says goodbye however long the tidying up before it takes, on a Mac with much to do.
    private static let patient = MySQLPatience(closing: 60)

    @Test func aSessionOnlyReads() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in Self.people } }, session = try await server.open(patience: Self.patient)
        _ = try await session.rows(of: .query("SELECT Name, Desk FROM staff;"), mostRows: 10)
        await session.close()
        try await server.waits(for: "quit")
        #expect(server.said == ["sign in reader people caching_sha2_password", "query SELECT VERSION(), CONNECTION_ID(), @@hostname, @@port, @@server_id", "query SET NAMES utf8mb4",
                         "query SET SESSION TRANSACTION READ ONLY", "query SET SESSION sql_select_limit = 10", "query START TRANSACTION READ ONLY",
                         "prepare SELECT Name, Desk FROM staff", "execute", "forget", "query ROLLBACK", "quit"])
    }

    /// What's been read needs no stopping, for which the server would be signed in to once more.
    @Test func closingRightAfterReadingIsAllThereIs() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    for _ in 0..<50 {
                        let server = try await ScriptedMySQL { $0.answer = { _ in Self.people } }, session = try await server.open()
                        _ = try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: 10)
                        await session.close()
                        // Whoever signs in for it does so a little later.
                        try await Task.sleep(for: .milliseconds(20))
                        #expect(server.said.filter { $0.hasPrefix("sign in") }.count == 1)
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func whatIsntASelectIsntSent() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .ok } }, session = try await server.open(patience: Self.patient)
        let before = server.said.count
        for query in ["DELETE FROM staff", "DROP TABLE staff", ""] { #expect(await error { try await session.rows(of: .query(query), mostRows: nil) } == .notASelect) }
        #expect(server.said.count == before)
        // One that passes for one, and gives no rows, is never run.
        #expect(await error { try await session.rows(of: .query("SELECT something odd"), mostRows: nil) } == .notASelect)
        #expect(!server.said.contains("execute"))
        await session.close()
        try await server.waits(for: "quit")
        #expect(server.said.suffix(2) == ["query ROLLBACK", "quit"])
    }

    @Test func aTableIsReadWithoutItsPictures() async throws {
        let server = try await ScriptedMySQL {
            $0.answer = { sql in
                switch sql {
                case "SELECT * FROM `badge ``holders```":
                    .rows([Self.staff[0], MySQLColumn(name: "Photo", type: .blob, characterSet: 63), Self.staff[1], MySQLColumn(name: "Place", type: .geometry, characterSet: 63)], [])
                case "SELECT `Name`, `Desk` FROM `badge ``holders```": Self.people
                default: .refused(1064, "You have an error in your SQL syntax")
                }
            }
        }
        let session = try await server.open(patience: Self.patient), rows = try await session.rows(of: .table(DatabaseTable(schema: nil, name: "badge `holders`", isView: false)), mostRows: nil)
        #expect(rows.skippedColumns == ["Photo", "Place"])
        #expect(texts(rows).prefix(2) == [["Name", "Desk"], ["Ana Silva", "Reception"]])
        await session.close()
        try await server.waits(for: "quit")
        #expect(server.said.filter { $0 == "execute" }.count == 1)
        #expect(server.said.filter { $0 == "forget" }.count == 2)
    }

    @Test func aTableWithNothingToReadIsEmpty() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .rows([MySQLColumn(name: "Photo", type: .blob, characterSet: 63)], []) } }
        let session = try await server.open(), rows = try await session.rows(of: .table(DatabaseTable(schema: "a", name: "b", isView: false)), mostRows: nil)
        #expect(rows.skippedColumns == ["Photo"])
        #expect(!server.said.contains("execute"))
        await session.close()
    }

    /// Somebody who may see only some of a table's columns can't ask for them all.
    @Test func onlyColumnsThatMayBeSeenAreAskedFor() async throws {
        let server = try await ScriptedMySQL {
            $0.answer = { sql in
                if sql.hasPrefix("SELECT *") { return .refused(1142, "SELECT command denied to user 'reader'@'%' for table 'staff'") }
                if sql.hasPrefix("SELECT COLUMN_NAME") { return .rows([Self.staff[0]], [Self.row("Name"), Self.row("Desk")]) }
                return Self.people
            }
        }
        let session = try await server.open(), rows = try await session.rows(of: .table(DatabaseTable(schema: nil, name: "staff", isView: false)), mostRows: nil)
        #expect(texts(rows).first == ["Name", "Desk"])
        #expect(server.said.contains("prepare SELECT `Name`, `Desk` FROM `staff`"))
        await session.close()
    }

    @Test func aServerThatDoesntPrepareQueriesIsAskedOutright() async throws {
        let server = try await ScriptedMySQL {
            $0.preparesNothing = true
            $0.answer = { _ in Self.people }
        }
        let session = try await server.open()
        #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
        #expect(texts(try await session.rows(of: .table(DatabaseTable(schema: nil, name: "staff", isView: false)), mostRows: nil)).count == 3)
        #expect(!server.said.contains("execute"))
        await session.close()
    }

    /// Servers before 8.0, and what stands in front of some, say where columns and rows end in their own way.
    @Test func olderServersAreReadToo() async throws {
        for without: MySQLCapabilities in [.noEOF, [.noEOF, .longSignInAnswers, .attributes]] {
            for prepares in [true, false] {
                let server = try await ScriptedMySQL {
                    $0.version = "5.7.44"
                    $0.plugin = "mysql_native_password"
                    $0.without = without
                    $0.preparesNothing = !prepares
                    $0.answer = { $0.contains("?") ? .refused(1064, "Near '?'") : Self.people }
                }
                let session = try await server.open()
                for _ in 0..<2 { #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3) }
                await session.close()
            }
        }
    }

    @Test func aQueryThatsRefusedSaysWhyAndTheNextOneWorks() async throws {
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("nme") ? .refused(1054, "Unknown column 'nme' in 'field list'") : Self.people } }
        let session = try await server.open()
        #expect(await error { try await session.rows(of: .query("SELECT nme FROM staff"), mostRows: nil) } == .refused("Unknown column 'nme' in 'field list'"))
        #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
        await session.close()
    }

    @Test func theTablesThatMayBeReadAreListed() async throws {
        let server = try await ScriptedMySQL {
            $0.answer = { sql in
                if sql.contains("information_schema.COLUMNS") { return .rows(Self.staff, [Self.row("people", "staff 10"), Self.row("people", "staff 9"), Self.row("people", "v"), Self.row("people", "s")]) }
                return .rows(Self.staff + [Self.staff[0]], [Self.row("people", "staff 10", "BASE TABLE"), Self.row("people", "staff 9", "BASE TABLE"), Self.row("people", "v", "VIEW"),
                                                           Self.row("people", "secret", "BASE TABLE"), Self.row("people", "s", "SEQUENCE")])
            }
        }
        let session = try await server.open(), tables = try await session.tables()
        #expect(tables == [DatabaseTable(schema: nil, name: "staff 9", isView: false), DatabaseTable(schema: nil, name: "staff 10", isView: false), DatabaseTable(schema: nil, name: "v", isView: true)])
        await session.close()
        let all = try await server.open(database: "")
        #expect(try await all.tables().first?.schema == "people")
        await all.close()
    }

    // MARK: Large answers

    private static func many(_ count: Int) -> ScriptedMySQL.Answer { .rows(staff, Array(repeating: row("Ana Silva", "Reception"), count: count)) }

    @Test func aFewRowsOutOfManyAreGivenAtOnce() async throws {
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("endless") ? .endless(Self.staff, Self.row("Ana Silva", "7")) : Self.people } }
        let session = try await server.open(), rows = try await session.rows(of: .query("SELECT * FROM endless"), mostRows: 20)
        #expect(rows.table.rows.count == 21)
        // The server was told to stop, and the session goes on.
        #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
        #expect(server.said.contains("query KILL QUERY 41"))
        await session.close()
    }

    @Test func tooManyRowsAreRefused() async throws {
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("endless") ? .endless(Self.staff, Self.row("Ana", "7")) : Self.people } }
        let session = try await server.open()
        #expect(await error { try await session.rows(of: .query("SELECT * FROM endless"), mostRows: nil) } == .tooLarge)
        #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
        await session.close()
    }

    @Test func tooManyColumnsAreRefused() async throws {
        let columns = (0..<1_200).map { MySQLColumn(name: "c\($0)", type: .varString) }
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("wide") ? .rows(columns, [columns.map { _ in [0x41] }]) : Self.people } }
        let session = try await server.open()
        #expect(await error { try await session.rows(of: .query("SELECT * FROM wide"), mostRows: nil) } == .tooLarge)
        #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
        await session.close()
    }

    /// A row with a picture in it can be longer than the protocol's longest packet.
    @Test func rowsOverSixteenMegabytesArePassedOver() async throws {
        let picture = [UInt8](repeating: 0xD8, count: 17 << 20), columns = [Self.staff[0], MySQLColumn(name: "Photo", type: .longBlob, characterSet: 63)]
        let server = try await ScriptedMySQL { $0.answer = { _ in .rows(columns, [[Array("Ana Silva".utf8), picture], [Array("Bo Chen".utf8), nil]]) } }
        let session = try await server.open(), rows = try await session.rows(of: .query("SELECT Name, Photo FROM staff"), mostRows: nil)
        #expect(texts(rows) == [["Name"], ["Ana Silva"], ["Bo Chen"]])
        #expect(rows.skippedColumns == ["Photo"])
        await session.close()
    }

    // MARK: Stopping

    @Test func cancelingStopsTheServerAndTheSessionGoesOn() async throws {
        for query in ["SELECT hangs", "SELECT * FROM endless"] {
            let server = try await ScriptedMySQL { $0.answer = { $0.contains("hangs") ? .hangs : $0.contains("endless") ? .endless(Self.staff, Self.row("Ana", "7")) : Self.people } }
            let session = try await server.open(), reading = Task { try await session.rows(of: .query(query), mostRows: nil) }
            try await server.waits(for: "execute")
            reading.cancel()
            await #expect(throws: CancellationError.self) { try await reading.value }
            #expect(texts(try await session.rows(of: .query("SELECT Name, Desk FROM staff"), mostRows: nil)).count == 3)
            #expect(server.said.contains("query KILL QUERY 41"))
            #expect(!server.said.contains { $0.hasPrefix("query KILL") && $0 != "query KILL QUERY 41" })
            await session.close()
        }
    }

    /// When it can't be stopped for certain, the connection's ended: another connection may have the number by now.
    @Test func whatCantBeStoppedIsHungUpOn() async throws {
        for trouble in 0..<4 {
            let server = try await ScriptedMySQL {
                $0.answer = { _ in .hangs }
                $0.refusesKill = trouble == 0
                $0.renumbers = trouble == 1
                $0.laterHost = trouble == 2 ? "db2" : "db1"
                $0.hidesIdentity = trouble == 3
            }
            // Whoever cancels doesn't wait for the server, which here would take until tomorrow.
            let session = try await server.open(patience: MySQLPatience(silence: .seconds(86_400), stopping: trouble == 0 ? 1 : 86_400)), reading = Task { try await session.rows(of: .query("SELECT hangs"), mostRows: nil) }
            try await server.waits(for: "execute")
            reading.cancel()
            await #expect(throws: CancellationError.self) { try await reading.value }
            #expect(await error { try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .lost)
            #expect(server.said.contains { $0.hasPrefix("query KILL") } == (trouble == 0))
            await session.close()
        }
    }

    @Test func cancelingBeforeItsTurnLeavesTheOneThatsRunning() async throws {
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("hangs") ? .hangs : Self.people } }, session = try await server.open()
        let first = Task { try await session.rows(of: .query("SELECT hangs"), mostRows: nil) }
        try await server.waits(for: "execute")
        let second = Task { try await session.rows(of: .query("SELECT second"), mostRows: nil) }, third = Task { try await session.rows(of: .query("SELECT third"), mostRows: nil) }
        try await Task.sleep(for: .milliseconds(50))
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(!server.said.contains { $0.hasPrefix("query KILL") })
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(texts(try await third.value).count == 3)
        #expect(!server.said.contains("prepare SELECT second"))
        await session.close()
    }

    @Test func aServerThatGoesQuietIsLeft() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .hangs } }
        let session = try await server.open(patience: MySQLPatience(silence: .milliseconds(400)))
        #expect(await error { try await session.rows(of: .query("SELECT hangs"), mostRows: nil) } == .timedOut)
        await session.close()
    }

    @Test func closingStopsWhatsRunning() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .hangs } }, session = try await server.open()
        let reading = Task { try await session.rows(of: .query("SELECT hangs"), mostRows: nil) }
        try await server.waits(for: "execute")
        await session.close()
        await session.close()
        let result = await reading.result
        #expect(throws: DatabaseError.self) { try result.get() }
        #expect(await error { try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .lost)
        #expect(await error { try await session.tables() } == .lost)
    }

    @Test func aServerThatsShutDownIsLost() async throws {
        let server = try await ScriptedMySQL { $0.answer = { $0.contains("hangs") ? .hangs : .refused(1053, "Server shutdown in progress") } }
        let session = try await server.open(), reading = Task { try await session.rows(of: .query("SELECT hangs"), mostRows: nil) }
        try await server.waits(for: "execute")
        server.dropAll()
        await #expect(throws: DatabaseError.lost) { try await reading.value }
        await session.close()
        let other = try await server.open()
        #expect(await error { try await other.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .lost)
        await other.close()
    }

    // MARK: Hostile servers

    @Test func aServerThatAsksForAFileGetsNone() async throws {
        for name in ["/etc/passwd", ""] {
            let server = try await ScriptedMySQL {
                $0.preparesNothing = true
                $0.answer = { _ in .raw([[0xFB] + Array(name.utf8)]) }
            }
            let session = try await server.open(), before = server.said.count
            #expect(await error { try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .lost)
            // Two before it, and the query itself; nothing after.
            #expect(server.said.count <= before + 4)
            await session.close()
        }
    }

    @Test func moreTablesThanAnybodyHasAreRefused() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .endless(Self.staff, Self.row("people", String(repeating: "a", count: 2_000))) } }
        let session = try await server.open(patience: MySQLPatience(stopping: 1))
        #expect(await error { try await session.tables() } == .tooLarge)
        await session.close()
    }

    @Test func answersThatMakeNoSenseEndTheSession() async throws {
        let column = Self.staff[0].packet([]), hostile: [ScriptedMySQL.Answer] = [
            .raw([[]]), .raw([[0xFC, 0xFF, 0xFF]]), .raw([[0xFE, 255, 255, 255, 255, 255, 255, 255, 127]]), .raw([[0]]), .raw([[1], []]), .raw([[1], [0xFF]]),
            .raw([[1], Array(column.prefix(20))]), .raw([[1], column, [9, 0x41]]), .raw([[2], column, column, [1, 0x41]]),
            // More results than were asked for.
            .raw([[1], column, [1, 0x41], [0xFE, 0, 0, 0x0A, 0, 0, 0]]),
            // A packet that says it's far longer than anything DogTags takes, or that ends too soon.
            .cut([1, 0, 0, 1, 1, 0xFF, 0xFF, 0xFF, 2]), .cut([1, 0, 0, 1, 1, 40, 0, 0, 2, 3]), .cut([1, 0, 0, 9, 1]), .cut([]),
        ]
        for (index, answer) in hostile.enumerated() {
            let server = try await ScriptedMySQL {
                $0.preparesNothing = true
                $0.answer = { $0.contains("hostile") ? answer : Self.people }
            }
            let session = try await server.open(patience: MySQLPatience(silence: .seconds(2), stopping: 1))
            let result = await error { try await session.rows(of: .query("SELECT hostile"), mostRows: nil) }
            #expect(result == .lost || result == .timedOut || result == .notASelect, "\(index): \(String(describing: result))")
            await session.close()
        }
    }

    @Test func aRowThatNeverEndsIsRefused() async throws {
        let long = MySQLPacket.framed([UInt8](repeating: 0x41, count: MySQLPacket.fullPiece), from: 3).bytes.dropLast(4)
        let start = MySQLPacket.framed([1], from: 1).bytes + MySQLPacket.framed(Self.staff[0].packet([]), from: 2).bytes
        let pieces = (0..<9).flatMap { index -> [UInt8] in
            var piece = Array(long)
            piece[3] = UInt8(3 + index)
            return piece
        }
        let server = try await ScriptedMySQL {
            $0.preparesNothing = true
            $0.answer = { _ in .cut(start + pieces) }
        }
        let session = try await server.open()
        #expect(await error { try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .tooLarge)
        await session.close()
    }

    @Test func noPasswordOrRecordIsInAnError() async throws {
        let server = try await ScriptedMySQL { $0.answer = { _ in .refused(1292, "Truncated incorrect DOUBLE value: 'Ana Silva'") } }, session = try await server.open()
        let failure = await error { try await session.rows(of: .query("SELECT Name + 1 FROM staff"), mostRows: nil) }
        let words = "\(String(describing: failure)) \(failure?.localizedDescription ?? "")"
        #expect(failure != nil && !words.contains("Ana"))
        await session.close()
        let refused = await error { try await server.open(password: "Very Secret 9") }
        let why = "\(String(describing: refused)) \(refused?.localizedDescription ?? "")"
        #expect(refused != nil && !why.contains("Very Secret"))
    }
}
