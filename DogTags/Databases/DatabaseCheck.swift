#if DEBUG
import AppKit
import DogTagsKit
import Security

/// `-DTDatabaseCheck YES` checks linking a badge to a database from end to end, with databases that aren't there and invented people: the sheet that
/// connects and the one that says what to read, with the keys and clicks people use; refreshing, unlinking and undoing; and what's slow, refused, cut
/// off, enormous or hostile. It prints a line for anything wrong, then `DTDatabaseCheck: n of m checks, passed`, and exits 1 if any failed.
/// `-DTDatabaseOnly form,refresh` runs only some.
///
/// macOS lets a check in to everything it makes itself, so what the app may and may not read of a file somebody chose is checked with files from
/// `Tools/database-files.swift`, which has to be running: `-DTDatabaseOutside choose`, and then `-DTDatabaseOutside again` for what's left of
/// that after DogTags has quit.
///
/// `servers` is the only part that needs real servers: PostgreSQL, MySQL, MariaDB and SQL Server on this Mac, from `Tools/database-servers.swift`,
/// which has to be running. Without it that part says it wasn't run. `-DTDatabaseServers postgres,mysql` picks some of them.
///
/// `-DTDatabaseSnapshots all` pictures every state instead, light and dark, each PNG as base64 after `DTDatabaseSnapshotsData name.png: `.
///
/// Nobody's server, Keychain or preferences are touched.
enum DatabaseCheck {
    typealias Support = SecurityCheckSupport
    typealias Bench = RecordsCheck.Bench
    private static let counter = Support.Counter("DTDatabaseCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard, checks = defaults.bool(forKey: "DTDatabaseCheck"), pictures = defaults.string(forKey: "DTDatabaseSnapshots")
        guard checks || pictures != nil else { return }
        guard KeyStores.isDebugLaunch else { return print("DTDatabaseCheck: only with a flag") }
        _ = kept
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                NSApp.activate()
                if checks {
                    await counter.run([("form", checkForm), ("kept", checkKept), ("keychain", checkKeychain), ("names", checkNames), ("reader", checkReader),
                                       ("connecting", checkConnecting), ("refusals", checkRefusals), ("choosing", checkChoosing), ("query", checkQuery), ("linking", checkLinking), ("importing", checkImporting),
                                       ("refresh", checkRefresh), ("missing", checkMissing), ("trouble", checkTrouble), ("unlinking", checkUnlinking), ("earlier", checkEarlier),
                                       ("canceling", checkCanceling), ("closing", checkClosing), ("hostile", checkHostile), ("many", checkMany), ("looks", checkLooks), ("folder", checkFolder), ("file", checkFile), ("outside", checkOutside), ("undoing", checkUndoing), ("hurrying", checkHurrying), ("typing", checkTyping), ("servers", checkServers),
                                       ("untouched", checkUntouched)],
                                      only: defaults.string(forKey: "DTDatabaseOnly"))
                }
                if let pictures { await DatabaseSnapshots.take(pictures) }
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }

    @discardableResult
    static func wait(_ seconds: Double = 20, until condition: () -> Bool) async -> Bool { await FieldsCheck.wait(seconds, until: condition) }

    static func caught(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    // MARK: What the person has

    /// What was in this Mac's preferences before any of this.
    private static let kept = [DatabaseConnections.connectionsKey, DatabaseConnections.linksKey, "LinkedFiles"].map { UserDefaults.standard.dictionary(forKey: $0) as? [String: Data] ?? [:] }

    private static func checkUntouched() async {
        check("this Mac's own connections and links are as they were", [DatabaseConnections.connectionsKey, DatabaseConnections.linksKey, "LinkedFiles"].map { UserDefaults.standard.dictionary(forKey: $0) as? [String: Data] ?? [:] } == kept)
        check("the real Keychain was never asked for anything", KeychainCalls.stoppedCount == 0, "\(KeychainCalls.stoppedCount) times")
        check("nothing's left standing in for a database", DatabaseDoor.standIn.withLock { $0 == nil })
        let error = await caught { _ = try await DatabaseReader.open(.server(address), password: "") }
        check("and a launch with a -DT flag reaches nobody's server", (error as? DatabaseError).map { if case .cantReach = $0 { true } else { false } } == true, "\(String(describing: error))")
    }

    // MARK: Something to work with

    static let address = DatabaseAddress(kind: .postgreSQL, host: "db.example.com", port: 5432, database: "hr", user: "reader")
    static let people = "Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,5,E-002\nHana Sato,2,E-009"

    /// A database of people, standing in for every other.
    static func database(_ change: (inout StandInDatabase.Contents) -> Void = { _ in }) -> StandInDatabase {
        var contents = StandInDatabase.Contents()
        contents.tables = [DatabaseTable(schema: "public", name: "staff"), DatabaseTable(schema: "public", name: "visitors", isView: true), DatabaseTable(schema: "archive", name: "staff"), DatabaseTable(schema: "public", name: "empty")]
        contents.rows = ["staff": DatabaseRows(people, skipping: ["photo"]), "visitors": DatabaseRows("Name,Host\nIvo Marek,Ana Silva"), "empty": DatabaseRows("Full Name,Level")]
        change(&contents)
        let database = StandInDatabase(contents)
        database.standIn()
        return database
    }

    static var shared: DatabaseConnections { .shared }
    static var memory: MemoryDatabasePasswords { shared.passwords as! MemoryDatabasePasswords }

    /// Leaves nothing for the part after.
    static func clear(_ bench: Bench? = nil) async {
        memory.refuse(nil)
        if let bench {
            if let source = bench.controller.data.source { shared.forget(link: source.id) }
            bench.end()
        }
        for connection in shared.connections { shared.forget(connection: connection.id) }
        await shared.settle()
        DatabaseDoor.standIn.withLock { $0 = nil }
    }

    // MARK: Acting as a person would

    static func item(_ action: Selector) -> NSMenuItem { NSMenuItem(title: "", action: action, keyEquivalent: "") }

    static func isOnScreen(_ name: String, in window: NSWindow?) -> Bool { ControlDriver.control(name, in: window?.contentView) != nil }

    /// Presses a button by what it's called, once it's there.
    @discardableResult
    static func press(_ name: String, in window: NSWindow?) async -> Bool {
        guard await wait(8, until: { isOnScreen(name, in: window) }) else { return false }
        // A button is enabled in the drawing after.
        try? await Task.sleep(for: .milliseconds(80))
        ControlDriver.control(name, in: window?.contentView)?.press()
        return true
    }

    /// The fields for a server, in their order.
    static let fieldNames = ["Address", "Port", "Database", "User Name", "Password"]

    /// Everything that can be typed in, by name. SwiftUI gives its names to VoiceOver and not to the fields themselves, so those go by their order,
    /// which the names are checked against with the sheet's looks.
    private static func fields(in window: NSWindow?) -> [(name: String, field: NSTextField)] {
        let all = Support.views(NSTextField.self, in: window?.contentView).filter { $0.isEditable || $0 is NSSecureTextField }
        let named = all.compactMap { field in field.accessibilityLabel().flatMap { $0.isEmpty ? nil : ($0, field) } }
        let others = all.filter { $0.accessibilityLabel()?.isEmpty ?? true }
        return named + (others.count == fieldNames.count ? Array(zip(fieldNames, others)) : [])
    }

    /// A field by what it's called.
    static func field(_ name: String, in window: NSWindow?) -> NSTextField? { fields(in: window).first { $0.name == name }?.field }

    /// Puts the keyboard in a field, as a click does, and types over what's there.
    @discardableResult
    static func type(_ text: String, into name: String, in window: NSWindow?) async -> Bool {
        guard await wait(5, until: { field(name, in: window)?.isEnabled == true }), let window, let field = field(name, in: window) else { return false }
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .milliseconds(60))
        guard let editor = field.currentEditor() as? NSTextView else { return false }
        editor.selectAll(nil)
        if text.isEmpty { editor.deleteBackward(nil) }
        for character in text { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
        try? await Task.sleep(for: .milliseconds(60))
        return field.stringValue == text || field is NSSecureTextField
    }

    /// The name of the field the keyboard is in.
    static func keyboardField(in window: NSWindow?) -> String? {
        guard let editor = window?.firstResponder as? NSTextView else { return nil }
        guard let field = editor.delegate as? NSTextField else { return editor.accessibilityLabel() }
        return fields(in: window).first { $0.field === field }?.name
    }

    static func words(in window: NSWindow?) -> String { ControlDriver.words(in: window?.contentView) }

    /// (In a moment: a button is enabled in the drawing after.)
    private static func post(_ characters: String, _ code: UInt16, in window: NSWindow?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak window] in if let window { FieldsCheck.post(characters, code, in: window) } }
    }
    static func returnKey(in window: NSWindow?) { post("\r", 36, in: window) }
    static func escape(in window: NSWindow?) { post("\u{1B}", 53, in: window) }

    /// Opens Link to Database as its menu item does.
    static func open(_ bench: Bench) async -> (sheet: NSWindow, model: DatabaseSheetModel)? {
        await bench.ready()
        let before = databaseSheetModel
        bench.window.dtLinkDatabase(nil)
        guard await wait(8, until: { databaseSheetModel != nil && databaseSheetModel !== before && bench.sheet != nil && isOnScreen("Connect", in: bench.sheet) }), let model = databaseSheetModel, let sheet = bench.sheet else { return nil }
        // The keyboard goes to its field.
        try? await Task.sleep(for: .milliseconds(150))
        return (sheet, model)
    }

    /// Types a server's details in.
    static func fillIn(_ sheet: NSWindow, password: String = "s3cret") async -> Bool {
        let host = await type("db.example.com", into: "Address", in: sheet), database = await type("hr", into: "Database", in: sheet)
        let user = await type("reader", into: "User Name", in: sheet), secret = await type(password, into: "Password", in: sheet)
        return host && database && user && secret
    }

    /// Goes as far as the list of what's there.
    static func connect(_ bench: Bench) async -> (sheet: NSWindow, model: DatabaseSheetModel)? {
        guard let (sheet, model) = await open(bench) else { return nil }
        if shared.connections.isEmpty { guard await fillIn(sheet) else { return nil } }
        returnKey(in: sheet)
        guard await wait(8, until: { model.step == .contents && model.working == nil }) else { return nil }
        return (sheet, model)
    }

    /// Links a badge to the table "staff", all the way.
    @discardableResult
    static func link(_ bench: Bench, table: String = "staff", _ change: (ImportSheetModel) -> Void = { _ in }) async -> LinkedSource? {
        guard let (sheet, model) = await connect(bench) else { return nil }
        model.select(model.shownItems.first { $0.table.name == table })
        returnKey(in: sheet)
        guard let importing = await importSheet(bench, besides: nil) else { return nil }
        change(importing)
        guard await finish(importing, in: bench) else { return nil }
        return bench.controller.data.source
    }

    /// Waits for the sheet that asks where the columns go.
    static func importSheet(_ bench: Bench, besides old: ImportSheetModel?) async -> ImportSheetModel? {
        guard await wait(10, until: { recordsSheetModel != nil && recordsSheetModel !== old && bench.sheet != nil && isOnImport(bench) }), let model = recordsSheetModel else { return nil }
        await model.settle()
        return model
    }

    private static func isOnImport(_ bench: Bench) -> Bool { databaseSheetModel == nil || bench.sheet?.title != databaseSheetModel?.title }

    /// Presses the import sheet's default button.
    static func finish(_ model: ImportSheetModel, in bench: Bench) async -> Bool {
        await model.settle()
        guard model.outcome != nil, let sheet = bench.sheet else { return false }
        try? await Task.sleep(for: .milliseconds(150))
        RecordsCheck.press("\r", 36, in: sheet)
        let hasClosed = await wait(10) { bench.sheet !== sheet }
        await FieldsCheck.endEvent()
        return hasClosed
    }

    /// What an alert over the window says, and then its button with a title is pressed.
    static func answer(_ button: String, in bench: Bench, seconds: Double = 8) async -> String? {
        func found() -> NSButton? { RecordsCheck.all(NSButton.self, in: bench.sheet?.contentView).first { $0.title == button } }
        guard await wait(seconds, until: { found() != nil }), let pressed = found(), let sheet = bench.sheet else { return nil }
        let words = RecordsCheck.all(NSTextField.self, in: sheet.contentView).map(\.stringValue).joined(separator: "\n")
        pressed.performClick(nil)
        await wait(5) { bench.sheet !== sheet }
        return words
    }

    /// Refreshes, and waits for it to be done.
    static func refresh(_ bench: Bench) async -> Bool {
        let before = bench.controller.data.source?.refreshed
        bench.window.dtRefreshLinkedFile(nil)
        let isDone = await wait(8) { bench.controller.data.source?.refreshed != before }
        await FieldsCheck.endEvent()
        return isDone
    }

    // MARK: Without a window

    private static func model(_ connections: DatabaseConnections? = nil) -> DatabaseSheetModel {
        DatabaseSheetModel(purpose: .linking, connections: connections ?? DatabaseConnections(preferences: .memory(), passwords: MemoryDatabasePasswords()))
    }

    private static func checkForm() async {
        let form = model()
        check("nothing's filled in, and nothing can be connected to", !form.canConnect && form.port == "5432" && form.security == .checked && form.remembersPassword)
        form.kind = .sqlServer
        check("the port goes with the kind", form.port == "1433")
        form.port = "1500"
        form.kind = .mySQL
        check("unless it was typed", form.port == "1500")
        form.port = ""
        form.kind = .postgreSQL
        check("an empty one is filled in", form.port == "5432")
        (form.host, form.database, form.user) = ("db", "hr", "reader")
        check("a server, a database and a person are enough", form.canConnect)
        for port in ["0", "65536", "99999999999999999999", "-1", "54a", " ", "5.5"] {
            form.port = port
            check("“\(port)” isn't a port", !form.canConnect && form.portProblem != nil)
        }
        form.port = "٥٤٣٢"
        check("digits of any script are", form.canConnect)
        form.port = "5432"
        for path in [\DatabaseSheetModel.host, \.database, \.user] {
            let was = form[keyPath: path]
            form[keyPath: path] = "  "
            check("spaces aren't a name", !form.canConnect)
            form[keyPath: path] = was
        }

        let pasted = model()
        pasted.host = "mysql://ana:p%40ss@people.example.com:3307/members?ssl-mode=DISABLED"
        check("an address pasted whole goes where it belongs", pasted.kind == .mySQL && pasted.host == "people.example.com" && pasted.port == "3307" && pasted.database == "members" && pasted.user == "ana"
              && pasted.password == "p@ss" && pasted.security == .none)
        let typed = model()
        for character in "postgres://ana@db.example.com/hr" { typed.host.append(character) }
        check("one that's typed out isn't interrupted", typed.host == "postgres://ana@db.example.com/hr" && typed.canConnect)
        let open = model()
        for character in "postgres://ana:p@db.example.com/hr?sslmode=disable" { open.host.append(character) }
        open.connect()
        check("one that does without privacy isn't gone on with before what that means is shown", open.working == nil && open.security == .none && open.host == "db.example.com" && open.password == "p" && open.problem?.contains("Privacy") == true, open.working ?? "")
        open.connect()
        check("and is, once that's been seen", open.working != nil && open.problem == nil)
        open.stop()
        let nonsense = model()
        nonsense.host = "https://example.com/hr"
        nonsense.connect()
        check("one that isn't a database's says so", nonsense.problem?.contains("can’t read that address") == true && nonsense.working == nil && nonsense.host == "https://example.com/hr", nonsense.problem ?? "")

        let connections = DatabaseConnections(preferences: .memory(), passwords: MemoryDatabasePasswords())
        _ = await connections.remember(.server(address), password: .keep("s3cret"))
        let again = model(connections)
        check("the last one used is there to start with", again.chosen != nil && again.host == "db.example.com" && again.usesKeptPassword && again.password.isEmpty && again.canConnect)
        again.database = "people"
        check("a password that's kept is for the server, whatever the database", again.usesKeptPassword)
        for (path, other) in [(\DatabaseSheetModel.host, "db.example.org"), (\.user, "admin"), (\.port, "5433")] {
            let was = again[keyPath: path]
            again[keyPath: path] = other
            check("and goes to nobody else's", !again.usesKeptPassword, other)
            again[keyPath: path] = was
        }
        again.password = "typed"
        check("one that's typed is used instead", !again.usesKeptPassword)
        again.choose(nil)
        check("a new one starts empty", again.chosen == nil && again.host.isEmpty && again.user.isEmpty && again.password.isEmpty && again.security == .checked && again.port == "5432")
        again.host = "postgres://reader@DB.example.com/hr"
        check("one pasted that was used before is that one", again.chosen?.id == connections.connections.first?.id && again.usesKeptPassword)
    }

    private static func checkKept() async {
        let box = PreferenceBox.memory(), passwords = MemoryDatabasePasswords()
        let connections = DatabaseConnections(preferences: box, passwords: passwords)
        let (first, trouble) = await connections.remember(.server(address), password: .keep("s3cret"))
        check("a connection is remembered, and its password kept", trouble == nil && first.password == .kept && connections.connections == [first] && passwords.count == 1)
        func text(_ key: String) -> String { box.read(key).values.map { String(decoding: $0, as: UTF8.self) }.joined() }
        check("the password isn't in the preferences", text(DatabaseConnections.connectionsKey).contains("db.example.com") && !text(DatabaseConnections.connectionsKey).contains("s3cret"), text(DatabaseConnections.connectionsKey))
        var safer = address
        (safer.security, safer.host) = (.unchecked, "DB.Example.com")
        let (same, _) = await connections.remember(.server(safer), password: .same)
        check("the same database is the same connection, however it's encrypted", same.id == first.id && connections.connections.count == 1 && connections.connections[0].place == .server(safer))
        // Somebody chose to have it checked while a refresh went on that began before.
        _ = await connections.remember(.server(address), as: first.id, password: .same)
        connections.wasUsed(first.id, at: .server(safer))
        check("a refresh that began before doesn't put back how it was reached then", connections.connection(first.id)?.place == .server(address), "\(String(describing: connections.connection(first.id)?.place))")
        _ = await connections.remember(.server(safer), as: first.id, password: .same)
        var other = address
        other.database = "people"
        let (second, _) = await connections.remember(.server(other), password: .ask)
        check("another database is another", second.id != first.id && connections.connections.map(\.id) == [second.id, first.id] && second.password == .asked)

        let link = UUID(), copy = UUID(), staff = DatabaseContent.table(DatabaseTable(schema: "public", name: "staff"))
        connections.remember(KeptDatabaseLink(connection: first.id, content: staff), for: link)
        connections.remember(KeptDatabaseLink(connection: first.id, content: .query("SELECT 1")), for: copy)
        let reopened = DatabaseConnections(preferences: box, passwords: passwords)
        check("everything's there the next time", reopened.connections == connections.connections && reopened.link(link)?.content == staff && reopened.link(copy)?.content == .query("SELECT 1"))
        let password = try? await reopened.password(for: reopened.connection(first.id)!)
        check("with the password", password == "s3cret")

        connections.forget(link: link)
        await connections.settle()
        check("a connection something else uses stays", connections.connection(first.id) != nil && passwords.count == 1)
        connections.forget(link: copy)
        await connections.settle()
        check("with the last link it goes, and its password", connections.connection(first.id) == nil && passwords.count == 0 && text(DatabaseConnections.linksKey).isEmpty && !text(DatabaseConnections.connectionsKey).contains(first.id.uuidString))
        check("one that comes back brings both", connections.link(copy)?.connection == first.id && connections.connection(first.id)?.password == .kept)
        let back = try? await connections.password(for: connections.connection(first.id)!)
        check("the password too, however soon it's wanted", back == "s3cret" && passwords.count == 1)
        connections.forget(link: copy)
        _ = connections.link(copy)
        connections.forget(link: copy)
        _ = connections.link(copy)
        await connections.settle()
        check("again and again", (try? await connections.password(for: connections.connection(first.id)!)) == "s3cret" && passwords.count == 1)

        // Refused by the Keychain.
        passwords.refuse(.locked)
        let refused = await caught { _ = try await connections.password(for: connections.connection(first.id)!) }
        check("a locked Keychain says what to do", refused?.localizedDescription.contains("Unlock it, or type the password") == true, "\(String(describing: refused))")
        var third = address
        third.host = "third.example.com"
        let (unkept, why) = await connections.remember(.server(third), password: .keep("s3cret"))
        check("a password that can't be kept is asked for", unkept.password == .asked && why?.contains("couldn’t be kept") == true && connections.connection(unkept.id) != nil, why ?? "")
        passwords.refuse(nil)
        third.host = "fourth.example.com"
        let count = passwords.count, (replaced, _) = await connections.remember(.server(third), password: .keep("old"))
        passwords.refuse(.denied)
        _ = await connections.remember(.server(third), password: .keep("new"))
        passwords.refuse(nil)
        connections.forget(connection: replaced.id)
        await connections.settle()
        check("one that couldn't be replaced isn't left behind", passwords.count == count && connections.connection(replaced.id) == nil, "\(passwords.count)")
        try? passwords.remove(first.id)
        let gone = await caught { _ = try await connections.password(for: connections.connection(first.id)!) }
        check("one that has gone is asked for", gone as? DatabasePasswordProblem == .gone)
        connections.forget(connection: first.id)
        check("a connection can be forgotten, and the link knows what it read", connections.connection(first.id) == nil && connections.link(copy)?.content == .query("SELECT 1"))

        var damaged = box.read(DatabaseConnections.connectionsKey)
        let newer = UUID().uuidString
        (damaged[newer], damaged["what"], damaged[UUID().uuidString]) = (Data("{\"version\":9}".utf8), Data([0xFF]), box.read(DatabaseConnections.connectionsKey).values.first)
        box.write(DatabaseConnections.connectionsKey, damaged)
        let survivor = DatabaseConnections(preferences: box, passwords: passwords)
        check("what can't be read is passed over", survivor.connections.count == connections.connections.count, "\(survivor.connections.count)")
        _ = await survivor.remember(.server(other), password: .none)
        check("and left where it is", box.read(DatabaseConnections.connectionsKey)[newer] == damaged[newer])
    }

    private static func checkKeychain() async {
        let keychain = Support.InventedKeychain(), passwords = KeychainDatabasePasswords(calls: keychain.calls), id = UUID()
        let connections = DatabaseConnections(preferences: .memory(), passwords: passwords)
        _ = try? passwords.keep("pä$$ 🔑", for: id, name: "hr at db.example.com")
        check("a password comes back as it was", (try? passwords.password(for: id)) == "pä$$ 🔑")
        let item = keychain.stored.first ?? [:]
        check("it's under a service of its own, by the connection's id", keychain.stored.count == 1 && item[kSecAttrService as String] as? String == "com.pugglesoft.DogTags.database-passwords" && item[kSecAttrAccount as String] as? String == id.uuidString)
        check("Keychain Access says what it's for", item[kSecAttrLabel as String] as? String == "DogTags database password “hr at db.example.com”")
        check("it isn't synced anywhere", item[kSecAttrSynchronizable as String] == nil)
        _ = try? passwords.remove(id)
        check("it goes when it's told to", keychain.stored.isEmpty && (try? passwords.password(for: id)) == .some(nil))
        let (connection, _) = await connections.remember(.server(address), password: .keep("one"))
        _ = await connections.remember(.server(address), password: .keep("two"))
        check("a new password takes the old one's place", keychain.stored.count == 1 && (try? passwords.password(for: connection.id)) == "two")
        _ = await connections.remember(.server(address), password: .ask)
        check("and is taken out when it isn't to be remembered", keychain.stored.isEmpty && connections.connections.first?.password == .asked)
        for (status, words) in [(errSecInteractionNotAllowed, "locked"), (errSecUserCanceled, "didn’t let"), (errSecIO, "couldn’t be used")] {
            _ = await connections.remember(.server(address), password: .keep("three"))
            keychain.refuse(status)
            let error = await caught { _ = try await connections.password(for: connections.connections[0]) }
            check("a refusal is told in words", error?.localizedDescription.contains(words) == true && error?.localizedDescription.contains("three") == false, "\(String(describing: error?.localizedDescription))")
            keychain.refuse(nil)
        }
    }

    private static func checkNames() async {
        let server = DatabasePlace.server(address)
        check("a badge has the table and the database, and not the server", DatabaseNames.name(of: .table(DatabaseTable(schema: "public", name: "staff")), in: server) == "staff in hr")
        check("another schema is said", DatabaseNames.name(of: .table(DatabaseTable(schema: "archive", name: "staff")), in: server) == "archive.staff in hr")
        check("a query is one", DatabaseNames.name(of: .query("SELECT secret"), in: server) == "Query in hr")
        var other = address
        other.user = "admin"
        let both = [KeptConnection(id: UUID(), place: server, password: .none, used: Date()), KeptConnection(id: UUID(), place: .server(other), password: .none, used: Date())]
        let names = DatabaseNames.names(of: both)
        check("connections are told apart", names[both[0].id] == "hr at db.example.com, reader, port 5432, PostgreSQL" && names[both[1].id]?.contains("admin") == true && DatabaseNames.names(of: [both[0]])[both[0].id] == "hr at db.example.com", "\(names)")
        check("columns left out are named", DatabaseNames.note(leftOut: ["photo"]) == "“photo” is left out: it holds pictures or other data that isn’t text." && DatabaseNames.note(leftOut: []) == nil
              && DatabaseNames.note(leftOut: ["a", "b", "c", "d", "e", ""]) == "“a”, “b”, “c”, “d”, and 2 more are left out: they hold pictures or other data that isn’t text.", DatabaseNames.note(leftOut: ["a", "b", "c", "d", "e", ""]) ?? "")
        let nasty = "a\u{202E}b\u{0}c\u{2028}d\n" + String(repeating: "x", count: 5_000)
        for shown in [DatabaseNames.shown(nasty), DatabaseNames.tidy(nasty)] {
            check("a name can't turn the text around or fill the screen", shown.count <= 501 && !shown.unicodeScalars.contains { [0x202E, 0, 0x2028, 10].contains($0.value) }, "\(shown.count)")
        }
        for (host, isNearby) in [("192.168.1.5", true), ("10.1.2.3", true), ("172.16.0.1", true), ("172.32.0.1", false), ("server.local", true), ("nas", true), ("nas\\HR", true), ("db.example.com", false), ("8.8.8.8", false),
                                 ("localhost", false), ("127.0.0.1", false), ("::1", false), ("fe80::1", true), ("2001:db8::1", false)] {
            check("macOS \(isNearby ? "asks" : "doesn't ask") about \(host)", DatabaseNames.isNearby(host) == isNearby)
        }
        var nearby = address
        nearby.host = "192.168.1.5"
        check("a server nearby that can't be reached may only need leave", DatabaseNames.words(for: DatabaseError.cantReach("No route to host"), at: .server(nearby)).contains("Local Network")
              && !DatabaseNames.words(for: DatabaseError.cantReach("No route to host"), at: server).contains("Local Network"))
    }

    private static func checkReader() async {
        let start = ContinuousClock.now
        func taken() -> Double { start.duration(to: .now) / .seconds(1) }
        let stuck: @Sendable () async throws -> Int = { await withUnsafeContinuation { (_: UnsafeContinuation<Int, Never>) in } }
        let late = await caught { _ = try await promptly(within: 0.2, stuck) }
        check("what never answers is given up on", late as? DatabaseError == .timedOut && taken() < 5)
        let task = Task { try await promptly(stuck) }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let canceled = await caught { _ = try await task.value }
        check("or stopped at once", canceled is CancellationError)
        let before = Task { try await promptly { 1 } }
        check("and what answers does", (try? await before.value) == 1)

        // Signing in that ends after somebody stopped waiting.
        let slow = database { $0.opening = .takes(0.3) }
        let opening = Task { try await DatabaseReader.open(.server(address), password: "s3cret") }
        try? await Task.sleep(for: .milliseconds(50))
        opening.cancel()
        _ = await caught { _ = try await opening.value }
        check("a server is told when nobody's waiting any more", await wait(5) { slow.log.canceled == 1 } && slow.openCount == 0)

        let busy = database { $0.reading = .takes(0.15) }, staff = DatabaseContent.table(DatabaseTable(name: "staff"))
        guard let (reader, _) = try? await DatabaseReader.open(.server(address), password: "s3cret") else { return check("it opens", false) }
        async let one = reader.rows(of: staff), two = reader.rows(of: staff), three = reader.rows(of: staff)
        let answers = [try? await one, try? await two, try? await three].compactMap(\.self)
        check("a connection's asked one thing at a time", answers.count == 3 && busy.log.mostAtOnce == 1 && busy.log.asked.count == 3, "\(busy.log.mostAtOnce)")
        busy.change { $0.reading = .refusesOnce(.lost) }
        let lost = await caught { _ = try await reader.rows(of: staff) }
        check("one that hangs up says so", lost as? DatabaseError == .lost)
        check("and trying again signs in again", (try? await reader.rows(of: staff)) != nil && busy.log.targets.count == 2 && busy.log.passwords == ["s3cret", "s3cret"])
        await wait(3) { busy.openCount == 1 }
        check("with one connection open", busy.openCount == 1, "\(busy.openCount)")
        reader.close()
        reader.close()
        check("which closes", await wait(3) { busy.openCount == 0 })
        check("for good", await caught { _ = try await reader.rows(of: staff) } is CancellationError && busy.log.targets.count == 2)

        // Something that's given up on, and never ends.
        let hung = database { $0.reading = .hangs }
        let session = try? await DatabaseDoor.open(.server(address), password: "s3cret").session
        let patient = DatabaseReader(session!, place: .server(address), password: "s3cret", grace: 0.2)
        let timed = await caught { _ = try await patient.rows(of: staff, within: 0.2) }
        hung.change { $0.reading = .answers }
        let afresh = try? await patient.rows(of: staff)
        check("a server that's stuck is left, and asked afresh", timed is DatabaseReader.Slow && afresh != nil && hung.log.targets.count == 2)
        patient.close()
        DatabaseDoor.standIn.withLock { $0 = nil }
    }
}
#endif
