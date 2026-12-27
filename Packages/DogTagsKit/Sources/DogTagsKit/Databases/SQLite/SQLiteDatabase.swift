import Foundation

/// Reading from SQLite files, with the SQLite that's part of macOS.
enum SQLiteDatabase {
    static func open(_ file: URL) async throws -> any DatabaseSession { try await SQLiteSession.open(file) }
}

/// A SQLite file somebody chose. Every question opens it anew, so it's always read as it is by then, and nothing is kept open in between.
///
/// SQLite works while it's called, and may for long, so each question has a thread of its own.
final class SQLiteSession: DatabaseSession, @unchecked Sendable {
    private let file: URL
    /// For how many seconds a question may go on.
    private let patience: Double
    /// Where times are told that the file has as moments, not as what the clock said.
    private let timeZone: TimeZone
    private let lock = NSLock()
    private var isClosed = false
    private var running: [ObjectIdentifier: SQLiteStop] = [:]

    /// Makes sure it's one that can be read. `patience` and `timeZone` are for tests.
    static func open(_ file: URL, patience: Double = 300, timeZone: TimeZone = .current) async throws -> SQLiteSession {
        let session = SQLiteSession(file, patience: patience, timeZone: timeZone)
        try await session.reading { _ in }
        return session
    }

    private init(_ file: URL, patience: Double, timeZone: TimeZone) {
        self.file = file
        self.patience = patience
        self.timeZone = timeZone
    }

    func tables() async throws -> [DatabaseTable] {
        // "Shadow" tables are where SQLite keeps the insides of its search tables.
        try await reading { database in
            let list = try database.rows(of: "SELECT name, type FROM pragma_table_list WHERE schema = 'main' AND type <> 'shadow' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY name COLLATE NOCASE, name")
            return list.compactMap { row in
                guard case let .text(name) = row[0], case let .text(type) = row[1] else { return nil }
                return DatabaseTable(name: name, isView: type == "view")
            }
        }
    }

    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows {
        let query = switch content {
        case let .table(table): "SELECT * FROM \(table.name.quoted(with: "\""))"
        case let .query(query): try DatabaseQueryCheck.check(query, for: .sqlite)
        }
        guard !query.utf8.contains(0) else { throw DatabaseError.refused("There’s no such table.") }
        return try await reading { [timeZone] database in
            var gathered = try database.gather(query, mostRows: mostRows)
            return try gathered.rows(isCoreData: try database.isCoreData, timeZone: timeZone, mostRows: mostRows)
        }
    }

    func close() async {
        let running = lock.withLock {
            isClosed = true
            return Array(self.running.values)
        }
        for stop in running { stop.pull() }
    }

    /// Opens the file, does something with it, and makes sure that nobody changed it meanwhile.
    private func reading<Answer: Sendable>(_ work: @escaping @Sendable (SQLiteHandle) throws -> Answer) async throws -> Answer {
        let stop = SQLiteStop(patience: patience), outcome = DatabaseOutcome<Answer>(), id = ObjectIdentifier(stop)
        try lock.withLock {
            guard !isClosed else { throw DatabaseError.lost }
            running[id] = stop
        }
        // SQLite looks whether it's to stop in between the steps of a query. One step can take hours, and then nobody waits for it any more.
        let alarm = Task { [patience] in
            try await Task.sleep(for: .seconds(patience + 1))
            outcome.finish(.failure(SQLiteStop.late))
        }
        defer {
            alarm.cancel()
            lock.withLock { running[id] = nil }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                outcome.wait(continuation)
                let thread = Thread { [file] in
                    outcome.finish(Result {
                        let file = try SQLiteFile(file), database = try SQLiteHandle(file, stop: stop), answer = try work(database)
                        try file.checkUnchanged()
                        return answer
                    })
                }
                // Queries go as deep as their parentheses.
                thread.stackSize = 8 << 20
                thread.name = "DogTags.sqlite"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: {
            // The disk may take its time. Nobody has to wait for it, nor hear that it was stopped.
            outcome.finish(.failure(CancellationError()))
            stop.pull()
        }
    }
}

/// Tells SQLite to stop, from any thread, or when it has taken too long.
final class SQLiteStop: @unchecked Sendable {
    private let end: Double
    private let lock = NSLock()
    private var isPulled = false

    static let late = DatabaseError.unsupported("Reading the file took too long. Choose another table, or a query that picks out fewer rows.")

    init(patience: Double) { end = ProcessInfo.processInfo.systemUptime + patience }

    func pull() { lock.withLock { isPulled = true } }

    /// Why it should, if it should.
    var problem: DatabaseError? {
        if lock.withLock({ isPulled }) { return .lost }
        return ProcessInfo.processInfo.systemUptime > end ? Self.late : nil
    }
}
