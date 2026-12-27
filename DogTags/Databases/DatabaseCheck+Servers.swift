#if DEBUG
import AppKit
import DogTagsKit

// The same sheets and Refresh Records against real servers, with nothing standing in: those `Tools/database-servers.swift` starts, which has to be
// running. It's also who changes the people over there, since DogTags can't.
//
//   database-servers /tmp/servers 1800            (says "ready")
//   DogTags -DTDatabaseCheck YES -DTDatabaseOnly servers [-DTDatabaseServers postgres,mysql]

extension DatabaseCheck {
    /// One of the servers, and how what's needed there is said in its own words.
    private struct Server {
        let name: String, port: Int

        var kind: DatabaseKind { name == "postgres" ? .postgreSQL : name == "sqlserver" ? .sqlServer : .mySQL }
        /// (A password that's a trial for every way there is of sending one.)
        static let secret = "pä$$ W0rd;\"x%41", newSecret = "n3w Pä$$;{y}"

        func address(_ security: DatabaseSecurity = .unchecked) -> DatabaseAddress { DatabaseAddress(kind: kind, host: "127.0.0.1", port: port, database: "hr", user: "reader", security: security) }

        private func pick(_ postgres: String, _ mysql: String, _ sqlServer: String) -> String { name == "postgres" ? postgres : name == "sqlserver" ? sqlServer : mysql }
        private var inside: String { pick("\\c hr\n", "USE hr;\n", "SET NOCOUNT ON;\nUSE hr;\nGO\nSET NOCOUNT ON;\n") }
        func column(_ text: String) -> String { pick("\"\(text)\"", "`\(text)`", "[\(text)]") }

        /// Has the server's owner do something in the database, and gives what comes of it.
        @discardableResult
        func owner(_ statement: String) async -> String { await ask(["statement": inside + statement]) }
        /// "restart", "pause" or "resume".
        @discardableResult
        func have(_ what: String) async -> String { await ask(["do": what]) }

        @discardableResult
        private func ask(_ question: [String: String]) async -> String {
            let id = UUID().uuidString, board = NSPasteboard(name: .init("DTDatabaseServers.ask")), answers = NSPasteboard(name: .init("DTDatabaseServers.answer"))
            board.clearContents()
            board.setData((try? JSONSerialization.data(withJSONObject: question.merging(["id": id, "server": name]) { $1 })) ?? Data(), forType: .string)
            func answer() -> [String: String]? {
                let answer = answers.data(forType: .string).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
                return answer?["id"] == id ? answer : nil
            }
            guard await wait(60, until: { answer() != nil }), let found = answer() else { check("\(name): it's told what to do", false, "\(question)"); return "" }
            if let failed = found["failed"] { check("\(name): it does what it's told", false, failed) }
            return found["words"] ?? ""
        }

        func makePeople() async {
            await ask(["statement": pick("DROP DATABASE IF EXISTS hr WITH (FORCE);\nDROP ROLE IF EXISTS reader;\nCREATE ROLE reader LOGIN PASSWORD '\(Self.secret)';\nCREATE DATABASE hr;",
                                         "DROP DATABASE IF EXISTS hr; CREATE DATABASE hr CHARACTER SET utf8mb4; DROP USER IF EXISTS reader; CREATE USER reader IDENTIFIED BY '\(Self.secret)';",
                                         "IF DB_ID('hr') IS NOT NULL BEGIN ALTER DATABASE hr SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE hr END\nGO\nIF SUSER_ID('reader') IS NOT NULL DROP LOGIN reader;\nCREATE DATABASE hr;\nGO\nALTER DATABASE hr SET AUTO_CREATE_STATISTICS OFF;\nCREATE LOGIN reader WITH PASSWORD = N'\(Self.secret)', CHECK_POLICY = OFF;")])
            let text = pick("text", "varchar(80)", "nvarchar(80)"), bytes = pick("bytea", "blob", "varbinary(max)"), n = pick("", "", "N")
            await owner("""
                CREATE TABLE staff (id int NOT NULL PRIMARY KEY, \(column("Full Name")) \(text), \(column("Level")) int, \(column("ID Number")) varchar(20), \(column("Start Date")) date, photo \(bytes));
                INSERT INTO staff VALUES (1, 'Ana Silva', 1, 'E-001', '2024-03-11', \(pick("'\\xFFD8'", "x'FFD8'", "0xFFD8"))), (2, 'Bo Chen', 5, 'E-002', NULL, NULL), (3, \(n)'Zoë O''Neil 山', 2, 'E-009', '2026-01-19', NULL);
                CREATE TABLE payroll (id int, pay int);
                INSERT INTO payroll VALUES (1, 100);
                CREATE TABLE nobody (\(column("Full Name")) \(text));\(pick("", "", "\nGO"))
                CREATE VIEW leaders AS SELECT \(column("Full Name")), \(column("Level")) FROM staff WHERE \(column("Level")) > 1;\(pick("", "", "\nGO\nCREATE USER reader FOR LOGIN reader;"))
                \(["staff", "nobody", "leaders"].map { "GRANT SELECT ON \($0) TO reader;" }.joined(separator: "\n"))
                """)
        }

        /// What tells whether anything was written over there: by anybody, anywhere.
        func state() async -> String {
            await owner(pick("SELECT txid_snapshot_xmax(txid_current_snapshot()), (SELECT count(*) FROM pg_class), (SELECT md5(string_agg(s::text, '|' ORDER BY id)) FROM staff s);",
                             "SHOW \(name == "mysql" ? "BINARY LOG" : "BINLOG") STATUS; CHECKSUM TABLE staff, payroll, nobody;",
                             "SELECT (SELECT SUM(user_updates) FROM sys.dm_db_index_usage_stats WHERE database_id = DB_ID()), (SELECT COUNT(*) FROM sys.objects), (SELECT MAX(modify_date) FROM sys.objects), (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM staff);"))
        }

        /// How many connections of DogTags' the server has.
        func sessions() async -> Int? {
            // (After what it says about going to the database.)
            Int(await owner(pick("SELECT count(*) FROM pg_stat_activity WHERE usename = 'reader';", "SELECT COUNT(*) FROM information_schema.processlist WHERE user = 'reader';", "SELECT COUNT(*) FROM sys.dm_exec_sessions WHERE login_name = 'reader';")).components(separatedBy: "\n").last ?? "")
        }
        func hasHungUp() async -> Bool {
            for _ in 0..<40 {
                if await sessions() == 0 { return true }
                try? await Task.sleep(for: .milliseconds(150))
            }
            return false
        }

        /// One that goes on for hours.
        var endless: String {
            pick("SELECT count(*) AS n FROM generate_series(1, 4000000000) a, generate_series(1, 4000) b", "SELECT COUNT(*) AS n FROM information_schema.columns a, information_schema.columns b, information_schema.columns c",
                 "SELECT COUNT_BIG(*) AS n FROM sys.all_columns a CROSS JOIN sys.all_columns b CROSS JOIN sys.all_columns c")
        }
        func change(_ people: String) async { await owner(people) }
        /// Hangs up on DogTags, as a server does on somebody who says nothing for long.
        func hangUp() async {
            guard name != "postgres", name != "sqlserver" else {
                await owner(pick("SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = 'reader';", "",
                                 "DECLARE @all varchar(max) = ''; SELECT @all += 'KILL ' + CAST(session_id AS varchar) + ';' FROM sys.dm_exec_sessions WHERE login_name = 'reader'; EXEC(@all);"))
                return
            }
            let ids = await owner("SELECT id FROM information_schema.processlist WHERE user = 'reader';")
            await owner(ids.split(whereSeparator: \.isWhitespace).map { "KILL \($0);" }.joined(separator: "\n"))
        }
        func rename(_ column: String, to new: String) async {
            await owner(pick("ALTER TABLE staff RENAME COLUMN \"\(column)\" TO \"\(new)\";", "ALTER TABLE staff RENAME COLUMN `\(column)` TO `\(new)`;", "EXEC sp_rename 'dbo.staff.[\(column)]', '\(new)', 'COLUMN';"))
        }
        func setPassword(_ password: String) async {
            await owner(pick("ALTER ROLE reader PASSWORD '\(password)';", "ALTER USER reader IDENTIFIED BY '\(password)';", "ALTER LOGIN reader WITH PASSWORD = N'\(password)';"))
        }
    }

    static func checkServers() async {
        let ports = NSPasteboard(name: .init("DTDatabaseServers")).data(forType: .string).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Int] ?? [:]
        guard !ports.isEmpty else { return print("DTDatabaseCheck: servers not run, they need Tools/database-servers.swift") }
        let wanted = UserDefaults.standard.string(forKey: "DTDatabaseServers")?.components(separatedBy: ",")
        let servers = ports.sorted { $0.key < $1.key }.filter { wanted?.contains($0.key) ?? true }.map { Server(name: $0.key, port: $0.value) }
        for server in servers {
            let start = Date()
            await checkServer(server)
            print(String(format: "DTDatabaseCheck: %@ (%.1f s)", server.name, Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        await checkWaiting(servers)
    }

    /// A server that has hung up on somebody who took their time over what to read is signed in to again without a word, and one that did it just
    /// now is said to have.
    private static func checkWaiting(_ servers: [Server]) async {
        var readers: [(server: Server, reader: DatabaseReader)] = []
        for server in servers {
            await server.makePeople()
            do { readers.append((server, try await DatabaseReader.open(.server(server.address()), password: Server.secret).reader)) } catch { check("\(server.name): it opens", false, "\(error)") }
        }
        let staff = DatabaseContent.table(DatabaseTable(name: "leaders"))
        for wait in [0.0, 21] {
            for (server, _) in readers { await server.hangUp() }
            try? await Task.sleep(for: .seconds(wait))
            for (server, reader) in readers {
                let error = await caught { _ = try await reader.rows(of: staff) }
                print("DTDatabaseCheck: \(server.name), hung up on \(Int(wait)) s before: \(error.map { "\($0)" } ?? "read")")
                if wait == 0 { check("\(server.name): one that hangs up says so", error == nil || error as? DatabaseError == .lost, "\(String(describing: error))") } else { check("\(server.name): or is signed in to again", error == nil, "\(String(describing: error))") }
                let again = await caught { _ = try await reader.rows(of: staff) }
                check("\(server.name): and the next is read", again == nil, "\(String(describing: again))")
            }
        }
        for (server, reader) in readers {
            reader.close()
            check("\(server.name): it hangs up", await server.hasHungUp())
        }
    }

    private static func fillIn(_ sheet: NSWindow, _ model: DatabaseSheetModel, for server: Server, password: String) async {
        model.kind = server.kind
        try? await Task.sleep(for: .milliseconds(150))
        for (text, name) in [("127.0.0.1", "Address"), (String(server.port), "Port"), ("hr", "Database"), ("reader", "User Name"), (password, "Password")] { await type(text, into: name, in: sheet) }
    }

    private static func checkServer(_ server: Server) async {
        let bench = Bench()
        func test(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { check("\(server.name): \(name)", condition, detail()) }
        await bench.ready()
        await server.makePeople()
        let untouched = await server.state()
        guard let (sheet, model) = await open(bench) else {
            test("the sheet opens", false)
            return await clear(bench)
        }
        func connect(_ what: String) async -> String {
            try? await Task.sleep(for: .milliseconds(150))
            returnKey(in: sheet)
            await wait(5) { model.working != nil }
            guard await wait(40, until: { model.working == nil }) else { return "still \(model.working ?? "")" }
            print("DTDatabaseCheck: \(server.name), \(what): \(model.problem ?? "connected")")
            // The keyboard's on its way to where that can be put right.
            try? await Task.sleep(for: .milliseconds(250))
            return model.problem ?? "connected"
        }

        // Getting in, or not.
        await fillIn(sheet, model, for: server, password: "wrong")
        test("a certificate it made itself isn't trusted", await connect("checked").contains("doesn’t trust the server’s certificate"), model.problem ?? "")
        model.security = .unchecked
        test("a wrong password is refused", await connect("wrong password").contains("didn’t accept the user name and password") && model.password == "wrong", model.problem ?? "")
        test("with the keyboard in it", await wait(3) { keyboardField(in: sheet) == "Password" })
        model.security = .none
        test("not encrypted too", await connect("wrong password, not encrypted").contains("didn’t accept the user name and password"), model.problem ?? "")
        await type(Server.secret, into: "Password", in: sheet)
        await type("55449", into: "Port", in: sheet)
        test("nobody's at another port", await connect("closed port").contains("The server didn’t answer."), model.problem ?? "")
        await type(String(server.port), into: "Port", in: sheet)
        await type("hq", into: "Database", in: sheet)
        test("a database that isn't there", await connect("no such database").contains("There’s no database called “hq”"), model.problem ?? "")
        test("nothing's remembered of all that", shared.connections.isEmpty && memory.count == 0)
        await type("hr", into: "Database", in: sheet)
        for security in [DatabaseSecurity.none, .unchecked] {
            model.security = security
            // The first time, its password isn't to be kept.
            model.remembersPassword = security != .none
            test("it connects, \(security)", await connect("\(security)") == "connected" && model.step == .contents, model.problem ?? "")
            guard security == .none else { break }
            test("a password that isn't to be kept isn't", shared.connections.first?.password == .asked && memory.count == 0)
            await press("Back", in: sheet)
            await wait(3) { model.step == .connection }
            try? await Task.sleep(for: .milliseconds(250))
            await type(Server.secret, into: "Password", in: sheet)
        }
        guard model.step == .contents else { return await clear(bench) }
        test("both are one connection", shared.connections.count == 1 && memory.count == 1 && shared.connections.first?.place == .server(server.address()))
        test("what this user can read is listed", model.shownItems.map(\.name).sorted() == ["leaders", "nobody", "staff"] && model.shownItems.first { $0.name == "leaders" }?.table.isView == true && model.shownItems.allSatisfy(\.schema.isEmpty), "\(model.shownItems)")

        // Choosing.
        func select(_ name: String) async -> DatabaseSheetModel.Preview {
            model.select(model.shownItems.first { $0.name == name })
            await model.settle()
            return model.preview
        }
        if case let .shown(rows) = await select("staff") {
            test("the first rows are its rows", rows.columns == ["id", "Full Name", "Level", "ID Number", "Start Date"] && rows.rows.count == 3 && rows.rows.contains { $0 == ["3", "Zoë O'Neil 山", "2", "E-009", "2026-01-19"] } && rows.skippedColumns == ["photo"], "\(rows)")
        } else {
            test("the first rows show", false, "\(model.preview)")
        }
        if case let .shown(rows) = await select("nobody") { test("an empty one has none", rows.note == "It has no rows.") } else { test("an empty one shows", false, "\(model.preview)") }
        model.choice = .query
        func ask(_ query: String) async -> String {
            model.query = query
            model.previewQuery()
            await model.settle()
            return switch model.preview {
            case let .shown(rows): "\(rows.columns) \(rows.rows)"
            case let .failed(words): words
            default: "\(model.preview)"
            }
        }
        var said = await ask("SELECT pay FROM payroll")
        print("DTDatabaseCheck: \(server.name), not theirs to read: \(said)")
        test("what isn't theirs to read is refused in the server's words", said.contains("The database couldn’t do that.") && said.lowercased().contains("denied"), said)
        said = await ask("SELECT \(server.column("Nothing")) FROM staff")
        print("DTDatabaseCheck: \(server.name), no such column: \(said)")
        test("so is a mistake", said.contains("The database couldn’t do that.") && said.contains("Nothing"), said)
        said = await ask("DELETE FROM staff")
        test("only a SELECT is sent", said.contains("Type one SELECT"), said)
        said = await ask("SELECT \(server.column("Full Name")) AS who, \(server.column("Level")) + 1 AS higher FROM staff WHERE id = 1")
        test("a query gives its rows", said == "[\"who\", \"higher\"] [[\"Ana Silva\", \"2\"]]", said)

        // A query that goes on for hours, and is stopped.
        model.query = server.endless
        model.read()
        await wait(3) { model.working != nil }
        try? await Task.sleep(for: .milliseconds(700))
        let busy = await server.sessions()
        test("reading goes on", model.working?.contains("Reading “Query in hr”") == true && busy == 1, "\(model.working ?? model.problem ?? "") \(busy ?? -1)")
        let stopped = Date()
        escape(in: sheet)
        test("Escape stops it at once", await wait(2) { model.working == nil } && Date().timeIntervalSince(stopped) < 1 && model.problem == nil && bench.sheet === sheet)
        said = await ask("SELECT 7 AS seven")
        test("the server has stopped too, and goes on with the next", said == "[\"seven\"] [[\"7\"]]" && Date().timeIntervalSince(stopped) < 8, "\(said) after \(Date().timeIntervalSince(stopped)) s")

        // Linking.
        model.choice = .table
        _ = await select("staff")
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil) else {
            test("it goes on to the columns", false, model.problem ?? "")
            return await clear(bench)
        }
        test("the columns find their fields", importing.plan?.key == Bench.number.id && importing.plan?.columns.first { $0.header == "Start Date" }?.destination == .field(Bench.start.id), "\(importing.plan?.columns.map(\.destination) ?? [])")
        importing.edit { plan in
            plan.leaveOut(column: 0)
            plan.removesMissing = true
        }
        let linked = await finish(importing, in: bench)
        guard linked, let source = bench.controller.data.source else {
            test("it links", false)
            return await clear(bench)
        }
        // (Chidi Okafor isn't over there, and linking says so before it's done.)
        test("the people come in", bench.names == ["Ana Silva", "Bo Chen", "Zoë O'Neil 山"] && bench.records[0][Bench.start.id] == "2024-03-11" && source.fileName == "staff in hr" && source.database == server.kind, "\(bench.names)")
        test("it hangs up", await server.hasHungUp())
        let state = await server.state()
        test("nothing over there has changed", state == untouched, "\(state) was \(untouched)")
        // What's kept of it, here and in the badge. (Part of the password that's written the same everywhere.)
        let remembered = [try? JSONEncoder().encode(shared.connections), try? JSONEncoder().encode(shared.link(source.id))].compactMap(\.self).map { String(decoding: $0, as: UTF8.self) }
        test("the password's in the Keychain only", remembered.count == 2 && remembered[0].contains("reader") && !remembered.contains { $0.contains("W0rd") } && (try? memory.password(for: shared.connections[0].id)) == Server.secret)
        let saved = (try? bench.document.data(ofType: bench.document.fileType ?? "com.pugglesoft.dogtags")).flatMap { try? BadgeFile.read($0) }?.design.data.source.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        test("and the badge says only what it's called", saved.contains("staff in hr") && !["W0rd", "reader", "127.0.0.1", String(server.port)].contains(where: saved.contains), saved)
        if let photo = try? RecordPhotoImport.photo(from: SyntheticPerson.jpeg(SyntheticPerson.picture(width: 200, height: 200))) { bench.controller.keepPhoto(photo, at: .field(Bench.photo.id), in: bench.records[0].id, actionName: "Choose Photo") }
        await FieldsCheck.endEvent()
        let ids = bench.records.map(\.id)
        bench.document.editHistory { $0.jobs.append(PrintJob(printer: "None", sides: [.front], records: [PrintedRecord(id: ids[0], name: "Ana Silva")])) }

        // Somebody changes the people over there, and here.
        bench.controller.editData("Type") { $0.records[1][Bench.name.id] = "Typed Here" }
        await FieldsCheck.endEvent()
        await server.change("UPDATE staff SET \(server.column("Level")) = 8 WHERE id = 1; INSERT INTO staff VALUES (4, 'Ivo Marek', 4, 'E-010', NULL, NULL);")
        let changed = await server.state()
        test("(a change over there would show)", changed != untouched)
        test("Refresh brings the changes in", await refresh(bench) && bench.records[0][Bench.level.id] == "8" && bench.names == ["Ana Silva", "Bo Chen", "Zoë O'Neil 山", "Ivo Marek"], "\(bench.names)")
        test("everybody's who they were, with their pictures", bench.records.prefix(3).map(\.id) == ids && bench.records[0].pictures[Bench.photo.id] != nil && bench.sheet == nil)
        test("and when their cards were printed", bench.document.history.printedRecordIDs == [ids[0]])
        await wait(3) { false }
        let after = await server.state()
        test("reading it again changes nothing over there either", after == changed, "\(after) was \(changed)")
        bench.undo()
        test("Undo takes it back", bench.records.count == 3 && bench.records[0][Bench.level.id] == "1" && bench.names[1] == "Typed Here")
        await FieldsCheck.endEvent()
        bench.redo()
        test("Redo brings it again", bench.records.count == 4 && bench.records[0][Bench.level.id] == "8")
        await FieldsCheck.endEvent()

        await server.change("DELETE FROM staff WHERE id = 2;")
        bench.window.dtRefreshLinkedFile(nil)
        said = await answer("Delete Record", in: bench) ?? "no alert"
        test("somebody who's gone is asked about", said.contains("Bo Chen") && said.contains("“staff in hr”"), said)
        test("and goes", await wait(5) { bench.names == ["Ana Silva", "Zoë O'Neil 山", "Ivo Marek"] }, "\(bench.names)")
        await FieldsCheck.endEvent()

        // A column with another name.
        await server.rename("Level", to: "Rank")
        let old = recordsSheetModel
        bench.window.dtRefreshLinkedFile(nil)
        if let again = await importSheet(bench, besides: old) {
            test("a column with another name is asked about", again.title == "The columns in “staff in hr” have changed", again.title)
            again.edit { plan in if let rank = plan.columns.first(where: { $0.header == "Rank" }) { plan.send(column: rank.id, to: Bench.level.id) } }
            test("and goes on", await finish(again, in: bench) && bench.records[0][Bench.level.id] == "8")
        } else {
            test("a column with another name is asked about", false)
        }

        // The password's changed over there.
        await server.setPassword(Server.newSecret)
        let before = databaseSheetModel, last = bench.controller.data.source?.refreshed
        bench.window.dtRefreshLinkedFile(nil)
        if await wait(20, until: { databaseSheetModel !== before && isOnScreen("Connect", in: bench.sheet) }), let asking = bench.sheet {
            test("a password that's changed is asked for", words(in: asking).contains("didn’t accept the user name and password") && databaseSheetModel?.chosen?.id == shared.connections.first?.id, words(in: asking))
            try? await Task.sleep(for: .milliseconds(150))
            await type(Server.newSecret, into: "Password", in: asking)
            returnKey(in: asking)
            test("and typing it goes on", await wait(20) { bench.controller.data.source?.refreshed != last && bench.sheet == nil } && (try? memory.password(for: shared.connections[0].id)) == Server.newSecret, databaseSheetModel?.problem ?? "")
            await FieldsCheck.endEvent()
        } else {
            test("a password that's changed is asked for", false)
        }

        // The server stops in the middle.
        guard let link = shared.link(source.id) else { return test("the link's kept", false) }
        var slow = link
        slow.content = .query(server.endless)
        shared.remember(slow, for: source.id)
        var kept = bench.controller.data
        bench.window.dtRefreshLinkedFile(nil)
        test("a slow one says so", await wait(5) { words(in: bench.sheet).contains("Reading “staff in hr”…") })
        escape(in: bench.sheet)
        test("Escape stops it", await wait(3) { bench.sheet == nil } && bench.controller.data == kept)
        test("and the server hears of it", await server.hasHungUp())
        bench.window.dtRefreshLinkedFile(nil)
        await wait(5) { bench.sheet != nil }
        let restarting = Task { await server.have("restart") }
        said = await answer("OK", in: bench, seconds: 60) ?? "no alert"
        print("DTDatabaseCheck: \(server.name), stopped in the middle: \(said)")
        test("one that stops in the middle changes nothing", said.contains("“staff in hr” couldn’t be read.") && said.contains("The records stay as they are.") && bench.controller.data == kept, said)
        _ = await restarting.value
        shared.remember(link, for: source.id)
        test("it's read again once it's back", await refresh(bench) && bench.sheet == nil)
        // Two badges at once, through the one connection.
        let copy = Bench()
        await copy.ready()
        copy.controller.editData("Copy") { $0 = bench.controller.data }
        await FieldsCheck.endEvent()
        let read = bench.controller.data.source?.refreshed
        for bench in [bench, copy] { bench.window.dtRefreshLinkedFile(nil) }
        test("two badges can be read for at once", await wait(10) { [bench, copy].allSatisfy { $0.controller.data.source?.refreshed != read } } && bench.sheet == nil && copy.sheet == nil && copy.names == bench.names)
        await FieldsCheck.endEvent()
        copy.end()
        if server.name != "postgres" {
            // There, and silent.
            await server.have("pause")
            bench.window.dtRefreshLinkedFile(nil)
            test("a silent one says it's reading", await wait(5) { words(in: bench.sheet).contains("Reading “staff in hr”…") })
            escape(in: bench.sheet)
            test("and can be left", await wait(3) { bench.sheet == nil })
            await server.have("resume")
        }

        // The table's gone.
        await server.change("DROP VIEW leaders;")
        await server.change("DROP TABLE staff;")
        kept = bench.controller.data
        bench.window.dtRefreshLinkedFile(nil)
        said = await answer("OK", in: bench, seconds: 20) ?? "no alert"
        print("DTDatabaseCheck: \(server.name), dropped: \(said)")
        test("a table that has gone is told, and nothing changes", said.contains("“staff in hr” couldn’t be read.") && said.contains("The database couldn’t do that.") && bench.controller.data == kept, said)

        // Letting go.
        bench.window.dtUnlinkFile(nil)
        await shared.settle()
        test("Unlink leaves nothing here", shared.connections.isEmpty && memory.count == 0 && bench.records.count == 3 && bench.controller.data.source == nil)
        await FieldsCheck.endEvent()
        bench.undo()
        await shared.settle()
        test("Undo brings it back", shared.connections.count == 1 && memory.count == 1 && bench.controller.data.source?.id == source.id)
        test("nothing's left open", await server.hasHungUp())
        await clear(bench)
    }
}
#endif
