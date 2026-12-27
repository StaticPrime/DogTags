import Foundation
import Testing
@testable import DogTagsKit

/// Somebody in between who can add to what a server says, before encryption has started and it would be noticed. (PostgreSQL's are in
/// PostgresSessionTests: it may only answer with one letter.)
@Suite(.timeLimit(.minutes(2))) struct DatabaseInBetweenTests {
    /// The server says that it encrypts, and in the same breath, as if it were already, that somebody's signed in.
    @Test(arguments: [DatabaseSecurity.checked, .unchecked]) func whatIsPushedInBeforeEncryptingIsntTaken(_ security: DatabaseSecurity) async throws {
        let hello = try #require(RecordedServer.mySQL.turns.first)
        // The fourth thing said, as it would be after encryption and the sign-in.
        let isIn: [UInt8] = [7, 0, 0, 3, 0, 0, 0, 2, 0, 0, 0]
        let turns = RecordedServer.sqlServer.turns
        var prelogin = try #require(turns.first)
        let place = 8 + Int(prelogin[14]) << 8 + Int(prelogin[15])
        // It's the recording's answer to somebody who can't encrypt; the other one can, and has to.
        #expect(prelogin[13] == 1 && prelogin[place] == 2)
        prelogin[place] = 1
        for (kind, waits, said) in [(DatabaseKind.mySQL, false, hello + isIn), (.mySQL, false, hello + isIn + isIn), (.sqlServer, true, prelogin + turns[1]), (.sqlServer, true, prelogin + turns[1] + turns[2])] {
            let server = try await PostgresStandIn { server, line in
                if waits { _ = try await line.bytes(8) }
                try await line.send(said)
                var heard: [UInt8] = []
                while let byte = try? await line.bytes(1) { heard += byte }
                server.note(heard.map { String(format: "%02x", $0) }.joined())
            }
            let address = DatabaseAddress(kind: kind, host: "127.0.0.1", port: server.port, database: "dogcmp", user: "ananas", security: security)
            var problem: DatabaseError?
            do { await (try await Databases.open(address, password: "correct horse", timeout: 5)).close() } catch { problem = error as? DatabaseError }
            #expect(problem != nil, "\(kind) let in")
            try await DogTagsKitTests.waits(for: "what DogTags says first") { !server.noted.isEmpty }
            let heard = server.noted.joined()
            for secret in ["ananas", "correct horse", "dogcmp"] {
                for bytes in [Array(secret.utf8), TDSText.utf16(secret), TDSText.utf16(secret).map { ($0 << 4 | $0 >> 4) ^ 0xA5 }] {
                    #expect(!heard.contains(bytes.map { String(format: "%02x", $0) }.joined()), "\(kind) was told")
                }
            }
            server.stop()
        }
    }
}
