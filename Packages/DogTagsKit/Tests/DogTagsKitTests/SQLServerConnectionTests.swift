import Foundation
import Network
import os
import Testing
@testable import DogTagsKit

/// Reading from a SQL Server, which the test itself is: finding it, encrypting, signing in, asking, stopping, and what goes wrong.
@Suite(.timeLimit(.minutes(5)))
struct SQLServerConnectionTests {
    /// Long enough for a Mac that has more to do.
    private static let patience = 120.0

    private static func open(_ server: ScriptedSQLServer, _ security: DatabaseSecurity = .none, user: String = "sa", password: String = "Pug-1") async throws -> any DatabaseSession {
        try await SQLServerDatabase.open(server.address(security, user: user), password: password, timeout: patience)
    }

    /// What goes wrong when `work` is done.
    private static func error(_ work: () async throws -> Void) async -> DatabaseError? {
        do {
            try await work()
            return nil
        } catch {
            return error as? DatabaseError
        }
    }

    private static func answering(_ tokens: [UInt8], _ change: (inout ScriptedSQLServer.Script) -> Void = { _ in }) async throws -> ScriptedSQLServer {
        try await ScriptedSQLServer {
            $0.answer = { _ in .tokens(tokens) }
            change(&$0)
        }
    }

    // MARK: Signing in

    @Test func itSignsInAndReads() async throws {
        let server = try await Self.answering(TDSWords.names(["Ada", nil, "Zoë"]))
        let session = try await Self.open(server)
        let rows = try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil)
        #expect(rows.table.rows.map { $0.map(\.text) } == [["Name"], ["Ada"], [], ["Zoë"]] && rows.skippedColumns.isEmpty)
        await session.close()
        let login = try #require(server.seen.logins.last)
        #expect(login == ScriptedSQLServer.Login(computer: TDSLogin.computer, user: "sa", password: "Pug-1", app: "DogTags", server: "127.0.0.1", database: "People",
                                                 isReadOnly: true, isWindows: false, version: 0x7400_0004))
        // It asked to encrypt first, and only then did without.
        #expect(server.seen.questions == [1, 2] && server.seen.isEncrypted == [false])
    }

    /// Everything is read in a transaction that's undone, and only what was typed is in it.
    @Test func nothingIsKept() async throws {
        let server = try await Self.answering(TDSWords.names(["Ada"]))
        let session = try await Self.open(server)
        _ = try await session.rows(of: .query("SELECT Name FROM staff;"), mostRows: 10)
        let batches = server.seen.batches
        #expect(batches.count == 5 && batches[0].contains("XACT_ABORT ON") && Array(batches[2...]) == ["BEGIN TRANSACTION", "SELECT Name FROM staff", "IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION"])
        // The server has looked at it first, without running it.
        #expect(batches[1].contains("sp_cursorprepare") && batches[1].contains("0x530045004C00450043005400"))
        #expect(server.seen.transactions == [0, 0, 0, 0x0807_0605_0403_0201, 0x0807_0605_0403_0201] && server.seen.stops == 0)
        for query in ["DELETE FROM staff", "SELECT * INTO x FROM staff", "EXEC sp_who", "SELECT 1 DELETE FROM staff"] {
            #expect(await Self.error { _ = try await session.rows(of: .query(query), mostRows: 10) } == .notASelect)
        }
        #expect(server.seen.batches.count == 5)
    }

    /// Should something else than one SELECT get past the check, the server doesn't make sense of it when it's only to look, and it's not run.
    @Test func theServerLooksFirst() async throws {
        for (number, severity, expected) in [(156, UInt8(15), DatabaseError.refused("Incorrect syntax near 'x'.")), (16938, 16, .notASelect), (16907, 16, nil)] {
            let server = try await ScriptedSQLServer {
                $0.look = .tokens(TDSWords.message(number, "Incorrect syntax near 'x'.", severity: severity) + TDSWords.message(8180, "Not prepared.") + TDSWords.done(2))
                $0.answer = { _ in .tokens(TDSWords.names(["Ada"])) }
            }
            let session = try await Self.open(server)
            let problem = await Self.error { _ = try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: 10) }
            #expect(problem == expected && server.queries == (expected == nil ? ["SELECT Name FROM staff"] : []), "\(number)")
            await session.close()
        }
    }

    @Test(arguments: [
        (18456, "Login failed for user 'sa'.", DatabaseError.signInRefused("Login failed for user 'sa'.")), (4060, "Cannot open database.", .noSuchDatabase("People")),
        (18488, "Must be changed.", .signInRefused("Must be changed.")), (40615, "Not allowed from here.", .refused("Not allowed from here.")),
    ])
    func itSaysWhyItCantComeIn(number: Int, text: String, error: DatabaseError) async throws {
        let server = try await ScriptedSQLServer {
            $0.logins = [.tokens(TDSWords.message(number, text) + (number == 18456 ? [] : TDSWords.message(18456, "Login failed.")) + TDSWords.done(2))]
        }
        #expect(await Self.error { _ = try await Self.open(server) } == error)
    }

    @Test func aWindowsAccount() async throws {
        let server = try await ScriptedSQLServer { $0.account = ("ada", "PUGS", "Pug-Win-1") }
        await (try await Self.open(server, user: "PUGS\\ada", password: "Pug-Win-1")).close()
        #expect(await Self.error { _ = try await Self.open(server, user: "PUGS\\ada", password: "wrong") } == .signInRefused("Login failed."))
        #expect(server.seen.windowsAnswers == [true, false])
        // The password and the name aren't in the message that anybody on the way could read.
        #expect(server.seen.logins.allSatisfy { $0.isWindows && $0.user.isEmpty && $0.password.isEmpty })
        // A server that wants a Windows account from somebody who has none.
        #expect(await Self.error { _ = try await Self.open(server) } == .signInRefused(""))
    }

    @Test func somethingOlder() async throws {
        let server = try await ScriptedSQLServer { $0.logins = [.tokens(TDSWords.signedIn(version: [0x73, 0x0B, 0, 3]))] }
        guard case .unsupported = await Self.error({ _ = try await Self.open(server) }) else { Issue.record("it was let in"); return }
    }

    // MARK: Encryption

    @Test(.enabled(if: SQLServerIdentity.canBeMade), arguments: DatabaseSecurity.allCases)
    func itEncrypts(security: DatabaseSecurity) async throws {
        let identity = try SQLServerIdentity.here.get()
        let server = try await Self.answering(TDSWords.names(["Ada"])) {
            $0.encryption = .asked()
            $0.identity = identity
        }
        try await TDSTrust.$anchors.withValue(security == .checked ? [identity.certificate] : []) {
            let session = try await Self.open(server, security)
            #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 2)
            await session.close()
        }
        // It's encrypted for somebody who can do without too, the password above all.
        #expect(server.seen.isEncrypted == [true] && server.seen.logins.first?.password == "Pug-1")
    }

    @Test(.enabled(if: SQLServerIdentity.canBeMade), arguments: DatabaseSecurity.allCases)
    func aServerThatOnlyTakesTheNewWay(security: DatabaseSecurity) async throws {
        let identity = try SQLServerIdentity.here.get()
        let server = try await Self.answering(TDSWords.names(["Ada"])) {
            $0.encryption = .first
            $0.identity = identity
        }
        try await TDSTrust.$anchors.withValue(security == .checked ? [identity.certificate] : []) {
            let session = try await Self.open(server, security)
            #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 2)
            await session.close()
        }
        #expect(server.seen.isEncrypted == [true] && server.seen.logins.first?.version == TDSLogin.version80)
        if security == .checked {
            guard case .untrusted = await Self.error({ _ = try await Self.open(server, .checked) }) else { Issue.record("trusted"); return }
        }
    }

    @Test(.enabled(if: SQLServerIdentity.canBeMade))
    func onlyTheRightCertificateIsTrusted() async throws {
        let here = try SQLServerIdentity.here.get(), elsewhere = try SQLServerIdentity.elsewhere.get()
        for (identity, anchors, why) in [(here, [], "Nobody this Mac trusts has signed it."), (elsewhere, [elsewhere.certificate], "It’s for another server than 127.0.0.1."),
                                         (elsewhere, [here.certificate], "")] as [(SQLServerIdentity, [Data], String)] {
            let server = try await ScriptedSQLServer {
                $0.encryption = .asked()
                $0.identity = identity
            }
            await TDSTrust.$anchors.withValue(anchors) {
                let error = await Self.error { _ = try await Self.open(server, .checked) }
                guard case let .untrusted(said) = error else { Issue.record("\(String(describing: error))"); return }
                #expect(why.isEmpty || said == why)
            }
            // Nothing was said to it: no name, no password.
            #expect(server.seen.logins.isEmpty)
        }
    }

    @Test func aServerThatDoesntEncrypt() async throws {
        let server = try await ScriptedSQLServer()
        for security in [DatabaseSecurity.checked, .unchecked] {
            #expect(await Self.error { _ = try await Self.open(server, security) } == .notEncrypted)
        }
        #expect(server.seen.logins.isEmpty)
    }

    @Test(.enabled(if: SQLServerIdentity.canBeMade))
    func aServerThatOnlyEncryptsTheOldWay() async throws {
        let server = try await ScriptedSQLServer {
            $0.encryption = .asked(newest: 0x0301)
            $0.identity = try? SQLServerIdentity.here.get()
        }
        guard case .unsupported = await Self.error({ _ = try await Self.open(server, .unchecked) }) else { Issue.record("not refused"); return }
        #expect(server.seen.logins.isEmpty)
        // Better than nothing, where nothing would do.
        await (try await Self.open(server, .none)).close()
        #expect(server.seen.isEncrypted == [true])
    }

    // MARK: Finding it

    @Test func nobodyThere() async throws {
        let address = DatabaseAddress(kind: .sqlServer, host: "127.0.0.1", port: 1, database: "", user: "sa", security: .checked)
        #expect(await Self.error { _ = try await SQLServerDatabase.open(address, password: "", timeout: Self.patience) } == .cantReach("Connection refused."))
        var wrong = address
        wrong.port = 99_999
        #expect(await Self.error { _ = try await SQLServerDatabase.open(wrong, password: "", timeout: Self.patience) } == .cantReach("Ports go from 1 to 65535."))
        wrong.host = "  "
        #expect(await Self.error { _ = try await SQLServerDatabase.open(wrong, password: "", timeout: Self.patience) } == .cantReach("There’s no address."))
    }

    @Test func somethingElseThere() async throws {
        let server = try await ScriptedSQLServer { $0.greeting = .raw(Array("HTTP/1.1 400 Bad Request\r\n\r\n".utf8)) }
        for security in DatabaseSecurity.allCases {
            let error = await Self.error { _ = try await Self.open(server, security) }
            #expect(error == .cantReach("What answers there isn’t a SQL Server."))
        }
    }

    @Test(arguments: [ScriptedSQLServer.Answer.deafness, .half([1])])
    func somethingSilentThere(greeting: ScriptedSQLServer.Answer) async throws {
        let server = try await ScriptedSQLServer { $0.greeting = greeting }
        let start = ContinuousClock.now
        await #expect(throws: DatabaseError.self) { _ = try await SQLServerDatabase.open(server.address(), password: "", timeout: 2) }
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    @Test func itGoesWhereItsSent() async throws {
        let copy = try await Self.answering(TDSWords.names(["Ada"]))
        let server = try await ScriptedSQLServer { [port = copy.port] in $0.logins = [.tokens(TDSWords.signedIn() + TDSWords.route("127.0.0.1", port))] }
        let session = try await Self.open(server)
        #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 2)
        await session.close()
        #expect(server.seen.batches.isEmpty && copy.seen.logins.first?.server == "127.0.0.1,\(copy.port)")
    }

    @Test func itDoesntGoRoundForever() async throws {
        // The first sends everybody to the second, and that one back.
        let ports = OSAllocatedUnfairLock(initialState: [Int]())
        let first = try await ScriptedSQLServer { $0.route = { ports.withLock { $0.last } } }
        let second = try await ScriptedSQLServer { [port = first.port] in $0.route = { port } }
        ports.withLock { $0 = [second.port] }
        #expect(await Self.error { _ = try await Self.open(first) } == .cantReach("It sends DogTags on and on."))
        #expect(first.seen.logins.count + second.seen.logins.count == 11)
    }

    /// A copy that's only read may be out of reach from here: then it's the database itself that's asked.
    @Test func aCopyOutOfReach() async throws {
        let server = try await ScriptedSQLServer { $0.logins = [.tokens(TDSWords.signedIn() + TDSWords.route("127.0.0.1", 1)), .tokens(TDSWords.signedIn())] }
        await (try await Self.open(server)).close()
        #expect(server.seen.logins.map(\.isReadOnly) == [true, false])
    }

    /// The database may have copies, of which this one isn't for those who only read.
    @Test func aCopyForWriters() async throws {
        let server = try await ScriptedSQLServer { $0.logins = [.tokens(TDSWords.message(979, "Not for reading.") + TDSWords.done(2)), .tokens(TDSWords.signedIn())] }
        await (try await Self.open(server)).close()
        #expect(server.seen.logins.map(\.isReadOnly) == [true, false])
    }

    @Test func aDatabaseThatsWakingUp() async throws {
        let server = try await ScriptedSQLServer { $0.logins = [.tokens(TDSWords.message(40_613, "Not available now.") + TDSWords.done(2)), .tokens(TDSWords.signedIn())] }
        await (try await Self.open(server)).close()
        #expect(server.seen.logins.count == 2)
    }

    @Test func anInstanceIsAskedFor() async throws {
        let server = try await ScriptedSQLServer()
        let browser = try await ScriptedBrowser("ServerName;DB1;InstanceName;HR;IsClustered;No;Version;16.0.1000.6;tcp;\(server.port);;")
        await TDSBrowser.$port.withValue(browser.port) {
            var address = server.address(host: "127.0.0.1\\hr", port: 1433)
            await TDSBrowser.$patience.withValue(Self.patience) {
                #expect(await Self.error { await (try await SQLServerDatabase.open(address, password: "", timeout: Self.patience)).close() } == nil)
            }
            address.host = "127.0.0.1\\payroll"
            guard case let .cantReach(why) = await Self.error({ _ = try await SQLServerDatabase.open(address, password: "", timeout: Self.patience) }) else {
                Issue.record("there’s no such instance")
                return
            }
            #expect(why.contains("payroll"))
        }
        #expect(server.seen.logins.count == 1 && browser.questions.first == [4, 0x68, 0x72, 0])
    }

    /// The answer may take longer than it takes to ask again, or the name may have another address, where nobody answers.
    @Test(arguments: [("127.0.0.1", 1.5), ("localhost", 0)]) func anInstanceIsntMissed(host: String, delay: Double) async throws {
        let browser = try await ScriptedBrowser("ServerName;DB1;InstanceName;HR;IsClustered;No;Version;16.0.1000.6;tcp;50123;;", delay: delay)
        try await TDSBrowser.$port.withValue(browser.port) {
            let port = try await TDSBrowser.$patience.withValue(Self.patience) { try await TDSBrowser.port(of: "hr", on: host) }
            #expect(port == 50123)
        }
    }

    // MARK: Asking

    @Test func whatTheServerSaysIsPassedOn() async throws {
        let server = try await Self.answering(TDSWords.message(208, "Invalid object name 'stuff'.") + TDSWords.message(1, "And more.") + TDSWords.done(2))
        let session = try await Self.open(server)
        #expect(await Self.error { _ = try await session.rows(of: .query("SELECT * FROM stuff"), mostRows: 10) } == .refused("Invalid object name 'stuff'."))
        // An error after some rows is one too.
        #expect(server.seen.batches.last?.contains("ROLLBACK") == true)
        let half = try await Self.answering(TDSWords.columns([("Name", TDSWords.nvarchar)]) + TDSWords.row([TDSWords.text("Ada")]) + TDSWords.message(8134, "Divide by zero.") + TDSWords.done(2))
        let other = try await Self.open(half)
        #expect(await Self.error { _ = try await other.rows(of: .query("SELECT Name FROM staff"), mostRows: 10) } == .refused("Divide by zero."))
    }

    @Test func someRowsOfMany() async throws {
        let server = try await ScriptedSQLServer {
            $0.answer = { _ in .endless(first: TDSWords.columns([("Name", TDSWords.nvarchar)]), again: Array([[UInt8]](repeating: TDSWords.row([TDSWords.text("Ada")]), count: 100).joined())) }
        }
        let session = try await Self.open(server)
        for _ in 0..<3 {
            #expect(try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: 5).table.rows.count == 6)
        }
        #expect(server.seen.stops == 3 && server.seen.logins.count == 1)
        // More than an import takes ends too, and the session goes on.
        #expect(await Self.error { _ = try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .tooLarge)
        #expect(try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: 1).table.rows.count == 2)
        #expect(server.seen.stops == 5 && server.seen.logins.count == 1)
    }

    @Test func cancelingStopsTheServer() async throws {
        let server = try await ScriptedSQLServer { $0.answer = { $0 == "SELECT 1" ? .tokens(TDSWords.names(["Ada"])) : .silence } }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT slow"), mostRows: nil) }
        try await waits(for: "SELECT slow") { server.queries.contains("SELECT slow") }
        // One that waits behind it, and never gets to ask. It's begun once the other has its turn: of two tasks, either may come first.
        let waiting = Task { try await session.rows(of: .query("SELECT later"), mostRows: nil) }
        try await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        await #expect(throws: CancellationError.self) { try await reading.value }
        #expect(try await session.rows(of: .query("SELECT 1"), mostRows: nil).table.rows.count == 2)
        #expect(server.seen.stops == 1 && server.queries == ["SELECT slow", "SELECT 1"] && server.seen.logins.count == 1)
        await session.close()
        await #expect(throws: DatabaseError.lost) { try await session.rows(of: .query("SELECT 1"), mostRows: nil) }
    }

    /// One that doesn't stop, or is gone, is given ten seconds. Whoever canceled has their answer long before.
    @Test func aServerThatDoesntStopIsHungUpOn() async throws {
        let server = try await ScriptedSQLServer { $0.answer = { _ in .deafness } }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT slow"), mostRows: nil) }
        try await waits(for: "SELECT slow") { !server.queries.isEmpty }
        let start = ContinuousClock.now
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        #expect(await Self.error { _ = try await session.rows(of: .query("SELECT 1"), mostRows: nil) } == .timedOut)
        // Less than the two minutes any server may say nothing, with room for a Mac that has more to do.
        #expect(ContinuousClock.now - start < .seconds(100))
    }

    @Test func closingEndsWhatsGoingOn() async throws {
        let server = try await ScriptedSQLServer { $0.answer = { _ in .deafness } }
        let session = try await Self.open(server)
        let reading = Task { try await session.rows(of: .query("SELECT slow"), mostRows: nil) }
        try await waits(for: "SELECT slow") { !server.queries.isEmpty }
        await session.close()
        await #expect(throws: DatabaseError.lost) { try await reading.value }
    }

    @Test(arguments: [ScriptedSQLServer.Answer.raw([UInt8](repeating: 0x41, count: 64)), .half(TDSWords.names(["Ada"])), .tokens([0x01, 0x02]), .tokens(TDSWords.names(["Ada"]).dropLast(3)),
                      .tokens(TDSWords.row([TDSWords.text("Ada")])), .tokens(TDSWords.columns([("A", [0x99])]) + TDSWords.done())])
    func whatMakesNoSense(answer: ScriptedSQLServer.Answer) async throws {
        let server = try await ScriptedSQLServer { $0.answer = { _ in answer } }
        let session = try await Self.open(server)
        #expect(await Self.error { _ = try await session.rows(of: .query("SELECT 1"), mostRows: nil) } == .lost)
        // There's no going on after that.
        #expect(await Self.error { _ = try await session.tables() } == .lost)
    }

    @Test(arguments: [1, 9, 4096])
    func tablesOfPeople(packetSize: Int) async throws {
        let server = try await ScriptedSQLServer {
            $0.packetSize = packetSize
            $0.answer = { sql in
                if sql.contains("sys.objects") {
                    return .tokens(TDSWords.columns([("a", TDSWords.nvarchar), ("b", TDSWords.nvarchar), ("c", TDSWords.nvarchar)])
                        + [("dbo", "Staff", "U "), ("hr", "Every one", "V ")].flatMap { TDSWords.row([TDSWords.text($0.0), TDSWords.text($0.1), TDSWords.text($0.2.trimmed)]) } + TDSWords.done())
                }
                if sql.contains("sys.columns") {
                    return .tokens(TDSWords.columns([("name", TDSWords.nvarchar), ("system_type_id", TDSWords.int)])
                        + [("Na]me", 231), ("Photo", 165), ("Age", 56), ("Where", 240)].flatMap { TDSWords.row([TDSWords.text($0.0), TDSWords.long($0.1)]) } + TDSWords.done())
                }
                return .tokens(TDSWords.columns([("Na]me", TDSWords.nvarchar), ("Age", TDSWords.int)]) + TDSWords.row([TDSWords.text("Ada"), TDSWords.long(36)]) + TDSWords.done())
            }
        }
        let session = try await Self.open(server), tables = try await session.tables()
        #expect(tables == [DatabaseTable(schema: "dbo", name: "Staff", isView: false), DatabaseTable(schema: "hr", name: "Every one", isView: true)])
        let rows = try await session.rows(of: .table(DatabaseTable(schema: "h'r", name: "Every] one", isView: true)), mostRows: 20)
        // The pictures never leave the server, and are named all the same.
        #expect(rows.skippedColumns == ["Photo", "Where"] && rows.table.rows == [[TableCell("Na]me"), TableCell("Age")], [TableCell("Ada"), TableCell("36", kind: .number)]])
        #expect(server.queries.last == "SELECT TOP (20) [Na]]me], [Age] FROM [h'r].[Every]] one]")
        #expect(server.queries.dropLast().last?.contains("OBJECT_ID(N'[h''r].[Every]] one]')") == true)
        await session.close()
    }

    /// What answers DogTags' own questions may be no SQL Server at all.
    @Test func answersToSomethingElse() async throws {
        for tokens in [TDSWords.names(["Ada"]), TDSWords.columns((0..<9).map { ("c\($0)", TDSWords.nvarchar) }) + TDSWords.row((0..<9).map { TDSWords.text("\($0)") }) + TDSWords.done()] {
            let session = try await Self.open(try await Self.answering(tokens))
            #expect(await Self.error { _ = try await session.tables() } == .lost)
            #expect(await Self.error { _ = try await session.rows(of: .table(DatabaseTable(schema: "dbo", name: "Staff")), mostRows: nil) } == .lost)
            await session.close()
        }
    }

    /// However few tables are said to have names without end, they aren't all kept.
    @Test func namesWithoutEnd() async throws {
        let long = TDSWords.text(String(repeating: "x", count: 30_000)), row = TDSWords.row([long, long, long])
        let server = try await ScriptedSQLServer {
            $0.packetSize = 32_000
            $0.answer = { _ in .endless(first: TDSWords.columns((0..<3).map { ("c\($0)", TDSWords.nvarchar) }), again: row) }
        }
        let session = try await Self.open(server)
        #expect(await Self.error { _ = try await session.tables() } == .tooLarge)
        await session.close()
    }

    @Test func aTableThatsGone() async throws {
        let server = try await Self.answering(TDSWords.columns([("name", TDSWords.nvarchar), ("system_type_id", TDSWords.int)]) + TDSWords.done())
        let session = try await Self.open(server)
        guard case .refused = await Self.error({ _ = try await session.rows(of: .table(DatabaseTable(schema: "dbo", name: "Gone", isView: false)), mostRows: nil) }) else {
            Issue.record("there’s no such table")
            return
        }
    }

    /// Results aren't mixed: more than one means that something else than a SELECT ran.
    @Test func twoResults() async throws {
        let server = try await Self.answering(TDSWords.names(["Ada"]) + TDSWords.names(["Bob"]))
        let session = try await Self.open(server)
        #expect(await Self.error { _ = try await session.rows(of: .query("SELECT Name FROM staff"), mostRows: nil) } == .notASelect)
        #expect(server.seen.batches.last?.contains("ROLLBACK") == true)
        await session.close()
    }

    /// Columns the query makes no text of are named, whatever else there is.
    @Test func aQueryWithPictures() async throws {
        let server = try await Self.answering(TDSWords.columns([("Photo", TDSWords.varbinary), ("Name", TDSWords.nvarchar)])
            + TDSWords.row([TDSWords.bytes("0200000000000000 02000000 FFD8 00000000"), TDSWords.text("Ada")]) + TDSWords.done())
        let rows = try await Self.open(server).rows(of: .query("SELECT Photo, Name FROM staff"), mostRows: nil)
        #expect(rows.skippedColumns == ["Photo"] && rows.table.rows.map { $0.map(\.text) } == [["Name"], ["Ada"]])
    }
}

/// The service that knows instances' ports, on a port of its own.
private final class ScriptedBrowser: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener
    private let lock = NSLock()
    private var asked: [[UInt8]] = []

    var questions: [[UInt8]] { lock.withLock { asked } }

    /// Every answer takes `delay` seconds.
    init(_ answer: String, delay: Double = 0) async throws {
        let parameters = NWParameters.udp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        let started = TDSOnce<UInt16>(), queue = DispatchQueue(label: "ScriptedBrowser")
        let datagram = [5] + TDSWords.short(answer.utf8.count) + Array(answer.utf8)
        let holder = Holder()
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receiveMessage { data, _, _, _ in
                holder.browser?.note([UInt8](data ?? Data()))
                queue.asyncAfter(deadline: .now() + delay) { connection.send(content: Data(datagram), completion: .idempotent) }
            }
        }
        listener.stateUpdateHandler = { [listener] state in
            if case .ready = state { started.give(.success(listener.port?.rawValue ?? 0)) }
            if case let .failed(error) = state { started.give(.failure(error)) }
        }
        listener.start(queue: queue)
        port = try await started.value()
        holder.browser = self
    }

    deinit { listener.cancel() }

    private func note(_ question: [UInt8]) { lock.withLock { asked.append(question) } }

    private final class Holder: @unchecked Sendable {
        weak var browser: ScriptedBrowser?
    }
}
