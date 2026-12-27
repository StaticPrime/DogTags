import Foundation
import os

/// How long things may take once a server has been signed in to.
struct MySQLPatience: Sendable {
    /// With nothing heard at all, while a query runs.
    var silence: Duration = .seconds(300)
    /// For a server to stop when it's asked to, before the connection's ended instead.
    var stopping: Double = 10
    /// For what's running to stop when the session is closed.
    var closing: Double = 2
}

/// Which server a connection reached, and the number that server knows it by.
struct MySQLIdentity: Hashable, Sendable {
    var version: String
    var server: String
    /// Whether that's the number its greeting gave. Something in between may number connections its own way, and stopping a query by that number
    /// could stop somebody else's.
    var isNumberSure: Bool

    /// Nil when the server won't say, as what only passes for one may not.
    static func ask(_ line: MySQLLine) async throws -> MySQLIdentity? {
        let row: [String]?
        do {
            row = try await line.rows("SELECT VERSION(), CONNECTION_ID(), @@hostname, @@port, @@server_id", atMost: 1).first?.map { $0 ?? "" }
        } catch let refusal as MySQLRefusal where !refusal.isEnding { return nil }
        guard let row, row.count == 5 else { return nil }
        return MySQLIdentity(version: row[0], server: row[2...].joined(separator: " "), isNumberSure: row[1] == String(line.stream.greeting.connection))
    }
}

/// Stops what a server is doing for one question. `KILL QUERY` goes over a second connection, and again until the answer has ended: one that
/// comes before the query has begun does nothing. Where that can't be done for certain, the connection is ended instead.
final class MySQLStop: Sendable {
    private struct State: Sendable {
        var isAsked = false, isOver = false
        /// The `KILL QUERY` that's on its way, until it's answered.
        var killing: MySQLOnce<Void>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let line: MySQLLine
    private let identity: MySQLIdentity?
    private let patience: Double
    private let connect: @Sendable (MySQLHangUp) async throws -> MySQLLine

    /// `connect` signs in to the same server once more.
    init(_ line: MySQLLine, identity: MySQLIdentity?, patience: Double, connect: @escaping @Sendable (MySQLHangUp) async throws -> MySQLLine) {
        self.line = line
        self.identity = identity
        self.patience = patience
        self.connect = connect
    }

    var isAsked: Bool { state.withLock { $0.isAsked } }

    /// Asks for it to stop, and doesn't wait.
    func ask() {
        let isFirst = state.withLock { state in
            defer { state.isAsked = true }
            return !state.isAsked && !state.isOver
        }
        guard isFirst else { return }
        Task { [self] in
            try? await MySQLHangUp.within(patience) { try await kill($0) }
            // It never stopped, or couldn't be asked to.
            if !state.withLock({ $0.isOver }) { line.close() }
        }
    }

    private func kill(_ hangUp: MySQLHangUp) async throws {
        guard let identity, identity.isNumberSure else { return }
        let side = try await connect(hangUp)
        defer { side.close() }
        // A name can lead to several servers, where the number is somebody else's. One transaction stays on one server.
        try await side.run("START TRANSACTION")
        guard try await MySQLIdentity.ask(side) == identity else { return }
        while let killing = begin() {
            do {
                try await side.run("KILL QUERY \(line.stream.greeting.connection)")
                killing.give(())
            } catch {
                // It may still get there, and would stop whatever came next.
                line.close()
                killing.give(())
                throw error
            }
            for _ in 0..<10 where !state.withLock({ $0.isOver }) { try await Task.sleep(for: .milliseconds(30)) }
        }
        try await side.leave()
    }

    private func begin() -> MySQLOnce<Void>? {
        state.withLock { state in
            guard !state.isOver else { return nil }
            let killing = MySQLOnce<Void>()
            state.killing = killing
            return killing
        }
    }

    /// Says the answer has ended. It waits for a `KILL QUERY` that's on its way, which would stop the next query otherwise.
    func end() async {
        let killing = state.withLock { state in
            state.isOver = true
            return state.killing
        }
        await killing?.value()
    }
}
