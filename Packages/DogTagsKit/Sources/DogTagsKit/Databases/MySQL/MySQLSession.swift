import Foundation
import os

/// A MySQL or MariaDB server that's been signed in to. It's asked one thing at a time.
///
/// Each question runs in a task of its own. Somebody who cancels has their answer at once, while what the server is still sending is stopped
/// and read to its end, so the session can go on.
final class MySQLSession: DatabaseSession {
    private struct State: Sendable {
        var isClosed = false
        /// `fail` answers whoever's waiting for it, and says whether anybody still was.
        var running: (stop: MySQLStop, end: MySQLOnce<Void>, fail: @Sendable () -> Bool)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let turns = MySQLTurns()
    private let line: MySQLLine
    private let hasDatabase: Bool
    private let identity: MySQLIdentity?
    private let patience: MySQLPatience
    private let connect: @Sendable (MySQLHangUp) async throws -> MySQLLine

    init(_ line: MySQLLine, hasDatabase: Bool, identity: MySQLIdentity?, patience: MySQLPatience,
         connect: @escaping @Sendable (MySQLHangUp) async throws -> MySQLLine) {
        self.line = line
        self.hasDatabase = hasDatabase
        self.identity = identity
        self.patience = patience
        self.connect = connect
    }

    deinit { line.close() }

    // MARK: Asking

    private typealias Answer<Value: Sendable> = MySQLOnce<Result<Value, any Error>>

    /// Asks something when its turn comes. `question` gives the answer as soon as it has one, and returns once the server has said all it had to.
    /// An error it throws leaves the connection of no use.
    private func ask<Value: Sendable>(_ question: @escaping @Sendable (MySQLLine, MySQLStop, MySQLOnce<Result<Value, any Error>>) async throws -> Void) async throws -> Value {
        try await turns.take()
        let stop = MySQLStop(line, identity: identity, patience: patience.stopping, connect: connect), end = MySQLOnce<Void>()
        let answer = Answer<Value>(), line = line, silence = patience.silence
        let isOpen = state.withLock { state in
            if !state.isClosed { state.running = (stop, end, { answer.give(.failure(DatabaseError.lost)) }) }
            return !state.isClosed
        }
        guard isOpen else {
            turns.giveBack()
            throw DatabaseError.lost
        }
        let watch = Task {
            while true {
                try await Task.sleep(for: min(silence / 4, .seconds(1)))
                guard line.silence > silence else { continue }
                answer.give(.failure(DatabaseError.timedOut))
                return stop.ask()
            }
        }
        Task { [self] in
            do {
                try await question(line, stop, answer)
            } catch {
                line.close()
                state.withLock { $0.isClosed = true }
                answer.give(.failure((error as? MySQLRefusal)?.queryError ?? (error as? DatabaseError) ?? DatabaseError.lost))
            }
            // It was stopped before it had anything to say.
            answer.give(.failure(DatabaseError.lost))
            watch.cancel()
            await stop.end()
            state.withLock { $0.running = nil }
            turns.giveBack()
            end.give(())
        }
        return try await withTaskCancellationHandler {
            try await answer.value().get()
        } onCancel: {
            answer.give(.failure(CancellationError()))
            stop.ask()
        }
    }

    // MARK: What there is

    /// More tables than anybody looks through.
    private static let mostTables = 100_000

    func tables() async throws -> [DatabaseTable] {
        let `where` = " WHERE TABLE_SCHEMA NOT IN ('mysql', 'information_schema', 'performance_schema', 'sys')" + (hasDatabase ? " AND TABLE_SCHEMA = DATABASE()" : "")
        // The columns say what this person may do with each, however they came by it.
        let readable = "SELECT DISTINCT TABLE_SCHEMA, TABLE_NAME FROM information_schema.COLUMNS\(`where`) AND FIND_IN_SET('select', PRIVILEGES) > 0 LIMIT \(Self.mostTables)"
        let all = "SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE FROM information_schema.TABLES\(`where`) LIMIT \(Self.mostTables)"
        let hasDatabase = hasDatabase
        return try await ask { line, stop, answer in
            do {
                let names = Set(try await line.rows(readable, atMost: Self.mostTables))
                guard !stop.isAsked else { return }
                let tables = try await line.rows(all, atMost: Self.mostTables).compactMap { row -> DatabaseTable? in
                    guard row.count == 3, names.contains(Array(row[..<2])), let name = row[1], let type = row[2], type != "SEQUENCE" else { return nil }
                    return DatabaseTable(schema: hasDatabase ? nil : row[0], name: name, isView: type.contains("VIEW"))
                }
                answer.give(.success(tables.sorted {
                    let order = ($0.schema ?? "").localizedStandardCompare($1.schema ?? "")
                    return order == .orderedSame ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : order == .orderedAscending
                }))
            } catch let refusal as MySQLRefusal where !refusal.isEnding {
                answer.give(.failure(refusal.queryError))
            }
        }
    }

    // MARK: Rows

    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows {
        var content = content
        if case let .query(typed) = content { content = .query(try DatabaseQueryCheck.check(typed, for: .mySQL)) }
        return try await ask { [content] line, stop, answer in
            var reading = MySQLReading(line: line, stop: stop, mostRows: mostRows.map { max($0, 0) }) { answer.give($0) }
            try await reading.run(content)
        }
    }

    // MARK: Leaving

    func close() async {
        let (wasClosed, running) = state.withLock { state in
            defer { state.isClosed = true }
            return (state.isClosed, state.running)
        }
        if let running {
            // Before it's stopped: what has come so far isn't all there is. Once it's been answered, there's only the tidying up to wait for.
            if running.fail() { running.stop.ask() }
            let end = MySQLOnce<Void>()
            running.end.then { end.give(()) }
            let timer = Task { [patience] in
                try await Task.sleep(for: .seconds(patience.closing))
                end.give(())
            }
            await end.value()
            timer.cancel()
        }
        // A goodbye, when nothing's still on its way.
        if !wasClosed, state.withLock({ $0.running == nil }) {
            _ = try? await MySQLHangUp.within(1) { [line] hangUp in
                hangUp.set { line.close() }
                try await line.leave()
            }
        }
        line.close()
    }
}
