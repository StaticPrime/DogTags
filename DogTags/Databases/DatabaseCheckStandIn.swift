#if DEBUG
import DogTagsKit
import Foundation

/// A database that isn't there, for checks: it answers as a server would, or slowly, or not at all, or hangs up, and writes down what it was asked.
/// Everything in it is invented.
nonisolated final class StandInDatabase: Sendable {
    /// What it does to somebody who asks for something.
    enum Manner: Sendable, Equatable {
        case answers
        case takes(Double)
        case refuses(DatabaseError)
        /// Never answers, not even when it's told to stop.
        case hangs
        /// Refuses the first time, and answers after.
        case refusesOnce(DatabaseError)
    }

    struct Contents: Sendable {
        /// Nil lets anybody in.
        var password: String? = "s3cret"
        var opening = Manner.answers, listing = Manner.answers, reading = Manner.answers
        var tables: [DatabaseTable] = []
        /// By the table's name, or the query's text.
        var rows: [String: DatabaseRows] = [:]
    }

    struct Log: Sendable {
        var targets: [DatabaseDoor.Target] = []
        var passwords: [String] = []
        var asked: [DatabaseContent] = []
        /// How many rows were asked for each time; nil for all.
        var limits: [Int?] = []
        var open = 0, closed = 0
        /// The most that one connection was asked at a time.
        var mostAtOnce = 0
        var canceled = 0
    }

    private let state: Locked<(contents: Contents, log: Log)>

    init(_ contents: Contents = Contents()) { state = Locked((contents, Log())) }

    var log: Log { state.withLock { $0.log } }
    var contents: Contents { state.withLock { $0.contents } }
    func change(_ change: (inout Contents) -> Void) { state.withLock { change(&$0.contents) } }
    func forgetLog() { state.withLock { $0.log = Log(open: $0.log.open - $0.log.closed) } }
    /// How many connections are open now.
    var openCount: Int { state.withLock { $0.log.open - $0.log.closed } }

    /// Answers instead of every database, until `DatabaseDoor.standIn` is nil again.
    func standIn() { DatabaseDoor.standIn.withLock { $0 = { [self] target, password in try await open(target, password: password) } } }

    private func open(_ target: DatabaseDoor.Target, password: String) async throws -> any DatabaseSession {
        state.withLock {
            $0.log.targets.append(target)
            $0.log.passwords.append(password)
        }
        try await behave(\.opening)
        if case .server = target, let wanted = state.withLock({ $0.contents.password }), password != wanted { throw DatabaseError.signInRefused("password authentication failed for user") }
        state.withLock { $0.log.open += 1 }
        return Session(database: self)
    }

    private func behave(_ part: WritableKeyPath<Contents, Manner> & Sendable) async throws {
        switch state.withLock({ $0.contents[keyPath: part] }) {
        case .answers: break
        case let .takes(seconds):
            do { try await Task.sleep(for: .seconds(seconds)) } catch {
                state.withLock { $0.log.canceled += 1 }
                throw error
            }
        case let .refuses(error): throw error
        case .hangs: await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        case let .refusesOnce(error):
            state.withLock { $0.contents[keyPath: part] = .answers }
            throw error
        }
    }

    private final class Session: DatabaseSession {
        let database: StandInDatabase
        private let asked = Locked((now: 0, isClosed: false))

        init(database: StandInDatabase) { self.database = database }

        private func answer<Value>(_ work: () async throws -> Value) async throws -> Value {
            let (now, isClosed) = asked.withLock { asked in
                asked.now += 1
                return asked
            }
            database.state.withLock { $0.log.mostAtOnce = max($0.log.mostAtOnce, now) }
            defer { asked.withLock { $0.now -= 1 } }
            guard !isClosed else { throw DatabaseError.lost }
            return try await work()
        }

        func tables() async throws -> [DatabaseTable] {
            try await answer {
                try await database.behave(\.listing)
                return database.state.withLock { $0.contents.tables }
            }
        }

        func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows {
            try await answer {
                database.state.withLock {
                    $0.log.asked.append(content)
                    $0.log.limits.append(mostRows)
                }
                try await database.behave(\.reading)
                let name = switch content {
                case let .table(table): table.name
                case let .query(text): text
                }
                if case let .query(text) = content, !text.lowercased().hasPrefix("select") { throw DatabaseError.notASelect }
                guard var found = database.state.withLock({ $0.contents.rows[name] }) else { throw DatabaseError.refused("\(name) does not exist") }
                if let mostRows, found.table.rows.count > mostRows + 1 { found.table.rows = Array(found.table.rows.prefix(mostRows + 1)) }
                return found
            }
        }

        func close() async {
            let wasOpen = asked.withLock { asked in
                defer { asked.isClosed = true }
                return !asked.isClosed
            }
            if wasOpen { database.state.withLock { $0.log.closed += 1 } }
        }
    }
}

nonisolated extension DatabaseRows {
    /// Rows out of plain text, for checks: "Full Name,Level\nAna Silva,3".
    init(_ text: String, skipping: [String] = []) {
        self.init(table: DataTable(rows: text.split(separator: "\n").map { $0.split(separator: ",", omittingEmptySubsequences: false).map { TableCell(String($0)) } }), skippedColumns: skipping)
    }
}
#endif
