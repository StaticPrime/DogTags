import Foundation
import Security

/// Somebody signed in to a PostgreSQL server, to read from it.
///
/// Everything read is read in a transaction that's marked as read-only, so the server itself refuses any change, and that's undone at its end. The
/// marks are on the transaction rather than on the connection, since some servers share their connections among many: what's set on one would stay
/// for whoever has it next.
///
/// One thing is asked at a time; others wait their turn. Canceling one asks the server to stop, on a connection of its own as PostgreSQL has it, and
/// hangs up on a server that doesn't. The next thing that's asked connects again.
actor PostgresSession: DatabaseSession {
    private let address: DatabaseAddress
    private let password: String
    private let timeout: Double
    private let anchors: [SecCertificate]?
    /// How long a server may say nothing at all while it's working on something.
    private let patience: Double

    private var stream: PostgresStream?
    private var inbox = PostgresInbox()
    /// What the server asks for before it stops something on this connection.
    private var key: PostgresKey?
    /// The server's version, 16 of "16.4"; 0 when it doesn't say.
    private var version = 0
    /// How many times it still has to say that it's done.
    private var owed = 0
    private var isClosed = false

    private var isBusy = false
    private var line: [(id: Int, turn: CheckedContinuation<Void, any Error>)] = []
    private var lastID = 0
    private var brake: PostgresBrake?

    /// Signs in. `anchors` are the certificates to trust instead of this Mac's own, and `patience` is for tests as well.
    static func open(_ address: DatabaseAddress, password: String, timeout: Double, anchors: [SecCertificate]? = nil, patience: Double = 300) async throws -> PostgresSession {
        let session = PostgresSession(address, password: password, timeout: timeout, anchors: anchors, patience: patience)
        try await session.connect()
        return session
    }

    private init(_ address: DatabaseAddress, password: String, timeout: Double, anchors: [SecCertificate]?, patience: Double) {
        self.address = address
        self.password = password
        self.timeout = timeout
        self.anchors = anchors
        self.patience = patience
    }

    // MARK: Signing in

    private func connect() async throws {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        do {
            try await connect(marked: true, until: end)
        } catch PostgresSignInProblem.unknownSetting {
            // Programs that share out a server's connections don't take every setting. The transactions are read-only even so.
            try await connect(marked: false, until: end)
        }
    }

    private func connect(marked: Bool, until end: Double) async throws {
        guard !address.user.utf8.contains(0), !address.database.utf8.contains(0) else { throw DatabaseError.signInRefused("") }
        let stream = try await PostgresStream.open(host: address.host, port: address.port, security: address.security, timeout: end - ProcessInfo.processInfo.systemUptime, anchors: anchors)
        let watch = PostgresWatch(stream, seconds: end - ProcessInfo.processInfo.systemUptime)
        defer { watch.end() }
        self.stream = stream
        inbox = PostgresInbox()
        (key, version, owed) = (nil, 0, 1)
        do {
            try await withTaskCancellationHandler { try await signIn(on: stream, marked: marked) } onCancel: { stream.close() }
            // Closed meanwhile.
            guard !isClosed else { throw DatabaseError.lost }
        } catch {
            stream.close()
            self.stream = nil
            try Task.checkCancellation()
            if watch.isLate { throw DatabaseError.timedOut }
            throw error is PostgresGarble ? PostgresProblem.otherServer : error
        }
    }

    private func signIn(on stream: PostgresStream, marked: Bool) async throws {
        let user = address.user.trimmed, database = address.database.trimmed
        var settings = [("user", user), ("application_name", "DogTags"), ("client_encoding", "UTF8"), ("DateStyle", "ISO"), ("standard_conforming_strings", "on")]
        // Left out, it's the one called like the user.
        if !database.isEmpty { settings.append(("database", database)) }
        if marked { settings.append(("default_transaction_read_only", "on")) }
        stream.send(PostgresRequest.start(settings))
        var signIn = PostgresSignIn(user: user, password: password, isEncrypted: stream.isEncrypted, certificate: stream.certificate), isIn = false
        while true {
            switch try await message() {
            case let .signIn(request):
                if let answer = try signIn.answer(to: request) { stream.send(answer) }
                if request == .done { isIn = true }
            case let .key(key): self.key = key
            case let .setting(name, value): if name == "server_version" { version = Int(value.prefix { $0.isASCII && $0.isNumber }) ?? 0 }
            case let .refusal(notice):
                if marked, notice.code == "08P01" || notice.code == "42704" || notice.message.contains("startup parameter") { throw PostgresSignInProblem.unknownSetting }
                throw PostgresProblem.signingIn(notice, database: database.isEmpty ? user : database)
            case .ready:
                guard isIn else { throw PostgresGarble() }
                return
            case .other: break
            case .columns, .noColumns, .blanks, .row, .finished, .wantsData: throw PostgresGarble()
            }
        }
    }

    // MARK: DatabaseSession

    func tables() async throws -> [DatabaseTable] {
        // Tables that others are parts of are listed, and their parts aren't. What an extension brought along isn't anybody's.
        let parts = version >= 10 || version == 0 ? "AND NOT c.relispartition" : ""
        let rows = try await reading { session in
            try await session.answer(to: """
                SELECT n.nspname, c.relname, c.relkind IN ('v', 'm') FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f') \(parts) AND n.nspname <> 'information_schema' AND n.nspname !~ '^pg_'
                AND pg_catalog.has_schema_privilege(n.oid, 'USAGE') AND pg_catalog.has_any_column_privilege(c.oid, 'SELECT')
                AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend d WHERE d.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND d.objid = c.oid AND d.deptype = 'e')
                ORDER BY 1, 2
                """)
        }
        return try rows.map { row in
            guard row.count == 3, let schema = row[0], let name = row[1] else { throw DatabaseError.lost }
            return DatabaseTable(schema: schema, name: name, isView: row[2] == "t")
        }
    }

    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows {
        let typed: String? = if case let .query(query) = content { try DatabaseQueryCheck.check(query, for: .postgreSQL) } else { nil }
        return try await reading { session in
            let query = if case let .table(table) = content { try await session.query(for: table) } else { typed ?? "" }
            let columns = try await session.columns(of: query)
            return try await session.rows(of: query, columns: columns, mostRows: mostRows)
        }
    }

    func close() async {
        isClosed = true
        guard let stream else { return }
        self.stream = nil
        guard isBusy else { return stream.close(saying: PostgresRequest.goodbye) }
        brake?.pull()
        stream.close()
    }

    // MARK: Taking turns

    /// Does something in a transaction of its own that can't change anything.
    private func reading<Answer: Sendable>(_ work: (isolated PostgresSession) async throws -> Answer) async throws -> Answer {
        try await takeTurn()
        defer { endTurn() }
        try Task.checkCancellation()
        guard !isClosed else { throw DatabaseError.lost }
        if stream == nil { try await connect() }
        guard let stream else { throw DatabaseError.lost }
        let brake = PostgresBrake(stream, key: key) { [address, anchors] in
            try await PostgresStream.open(host: address.host, port: address.port, security: address.security, timeout: 10, anchors: anchors)
        }
        // It would go on with what nobody waits for any more if it weren't asked to stop.
        let watch = PostgresWatch(stream, seconds: patience, ofSilence: true) { brake.pull() }
        self.brake = brake
        defer {
            self.brake = nil
            watch.end()
        }
        var result: Result<Answer, any Error>
        do {
            result = .success(try await withTaskCancellationHandler {
                // What was undone last time is heard of now.
                try await untilDone()
                try await run("BEGIN READ ONLY; SET LOCAL standard_conforming_strings = on; SET LOCAL DateStyle = 'ISO'; SET LOCAL IntervalStyle = 'postgres'; SET LOCAL extra_float_digits = 1")
                let answer = try await work(self)
                try Task.checkCancellation()
                return answer
            } onCancel: {
                brake.pull()
            })
        } catch {
            result = .failure(error)
            if error as? DatabaseError == .lost || error is PostgresGarble {
                drop(stream)
            } else if owed > 0, self.stream === stream {
                // Stopped in the middle: the server is told, and what it had already sent is passed over.
                brake.pull()
                do { try await untilDone() } catch { drop(stream) }
            }
        }
        // A request to stop that's still on its way would stop whatever comes next.
        await brake.settle()
        if brake.hasHungUp { drop(stream) }
        if self.stream === stream { ask(PostgresRequest.run("ROLLBACK")) }
        if case let .failure(error) = result {
            if Task.isCancelled { throw CancellationError() }
            if watch.isLate { throw DatabaseError.timedOut }
            throw error is PostgresGarble ? DatabaseError.lost : error
        }
        return try result.get()
    }

    private func drop(_ stream: PostgresStream) {
        stream.close()
        if self.stream === stream { self.stream = nil }
    }

    private func takeTurn() async throws {
        guard isBusy else { return isBusy = true }
        lastID += 1
        let id = lastID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { turn in
                line.append((id, turn))
                if Task.isCancelled { leave(id) }
            }
        } onCancel: {
            Task { await leave(id) }
        }
    }

    private func leave(_ id: Int) {
        guard let place = line.firstIndex(where: { $0.id == id }) else { return }
        line.remove(at: place).turn.resume(throwing: CancellationError())
    }

    private func endTurn() {
        guard !line.isEmpty else { return isBusy = false }
        line.removeFirst().turn.resume()
    }

    // MARK: Asking

    private func ask(_ request: [UInt8]) {
        owed += 1
        stream?.send(request)
    }

    private func message() async throws -> PostgresMessage {
        while true {
            if let message = try inbox.next() {
                if case .ready = message { owed -= 1 }
                return message
            }
            guard let stream else { throw DatabaseError.lost }
            inbox.add(try await stream.receive())
        }
    }

    /// Passes over everything until the server is done with all it was asked.
    private func untilDone() async throws {
        while owed > 0 { _ = try await message() }
    }

    /// Reads what comes back, up to when the server is done with it. Throws what it refused. `areRows`: they're those of the query itself.
    private func heard(areRows: Bool = false, _ take: (PostgresMessage) throws -> Void) async throws {
        var refusal: PostgresNotice?
        while true {
            let message = try await message()
            switch message {
            case .ready:
                if let refusal { throw PostgresProblem.reading(refusal, hasStarted: areRows) }
                return
            case let .refusal(notice):
                // It hangs up after one of these.
                if notice.isFatal { throw DatabaseError.lost }
                refusal = refusal ?? notice
            case .wantsData: stream?.send(PostgresRequest.noCopy)
            case .signIn: throw PostgresGarble()
            default: try take(message)
            }
        }
    }

    private func run(_ statements: String) async throws {
        ask(PostgresRequest.run(statements))
        try await heard { _ in }
    }

    /// The rows of one of DogTags' own questions.
    private func answer(to question: String) async throws -> [[String?]] {
        ask(PostgresRequest.run(question))
        var rows: [[String?]] = [], size = 0
        try await heard { message in
            guard case var .row(row) = message else { return }
            size += row.rest.count
            guard rows.count < TableLimits.rows, size <= TableLimits.text else { throw DatabaseError.tooLarge }
            rows.append(try (0..<row.count()).map { _ in try row.cell().map { String(decoding: $0, as: UTF8.self) } })
        }
        return rows
    }

    // MARK: Reading rows

    /// All the columns of a table that this person may read.
    private func query(for table: DatabaseTable) async throws -> String {
        guard !table.name.utf8.contains(0), !(table.schema ?? "").utf8.contains(0) else { throw DatabaseError.refused("") }
        let name = [table.schema, table.name].compactMap { $0?.quoted(with: "\"") }.joined(separator: ".")
        let columns = try await answer(to: """
            SELECT a.attname FROM pg_catalog.pg_attribute a WHERE a.attrelid = \(name.quoted(with: "'"))::pg_catalog.regclass AND a.attnum > 0 AND NOT a.attisdropped
            AND pg_catalog.has_column_privilege(a.attrelid, a.attnum, 'SELECT') ORDER BY a.attnum
            """)
        // Asked for them all when there's none, the server says why.
        let list = columns.compactMap { $0.first??.quoted(with: "\"") }.joined(separator: ", ")
        return "SELECT \(list.isEmpty ? "*" : list) FROM \(name)"
    }

    private struct Column {
        var name: String
        var value: PostgresValue
    }

    /// What columns a query gives, without running it.
    private func columns(of query: String) async throws -> [Column] {
        ask(PostgresRequest.describe(query))
        var columns: [PostgresColumn]?, blanks = 0
        try await heard { message in
            if case let .columns(given) = message { columns = given }
            if case let .blanks(count) = message { blanks = count }
        }
        guard blanks == 0 else { throw DatabaseError.unsupported("The query leaves a value open, as $1. Write the value there instead.") }
        // Whatever it is, it has no rows.
        guard let columns else { throw DatabaseError.notASelect }
        var described: [UInt32: PostgresValue.Description] = [:], unknown = Set(columns.map(\.type).filter { PostgresValue.known($0) == nil })
        // Lists of others, and those made of others, need another look.
        for _ in 0..<8 where !unknown.isEmpty {
            let rows = try await answer(to: """
                SELECT t.oid, t.typtype, t.typname, CASE WHEN t.typcategory = 'A' THEN t.typelem ELSE 0 END, t.typbasetype FROM pg_catalog.pg_type t
                WHERE t.oid IN (\(unknown.sorted().map(String.init).joined(separator: ", ")))
                """)
            for row in rows {
                guard row.count == 5, let type = row[0].flatMap(UInt32.init) else { throw DatabaseError.lost }
                described[type] = PostgresValue.Description(kind: row[1] ?? "", name: row[2] ?? "", item: row[3].flatMap(UInt32.init) ?? 0, base: row[4].flatMap(UInt32.init) ?? 0)
            }
            unknown = Set(described.values.flatMap { [$0.item, $0.base] }.filter { $0 != 0 && PostgresValue.known($0) == nil && described[$0] == nil })
        }
        return columns.map { Column(name: $0.name, value: PostgresValue.value(of: $0.type, modifier: $0.modifier, described: described) ?? .text) }
    }

    private func rows(of query: String, columns: [Column], mostRows: Int?) async throws -> DatabaseRows {
        var builder = try DatabaseTableBuilder(columns: columns.map { ($0.name, $0.value != .data) }, mostRows: mostRows)
        let places = columns.indices.filter { columns[$0].value != .data }
        guard !places.isEmpty else { return builder.rows }
        // One more than an import takes, to know when there are too many.
        let isPart = mostRows.map { $0 < TableLimits.rows - 1 } ?? false, most = isPart ? max(mostRows ?? 0, 1) : TableLimits.rows
        var sent = query
        if isPart || places.count < columns.count {
            // Pictures aren't asked for at all: they'd only be sent to be thrown away. And a server that knows how few rows are wanted finds them
            // a faster way than it would find them all. They keep the order the query gives them.
            sent = """
                SELECT \(places.map { "c\($0)" }.joined(separator: ", ")) FROM (\(query)) AS q (\(columns.indices.map { "c\($0)" }.joined(separator: ", ")))
                """
            if isPart { sent += " LIMIT \(most)" }
        }
        // The request to stop may have come and gone while the server was asked about the columns. It would run the query all the same.
        try Task.checkCancellation()
        ask(PostgresRequest.rows(of: sent, mostRows: most))
        var cells = [TableCell](repeating: .empty, count: columns.count), taken = 0
        try await heard(areRows: true) { message in
            switch message {
            case var .row(row):
                // A server that sends more than it was asked for may never stop.
                taken += 1
                guard taken <= most, try row.count() == places.count else { throw PostgresGarble() }
                for place in places { cells[place] = columns[place].value.cell(try row.cell()) }
                try builder.add(cells)
            // Somebody changed the table in between.
            case let .columns(now): guard now.count == places.count else { throw DatabaseError.lost }
            default: break
            }
        }
        return builder.rows
    }
}

private enum PostgresSignInProblem: Error {
    case unknownSetting
}

/// Hangs up on a server that takes too long, so nobody waits for it forever.
private final class PostgresWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var late = false
    private var task: Task<Void, Never>?

    /// `ofSilence`: a server may take as long as it likes, as long as it says something now and then. What counts is the silence from here on: it had
    /// nothing to say while it wasn't asked anything. `first` is done before hanging up.
    init(_ stream: PostgresStream, seconds: Double, ofSilence: Bool = false, first: @escaping @Sendable () -> Void = {}) {
        let start = ProcessInfo.processInfo.systemUptime
        task = Task.detached { [weak self, weak stream] in
            while true {
                guard let silence = stream?.silence else { return }
                let passed = ProcessInfo.processInfo.systemUptime - start, rest = seconds - (ofSilence ? min(silence, passed) : passed)
                guard rest > 0 else { break }
                guard (try? await Task.sleep(for: .seconds(rest))) != nil else { return }
            }
            self?.lock.withLock { self?.late = true }
            first()
            stream?.close()
        }
    }

    /// Whether it has hung up.
    var isLate: Bool { lock.withLock { late } }
    func end() { task?.cancel() }
}

/// Stops what a server is doing for a connection, by asking it to on another one. A server that can't be asked, or goes on regardless, is hung up on.
private final class PostgresBrake: @unchecked Sendable {
    /// How many seconds it has to stop.
    static let grace = 0.7

    private let stream: PostgresStream
    private let key: PostgresKey?
    private let reach: @Sendable () async throws -> PostgresStream
    private let lock = NSLock()
    private var isPulled = false, isTold = false, isOver = false, isCut = false
    private var waiting: CheckedContinuation<Void, Never>?

    init(_ stream: PostgresStream, key: PostgresKey?, reach: @escaping @Sendable () async throws -> PostgresStream) {
        self.stream = stream
        self.key = key
        self.reach = reach
    }

    var hasHungUp: Bool { lock.withLock { isCut } }

    func pull() {
        let isFirst = lock.withLock {
            defer { isPulled = true }
            return !isPulled && !isOver
        }
        guard isFirst else { return }
        guard let key else { return hangUp() }
        Task.detached { [self] in
            guard let other = try? await reach() else { return hangUp() }
            let watch = PostgresWatch(other, seconds: 10)
            defer { watch.end() }
            other.send(PostgresRequest.stop(key))
            // It hangs up once it has passed that on.
            while (try? await other.receive()) != nil {}
            other.close()
            told()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.grace) { self.hangUp() }
    }

    /// Waits until nothing that was asked for here can stop anything later.
    func settle() async {
        await withCheckedContinuation { done in
            let isSettled = lock.withLock {
                guard isPulled, !isTold, !isCut else {
                    isOver = true
                    return true
                }
                waiting = done
                return false
            }
            if isSettled { done.resume() }
        }
    }

    private func told() {
        let waiting = lock.withLock {
            isTold = true
            // Whoever waits has all that was sent already.
            if self.waiting != nil { isOver = true }
            defer { self.waiting = nil }
            return self.waiting
        }
        waiting?.resume()
    }

    private func hangUp() {
        let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
            guard !isOver else { return nil }
            isCut = true
            stream.close()
            defer { self.waiting = nil }
            return self.waiting
        }
        waiting?.resume()
    }
}
