import DogTagsKit
import Foundation
import Observation

/// What came of the sheet: the rows, what they are, and which connection they came through.
struct DatabaseAnswer: Sendable {
    let connection: UUID
    let content: DatabaseContent
    let kind: DatabaseKind
    /// What the badge calls it: "staff in hr".
    let name: String
    let rows: DatabaseRows
    /// Whether the badge goes on being refreshed from there.
    let staysLinked: Bool
}

/// Data ▸ Link to Database…, and Refresh Records when something's missing: first how to reach the database, then what to read from it. Nothing is
/// connected to until somebody says so, and nothing in the badge changes here.
@Observable
final class DatabaseSheetModel {
    enum Purpose {
        case linking
        /// Reading a badge's own link again, once what's missing is there. `why` says what that is.
        case refreshing(LinkedSource, why: String)
    }

    enum Step { case connection, contents }

    /// Where the keyboard is.
    enum Place: Hashable { case host, port, database, user, password, search, query }

    let purpose: Purpose
    let connections: DatabaseConnections
    private(set) var step = Step.connection
    /// What's going on, in words; nil when nothing is.
    private(set) var working: String?
    /// What went wrong, until something's done about it.
    private(set) var problem: String? { didSet { if problem == nil { asksForFolder = false } } }
    /// Whether what went wrong is that the file's latest changes are in others next to it, which only its folder lets DogTags read.
    private(set) var asksForFolder = false
    /// Where the keyboard should go, once: a number tells one time from the next.
    private(set) var focus: (place: Place, turn: Int)?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var reader: DatabaseReader?
    @ObservationIgnored private var isStopped = false
    /// Told once what the badge gets is read.
    @ObservationIgnored var finish: (DatabaseAnswer) -> Void = { _ in }

    /// `known` is what's read now, to start with; `connection` how it's reached; and `place` where the keyboard starts. `asksForFolder` offers to
    /// choose the folder of a file at once.
    init(purpose: Purpose, connections: DatabaseConnections, known: DatabaseContent? = nil, connection: UUID? = nil, at place: Place? = nil, asksForFolder: Bool = false) {
        self.purpose = purpose
        self.connections = connections
        self.known = known
        let start = connection.flatMap(connections.connection)
        if case let .refreshing(source, _) = purpose {
            kind = source.database ?? .postgreSQL
            port = kind.usualPort.map(String.init) ?? ""
        }
        if case let .query(text)? = known { (choice, query) = (.query, text) }
        if let start { use(start) } else if case .linking = purpose, let last = connections.connections.first { use(last) }
        focus = (place ?? (chosen?.password == .asked ? .password : .host), 0)
        // Last: choosing a kind or a connection clears what was wrong with the one before.
        if case let .refreshing(_, why) = purpose { problem = why }
        self.asksForFolder = asksForFolder
    }

    var isRefreshing: Bool { if case .refreshing = purpose { true } else { false } }

    // MARK: The connection

    /// One used before, whose details these are. Changing them doesn't change it.
    private(set) var chosen: KeptConnection?
    var kind = DatabaseKind.postgreSQL {
        didSet {
            guard kind != oldValue else { return }
            if port.isEmpty || oldValue.usualPort.map(String.init) == port || Self.number(in: port) == nil { port = kind.usualPort.map(String.init) ?? "" }
            problem = nil
        }
    }
    /// The server's address, or a whole address pasted here, which goes where it belongs.
    var host = "" {
        didSet {
            guard host != oldValue else { return }
            // Somebody typing one out isn't interrupted: it's looked at when they connect.
            if host.count > oldValue.count + 1 { takeWholeAddress() }
        }
    }
    var port = DatabaseKind.postgreSQL.usualPort.map(String.init) ?? ""
    var database = ""
    var user = ""
    /// What's typed. One that's in the Keychain is never shown, and only sent where it was kept for.
    var password = ""
    var remembersPassword = true
    var security = DatabaseSecurity.checked
    private(set) var file: DatabaseFile?

    /// Fills the form in from an address pasted whole.
    @discardableResult
    private func takeWholeAddress() -> Bool {
        guard DatabaseAddress.looksPasted(host), let pasted = DatabaseAddress.pasted(host) else { return false }
        fill(in: pasted.address)
        password = pasted.password
        chosen = connections.connections.first { $0.place.isSame(as: .server(pasted.address)) }
        problem = nil
        return true
    }

    private func fill(in address: DatabaseAddress) {
        kind = address.kind
        host = address.host
        port = String(address.port)
        database = address.database
        user = address.user
        security = address.security
    }

    /// Fills the form in with a connection used before, or empties it for a new one.
    func choose(_ id: UUID?) {
        guard working == nil, id != chosen?.id else { return }
        problem = nil
        if let connection = id.flatMap(connections.connection) {
            use(connection)
            ask(for: connection.password == .asked ? .password : .host)
        } else {
            chosen = nil
            fill(in: DatabaseAddress(kind: kind))
            (password, file, remembersPassword) = ("", nil, true)
            ask(for: .host)
        }
    }

    private func use(_ connection: KeptConnection) {
        chosen = connection
        password = ""
        remembersPassword = connection.password != .asked
        switch connection.place {
        case let .server(address):
            fill(in: address)
            file = nil
        case let .file(file):
            kind = .sqlite
            self.file = file
        }
    }

    /// The address typed, or nil while something's missing from it.
    private var address: DatabaseAddress? {
        let texts = [host, database, user].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard kind != .sqlite, let port = Self.number(in: port), texts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return DatabaseAddress(kind: kind, host: texts[0], port: port, database: texts[1], user: texts[2], security: security)
    }

    private var place: DatabasePlace? { kind == .sqlite ? file.map(DatabasePlace.file) : address.map(DatabasePlace.server) }

    /// A port, whatever digits it's typed in.
    static func number(in text: String) -> Int? {
        guard let port = WholeNumberField.number(from: text, in: 0...70_000), (1...65_535).contains(port) else { return nil }
        return port
    }

    /// What's odd about what's typed so far.
    var portProblem: String? { kind == .sqlite || port.isEmpty || Self.number(in: port) != nil ? nil : "A port is a number from 1 to 65,535." }

    /// Whether the password that's kept would be sent: only as the person, and to the server, it was kept for.
    var usesKeptPassword: Bool {
        guard password.isEmpty, chosen?.password == .kept, case let .server(kept)? = chosen?.place, let address else { return false }
        return kept.isSameSignIn(as: address)
    }

    var canConnect: Bool { working == nil && (place != nil || DatabaseAddress.looksPasted(host) && kind != .sqlite) }

    /// Takes a file somebody chose.
    func choose(file url: URL) {
        do {
            let new = try DatabaseFile(url)
            file = new
            if chosen?.place.isSame(as: .file(new)) != true { chosen = connections.connections.first { $0.place.isSame(as: .file(new)) } }
            problem = nil
        } catch {
            show(DatabaseNames.words(for: error))
        }
    }

    /// The folder the file is in.
    var folder: URL? { file.map { (LinkedFiles.file(from: $0.bookmark)?.url ?? URL(fileURLWithPath: $0.path)).deletingLastPathComponent() } }

    /// Takes the folder of the file that's chosen, to read the changes beside it too, and goes on.
    func choose(folder url: URL) {
        guard working == nil, let file, let folder else { return }
        guard url.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path else {
            show("“\(DatabaseNames.shown(file.name))” isn’t in “\(DatabaseNames.shown(url.lastPathComponent))”. Choose “\(DatabaseNames.shown(folder.lastPathComponent))”, the folder it’s in.")
            asksForFolder = true
            return
        }
        do {
            self.file = try DatabaseFile(LinkedFiles.file(from: file.bookmark)?.url.lastPathComponent ?? file.name, in: url)
            connect()
        } catch {
            show(DatabaseNames.words(for: error))
            asksForFolder = true
        }
    }

    /// Forgets the connection that's chosen. What's typed stays.
    func forgetChosen() {
        guard let chosen, working == nil else { return }
        connections.forget(connection: chosen.id)
        self.chosen = nil
    }

    // MARK: Connecting

    /// Signs in, then lists what's there to read, or reads it when that's known already.
    func connect() {
        guard working == nil, step == .connection else { return }
        if DatabaseAddress.looksPasted(host), kind != .sqlite {
            let before = security
            guard takeWholeAddress() else {
                return show("DogTags can’t read that address. Type its parts instead: the server’s name goes under Address.", at: .host)
            }
            // Nobody has seen yet what one that does without privacy gives up.
            if security != before, security != .checked {
                return show("This address asks for less privacy. See under Privacy what that gives up, then choose Connect to go on.", at: .host)
            }
        }
        guard let place else { return }
        let typed = password, chosen = chosen, usesKept = usesKeptPassword, remembers = remembersPassword, isServer = place.kind != .sqlite
        begin(isServer ? "Connecting to “\(DatabaseNames.name(of: place))”…" : "Opening “\(DatabaseNames.name(of: place))”…") { [weak self, connections] in
            var password = typed
            if usesKept, let chosen { password = try await connections.password(for: chosen) }
            let (reader, now) = try await DatabaseReader.open(place, password: password)
            guard let self, !self.isStopped, !Task.isCancelled else {
                reader.close()
                throw CancellationError()
            }
            self.reader?.close()
            self.reader = reader
            let change: DatabaseConnections.PasswordChange = !isServer || password.isEmpty ? .none : !remembers ? .ask : usesKept ? .same : .keep(password)
            let isSame = chosen?.place.isSame(as: place) == true
            let (connection, trouble) = await connections.remember(now, as: isSame ? chosen?.id : nil, password: change)
            try Task.checkCancellation()
            self.chosen = connection
            self.used = connection
            self.password = ""
            if case let .file(file) = now { self.file = file }
            self.notice = trouble
            if self.isRefreshing, let known = self.known {
                do { return try await self.read(known, through: reader) } catch let error where Self.isAboutContent(error) {
                    // It's the right database, but what was read from it isn't there any more, or is somebody else's.
                    try await self.list(with: reader)
                    self.show(DatabaseNames.words(for: error, at: place))
                }
            } else {
                try await self.list(with: reader)
            }
        }
    }

    private func list(with reader: DatabaseReader) async throws {
        working = "Looking for what’s there…"
        do {
            take(try await reader.tables())
        } catch let error as DatabaseError {
            // Some may read what they know the name of without being let to see what there is.
            guard case .refused = error else { throw error }
            take([])
            choice = .query
            notice = [notice, "DogTags couldn’t list what’s there, but a query can still be read. \(DatabaseNames.words(for: error))"].compactMap(\.self).joined(separator: " ")
        }
        step = .contents
        ask(for: choice == .table ? .search : .query)
    }

    /// Whether the database answered, and only what was asked for can't be had.
    private static func isAboutContent(_ error: any Error) -> Bool {
        // The file can't be read as it is, whatever's asked for.
        if error as? DatabaseError == .changesBesideFile { return false }
        return switch error {
        case DatabaseError.refused, DatabaseError.notASelect, DatabaseError.unsupported, DatabaseError.tooLarge, is Trouble: true
        default: false
        }
    }

    /// Goes back to how it's connected to.
    func goBack() {
        stopPreview()
        cancelWork()
        problem = nil
        notice = nil
        step = .connection
        reader?.close()
        reader = nil
        ask(for: .host)
    }

    // MARK: What to read

    enum Choice: Hashable { case table, query }

    /// A table or a view, as it's listed.
    struct Item: Identifiable, Hashable {
        let id: Int
        let table: DatabaseTable
        let name: String
        let schema: String
    }

    /// The most that are listed. Nobody goes through more.
    static let mostTables = 20_000
    /// How many rows show what's in one.
    static let previewRows = 20

    /// What's read now, by the link this began from, or was chosen before going back to how it's reached.
    @ObservationIgnored private var known: DatabaseContent?
    /// The connection that's open.
    @ObservationIgnored private var used: KeptConnection?
    /// Something to know about the connection, that nothing has to be done about.
    private(set) var notice: String?

    var choice = Choice.table {
        didSet {
            guard choice != oldValue else { return }
            problem = nil
            stopPreview()
            preview = .nothing
            if choice == .table, let selected { look(at: .table(selected.table)) }
        }
    }
    @ObservationIgnored private var items: [Item] = []
    private(set) var shownItems: [Item] = []
    private(set) var tableCount = 0
    private(set) var selected: Item?
    var search = "" { didSet { if search != oldValue { filter() } } }
    var query = "" { didSet { if query != oldValue, case .shown = preview { preview = .outOfDate } } }
    var staysLinked = true

    private func take(_ tables: [DatabaseTable]) {
        let usual = Set(["", "public", "dbo"])
        items = tables.prefix(Self.mostTables).enumerated().map { index, table in
            let schema = table.schema ?? "", name = DatabaseNames.shown(table.name)
            return Item(id: index, table: table, name: name.allSatisfy(\.isWhitespace) ? "No Name" : name, schema: usual.contains(schema.lowercased()) ? "" : DatabaseNames.shown(schema))
        }
        tableCount = tables.count
        search = ""
        filter()
        selected = nil
        preview = .nothing
        // What the badge reads now, or what it's called when only that is known.
        var wanted: Item?
        if case let .table(table)? = known { wanted = items.first { $0.table.name == table.name && $0.table.schema == table.schema } }
        if wanted == nil, case let .refreshing(source, _) = purpose, let place = used?.place { wanted = items.first { DatabaseNames.name(of: .table($0.table), in: place) == source.fileName } }
        if let wanted { select(wanted) }
    }

    private func filter() {
        let words = search.split(whereSeparator: \.isWhitespace)
        shownItems = words.isEmpty ? items : items.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) || item.schema.localizedStandardContains($0) } }
    }

    /// Chooses a table, and shows its first rows once the choice has settled: going down a list with the arrow keys doesn't read every one.
    func select(_ item: Item?) {
        guard item != selected else { return }
        selected = item
        problem = nil
        guard let item else {
            stopPreview()
            preview = .nothing
            return
        }
        look(at: .table(item.table), after: 0.25)
    }

    /// What's chosen, if anything is.
    var content: DatabaseContent? {
        switch choice {
        case .table: selected.map { .table($0.table) }
        case .query: query.contains { !$0.isWhitespace } ? .query(query) : nil
        }
    }

    // MARK: The first rows

    enum Preview {
        case nothing
        case reading
        case shown(DatabasePreview)
        /// The query has been changed since.
        case outOfDate
        case failed(String)
    }

    private(set) var preview = Preview.nothing
    @ObservationIgnored private var previewing: Task<Void, Never>?

    /// Shows what the query gives.
    func previewQuery() {
        guard choice == .query, working == nil, let content else { return }
        look(at: content)
    }

    private func stopPreview() {
        previewing?.cancel()
        previewing = nil
    }

    private func look(at content: DatabaseContent, after delay: Double = 0) {
        stopPreview()
        guard let reader, let kind = used?.place.kind else { return }
        preview = .reading
        previewing = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            let result: Preview
            do {
                try Self.check(content, for: kind)
                let rows = try await reader.rows(of: content, mostRows: Self.previewRows, within: 60)
                result = .shown(DatabasePreview(rows))
            } catch {
                result = .failed(DatabaseNames.words(for: error))
            }
            guard !Task.isCancelled, let self else { return }
            self.preview = result
            self.previewing = nil
            if case let .failed(words) = result { DirectPrinting.announce(words) }
        }
    }

    /// Refuses a query that does more than read, before it goes anywhere. Whoever sends it checks it again.
    private static func check(_ content: DatabaseContent, for kind: DatabaseKind) throws {
        if case let .query(text) = content { _ = try DatabaseQueryCheck.check(text, for: kind) }
    }

    /// Waits until the first rows are there.
    func settle() async {
        await task?.value
        await previewing?.value
    }

    // MARK: Reading

    var canRead: Bool { working == nil && step == .contents && content != nil }

    /// Reads everything that's chosen, and is done with it.
    func read() {
        guard canRead, let content, let reader else { return }
        stopPreview()
        if case .reading = preview { preview = .nothing }
        begin("Reading…") { [weak self] in
            if let kind = self?.used?.place.kind { try Self.check(content, for: kind) }
            try await self?.read(content, through: reader)
        }
    }

    private func read(_ content: DatabaseContent, through reader: DatabaseReader) async throws {
        guard let used else { return }
        let name = DatabaseNames.name(of: content, in: used.place)
        working = "Reading “\(name)”…"
        let rows = try await reader.rows(of: content)
        try Task.checkCancellation()
        guard let columns = rows.table.rows.first, !columns.isEmpty else { throw Trouble.noColumns(name) }
        // A link is asked about by whoever refreshes it: an empty one doesn't take anybody along.
        guard rows.table.rows.count > 1 || isRefreshing else { throw Trouble.empty(name) }
        finish(DatabaseAnswer(connection: used.id, content: content, kind: used.place.kind, name: name, rows: rows, staysLinked: staysLinked || isRefreshing))
    }

    enum Trouble: Error, LocalizedError, Equatable {
        case empty(String)
        case noColumns(String)

        var errorDescription: String? {
            switch self {
            case let .empty(name): "There’s nobody in “\(name)”: it has no rows."
            case let .noColumns(name): "Nothing in “\(name)” can be brought in: its columns hold pictures or other data that isn’t text."
            }
        }
    }

    // MARK: Working

    private func begin(_ words: String, _ work: @escaping () async throws -> Void) {
        problem = nil
        working = words
        task = Task { [weak self] in
            var failure: (any Error)?
            do { try await work() } catch { failure = error }
            // Canceled, somebody has gone on to something else.
            guard !Task.isCancelled, let self, !self.isStopped else { return }
            self.working = nil
            self.task = nil
            guard let failure, !(failure is CancellationError) else { return }
            if self.step == .connection {
                self.reader?.close()
                self.reader = nil
            }
            let isBesideFile = failure as? DatabaseError == .changesBesideFile
            if isBesideFile, self.step == .contents {
                // Another app has begun to change it since. What to do about that is where the file is chosen.
                self.known = self.content
                self.goBack()
            }
            self.show(DatabaseNames.words(for: failure, at: self.place), at: self.step == .connection ? Self.place(for: failure) : nil)
            if isBesideFile, case let .file(file)? = self.place { self.asksForFolder = !file.isByFolder }
        }
    }

    /// Where to put right what went wrong.
    private static func place(for error: any Error) -> Place? {
        switch error {
        case is DatabasePasswordProblem, DatabaseError.signInRefused: .password
        case DatabaseError.cantReach, DatabaseError.timedOut: .host
        case DatabaseError.noSuchDatabase: .database
        default: nil
        }
    }

    private func show(_ words: String, at place: Place? = nil) {
        problem = words
        if let place { ask(for: place) }
        // The keyboard stays where it is, or goes to a field: nothing else would say it.
        DirectPrinting.announce(words)
    }

    private func ask(for place: Place) { focus = (place, (focus?.turn ?? 0) + 1) }

    /// Stops what's going on, at once. False when nothing is.
    @discardableResult
    func cancelWork() -> Bool {
        guard working != nil else { return false }
        task?.cancel()
        task = nil
        working = nil
        if step == .connection {
            reader?.close()
            reader = nil
        }
        return true
    }

    /// The sheet has gone, or the window under it.
    func stop() {
        isStopped = true
        stopPreview()
        task?.cancel()
        reader?.close()
        reader = nil
        password = ""
    }
}

/// The first rows of a table or a query, ready to show: no more columns than anybody looks at, and no more of a value than there's room for.
struct DatabasePreview {
    static let mostColumns = 40

    let columns: [String]
    let rows: [[String]]
    /// How many columns there are besides these.
    let moreColumns: Int
    let skippedColumns: [String]

    init(_ found: DatabaseRows) {
        let heading = found.table.rows.first ?? []
        columns = heading.prefix(Self.mostColumns).map { DatabaseNames.shown($0.text) }
        rows = found.table.rows.dropFirst().prefix(DatabaseSheetModel.previewRows).map { row in row.prefix(Self.mostColumns).map { DatabaseNames.shown($0.text) } }
        moreColumns = max(heading.count - Self.mostColumns, 0)
        skippedColumns = found.skippedColumns
    }

    /// What there is to know about them.
    var note: String {
        var sentences: [String] = []
        if rows.isEmpty { sentences.append("It has no rows.") }
        if moreColumns > 0 { sentences.append("There \(moreColumns == 1 ? "is 1 more column" : "are \(moreColumns.formatted()) more columns").") }
        if let left = DatabaseNames.note(leftOut: skippedColumns) { sentences.append(left) }
        return sentences.joined(separator: " ")
    }
}
