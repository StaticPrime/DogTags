import Foundation
import Testing
@testable import DogTagsKit

/// Whole conversations with servers that say what real ones said, but damaged: DogTags has to come back every time, with rows or with a problem
/// for the person. `DOGTAGS_TEST_ROUNDS` says how many of each, and `DOGTAGS_TEST_SEED` has others.
@Suite(.timeLimit(.minutes(30))) struct RecordedServerTests {
    private static let environment = ProcessInfo.processInfo.environment
    private static let rounds = Int(environment["DOGTAGS_TEST_ROUNDS"] ?? "") ?? 60
    private static let seed = UInt64(environment["DOGTAGS_TEST_SEED"] ?? "") ?? 41

    /// What came of one conversation.
    private struct Outcome {
        var texts: [[String]]?
        var few: [[String]]?
        var problems: [any Error] = []
    }

    private static func address(_ server: RecordedServer, port: Int) -> DatabaseAddress {
        switch server {
        case .postgreSQL, .postgreSQLPassword: DatabaseAddress(kind: .postgreSQL, host: "127.0.0.1", port: port, database: "dogcmp", user: "ana", security: .none)
        case .mySQL, .mariaDB: DatabaseAddress(kind: .mySQL, host: "127.0.0.1", port: port, database: "dogcmp", user: "ana", security: .none)
        case .sqlServer: DatabaseAddress(kind: .sqlServer, host: "127.0.0.1", port: port, database: "dogcmp", user: "ana", security: .none)
        }
    }

    /// Does what an import does. `opened` is told of the session.
    private static func talk(to address: DatabaseAddress, timeout: Double = 20, _ opened: (any DatabaseSession) -> Void = { _ in }) async -> Outcome {
        var outcome = Outcome()
        do {
            let session = try await Databases.open(address, password: "made up", timeout: timeout)
            opened(session)
            do { _ = try await session.tables() } catch { outcome.problems.append(error) }
            let table = DatabaseTable(schema: address.kind == .postgreSQL ? "public" : address.kind == .sqlServer ? "dbo" : nil, name: "people")
            do { outcome.texts = try await session.rows(of: .table(table), mostRows: nil).table.rows.map { $0.map(\.text) } } catch { outcome.problems.append(error) }
            do { outcome.few = try await session.rows(of: .query("SELECT id, name, big, dbl, born, seen FROM people ORDER BY id"), mostRows: 3).table.rows.map { $0.map(\.text) } } catch { outcome.problems.append(error) }
            await session.close()
        } catch {
            outcome.problems.append(error)
        }
        return outcome
    }

    /// Says `turns`, each once DogTags has said something, or nothing for `patience` seconds. It's gone as soon as DogTags says something more, or
    /// after `lingering` seconds. With `quiet`, it stays instead and says nothing more, and calls that first.
    private static func play(_ turns: [[UInt8]], speaksFirst: Bool, patience: Double, lingering: Double = 0.04, in parts: Int = 1 << 20, _ line: PostgresStandInLine, quiet: (() -> Void)? = nil) async throws {
        let ear = Ear()
        let listening = Task {
            while let said = try? await line.some() {
                // MySQL's word that a statement can be forgotten gets no answer. What's asked next comes along with it, or a little later.
                if said.count == 9, said.starts(with: [5, 0, 0, 0, 0x19]) { continue }
                ear.hear()
            }
            ear.leave()
        }
        defer { listening.cancel() }
        for (index, turn) in turns.enumerated() {
            if index > 0 || !speaksFirst { try await ear.waits(patience) }
            for start in stride(from: 0, to: turn.count, by: parts) { try await line.send(Array(turn[start..<min(start + parts, turn.count)])) }
        }
        guard let quiet else { return try await ear.waits(lingering) }
        quiet()
        while true { try await ear.waits(1) }
    }

    /// Knows whether anything was heard since it was last asked.
    private final class Ear: @unchecked Sendable {
        private let lock = NSLock()
        private var hasHeard = false, isLeft = false

        func hear() { lock.withLock { hasHeard = true } }
        func leave() { lock.withLock { isLeft = true } }
        func waits(_ seconds: Double) async throws {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < end {
                let (hasHeard, isLeft) = lock.withLock {
                    defer { self.hasHeard = false }
                    return (self.hasHeard, self.isLeft)
                }
                if isLeft { throw PostgresStandIn.Trouble.gone }
                if hasHeard { return }
                try await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    @Test(arguments: RecordedServer.allCases) func whatWasSaidIsUnderstood(_ server: RecordedServer) async throws {
        let turns = server.turns
        #expect(turns.count > 2)
        for parts in [1 << 20, 1] {
            let said = try await PostgresStandIn { _, line in try await Self.play(turns, speaksFirst: server.speaksFirst, patience: 600, lingering: 600, in: parts, line) }
            // Nothing here waits unless something's wrong, and signing in alone has taken 20 seconds beside all the other tests.
            let outcome = await Self.talk(to: Self.address(server, port: said.port), timeout: 600)
            guard server != .postgreSQLPassword else {
                // Nobody has the same proof twice.
                #expect(outcome.problems.count == 1)
                continue
            }
            #expect(outcome.problems.isEmpty, "\(outcome.problems)")
            #expect(outcome.texts?.count == 6)
            #expect(outcome.texts?[1] == ["1", "Zoë Müller 🐶", "", "", "9223372036854775807", "12345678901234567890.0123456789", "0.30000000000000004", "0.1", "TRUE", "1899-12-31", "2026-12-24 14:30:05", "08:30", "007"])
            #expect(outcome.few?.map(\.first) == ["id", "1", "2", "3"])
            #expect(outcome.few?.last == ["3", "李小龍", "0", "1.5e+300", "9999-12-31", "9999-12-31 23:59:59"])
        }
    }

    @Test(arguments: RecordedServer.allCases) func damagedConversationsEnd(_ server: RecordedServer) async throws {
        let turns = server.turns, others = RecordedServer.allCases.flatMap(\.turns)
        await withTaskGroup(of: Void.self) { group in
            for lane in 0..<4 {
                group.addTask {
                    for round in stride(from: lane, to: Self.rounds, by: 4) {
                        var random = SeededRandom(Self.seed &* 1_000_003 &+ UInt64(round))
                        let damaged = Self.damaged(turns, others, using: &random), parts = Int.random(in: 0..<8, using: &random) == 0 ? Int.random(in: 1...9, using: &random) : 1 << 20
                        guard let said = try? await PostgresStandIn({ _, line in try await Self.play(damaged, speaksFirst: server.speaksFirst, patience: 0.04, in: parts, line) }) else { continue }
                        let start = ProcessInfo.processInfo.systemUptime, outcome = await Self.talk(to: Self.address(server, port: said.port)), took = ProcessInfo.processInfo.systemUptime - start
                        said.stop()
                        for problem in outcome.problems { #expect(problem is DatabaseError, "\(server) \(round): \(problem)") }
                        #expect(took < 110, "\(server) \(round) took \(took)")
                    }
                }
            }
        }
    }

    private enum Ending: CaseIterable {
        /// The server's gone.
        case gone
        /// It says nothing more, and whoever waits has had enough.
        case canceled
        /// The same, and the session is closed.
        case closed
    }

    /// Whatever step is the last, and whether all of it came or half, nobody's left waiting, and nothing stays connected.
    @Test(arguments: RecordedServer.allCases) func anyStepCanBeTheLast(_ server: RecordedServer) async throws {
        let turns = server.turns
        await withTaskGroup(of: Void.self) { group in
            for ending in Ending.allCases {
                for isHalf in [false, true] {
                    group.addTask {
                        for count in 0..<turns.count {
                            let said = turns.prefix(count) + (isHalf ? [Array(turns[count].prefix(turns[count].count / 2))] : []), what = "\(server) \(ending) \(count) \(isHalf)"
                            do { try await Self.end(ending, after: Array(said), of: server, what) } catch { Issue.record("\(what): \(error)") }
                        }
                    }
                }
            }
        }
    }

    private static func end(_ ending: Ending, after turns: [[UInt8]], of server: RecordedServer, _ what: String) async throws {
        // SQL Server is asked twice, the second time without encryption. Any more are to stop the first, which a server ends at once.
        let most = server == .sqlServer ? 2 : 1, lines = Lines()
        let said = try await PostgresStandIn { said, line in
            defer { lines.go() }
            guard lines.come() <= most else { return }
            try await play(turns, speaksFirst: server.speaksFirst, patience: 20, lingering: 0, line, quiet: ending == .gone ? nil : { said.note("quiet") })
        }
        let start = ProcessInfo.processInfo.systemUptime
        let talking = Task {
            defer { said.note("over") }
            return await talk(to: address(server, port: said.port)) { lines.session = $0 }
        }
        if ending != .gone {
            // It may have heard enough already.
            try await waits(for: "the server to have said its part, \(what)") { !said.noted.isEmpty }
            try await Task.sleep(for: .milliseconds(10))
            if ending == .closed, let session = lines.session { await session.close() } else { talking.cancel() }
        }
        let outcome = await talking.value
        // All of the rows, or a problem: never some of them without a word.
        #expect(!outcome.problems.isEmpty || outcome.texts?.count == 6 && outcome.few?.count == 4, "\(what)")
        #expect(ProcessInfo.processInfo.systemUptime - start < 110, "\(what)")
        while lines.isBusy {
            guard ProcessInfo.processInfo.systemUptime - start < 110 else { Issue.record("\(what) stays connected"); break }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0, busy = 0, open: (any DatabaseSession)?

        var session: (any DatabaseSession)? {
            get { lock.withLock { open } }
            set { lock.withLock { open = newValue } }
        }
        var isBusy: Bool { lock.withLock { busy > 0 } }
        func come() -> Int {
            lock.withLock {
                count += 1
                busy += 1
                return count
            }
        }
        func go() { lock.withLock { busy -= 1 } }
    }

    /// Changes a few things, in one turn or in several.
    private static func damaged(_ turns: [[UInt8]], _ others: [[UInt8]], using random: inout SeededRandom) -> [[UInt8]] {
        var turns = turns
        for _ in 0..<Int.random(in: 1...4, using: &random) {
            let index = Int.random(in: 0..<turns.count, using: &random)
            guard !turns[index].isEmpty else { continue }
            // The start of a turn has most of the lengths and counts.
            let count = turns[index].count, at = Int.random(in: 0..<(Bool.random(using: &random) ? min(count, 40) : count), using: &random)
            let end = min(count, at + Int.random(in: 1...(Bool.random(using: &random) ? 8 : 200), using: &random))
            switch Int.random(in: 0..<12, using: &random) {
            case 0, 1: turns[index][at] ^= 1 << UInt8.random(in: 0..<8, using: &random)
            case 2, 3: turns[index][at] = UInt8.random(in: 0...255, using: &random)
            case 4, 5:
                // The most, the least and nothing, as numbers of every length have them.
                let value = [[0xFF], [0], [0x7F], [0x80], [0x7F, 0xFF, 0xFF, 0xFF], [0xFF, 0xFF, 0xFF, 0x7F], [0x80, 0, 0, 0], [0, 0, 0, 0x80], [0xFF, 0xFF], [0xFF, 0xFF, 0xFF, 0xFF], [UInt8](repeating: 0xFF, count: 8), [0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]].randomElement(using: &random)!
                for (offset, byte) in value.enumerated() where at + offset < count { turns[index][at + offset] = byte }
            case 6: turns[index].removeSubrange(at..<end)
            case 7: turns[index].insert(contentsOf: turns[index][at..<end], at: at)
            case 8: for _ in 0..<Int.random(in: 1...300, using: &random) { turns[index].insert(contentsOf: turns[index][at..<end], at: at) }
            case 9:
                let other = others.randomElement(using: &random)!
                turns[index].replaceSubrange(at..<end, with: other[..<Int.random(in: 0...other.count, using: &random)])
            case 10: turns[index].removeSubrange(at...)
            default: turns.swapAt(index, Int.random(in: 0..<turns.count, using: &random))
            }
        }
        return turns
    }
}
