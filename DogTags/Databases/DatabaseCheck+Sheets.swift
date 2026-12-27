#if DEBUG
import AppKit
import DogTagsKit

// The sheet in the window it's opened from, with the keys and clicks people use: connecting, choosing what to read, and what comes of it.

extension DatabaseCheck {
    private static let staff = DatabaseContent.table(DatabaseTable(schema: "public", name: "staff"))

    static func table(in window: NSWindow?) -> NSTableView? { Support.views(NSTableView.self, in: window?.contentView).first { $0.accessibilityLabel() == "Tables and Views" } }
    static func firstRows(in window: NSWindow?) -> NSTableView? { Support.views(NSTableView.self, in: window?.contentView).first { $0.accessibilityLabel() == "First Rows" } }
    static func queryView(in window: NSWindow?) -> NSTextView? { Support.views(NSTextView.self, in: window?.contentView).first { $0.accessibilityLabel() == "Query" } }

    private static func isShown(_ preview: DatabaseSheetModel.Preview) -> DatabasePreview? { if case let .shown(rows) = preview { rows } else { nil } }

    // MARK: Connecting

    static func checkConnecting() async {
        let bench = Bench(), database = database(), link = item(#selector(BadgeCommands.dtLinkDatabase(_:)))
        await bench.ready()
        check("the command's in the menu bar, and ready", NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.action == link.action && $0.title == "Link to Database…" } == true } == true && bench.window.validateMenuItem(link))
        let before = bench.controller.data
        guard let (sheet, model) = await open(bench) else {
            check("the sheet opens", false, "is the screen locked?")
            return await clear(bench)
        }
        check("the sheet opens, and nothing's connected to", database.log.targets.isEmpty && memory.readCount == 0)
        check("the command waits while it's up", !bench.window.validateMenuItem(link))
        check("the keyboard's in the address", await wait(3) { keyboardField(in: sheet) == "Address" }, keyboardField(in: sheet) ?? "nowhere")
        check("nobody's connected before, so there's nothing to choose from", !isOnScreen("Connection", in: sheet) && !isOnScreen("Forget…", in: sheet))
        returnKey(in: sheet)
        try? await Task.sleep(for: .milliseconds(200))
        check("Return does nothing while something's missing", database.log.targets.isEmpty && model.step == .connection)

        // Tab goes through the fields in order.
        var order: [String] = []
        for _ in 0..<5 {
            order.append(keyboardField(in: sheet) ?? "nowhere")
            FieldsCheck.post("\t", 48, in: sheet)
            try? await Task.sleep(for: .milliseconds(120))
        }
        check("Tab goes from one to the next", order == ["Address", "Port", "Database", "User Name", "Password"], "\(order)")

        check("what's typed goes in", await fillIn(sheet) && model.host == "db.example.com" && model.database == "hr" && model.user == "reader" && model.password == "s3cret", "\(model.host) \(model.database) \(model.user)")
        check("what's typed of a password isn't shown", field("Password", in: sheet) is NSSecureTextField && !words(in: sheet).contains("s3cret"))
        database.change { $0.opening = .takes(30) }
        returnKey(in: sheet)
        check("Return connects, and says what's going on", await wait(5) { words(in: sheet).contains("Connecting to “hr at db.example.com”…") }, words(in: sheet))
        check("nothing can be changed meanwhile", field("Address", in: sheet)?.isEnabled == false)
        escape(in: sheet)
        check("Escape stops it at once", await wait(3) { model.working == nil && field("Address", in: sheet)?.isEnabled == true })
        check("and leaves what was typed", bench.sheet === sheet && model.host == "db.example.com" && model.password == "s3cret" && model.problem == nil && shared.connections.isEmpty)
        check("the server hears of it", await wait(3) { database.log.canceled == 1 } && database.openCount == 0)
        database.change { $0.opening = .takes(0.1) }
        returnKey(in: sheet)
        check("then it can be tried again", await wait(8) { model.step == .contents && model.working == nil })
        check("what's there is listed", await wait(5) { table(in: sheet)?.numberOfRows == 4 }, "\(table(in: sheet)?.numberOfRows ?? -1)")
        check("the connection's remembered, and its password", shared.connections.count == 1 && shared.connections[0].password == .kept && memory.count == 1 && model.password.isEmpty)
        check("one connection is open", database.openCount == 1 && database.log.asked.isEmpty)
        await press("Back", in: sheet)
        check("Back goes back to it", await wait(5) { model.step == .connection && field("Address", in: sheet)?.stringValue == "db.example.com" })
        check("and hangs up", await wait(5) { database.openCount == 0 })
        escape(in: sheet)
        check("Escape closes it", await wait(5) { bench.sheet == nil })
        check("and nothing's changed", bench.controller.data == before && bench.document.undoManager?.canUndo == false)
        await clear(bench)
    }

    static func checkRefusals() async {
        let bench = Bench(), database = database()
        guard let (sheet, model) = await open(bench), await fillIn(sheet, password: "wrong") else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        returnKey(in: sheet)
        check("a wrong password says so, over what was typed", await wait(5) { words(in: sheet).contains("didn’t accept the user name and password") } && model.host == "db.example.com" && model.password == "wrong" && field("Address", in: sheet)?.stringValue == "db.example.com",
              words(in: sheet))
        check("the keyboard goes to it", await wait(3) { keyboardField(in: sheet) == "Password" }, keyboardField(in: sheet) ?? "nowhere")
        check("and nothing's kept", shared.connections.isEmpty && memory.count == 0)
        let refusals: [(DatabaseError, String, String?)] = [
            (.cantReach("Connection refused"), "The server didn’t answer.", "Address"), (.timedOut, "took too long", "Address"), (.noSuchDatabase("hr"), "There’s no database called “hr”", "Database"),
            (.notEncrypted, "doesn’t encrypt", nil), (.untrusted("self-signed certificate"), "doesn’t trust the server’s certificate", nil), (.unsupported("The server wants a smart card."), "wants a smart card", nil), (.lost, "was lost", nil),
        ]
        for (error, said, place) in refusals {
            database.change { ($0.opening, $0.password) = (.refuses(error), nil) }
            returnKey(in: sheet)
            check("“\(said)”", await wait(5) { model.working == nil && words(in: sheet).contains(said) } && model.step == .connection, model.problem ?? "nothing")
            if let place { check("the keyboard goes where that can be put right", await wait(3) { keyboardField(in: sheet) == place }, keyboardField(in: sheet) ?? "nowhere") }
        }
        check("a problem stays inside the window", sheet.frame.height <= bench.window.window!.frame.height)
        // It lets them in, and doesn't say what's there.
        database.change { ($0.opening, $0.listing) = (.answers, .refuses(.refused("permission denied"))) }
        returnKey(in: sheet)
        check("somebody who can't see what's there can still ask", await wait(5) { model.step == .contents && model.choice == .query && queryView(in: sheet) != nil } && words(in: sheet).contains("couldn’t list what’s there"), words(in: sheet))
        await press("Back", in: sheet)
        database.change { $0.listing = .refuses(.lost) }
        await wait(3) { model.step == .connection }
        try? await Task.sleep(for: .milliseconds(150))
        returnKey(in: sheet)
        check("one that hangs up while it's asked says so", await wait(5) { model.problem?.contains("was lost") == true } && model.step == .connection, model.problem ?? "nothing")
        check("and nothing's left open", await wait(5) { database.openCount == 0 }, "\(database.openCount)")

        // The Keychain refuses.
        database.change { ($0.listing, $0.password) = (.answers, "s3cret") }
        memory.refuse(.denied)
        await type("s3cret", into: "Password", in: sheet)
        returnKey(in: sheet)
        check("a password that can't be kept doesn't stop anybody", await wait(5) { model.step == .contents } && model.notice?.contains("couldn’t be kept") == true, model.notice ?? model.problem ?? "nothing")
        escape(in: sheet)
        await wait(5) { bench.sheet == nil }
        await clear(bench)
    }

    // MARK: Choosing

    static func checkChoosing() async {
        let bench = Bench(), database = database()
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        check("the keyboard's in the search field", await wait(3) { keyboardField(in: sheet) == "Search Tables and Views" }, keyboardField(in: sheet) ?? "nowhere")
        guard let list = table(in: sheet), let search = Support.views(NSSearchField.self, in: sheet.contentView).first else {
            check("there's a list and a search field", false)
            return await clear(bench)
        }
        func label(_ row: Int) -> String { (list.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.accessibilityLabel() ?? "" }
        check("tables and views are told apart, and schemas", label(0) == "staff, table" && label(1) == "visitors, view" && label(2) == "staff, table, in archive", (0..<3).map(label).joined(separator: "; "))
        check("nothing's read before something's chosen", database.log.asked.isEmpty && !model.canRead)
        returnKey(in: sheet)
        try? await Task.sleep(for: .milliseconds(200))
        check("nor does Return go on", model.working == nil && bench.sheet === sheet)

        // Down from the search field, then through the list.
        FieldsCheck.post(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, in: sheet)
        check("Down Arrow goes on to the list", await wait(3) { sheet.firstResponder === list }, "\(String(describing: sheet.firstResponder))")
        for _ in 0..<3 {
            FieldsCheck.post(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, in: sheet)
            try? await Task.sleep(for: .milliseconds(30))
        }
        await model.settle()
        check("the arrow keys choose, and only where they stop is read", await wait(3) { model.selected?.table.name == "staff" } && model.selected?.schema == "archive" && database.log.asked.count == 1 && database.log.limits == [DatabaseSheetModel.previewRows],
              "\(model.selected?.name ?? "nothing") \(database.log.asked)")
        list.selectRowIndexes([0], byExtendingSelection: false)
        await model.settle()
        await wait(3) { firstRows(in: sheet)?.numberOfRows == 3 }
        let rows = firstRows(in: sheet)
        check("its first rows show", rows?.numberOfRows == 3 && rows?.tableColumns.map(\.title) == ["Full Name", "Level", "ID Number"], "\(rows?.tableColumns.map(\.title) ?? [])")
        check("the first is under the headings, not behind them", await wait(2) {
            guard let rows, let headings = rows.headerView else { return false }
            return rows.convert(rows.rect(ofRow: 0), to: nil).maxY <= headings.convert(headings.bounds, to: nil).minY + 0.5
        }, "\(rows.map { $0.convert($0.rect(ofRow: 0), to: nil) } ?? .zero) \(rows?.headerView.map { $0.convert($0.bounds, to: nil) } ?? .zero)")
        check("a value is what it is", (rows?.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTextField)?.stringValue == "Bo Chen")
        check("columns with pictures are said to be left out", words(in: sheet).contains("“photo” is left out: it holds pictures"), words(in: sheet))
        check("it can't be changed or chosen from", rows?.selectedRowIndexes.isEmpty == true && rows.map { $0.delegate?.tableView?($0, shouldSelectRow: 0) } == .some(false))

        // Looking for one.
        sheet.makeFirstResponder(search)
        try? await Task.sleep(for: .milliseconds(60))
        for character in "vis" { FieldsCheck.press(String(character), 0, in: sheet) }
        check("searching finds one", await wait(3) { list.numberOfRows == 1 } && label(0) == "visitors, view", "\(list.numberOfRows)")
        check("what was chosen stays chosen", model.selected?.name == "staff")
        await type("nothing like it", into: "Search Tables and Views", in: sheet)
        check("or says there's none", await wait(3) { words(in: sheet).contains("No Results") })
        await type("archive", into: "Search Tables and Views", in: sheet)
        check("a schema's name does too", await wait(3) { list.numberOfRows == 1 } && label(0).contains("archive"))
        await type("", into: "Search Tables and Views", in: sheet)
        _ = await wait(3) { list.numberOfRows == 4 }

        // One that's refused, and one with nobody in it.
        list.selectRowIndexes([3], byExtendingSelection: false)
        await model.settle()
        check("one with nobody in it says so", isShown(model.preview)?.note == "It has no rows.", "\(model.preview)")
        returnKey(in: sheet)
        check("and there's nothing to go on with", await wait(5) { model.problem?.contains("There’s nobody in “empty in hr”") == true } && bench.sheet === sheet, model.problem ?? "nothing")
        database.change { $0.reading = .refuses(.refused("permission denied for table visitors")) }
        list.selectRowIndexes([1], byExtendingSelection: false)
        await model.settle()
        check("one that can't be read says why, in its place", await wait(3) { words(in: sheet).contains("permission denied for table visitors") } && model.problem == nil, words(in: sheet))
        returnKey(in: sheet)
        check("and again when it's gone on with", await wait(5) { model.problem?.contains("permission denied") == true && model.working == nil })
        database.change { $0.reading = .refuses(.timedOut) }
        list.selectRowIndexes([0], byExtendingSelection: false)
        await model.settle()
        check("one that takes too long isn't put down to its address", await wait(3) { words(in: sheet).contains("took too long") } && !words(in: sheet).contains("address"), words(in: sheet))
        returnKey(in: sheet)
        check("nor when it's gone on with", await wait(5) { model.problem?.contains("took too long") == true && model.working == nil } && model.problem?.contains("address") == false, model.problem ?? "nothing")
        list.selectRowIndexes([1], byExtendingSelection: false)
        await model.settle()
        database.change { $0.reading = .refusesOnce(.lost) }
        returnKey(in: sheet)
        check("a connection that's cut halfway says so", await wait(5) { model.problem?.contains("was lost") == true && model.working == nil }, model.problem ?? "nothing")
        returnKey(in: sheet)
        check("and trying again goes on from there", await importSheet(bench, besides: nil)?.file.fileName == "visitors in hr")
        check("one thing at a time was asked, all through", database.log.mostAtOnce == 1)
        check("everything's hung up", await wait(5) { database.openCount == 0 }, "\(database.openCount)")
        escape(in: bench.sheet)
        await wait(5) { bench.sheet == nil }
        await clear(bench)
    }

    static func checkQuery() async {
        let bench = Bench(), text = "SELECT \"Full Name\", 'it''s' -- all of it\nFROM staff"
        let database = database { $0.rows[text] = DatabaseRows(people) }
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        await press("Query", in: sheet)
        if !(await wait(2) { model.choice == .query }), let choice = Support.views(NSSegmentedControl.self, in: sheet.contentView).first {
            choice.selectedSegment = 1
            choice.sendAction(choice.action, to: choice.target)
        }
        guard await wait(5, until: { queryView(in: sheet) != nil }), let view = queryView(in: sheet) else {
            check("a query can be typed", false)
            return await clear(bench)
        }
        check("nothing's corrected in a query", !view.isAutomaticQuoteSubstitutionEnabled && !view.isAutomaticDashSubstitutionEnabled && !view.isAutomaticSpellingCorrectionEnabled && !view.isContinuousSpellCheckingEnabled
              && !view.isAutomaticTextReplacementEnabled && !view.isRichText && view.inlinePredictionType == .no && view.font?.isFixedPitch == true)
        sheet.makeFirstResponder(view)
        for character in text {
            if character == "\n" { FieldsCheck.post("\r", 36, in: sheet) } else { FieldsCheck.post(String(character), 0, in: sheet) }
        }
        check("it's typed as it is, and Return starts a line", await wait(5) { model.query == text } && model.working == nil, model.query.debugDescription)
        check("nothing's read while it's typed", database.log.asked.isEmpty)
        FieldsCheck.post("\t", 48, in: sheet)
        try? await Task.sleep(for: .milliseconds(150))
        // (There's nothing else to go to unless the keyboard reaches buttons too.)
        check("Tab goes on to the next control, and types nothing", (sheet.firstResponder !== view || !NSApp.isFullKeyboardAccessEnabled) && model.query == text)
        await press("Show Rows", in: sheet)
        await model.settle()
        check("Show Rows shows what it gives", await wait(5) { firstRows(in: sheet)?.numberOfRows == 3 } && database.log.asked == [.query(text)] && database.log.limits == [DatabaseSheetModel.previewRows], "\(model.preview)")
        sheet.makeFirstResponder(view)
        view.insertText(" ", replacementRange: NSRange(location: view.string.utf16.count, length: 0))
        check("a change to it takes them away", await wait(3) { firstRows(in: sheet) == nil && words(in: sheet).contains("The query has changed") })
        view.insertText("DELETE FROM staff", replacementRange: NSRange(location: 0, length: view.string.utf16.count))
        await press("Show Rows", in: sheet)
        await model.settle()
        check("anything but a SELECT is refused", await wait(3) { words(in: sheet).contains("Type one SELECT, and nothing else") }, words(in: sheet))
        await press("Continue", in: sheet)
        check("and not gone on with", await wait(5) { model.problem?.contains("Type one SELECT") == true } && bench.sheet === sheet)
        // (It's gone again before it's drawn.)
        model.query = "SELECT " + String(repeating: "1, ", count: 400_000)
        model.read()
        model.query = text
        check("nor is a book", await wait(5) { model.problem?.contains("too long") == true && model.working == nil })
        await press("Continue", in: sheet)
        let importing = await importSheet(bench, besides: nil)
        check("a query goes on to its columns", importing?.file.fileName == "Query in hr" && importing?.plan?.columns.count == 3)
        if let importing { check("and links", await finish(importing, in: bench)) }
        let source = bench.controller.data.source, saved = source.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        check("the query isn't in the badge", source?.fileName == "Query in hr" && !saved.contains("SELECT") && source.flatMap { shared.link($0.id)?.content } == .query(text), saved)
        await clear(bench)
    }

    // MARK: What comes of it

    static func checkLinking() async {
        let bench = Bench(), database = database()
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        await bench.ready()
        let before = bench.controller.data
        model.select(model.shownItems.first)
        database.change { $0.reading = .takes(30) }
        returnKey(in: sheet)
        check("reading says so", await wait(5) { words(in: sheet).contains("Reading “staff in hr”…") }, words(in: sheet))
        escape(in: sheet)
        check("and stops when it's told to", await wait(3) { model.working == nil } && bench.sheet === sheet && model.selected?.name == "staff")
        database.change { $0.reading = .answers }
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil), let next = bench.sheet else {
            check("the columns are asked about", false)
            return await clear(bench)
        }
        check("the whole table was read, once more", database.log.limits.last == .some(nil) && importing.plan?.rowCount == 3)
        check("the sheet says what it's from", importing.title == "Link to “staff in hr”" && importing.purpose == .linking)
        let said = words(in: next)
        check("in a database's words", said.contains("The database is read again only when you choose Refresh Records.") && said.contains("“photo” is left out") && !said.contains("file"), said)
        check("nothing asks whether the first row is headings", !isOnScreen("First row is headings", in: next) && isOnScreen("Delete records that aren’t in the database", in: next), ControlDriver.outline(of: next.contentView))
        check("rows find their people", importing.plan?.updates == true && importing.plan?.key == Bench.number.id)
        check("it links", await finish(importing, in: bench))
        guard let source = bench.controller.data.source else {
            check("the badge is linked", false)
            return await clear(bench)
        }
        check("somebody new comes in, and is on the card", bench.names.contains("Hana Sato") && bench.card.contains("Hana Sato"), "\(bench.names)")
        check("it's one undo step", bench.document.undoManager?.undoActionName == "Link to Database")
        check("nothing's said afterwards that was said before", bench.sheet == nil)
        check("the badge has a name, a kind and where the columns go", source.fileName == "staff in hr" && source.database == .postgreSQL && source.options.columns.count == 3 && source.options.hasHeader && source.refreshed != nil)
        let file = (try? bench.document.data(ofType: bench.document.fileType ?? "com.pugglesoft.dogtags")).flatMap { try? BadgeFile.read($0) }?.design.data.source.flatMap { try? JSONEncoder().encode($0) }
        let saved = file.map { String(decoding: $0, as: UTF8.self) } ?? ""
        check("and nothing else", saved.contains("staff in hr") && !["db.example.com", "reader", "s3cret", "5432", "public"].contains(where: saved.contains), saved)
        check("this Mac has the rest", shared.link(source.id) == KeptDatabaseLink(connection: shared.connections[0].id, content: staff, skippedColumns: ["photo"]))
        bench.undo()
        check("Undo takes it back", bench.controller.data == before)
        await FieldsCheck.endEvent()
        bench.redo()
        check("Redo links it again", bench.controller.data.source == source && shared.link(source.id) != nil)

        // The strip under the list.
        bench.window.state.sidebarTab = .records
        check("the strip has its name, and Refresh", await wait(5) { words(in: bench.window.window).contains("staff in hr") && isOnScreen("Refresh Records", in: bench.window.window) }, words(in: bench.window.window))
        check("the sheet starts from the badge's own link the next time", await open(bench).map { $0.model.chosen?.id == shared.connections.first?.id && $0.model.usesKeptPassword } == true)
        returnKey(in: bench.sheet)
        check("with what it reads chosen", await wait(5) { databaseSheetModel?.step == .contents && databaseSheetModel?.selected?.name == "staff" && databaseSheetModel?.selected?.schema == "" })
        escape(in: bench.sheet)
        await wait(5) { bench.sheet == nil }
        await clear(bench)
    }

    static func checkImporting() async {
        let bench = Bench(), database = database()
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        model.select(model.shownItems.first { $0.name == "visitors" })
        check("a badge stays linked unless it's told not to", await wait(3) { isOnScreen("Keep the badge linked", in: sheet) } && model.staysLinked)
        await press("Keep the badge linked", in: sheet)
        check("which can be turned off", await wait(3) { !model.staysLinked } && words(in: sheet).contains("The records are brought in once."), words(in: sheet))
        await press("Continue", in: sheet)
        guard let importing = await importSheet(bench, besides: nil) else {
            check("the columns are asked about", false)
            return await clear(bench)
        }
        check("it's an import", importing.title == "Import from “visitors in hr”" && importing.purpose == .importing && !words(in: bench.sheet).contains("Refresh Records"))
        importing.edit { $0.updates = false }
        check("the rows come in", await finish(importing, in: bench) && bench.records.count == 4)
        check("and the badge isn't linked", bench.controller.data.source == nil && bench.document.undoManager?.undoActionName == "Import Records")
        check("the connection's there for the next time", shared.connections.count == 1 && database.openCount == 0)
        await clear(bench)
    }

    // MARK: Looks

    static func checkLooks() async {
        let bench = Bench(), window = bench.window.window!, database = database()
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 120), size: window.minSize), display: true)
        _ = await shared.remember(.server(address), password: .keep("s3cret"))
        guard let (sheet, model) = await open(bench) else {
            check("the sheet opens", false)
            return await clear(bench)
        }
        func fits(_ name: String) { check("\(name) is inside the smallest window", sheet.frame.width <= window.frame.width && sheet.frame.height <= window.frame.height, "\(sheet.frame.size) in \(window.frame.size)") }
        fits("how to connect")
        check("nothing in it is kept for the next launch", !sheet.isRestorable)
        check("it has a title for VoiceOver", sheet.title == "Link to Database")
        for name in ["Connection", "Kind", "Privacy", "Forget…", "Connect", "Cancel"] { check("VoiceOver finds \(name)", isOnScreen(name, in: sheet), words(in: sheet)) }
        check("and Remember password", isOnScreen("Remember password in the Keychain", in: sheet))
        let named = ControlDriver.elements(in: sheet.contentView).filter { $0.role == "AXTextField" }.map(\.name)
        check("VoiceOver has a name for each field", named == fieldNames, "\(named)")
        for security in DatabaseSecurity.allCases {
            model.security = security
            check("“\(security.title)” says what it means", await wait(3) { words(in: sheet).contains(security.explanation) })
        }
        fits("with a warning, it")
        model.port = "x"
        model.host = "https://example.com"
        model.connect()
        try? await Task.sleep(for: .milliseconds(300))
        fits("with problems too, it")
        database.change { $0.opening = .refuses(.untrusted("The certificate is self-signed.")) }
        model.choose(nil)
        model.choose(shared.connections[0].id)
        model.connect()
        check("a certificate the server made itself is told, and what getting in without costs", await wait(5) { words(in: sheet).contains("see under Privacy what doing without gives up") } && model.security == .checked, words(in: sheet))
        try? await Task.sleep(for: .milliseconds(200))
        fits("with that, it")
        database.change { $0.opening = .answers }
        model.choose(nil)
        model.choose(shared.connections[0].id)
        await wait(3) { model.usesKeptPassword }
        returnKey(in: sheet)
        await wait(5) { model.step == .contents && model.working == nil }
        model.select(model.shownItems.first)
        await model.settle()
        try? await Task.sleep(for: .milliseconds(300))
        fits("what to read")
        for name in ["Back", "Continue", "Cancel", "Keep the badge linked"] { check("VoiceOver finds \(name)", isOnScreen(name, in: sheet), words(in: sheet)) }
        model.choice = .query
        try? await Task.sleep(for: .milliseconds(300))
        fits("a query")
        check("VoiceOver finds the query, and Show Rows", queryView(in: sheet) != nil && isOnScreen("Show Rows", in: sheet))
        escape(in: sheet)
        await wait(5) { bench.sheet == nil }
        bench.window.dtLinkDatabase(nil)
        await wait(5) { bench.sheet != nil && databaseSheetModel?.step == .connection }
        databaseSheetModel?.kind = .sqlite
        check("a file is chosen, not typed", await wait(3) { isOnScreen("Choose a File", in: bench.sheet) && field("Address", in: bench.sheet) == nil } && databaseSheetModel?.canConnect == false)
        escape(in: bench.sheet)
        await wait(5) { bench.sheet == nil }
        await clear(bench)
    }
}
#endif
