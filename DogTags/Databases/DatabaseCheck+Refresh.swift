#if DEBUG
import AppKit
import DogTagsKit
import SQLite3

// Refresh Records for a badge that's linked to a database, letting go of it, and what a server or a person can do meanwhile.

extension DatabaseCheck {
    private static func refreshItem(_ bench: Bench) -> Bool { bench.window.validateMenuItem(item(#selector(BadgeCommands.dtRefreshLinkedFile(_:)))) }

    /// Begins a refresh that asks for something first, and waits for the sheet it asks in.
    private static func refreshAsking(_ bench: Bench) async -> (sheet: NSWindow, model: DatabaseSheetModel)? {
        let before = databaseSheetModel
        bench.window.dtRefreshLinkedFile(nil)
        guard await wait(8, until: { databaseSheetModel != nil && databaseSheetModel !== before && bench.sheet != nil && isOnScreen("Connect", in: bench.sheet) }), let model = databaseSheetModel, let sheet = bench.sheet else { return nil }
        try? await Task.sleep(for: .milliseconds(150))
        return (sheet, model)
    }

    /// Waits for a refresh that's begun to be done.
    private static func refreshed(_ bench: Bench, since before: Date?) async -> Bool {
        let isDone = await wait(8) { bench.controller.data.source?.refreshed != before && bench.sheet == nil }
        await FieldsCheck.endEvent()
        return isDone
    }

    // MARK: Refreshing

    static func checkRefresh() async {
        let bench = Bench(), database = database()
        await bench.ready()
        let ids = bench.records.map(\.id)
        if let photo = try? RecordPhotoImport.photo(from: SyntheticPerson.jpeg(SyntheticPerson.picture(width: 500, height: 500))) { bench.controller.keepPhoto(photo, at: .field(Bench.photo.id), in: ids[0], actionName: "Choose Photo") }
        await FieldsCheck.endEvent()
        guard let source = await link(bench) else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        check("nothing stays connected", await wait(3) { database.openCount == 0 })
        database.forgetLog()
        check("Refresh is offered", refreshItem(bench))
        try? await Task.sleep(for: .milliseconds(300))
        check("nothing's read before somebody says so", database.log.targets.isEmpty)

        // Something has changed, and the columns are in another order.
        database.change { $0.rows["staff"] = DatabaseRows("ID Number,photo2,Full Name,Level\nE-009,,Hana Sato,2\nE-001,,Ana Silva,8\nE-002,,Bo Chen,5\nE-010,,Ivo Marek,4", skipping: ["photo"]) }
        check("Refresh Records reads it again", await refresh(bench))
        check("by the same way, and all of it", database.log.targets == [.server(address)] && database.log.passwords == ["s3cret"] && database.log.limits == [nil], "\(database.log)")
        check("a changed value comes in", bench.records.first { $0.id == ids[0] }?[Bench.level.id] == "8")
        check("so does somebody new", bench.names.contains("Ivo Marek") && bench.records.count == 5, "\(bench.names)")
        check("pictures stay", bench.records.first { $0.id == ids[0] }?.pictures[Bench.photo.id] != nil)
        check("it's one undo step", bench.document.undoManager?.undoActionName == "Refresh Records")
        check("what's left out isn't said every time", bench.sheet == nil)
        check("the link's the same one", bench.controller.data.source?.id == source.id && bench.controller.data.source?.fileName == "staff in hr" && bench.controller.data.source?.database == .postgreSQL)
        check("the strip says what it did", await wait(3) { words(in: bench.window.window).contains("1 added, 1 updated") }, words(in: bench.window.window))
        check("it hangs up after", await wait(3) { database.openCount == 0 })
        bench.undo()
        check("Undo takes it back", bench.records.count == 4 && bench.records.first { $0.id == ids[0] }?[Bench.level.id] == "1")
        await FieldsCheck.endEvent()

        // One more column of pictures.
        database.change { $0.rows["staff"]?.skippedColumns = ["photo", "scan"] }
        bench.window.dtRefreshLinkedFile(nil)
        var said = await answer("OK", in: bench)
        check("a new column that's left out is said, and only that one", said?.contains("“scan” is left out") == true && said?.contains("photo") == false, said ?? "no alert")
        await FieldsCheck.endEvent()
        check("once", await refresh(bench) && bench.sheet == nil)
        check("this Mac knows", shared.link(source.id)?.skippedColumns == ["photo", "scan"])

        // Slowly.
        let before = bench.controller.data
        database.change { $0.reading = .takes(30) }
        bench.window.dtRefreshLinkedFile(nil)
        check("a slow one says what's going on", await wait(5) { words(in: bench.sheet).contains("Reading “staff in hr”…") }, words(in: bench.sheet))
        check("the command waits meanwhile", !refreshItem(bench))
        escape(in: bench.sheet)
        check("Escape stops it, and nothing changes", await wait(5) { bench.sheet == nil } && bench.controller.data == before)
        check("the server hears of it", await wait(5) { database.log.canceled == 1 && database.openCount == 0 }, "\(database.log)")

        // The badge is changed, or unlinked, while it's read.
        database.change {
            $0.reading = .takes(0.4)
            $0.rows["staff"] = DatabaseRows("Full Name,Level,ID Number\nAna Silva,9,E-001", skipping: ["photo", "scan"])
        }
        bench.window.dtRefreshLinkedFile(nil)
        try? await Task.sleep(for: .milliseconds(100))
        bench.controller.editData("Type") { $0.records[1][Bench.name.id] = "Bo Li" }
        check("what's typed meanwhile stays", await wait(5) { bench.records[0][Bench.level.id] == "9" } && bench.records[1][Bench.name.id] == "Bo Li")
        await FieldsCheck.endEvent()
        database.change { $0.rows["staff"] = DatabaseRows("Full Name,Level,ID Number\nAna Silva,3,E-001") }
        bench.window.dtRefreshLinkedFile(nil)
        try? await Task.sleep(for: .milliseconds(100))
        bench.window.dtUnlinkFile(nil)
        try? await Task.sleep(for: .milliseconds(900))
        check("one that's unlinked meanwhile is left alone", bench.records[0][Bench.level.id] == "9" && bench.controller.data.source == nil && bench.sheet == nil)
        check("and its connection isn't remembered again", shared.connections.isEmpty && memory.count == 0)
        said = nil
        await clear(bench)
    }

    static func checkMissing() async {
        let bench = Bench(), database = database { $0.rows["staff"] = DatabaseRows("Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,2,E-002\nChidi Okafor,3,E-003") }
        guard let source = await link(bench, { $0.edit { $0.removesMissing = true } }) else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        let linked = bench.controller.data
        database.change { $0.rows["staff"] = DatabaseRows("Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,2,E-002") }
        bench.window.dtRefreshLinkedFile(nil)
        var said = await answer("Cancel", in: bench)
        check("somebody who has gone is asked about, by name", said?.contains("isn’t in “staff in hr” any more") == true && said?.contains("Chidi Okafor") == true, said ?? "no alert")
        check("Cancel changes nothing", bench.controller.data == linked)
        bench.window.dtRefreshLinkedFile(nil)
        _ = await answer("Keep Record", in: bench)
        check("they can be kept", await wait(5) { bench.controller.data.source != linked.source } && bench.records.count == 3)
        await FieldsCheck.endEvent()
        bench.window.dtRefreshLinkedFile(nil)
        _ = await answer("Delete Record", in: bench)
        check("or deleted", await wait(5) { bench.records.count == 2 })
        await FieldsCheck.endEvent()

        // Emptied: down to its columns, to rows with nothing in them, or to columns of pictures.
        let before = bench.controller.data
        for rows in [DatabaseRows("Full Name,Level,ID Number"), DatabaseRows("Full Name,Level,ID Number\n , ,\n,,"), DatabaseRows(table: DataTable(rows: []), skippedColumns: ["photo"]), DatabaseRows(table: DataTable(rows: [[], [], []]))] {
            database.change { $0.rows["staff"] = rows }
            bench.window.dtRefreshLinkedFile(nil)
            said = await answer("OK", in: bench)
            check("an emptied table deletes nobody", said?.contains("has no records in it now") == true && bench.controller.data == before, "\(rows.table.rows.count) rows: \(said ?? "no alert")")
        }

        // The columns have changed.
        database.change { $0.rows["staff"] = DatabaseRows("Person,Rank,Number\nAna Silva,4,E-001\nBo Chen,2,E-002") }
        let old = recordsSheetModel
        bench.window.dtRefreshLinkedFile(nil)
        guard let again = await importSheet(bench, besides: old) else {
            check("changed columns are asked about", false)
            return await clear(bench)
        }
        check("the sheet says why", again.title == "The columns in “staff in hr” have changed" && !words(in: bench.sheet).contains("file"), words(in: bench.sheet))
        again.edit { plan in
            for column in plan.columns { plan.send(column: column.id, to: column.header == "Person" ? Bench.name.id : column.header == "Rank" ? Bench.level.id : Bench.number.id) }
            (plan.updates, plan.key) = (true, Bench.number.id)
        }
        check("it goes on with the new ones", await finish(again, in: bench) && bench.records[0][Bench.level.id] == "4", "\(bench.records.map(\.values))")
        check("the link's the same one, to a database still", bench.controller.data.source?.id == source.id && bench.controller.data.source?.database == .postgreSQL && bench.controller.data.source?.options.hasHeader == true)
        database.change { $0.rows["staff"] = DatabaseRows("Person,Rank,Number\nAna Silva,6,E-001\nBo Chen,2,E-002") }
        check("and remembers them", await refresh(bench) && bench.records[0][Bench.level.id] == "6")

        // The table has gone.
        database.change {
            $0.rows["people"] = $0.rows.removeValue(forKey: "staff")
            $0.tables = [DatabaseTable(schema: "public", name: "people")]
        }
        let kept = bench.controller.data
        bench.window.dtRefreshLinkedFile(nil)
        let asked = databaseSheetModel
        said = await answer("Connection…", in: bench)
        check("a table that has gone is told, and nothing changes", said?.contains("“staff in hr” couldn’t be read.") == true && said?.contains("The records stay as they are.") == true && bench.controller.data == kept, said ?? "no alert")
        guard await wait(5, until: { databaseSheetModel !== asked && isOnScreen("Connect", in: bench.sheet) }), let model = databaseSheetModel, let sheet = bench.sheet else {
            check("another can be chosen", false)
            return await clear(bench)
        }
        try? await Task.sleep(for: .milliseconds(150))
        check("the sheet has the connection, and says what for", sheet.title == "Refresh from “staff in hr”" && model.host == "db.example.com" && model.problem != nil)
        returnKey(in: sheet)
        check("it shows what's there now", await wait(5) { model.step == .contents && model.working == nil && table(in: sheet)?.numberOfRows == 1 } && model.problem?.contains("staff does not exist") == true, model.problem ?? "nothing")
        check("there's nothing to choose about staying linked", !isOnScreen("Keep the badge linked", in: sheet) && isOnScreen("Refresh", in: sheet))
        model.select(model.shownItems.first)
        let last = bench.controller.data.source?.refreshed
        returnKey(in: sheet)
        check("and goes on from another", await refreshed(bench, since: last) && bench.controller.data.source?.fileName == "people in hr" && bench.controller.data.source?.id != source.id, bench.controller.data.source?.fileName ?? "")
        check("which is read from then on", await refresh(bench) && database.log.asked.last == .table(DatabaseTable(schema: "public", name: "people")))
        await clear(bench)
    }

    static func checkTrouble() async {
        let bench = Bench(), database = database()
        guard let source = await link(bench) else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        let before = bench.controller.data
        func since() -> Date? { bench.controller.data.source?.refreshed }

        // The server isn't there, or hangs up.
        for (error, words) in [(DatabaseError.cantReach("Connection refused"), "The server didn’t answer."), (.timedOut, "took too long"), (.untrusted("expired"), "doesn’t trust the server’s certificate"), (.noSuchDatabase("hr"), "no database called “hr”")] {
            database.change { $0.opening = .refuses(error) }
            bench.window.dtRefreshLinkedFile(nil)
            let said = await answer("OK", in: bench)
            check("“\(words)”", said?.contains("“staff in hr” couldn’t be read.") == true && said?.contains(words) == true && bench.controller.data == before, said ?? "no alert")
        }
        database.change { ($0.opening, $0.reading) = (.answers, .refuses(.lost)) }
        bench.window.dtRefreshLinkedFile(nil)
        var said = await answer("OK", in: bench)
        check("one that hangs up halfway changes nothing", said?.contains("was lost") == true && bench.controller.data == before, said ?? "no alert")
        database.change { $0.reading = .answers }
        check("the next one works", await refresh(bench))

        // The password has been changed over there.
        database.change { $0.password = "n3w" }
        guard let (sheet, model) = await refreshAsking(bench) else {
            check("a password that's refused is asked for", false)
            return await clear(bench)
        }
        check("a password that's refused is asked for, and the rest is there", model.host == "db.example.com" && model.database == "hr" && model.user == "reader" && model.password.isEmpty && words(in: sheet).contains("didn’t accept the user name and password"), words(in: sheet))
        check("the keyboard's in it", await wait(3) { keyboardField(in: sheet) == "Password" }, keyboardField(in: sheet) ?? "nowhere")
        var last = since()
        await type("n3w", into: "Password", in: sheet)
        returnKey(in: sheet)
        check("typing it goes on, straight to the records", await refreshed(bench, since: last))
        check("the new one is kept", (try? memory.password(for: shared.connections[0].id)) == "n3w" && memory.count == 1 && shared.connections.count == 1)
        check("and used", await refresh(bench) && database.log.passwords.last == "n3w")

        // It's gone from the Keychain, or the Keychain says no.
        try? memory.remove(shared.connections[0].id)
        guard let gone = await refreshAsking(bench) else {
            check("a password that's gone is asked for", false)
            return await clear(bench)
        }
        check("a password that's gone is asked for", words(in: gone.sheet).contains("isn’t in the Keychain any more"), words(in: gone.sheet))
        last = since()
        await type("n3w", into: "Password", in: gone.sheet)
        await press("Remember password in the Keychain", in: gone.sheet)
        check("it needn't be kept", await wait(3) { !gone.model.remembersPassword })
        returnKey(in: gone.sheet)
        check("and it goes on", await refreshed(bench, since: last) && memory.count == 0 && shared.connections[0].password == .asked)
        database.forgetLog()
        guard let asked = await refreshAsking(bench) else {
            check("then it's asked for each time", false)
            return await clear(bench)
        }
        check("then it's asked for each time, before anything's connected to", words(in: asked.sheet).contains("The password isn’t kept on this Mac.") && database.log.targets.isEmpty && !asked.model.remembersPassword, words(in: asked.sheet))
        check("the keyboard's in it then too", await wait(3) { keyboardField(in: asked.sheet) == "Password" })
        escape(in: asked.sheet)
        check("Escape leaves it", await wait(5) { bench.sheet == nil } && database.log.targets.isEmpty)
        guard let kept = await refreshAsking(bench) else {
            check("it asks again", false)
            return await clear(bench)
        }
        last = since()
        await type("n3w", into: "Password", in: kept.sheet)
        await press("Remember password in the Keychain", in: kept.sheet)
        await wait(3) { kept.model.remembersPassword }
        returnKey(in: kept.sheet)
        check("it can be kept after all", await refreshed(bench, since: last) && memory.count == 1)
        memory.refuse(.locked)
        guard let locked = await refreshAsking(bench) else {
            check("a locked Keychain is told", false)
            return await clear(bench)
        }
        check("a locked Keychain is told", words(in: locked.sheet).contains("is locked. Unlock it, or type the password."), words(in: locked.sheet))
        memory.refuse(nil)
        last = since()
        returnKey(in: locked.sheet)
        check("and once it's unlocked, Return goes on", await refreshed(bench, since: last))

        // Another Mac: the badge, and nothing else.
        let other = Bench()
        await other.ready()
        other.controller.editData("Open") { $0.source = LinkedSource(fileName: "staff in hr", database: .postgreSQL, options: source.options) }
        await FieldsCheck.endEvent()
        database.forgetLog()
        guard let elsewhere = await refreshAsking(other) else {
            check("on another Mac it asks how to connect", false)
            await clear(other)
            return await clear(bench)
        }
        check("on another Mac it asks how to connect", words(in: elsewhere.sheet).contains("linked on another Mac") && elsewhere.model.host.isEmpty && database.log.targets.isEmpty, words(in: elsewhere.sheet))
        check("the connections of this one are offered", isOnScreen("Connection", in: elsewhere.sheet))
        elsewhere.model.choose(shared.connections[0].id)
        await wait(3) { elsewhere.model.usesKeptPassword }
        try? await Task.sleep(for: .milliseconds(150))
        returnKey(in: elsewhere.sheet)
        check("with the table it was called after chosen", await wait(5) { elsewhere.model.step == .contents && elsewhere.model.selected?.name == "staff" && elsewhere.model.selected?.schema == "" })
        await elsewhere.model.settle()
        returnKey(in: elsewhere.sheet)
        said = await answer("OK", in: other)
        check("and it goes on, saying what's left out", said?.contains("“photo” is left out") == true && other.names.contains("Hana Sato"), said ?? "no alert")
        await FieldsCheck.endEvent()
        check("without asking the next time", await refresh(other) && other.sheet == nil)
        check("two badges use one connection", shared.connections.count == 1 && shared.linkCount(of: shared.connections[0].id) == 2)
        await clear(other)
        await clear(bench)
    }

    // MARK: Letting go

    static func checkUnlinking() async {
        let bench = Bench(), database = database()
        guard let source = await link(bench) else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        let connection = shared.connections[0], count = bench.records.count
        check("Unlink is offered", bench.window.validateMenuItem(item(#selector(BadgeCommands.dtUnlinkFile(_:)))))
        bench.window.dtUnlinkFile(nil)
        check("Unlink keeps the records", await wait(3) { bench.controller.data.source == nil } && bench.records.count == count && bench.document.undoManager?.undoActionName == "Unlink Records", bench.document.undoManager?.undoActionName ?? "")
        await shared.settle()
        check("the link, the connection and the password are let go of", shared.connections.isEmpty && memory.count == 0 && shared.linkCount(of: connection.id) == 0)
        await FieldsCheck.endEvent()
        database.forgetLog()
        bench.undo()
        await shared.settle()
        check("Undo brings them back", bench.controller.data.source?.id == source.id && shared.connections.map(\.id) == [connection.id] && memory.count == 1)
        check("and connects to nothing", database.log.targets.isEmpty)
        check("it can be refreshed as before", await refresh(bench) && database.log.passwords == ["s3cret"] && bench.sheet == nil)

        // Another badge through the same connection.
        let other = Bench()
        guard await link(other) != nil else {
            check("another badge links", false)
            await clear(other)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        check("another badge is linked through it", shared.connections.count == 1 && shared.linkCount(of: connection.id) == 2)
        other.window.dtUnlinkFile(nil)
        await shared.settle()
        check("a connection something else uses stays", shared.connections.count == 1 && memory.count == 1 && shared.linkCount(of: connection.id) == 1)
        await FieldsCheck.endEvent()

        // A copy of the badge is open.
        let copy = Bench()
        await copy.ready()
        copy.controller.editData("Copy") { $0.source = bench.controller.data.source }
        await FieldsCheck.endEvent()
        copy.window.dtUnlinkFile(nil)
        await shared.settle()
        check("unlinking a copy leaves the badge its link", shared.linkCount(of: connection.id) == 1 && shared.connections.count == 1)
        check("which can still be refreshed", await refresh(bench) && bench.sheet == nil)

        // Linked to something else instead.
        await FieldsCheck.endEvent()
        guard let (sheet, model) = await open(bench) else {
            check("it can be linked to something else", false)
            for bench in [copy, other] { await clear(bench) }
            return await clear(bench)
        }
        model.choose(nil)
        try? await Task.sleep(for: .milliseconds(150))
        _ = await fillIn(sheet)
        await type("people", into: "Database", in: sheet)
        returnKey(in: sheet)
        await wait(8) { model.step == .contents && model.working == nil }
        model.select(model.shownItems.first)
        returnKey(in: sheet)
        if let importing = await importSheet(bench, besides: nil) { _ = await finish(importing, in: bench) }
        await shared.settle()
        let new = bench.controller.data.source
        check("linking it to something else lets go of what it had", new?.fileName == "staff in people" && new?.id != source.id && shared.connections.count == 1 && shared.connections.first?.id != connection.id && memory.count == 1,
              "\(new?.fileName ?? "") \(shared.connections.count) \(memory.count)")
        bench.undo()
        await shared.settle()
        check("Undo goes back to that", bench.controller.data.source?.id == source.id && shared.connection(connection.id) != nil && shared.link(source.id)?.connection == connection.id)
        check("and refreshes from it", await refresh(bench) && database.log.targets.last == .server(address))

        // The last badge that used a connection lets go of it while another's columns are chosen.
        await FieldsCheck.endEvent()
        let next = Bench()
        let isLinked = await link(next) { _ in bench.window.dtUnlinkFile(nil) } != nil
        await FieldsCheck.endEvent()
        await shared.settle()
        check("a badge that's being linked keeps its connection when another is unlinked", isLinked && bench.controller.data.source == nil && shared.connection(connection.id)?.password == .kept && (try? memory.password(for: connection.id)) == "s3cret", "\(isLinked) \(shared.connections.count) \(memory.count)")
        check("and refreshes without asking", await refresh(next) && next.sheet == nil, words(in: next.sheet))
        if let sheet = next.sheet { next.window.window?.endSheet(sheet) }
        for bench in [next, copy, other] { await clear(bench) }
        await clear(bench)
    }

    static func checkEarlier() async {
        let bench = Bench()
        _ = database()
        var other = address
        (other.host, other.database, other.kind, other.port, other.security) = ("mysql.example.com", "members", .mySQL, 3307, .unchecked)
        let first = await shared.remember(.server(address), password: .keep("s3cret")).connection
        let second = await shared.remember(.server(other), password: .ask).connection
        guard let (sheet, model) = await open(bench) else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        check("the last one used is filled in", model.chosen?.id == second.id && model.kind == .mySQL && model.port == "3307" && model.security == .unchecked && !model.remembersPassword)
        check("with the keyboard where the password goes", await wait(3) { keyboardField(in: sheet) == "Password" }, keyboardField(in: sheet) ?? "nowhere")
        if let menu = ControlDriver.control("Connection", in: sheet.contentView) {
            let offered = await ControlDriver.choose(["hr at db.example.com"], from: menu)
            check("those before are offered by name", offered == ["New Connection", "", "members at mysql.example.com", "hr at db.example.com"], "\(offered ?? [])")
        } else {
            check("those before are offered", false)
        }
        check("choosing one fills the form in", await wait(3) { model.chosen?.id == first.id && field("Address", in: sheet)?.stringValue == "db.example.com" && field("Port", in: sheet)?.stringValue == "5432" })
        check("a password that's kept is said to be, and isn't shown", field("Password", in: sheet)?.stringValue == "" && field("Password", in: sheet)?.placeholderString == "In the Keychain", field("Password", in: sheet)?.placeholderString ?? "")
        check("nor read before it's wanted", memory.readCount == 0 || model.password.isEmpty)
        await press("Forget…", in: sheet)
        func question() -> NSWindow? { sheet.attachedSheet }
        check("forgetting one is asked about", await wait(5) { words(in: question()).contains("Forget “hr at db.example.com”?") }, words(in: question()))
        escape(in: question())
        check("Escape keeps it", await wait(5) { question() == nil } && shared.connections.count == 2 && memory.count == 1)
        await press("Forget…", in: sheet)
        await wait(5) { question() != nil }
        RecordsCheck.all(NSButton.self, in: question()?.contentView).first { $0.title == "Forget" }?.performClick(nil)
        check("Forget takes it and its password", await wait(5) { shared.connections.map(\.id) == [second.id] && memory.count == 0 } && model.chosen == nil)
        check("what's typed stays", model.host == "db.example.com" && bench.sheet === sheet)
        if let menu = ControlDriver.control("Connection", in: sheet.contentView) { _ = await ControlDriver.choose(["members"], from: menu) }
        await wait(3) { model.chosen?.id == second.id }
        try? await Task.sleep(for: .milliseconds(300))
        var offered: [String]?
        if let menu = ControlDriver.control("Connection", in: sheet.contentView) { offered = await ControlDriver.choose(["New Connection"], from: menu) }
        check("a new one starts empty", await wait(3) { model.chosen == nil && model.host.isEmpty && model.security == .checked && model.port == "3306" }, "\(model.host) \(model.port) \(offered ?? [])")
        escape(in: sheet)
        await wait(5) { bench.sheet == nil }
        await clear(bench)
    }

    // MARK: Stopping

    static func checkCanceling() async {
        let bench = Bench(), database = database()
        await bench.ready()
        let before = bench.controller.data
        guard let (sheet, model) = await open(bench), await fillIn(sheet) else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        // While it lists what's there: signed in by then, and remembered.
        database.change { $0.listing = .takes(30) }
        returnKey(in: sheet)
        check("it says it's looking", await wait(5) { words(in: sheet).contains("Looking for what’s there…") }, words(in: sheet))
        escape(in: sheet)
        check("stopping there goes back to the form", await wait(3) { model.working == nil && model.step == .connection } && bench.sheet === sheet)
        check("and hangs up", await wait(8) { database.openCount == 0 }, "\(database.openCount)")
        database.change { $0.listing = .answers }
        try? await Task.sleep(for: .milliseconds(150))
        returnKey(in: sheet)
        check("it connects again, with the password it kept", await wait(5) { model.step == .contents && model.working == nil }, model.problem ?? "nothing")

        // While the first rows are read: nothing to wait for.
        database.change { $0.reading = .takes(30) }
        model.select(model.shownItems.first)
        check("first rows on their way don't hold anybody up", await wait(3) { database.log.asked.count == 1 } && model.canRead)
        database.change { $0.reading = .answers }
        returnKey(in: sheet)
        guard await importSheet(bench, besides: nil) != nil else {
            check("Continue doesn't wait for them", false, "\(model.working ?? "") \(model.problem ?? "")")
            return await clear(bench)
        }
        check("Continue doesn't wait for them", database.log.limits == [DatabaseSheetModel.previewRows, nil] && database.log.canceled >= 1 && database.log.mostAtOnce == 1, "\(database.log)")

        // At the last question.
        escape(in: bench.sheet)
        check("Cancel at the columns leaves the badge as it was", await wait(5) { bench.sheet == nil } && bench.controller.data == before && bench.document.undoManager?.canUndo == false)
        check("nothing's linked, and nothing's open", shared.linkCount(of: shared.connections[0].id) == 0 && database.openCount == 0)

        // A server that never answers and doesn't listen.
        database.change { $0.opening = .hangs }
        if let (stuck, model) = await open(bench) {
            returnKey(in: stuck)
            await wait(5) { model.working != nil }
            escape(in: stuck)
            check("one that never answers is left at once", await wait(3) { model.working == nil })
            escape(in: stuck)
            check("and the sheet closes", await wait(5) { bench.sheet == nil })
        }
        await clear(bench)
    }

    static func checkClosing() async {
        for stage in ["the form", "connecting", "choosing", "reading", "refreshing"] {
            let bench = Bench(), database = database()
            weak var gone: DatabaseSheetModel?
            if stage == "refreshing" {
                guard await link(bench) != nil else {
                    check("it links", false)
                    await clear(bench)
                    continue
                }
                database.change { $0.reading = .takes(0.5) }
                bench.window.dtRefreshLinkedFile(nil)
                try? await Task.sleep(for: .milliseconds(150))
            } else if let (sheet, model) = await open(bench), await fillIn(sheet) {
                gone = model
                if stage == "connecting" { database.change { $0.opening = .takes(0.5) } }
                if stage != "the form" { returnKey(in: sheet) }
                if stage == "choosing" || stage == "reading" { await wait(5) { model.step == .contents && model.working == nil } }
                if stage == "reading" {
                    database.change { $0.reading = .takes(0.5) }
                    model.select(model.shownItems.first)
                    model.read()
                }
                try? await Task.sleep(for: .milliseconds(150))
            } else {
                check("the sheet opens", false, stage)
            }
            let records = bench.records
            bench.end()
            try? await Task.sleep(for: .milliseconds(900))
            check("closing the window while \(stage) stops it all", await wait(8) { database.openCount == 0 } && bench.records == records && !BadgeWindowController.all.contains { $0.window?.attachedSheet != nil && $0.window?.isVisible == true }, "\(database.openCount) open")
            check("and takes the password out of memory", gone?.password.isEmpty ?? true)
            await clear(bench)
        }
    }

    // MARK: Hostile and many

    static func checkHostile() async {
        let nasty = "staff\u{202E}\u{0}\u{2028}'; DROP TABLE staff; --\n%@ %s " + String(repeating: "\u{1F46E}\u{200D}\u{2640}\u{FE0F}", count: 2_000)
        let bench = Bench(), database = database {
            $0.tables = [DatabaseTable(schema: nasty, name: nasty), DatabaseTable(schema: nil, name: ""), DatabaseTable(schema: "", name: " "), DatabaseTable(name: nasty, isView: true)]
            $0.rows[nasty] = DatabaseRows(table: DataTable(rows: [[TableCell(nasty), TableCell(""), TableCell("Full Name"), TableCell("Full Name")]] + (0..<30).map { [TableCell(nasty), TableCell("\u{0}\u{FFFE}"), TableCell("Person \($0)"), TableCell("=1+1")] }), skippedColumns: Array(repeating: nasty, count: 3_000))
            $0.rows[" "] = DatabaseRows(table: DataTable(rows: [(0..<1_000).map { TableCell("c\($0)") }, [TableCell("only one")]]))
        }
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        check("names that are anything are listed", await wait(3) { table(in: sheet)?.numberOfRows == 4 } && model.shownItems.count == 4 && model.shownItems.allSatisfy { $0.name.count <= 201 && !$0.name.contains("\n") && !$0.name.unicodeScalars.contains("\u{202E}") })
        let list = table(in: sheet)
        check("one with no name can still be told", (0..<4).allSatisfy { !((list?.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.accessibilityLabel() ?? "").trimmingCharacters(in: .whitespaces).isEmpty })
        model.select(model.shownItems[2])
        await model.settle()
        check("a thousand columns show as forty", await wait(5) { firstRows(in: sheet)?.numberOfColumns == DatabasePreview.mostColumns } && words(in: sheet).contains("960 more columns"), "\(firstRows(in: sheet)?.numberOfColumns ?? -1)")
        model.select(model.shownItems[0])
        await model.settle()
        check("values that are anything show", await wait(5) { firstRows(in: sheet)?.numberOfColumns == 4 && firstRows(in: sheet)?.numberOfRows == 20 })
        check("the sheet keeps its size", sheet.frame.width <= 645 && sheet.frame.height <= bench.window.window!.frame.height, "\(sheet.frame.size)")
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil), let next = bench.sheet else {
            check("they go on to the columns", false, model.problem ?? "nothing")
            return await clear(bench)
        }
        check("the badge's name for it is one short line", importing.file.fileName.count <= 130 && !importing.file.fileName.contains("\n") && importing.file.fileName.hasSuffix(" in hr"), "\(importing.file.fileName.count)")
        check("the next sheet keeps its size too", next.frame.width <= 700 && next.frame.height <= bench.window.window!.frame.height, "\(next.frame.size)")
        importing.edit { $0.updates = false }
        await importing.settle()
        check("and nothing's run or lost on the way", importing.outcome.map { $0.data.records.count } == 33, "\(importing.outcome?.data.records.count ?? -1)")
        escape(in: next)
        await wait(5) { bench.sheet == nil }

        // What a server says when it refuses.
        database.change { $0.opening = .refuses(.signInRefused(nasty)) }
        if let (again, model) = await open(bench) {
            returnKey(in: again)
            check("what a server says is made fit to show", await wait(5) { model.problem != nil } && model.problem!.count <= 501 && !model.problem!.unicodeScalars.contains { [0x202E, 0, 0x2028, 10].contains($0.value) }, model.problem ?? "nothing")
            check("and stays inside the window", again.frame.height <= bench.window.window!.frame.height, "\(again.frame.size)")
            escape(in: again)
            await wait(5) { bench.sheet == nil }
        }
        await clear(bench)
    }

    private static func cpuSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    static func checkMany() async {
        let bench = Bench(), rows = 100_000
        let everybody = DatabaseRows(table: DataTable(rows: [["Full Name", "Level", "ID Number"].map { TableCell($0) }] + (0..<rows).map { [TableCell("Person \($0)"), TableCell("\($0 % 9)"), TableCell("P-\($0)")] }))
        let database = database {
            $0.tables = (0..<5_000).map { DatabaseTable(schema: $0 % 2 == 0 ? "public" : "archive", name: "table_\($0)") } + [DatabaseTable(schema: "public", name: "staff")]
            $0.rows["staff"] = everybody
        }
        var began = cpuSeconds()
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        check("5,000 tables are listed", await wait(5) { table(in: sheet)?.numberOfRows == 5_001 })
        print(String(format: "DTDatabaseCheck: 5,000 tables, %.2f s of the main thread to connect and list", cpuSeconds() - began))
        began = cpuSeconds()
        model.search = "TABLE 49 arch"
        let searching = cpuSeconds() - began
        check("and searched at once", !model.shownItems.isEmpty && searching < 0.5, "\(searching)")
        model.search = "arch 499"
        check("by name and schema together", model.shownItems.count == 10 && model.shownItems.allSatisfy { $0.schema == "archive" }, "\(model.shownItems.map(\.name))")
        model.search = "staff"
        check("one of them is found", await wait(3) { table(in: sheet)?.numberOfRows == 1 })
        model.select(model.shownItems.first)
        await model.settle()
        check("the first rows of many come alone", database.log.limits == [DatabaseSheetModel.previewRows] && firstRows(in: sheet)?.numberOfRows == 20)
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil) else {
            check("100,000 rows are read", false, model.problem ?? "nothing")
            return await clear(bench)
        }
        check("100,000 rows are read", importing.plan?.rowCount == rows)
        began = cpuSeconds()
        let isIn = await finish(importing, in: bench)
        let bringing = cpuSeconds() - began
        check("and come in", isIn && bench.records.count == rows + 3, "\(bench.records.count)")
        print(String(format: "DTDatabaseCheck: 100,000 rows, %.2f s of the main thread to bring in", bringing))
        await FieldsCheck.endEvent()
        guard let source = bench.controller.data.source else {
            check("it's linked", false)
            return await clear(bench)
        }
        let before = source.refreshed
        began = cpuSeconds()
        bench.window.dtRefreshLinkedFile(nil)
        // Rows without anybody to match are asked about, or it's done.
        let isDone = await wait(40) { bench.controller.data.source?.refreshed != before || bench.sheet.map { $0.contentViewController == nil } == true }
        check("they're refreshed", isDone && bench.records.count >= rows, "\(bench.records.count)")
        print(String(format: "DTDatabaseCheck: 100,000 rows, %.2f s of the main thread to refresh", cpuSeconds() - began))
        if bench.sheet != nil { _ = await answer("OK", in: bench) }

        // More than anybody goes through.
        database.change { $0.tables = (0..<DatabaseSheetModel.mostTables + 500).map { DatabaseTable(name: "t\($0)") } }
        if let (again, model) = await connect(bench) {
            check("beyond 20,000 it says so", await wait(5) { words(in: again).contains("Only the first 20,000 are listed.") } && model.shownItems.count == DatabaseSheetModel.mostTables, words(in: again))
            escape(in: again)
            await wait(5) { bench.sheet == nil }
        }
        await clear(bench)
    }

    // MARK: A real file

    /// A file with changes beside it that DogTags isn't let in to: its folder is asked for.
    static func checkFolder() async {
        let folder = Support.folder("DTDatabaseCheck"), file = folder.appendingPathComponent("People.sqlite"), elsewhere = folder.appendingPathComponent("Elsewhere", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try? Data().write(to: file)
        try? FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let bench = Bench(), database = database { $0.opening = .refuses(.changesBesideFile) }
        guard let (sheet, model) = await open(bench) else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        model.kind = .sqlite
        model.choose(file: file)
        try? await Task.sleep(for: .milliseconds(150))
        check("its folder isn't asked for before it's needed", !isOnScreen("Choose Its Folder…", in: sheet) && model.file?.isByFolder == false)
        returnKey(in: sheet)
        check("changes beside the file are told, and its folder asked for", await wait(5) { isOnScreen("Choose Its Folder…", in: sheet) } && words(in: sheet).contains("latest changes may be in another one next to it") && model.asksForFolder, words(in: sheet))
        check("it stays inside the window", sheet.frame.height <= bench.window.window!.frame.height, "\(sheet.frame.size)")
        model.choose(folder: elsewhere)
        check("another folder is turned down", await wait(3) { words(in: sheet).contains("“People.sqlite” isn’t in “Elsewhere”.") } && isOnScreen("Choose Its Folder…", in: sheet) && model.file?.isByFolder == false && model.working == nil, words(in: sheet))
        database.change { $0.opening = .answers }
        model.choose(folder: folder)
        check("its own is taken, and it goes on", await wait(5) { model.step == .contents && model.working == nil } && model.file?.isByFolder == true && model.file?.name == "People.sqlite", model.problem ?? "nothing")
        check("the folder is what's remembered", shared.connections.count == 1 && { if case let .file(file) = shared.connections[0].place { file.isByFolder } else { false } }())

        // Another app opens it after that.
        model.select(model.shownItems.first)
        await model.settle()
        database.change { $0.reading = .refuses(.changesBesideFile) }
        returnKey(in: sheet)
        check("with the folder there's nothing more to ask for", await wait(5) { model.step == .connection && model.working == nil } && model.problem?.contains("left in the middle of a change") == true && !model.asksForFolder, model.problem ?? "nothing")
        database.change { $0.reading = .answers }
        try? await Task.sleep(for: .milliseconds(150))
        returnKey(in: sheet)
        check("what was chosen is chosen still", await wait(5) { model.step == .contents && model.working == nil } && model.selected?.name == "staff" && model.selected?.schema == "")
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil), await finish(importing, in: bench), let source = bench.controller.data.source else {
            check("it links", false, model.problem ?? "nothing")
            return await clear(bench)
        }
        check("Refresh reads by the folder", await refresh(bench) && database.log.targets.last.map { if case let .file(url) = $0 { url.lastPathComponent == "People.sqlite" } else { false } } == true)

        // Linked by the file alone, and another app has it open when it's refreshed.
        guard let alone = try? DatabaseFile(file) else { return check("a bookmark", false) }
        shared.wasUsed(shared.connections[0].id, at: .file(alone))
        database.change { $0.opening = .refuses(.changesBesideFile) }
        let last = bench.controller.data.source?.refreshed
        guard let (again, asking) = await refreshAsking(bench) else {
            check("Refresh asks for the folder", false)
            return await clear(bench)
        }
        check("Refresh asks for the folder", asking.asksForFolder && isOnScreen("Choose Its Folder…", in: again) && words(in: again).contains("latest changes may be in another one next to it"), words(in: again))
        database.change { $0.opening = .answers }
        asking.choose(folder: folder)
        check("and goes on to the records with it", await refreshed(bench, since: last) && bench.controller.data.source?.id == source.id && shared.connections.count == 1)
        check("without asking the next time", await refresh(bench) && bench.sheet == nil)
        await clear(bench)
    }

    /// Files that aren't the app's own: it's let in to them as when somebody chooses them, by pasteboards `Tools/database-files.swift` puts them on.
    static func checkOutside() async {
        guard let part = UserDefaults.standard.string(forKey: "DTDatabaseOutside") else { return print("DTDatabaseCheck: outside not run, it needs Tools/database-files.swift") }
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("DTDatabaseOutside.json")
        func isReadable(_ path: String) -> Bool {
            let file = Darwin.open(path, O_RDONLY)
            if file >= 0 { Darwin.close(file) }
            return file >= 0
        }
        func names(_ file: DatabaseFile) async throws -> [String] {
            let (reader, _) = try await DatabaseReader.open(.file(file), password: "")
            defer { reader.close() }
            return try await reader.rows(of: .table(DatabaseTable(name: "staff"))).table.rows.dropFirst().map { $0.first?.text ?? "" }
        }
        let everybody = ["Ana Silva", "Bo Chen", "Hana Sato"]
        guard part != "again" else {
            // Launched anew, with nothing but what was kept.
            defer { try? FileManager.default.removeItem(at: notes) }
            guard let kept = (try? Data(contentsOf: notes)).flatMap({ try? JSONDecoder().decode([DatabaseFile].self, from: $0) }), kept.count == 2 else { return check("what was kept is there", false, "run it with “choose” first") }
            for file in kept {
                check("DogTags isn't in there yet", !isReadable(file.path) && !isReadable(file.path + "-wal"), file.path)
                do {
                    let found = try await names(file)
                    check("a folder's bookmark lets it read the changes beside the file", found == everybody, "\(found)")
                } catch {
                    check("a folder's bookmark lets it read the changes beside the file", false, "\(file.path): \(error)")
                }
            }
            return
        }
        func chosen(_ name: String) -> URL? { (NSPasteboard(name: .init("DTDatabaseOutside.\(name)")).readObjects(forClasses: [NSURL.self]) as? [URL])?.first }
        func path(_ name: String) -> String { NSPasteboard(name: .init("DTDatabaseOutside.\(name).path")).string(forType: .string) ?? "" }
        var kept: [DatabaseFile] = []
        // One that another app has open, and one that was left by an app that didn't get to close it.
        for state in ["open", "left"] {
            let place = path(state)
            check("DogTags isn't let in to the file by itself", !place.isEmpty && !isReadable(place), place)
            guard let file = chosen(state) else { check("the file can be chosen", false, "is Tools/database-files.swift running?"); continue }
            check("once it's chosen it is, and to nothing beside it", isReadable(place) && !isReadable(place + "-wal") && !isReadable(place + "-shm"), "\(isReadable(place)) \(isReadable(place + "-wal"))")
            let bench = Bench()
            guard let (sheet, model) = await open(bench) else {
                check("the sheet opens", false)
                await clear(bench)
                continue
            }
            model.kind = .sqlite
            model.choose(file: file)
            try? await Task.sleep(for: .milliseconds(150))
            returnKey(in: sheet)
            check("old rows aren't given for new ones: the folder's asked for", await wait(8) { isOnScreen("Choose Its Folder…", in: sheet) } && model.asksForFolder, model.problem ?? "\(model.step)")
            guard let folder = chosen("\(state).folder") else { check("the folder can be chosen", false); await clear(bench); continue }
            model.choose(folder: folder)
            check("with the folder it opens", await wait(8) { model.step == .contents && model.working == nil }, model.problem ?? "nothing")
            model.select(model.shownItems.first { $0.name == "staff" })
            returnKey(in: sheet)
            if let importing = await importSheet(bench, besides: nil), await finish(importing, in: bench) {
                check("the latest changes are in what's read", bench.names.contains("Hana Sato"), "\(bench.names)")
                check("Refresh reads them again", await refresh(bench) && bench.sheet == nil)
            } else {
                check("the latest changes are in what's read", false, model.problem ?? "nothing")
            }
            if case let .file(file)? = shared.connections.first?.place, file.isByFolder { kept.append(file) }
            await clear(bench)
        }
        try? JSONEncoder().encode(kept).write(to: notes)
    }

    /// Links to a SQLite file that's made here, and refreshes from it, with nothing standing in.
    static func checkFile() async {
        let folder = Support.folder("DTDatabaseCheck"), file = folder.appendingPathComponent("People.sqlite")
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(_ statements: String, on file: URL = file) -> Bool {
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            return sqlite3_open(file.path, &database) == SQLITE_OK && sqlite3_exec(database, statements, nil, nil, nil) == SQLITE_OK
        }
        guard run("""
            CREATE TABLE staff (id INTEGER PRIMARY KEY, "Full Name" TEXT, Level INTEGER, "ID Number" TEXT, photo BLOB);
            INSERT INTO staff VALUES (1, 'Ana Silva', 1, 'E-001', x'FFD8FF00'), (2, 'Bo Chen', 5, 'E-002', NULL), (3, 'Zoë O''Neil', 2, 'E-009', x'00');
            CREATE VIEW leaders AS SELECT "Full Name", Level FROM staff WHERE Level > 1;
            """) else { return check("the file's made", false) }
        let before = try? Data(contentsOf: file), bench = Bench()
        guard let (sheet, model) = await open(bench) else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        model.kind = .sqlite
        // As the open panel does.
        model.choose(file: file)
        check("a file's chosen", await wait(3) { words(in: sheet).contains("People.sqlite") } && model.canConnect)
        returnKey(in: sheet)
        check("it opens", await wait(8) { model.step == .contents && model.working == nil } && model.shownItems.map(\.name).sorted() == ["leaders", "staff"], model.problem ?? "\(model.shownItems.map(\.name))")
        model.select(model.shownItems.first { $0.name == "staff" })
        await model.settle()
        check("its first rows show", await wait(3) { firstRows(in: sheet)?.numberOfRows == 3 } && words(in: sheet).contains("“photo” is left out"), "\(model.preview)")
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil), await finish(importing, in: bench) else {
            check("it links", false, model.problem ?? "nothing")
            return await clear(bench)
        }
        check("the people come in", bench.names == ["Ana Silva", "Bo Chen", "Chidi Okafor", "Zoë O'Neil"] && bench.controller.data.source?.fileName == "staff in People.sqlite" && bench.controller.data.source?.database == .sqlite, "\(bench.names)")
        check("the file's as it was", before != nil && (try? Data(contentsOf: file)) == before)
        await FieldsCheck.endEvent()
        check("it changes", run("UPDATE staff SET Level = 8 WHERE id = 1; INSERT INTO staff VALUES (4, 'Ivo Marek', 3, 'E-011', NULL);"))
        check("Refresh brings that in", await refresh(bench) && bench.names.contains("Ivo Marek") && bench.records[0][Bench.level.id] == "8")
        // While something else has it open to write, with what it wrote beside the file.
        var writer: OpaquePointer?
        sqlite3_open(file.path, &writer)
        sqlite3_exec(writer, "PRAGMA journal_mode = WAL; UPDATE staff SET Level = 9 WHERE id = 1;", nil, nil, nil)
        check("and while another program's writing to it", await refresh(bench) && bench.records[0][Bench.level.id] == "9", bench.records[0][Bench.level.id])
        sqlite3_close(writer)
        let moved = folder.appendingPathComponent("Moved.db")
        try? FileManager.default.moveItem(at: file, to: moved)
        check("one that has been moved is found", await refresh(bench) && bench.controller.data.source?.fileName == "staff in Moved.db", bench.controller.data.source?.fileName ?? "")
        try? FileManager.default.removeItem(at: moved)
        if let (gone, model) = await refreshAsking(bench) {
            check("one that has gone is told, and another can be chosen", words(in: gone).contains("can’t be found") && model.kind == .sqlite && isOnScreen("Choose a File", in: gone), words(in: gone))
            try? Data("not a database at all, but text that goes on for a while".utf8).write(to: moved)
            model.choose(file: moved)
            try? await Task.sleep(for: .milliseconds(150))
            returnKey(in: gone)
            check("one that isn't a database says so", await wait(5) { model.problem?.contains("isn’t a SQLite database") == true }, model.problem ?? "nothing")
            escape(in: gone)
            await wait(5) { bench.sheet == nil }
        } else {
            check("one that has gone is told", false)
        }
        await clear(bench)
    }
}
#endif
