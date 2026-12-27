import DogTagsKit
import Foundation

/// Does work off the main thread, and gives up on it at once when it's canceled, or after `seconds`, even if the work goes on regardless: a
/// server that doesn't answer never keeps anybody waiting. `late` gets what the work comes to after that, to put it away.
nonisolated func promptly<Value: Sendable>(within seconds: Double? = nil, late: @escaping @Sendable (Value) -> Void = { _ in },
                                           _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let race = FirstAnswer<Value>()
    let task = Task.detached(priority: .userInitiated) {
        do {
            let value = try await work()
            if !race.finish(.success(value)) { late(value) }
        } catch {
            _ = race.finish(.failure(error))
        }
    }
    let limit = seconds.map { seconds in
        Task.detached {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            if race.finish(.failure(DatabaseError.timedOut)) { task.cancel() }
        }
    }
    defer { limit?.cancel() }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { race.wait(with: $0) }
    } onCancel: {
        task.cancel()
        _ = race.finish(.failure(CancellationError()))
    }
}

/// The first of several answers to one question. The others are turned away.
private nonisolated final class FirstAnswer<Value: Sendable>: Sendable {
    private enum State {
        case nothing
        case waiting(CheckedContinuation<Value, any Error>)
        case answered(Result<Value, any Error>)
        case done
    }
    private let state = Locked(State.nothing)

    func wait(with continuation: CheckedContinuation<Value, any Error>) {
        let answer: Result<Value, any Error>? = state.withLock { state in
            guard case let .answered(result) = state else {
                state = .waiting(continuation)
                return nil
            }
            state = .done
            return result
        }
        if let answer { continuation.resume(with: answer) }
    }

    /// Whether it's the first.
    func finish(_ result: Result<Value, any Error>) -> Bool {
        let (isFirst, waiting): (Bool, CheckedContinuation<Value, any Error>?) = state.withLock { state in
            switch state {
            case .nothing:
                state = .answered(result)
                return (true, nil)
            case let .waiting(continuation):
                state = .done
                return (true, continuation)
            case .answered, .done: return (false, nil)
            }
        }
        waiting?.resume(with: result)
        return isFirst
    }
}

// MARK: - Opening

/// The one way in to any database.
nonisolated enum DatabaseDoor {
    enum Target: Hashable, Sendable {
        case server(DatabaseAddress)
        case file(URL)
    }

    /// A file that's gone, by name.
    struct Gone: Error, LocalizedError, Hashable {
        let name: String
        var errorDescription: String? { "“\(name)” can’t be found. It may have been moved or deleted, or be on a disk that isn’t connected. Choose it again." }
    }

    /// How long a server has to let somebody in. The clients keep to a shorter time by themselves.
    static let patience = 15.0

    #if DEBUG
    /// What answers instead of a database, for checks.
    static let standIn = Locked<(@Sendable (Target, _ password: String) async throws -> any DatabaseSession)?>(nil)
    #endif

    /// Opens a place, and says where it is now: a file can have been moved. Call it off the main thread.
    static func open(_ place: DatabasePlace, password: String) async throws -> (session: any DatabaseSession, place: DatabasePlace) {
        switch place {
        case let .server(address): return (try await open(.server(address), password: password), place)
        case let .file(file):
            guard let (url, scope, now) = file.found() else { throw Gone(name: DatabaseNames.shown(file.name)) }
            let isScoped = scope.startAccessingSecurityScopedResource()
            do {
                let session = try await open(.file(url), password: "")
                return (isScoped ? ScopedSession(session: session, scope: scope) : session, .file(now))
            } catch {
                if isScoped { scope.stopAccessingSecurityScopedResource() }
                throw error
            }
        }
    }

    private static func open(_ target: Target, password: String) async throws -> any DatabaseSession {
        #if DEBUG
        if let standIn = standIn.withLock({ $0 }) { return try await standIn(target, password) }
        // Launched to be checked, DogTags reaches nobody's server.
        if KeyStores.isDebugLaunch, case let .server(address) = target, !["127.0.0.1", "::1", "localhost"].contains(address.host.lowercased()) { throw DatabaseError.cantReach("This is a check.") }
        #endif
        return switch target {
        case let .server(address): try await Databases.open(address, password: password, timeout: patience)
        case let .file(file): try await Databases.open(file: file)
        }
    }
}

/// Stays let in to a file, or to the folder it's in, until it's closed: every question opens the file anew.
private nonisolated final class ScopedSession: DatabaseSession {
    private let session: any DatabaseSession
    private let scope: URL
    private let isOpen = Locked(true)

    init(session: any DatabaseSession, scope: URL) {
        self.session = session
        self.scope = scope
    }

    func tables() async throws -> [DatabaseTable] { try await session.tables() }
    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows { try await session.rows(of: content, mostRows: mostRows) }

    func close() async {
        await session.close()
        let wasOpen = isOpen.withLock { isOpen in
            defer { isOpen = false }
            return isOpen
        }
        if wasOpen { scope.stopAccessingSecurityScopedResource() }
    }
}

// MARK: - Reading

/// A database that's open for as long as somebody chooses what to read from it. It's asked one thing at a time, whatever the person does
/// meanwhile, and signed in to again when the server has hung up on somebody who took their time.
nonisolated final class DatabaseReader: Sendable {
    private struct State {
        var session: (any DatabaseSession)?
        /// Counts the sessions there have been, so one given up on long ago doesn't take the one after it along.
        var number = 0
        /// Ends once everything asked so far has been answered.
        var last: Task<Void, Never>?
        var answered = ContinuousClock.now
        var isClosed = false
    }

    /// It let somebody in, but what was asked of it since took too long: nothing's wrong with its address.
    struct Slow: Error, LocalizedError, Hashable {
        var errorDescription: String? { "The server took too long to answer. It may be busy: try again in a while, or read less, such as with a query that picks out fewer rows." }
    }

    private let state: Locked<State>
    private let place: DatabasePlace
    private let password: String
    /// How long something that was given up on has to end before the connection is given up on too.
    private let grace: Double

    init(_ session: any DatabaseSession, place: DatabasePlace, password: String, grace: Double = 5) {
        state = Locked(State(session: session))
        (self.place, self.password, self.grace) = (place, password, grace)
    }

    /// Signs in, and says where the database is now.
    static func open(_ place: DatabasePlace, password: String) async throws -> (reader: DatabaseReader, place: DatabasePlace) {
        let opened = try await promptly(within: DatabaseDoor.patience * 2, late: { late in Task.detached { await late.session.close() } }) { try await DatabaseDoor.open(place, password: password) }
        return (DatabaseReader(opened.session, place: opened.place, password: password), opened.place)
    }

    func tables() async throws -> [DatabaseTable] { try await answer(within: 60) { try await $0.tables() } }

    func rows(of content: DatabaseContent, mostRows: Int? = nil, within seconds: Double? = nil) async throws -> DatabaseRows {
        try await answer(within: seconds) { try await $0.rows(of: content, mostRows: mostRows) }
    }

    private func answer<Answer: Sendable>(within seconds: Double?, _ question: @escaping @Sendable (any DatabaseSession) async throws -> Answer) async throws -> Answer {
        do { return try await ask(within: seconds, question) } catch DatabaseError.timedOut { throw Slow() }
    }

    private func ask<Answer: Sendable>(within seconds: Double?, _ question: @escaping @Sendable (any DatabaseSession) async throws -> Answer) async throws -> Answer {
        let (turn, end) = AsyncStream.makeStream(of: Never.self)
        let before = state.withLock { state in
            let before = state.last
            state.last = Task.detached { for await _ in turn {} }
            return before
        }
        return try await promptly(within: seconds) { [self] in
            defer {
                state.withLock { $0.answered = .now }
                end.finish()
            }
            if let before, !(await Self.ends(before, within: grace)) { drop(state.withLock { $0.number }) }
            try Task.checkCancellation()
            let hasWaited = state.withLock { $0.answered.duration(to: .now) } > .seconds(20), (session, number) = try await session()
            do {
                return try await question(session)
            } catch DatabaseError.lost {
                drop(number)
                try Task.checkCancellation()
                guard hasWaited else { throw DatabaseError.lost }
                return try await question(try await self.session().session)
            }
        }
    }

    private static func ends(_ task: Task<Void, Never>, within seconds: Double) async -> Bool {
        (try? await promptly(within: seconds) {
            await task.value
            return true
        }) ?? false
    }

    /// The connection there is, or a new one.
    private func session() async throws -> (session: any DatabaseSession, number: Int) {
        let (session, number, isClosed) = state.withLock { ($0.session, $0.number, $0.isClosed) }
        guard !isClosed else { throw CancellationError() }
        if let session { return (session, number) }
        let new = try await DatabaseDoor.open(place, password: password).session
        let newNumber: Int? = state.withLock { state in
            guard !state.isClosed, state.session == nil else { return nil }
            state.session = new
            state.number += 1
            return state.number
        }
        guard let newNumber else {
            await new.close()
            throw CancellationError()
        }
        return (new, newNumber)
    }

    /// Lets a session go, if it's still the one there is.
    private func drop(_ number: Int) {
        let session: (any DatabaseSession)? = state.withLock { state in
            guard state.number == number else { return nil }
            defer { state.session = nil }
            return state.session
        }
        if let session { Task.detached { await session.close() } }
    }

    /// Signs out, once what's going on has ended.
    func close() {
        let (session, last) = state.withLock { state in
            defer { (state.session, state.isClosed) = (nil, true) }
            return (state.session, state.last)
        }
        guard let session else { return }
        Task.detached { [grace] in
            if let last { _ = await Self.ends(last, within: grace) }
            await session.close()
        }
    }
}
