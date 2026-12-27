import Foundation
import Network

/// Reading from MySQL and MariaDB.
enum MySQLDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        try await open(address, password: password, timeout: timeout, patience: MySQLPatience(), trusted: [])
    }

    /// `trusted` has certificates to trust besides this Mac's, for tests.
    static func open(_ address: DatabaseAddress, password: String, timeout: Double, patience: MySQLPatience, trusted: [Data]) async throws -> MySQLSession {
        var host = address.host.trimmed
        // An IPv6 address may be typed as it is in a web address.
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        let user = address.user, database = address.database.trimmed
        let target = MySQLNetworkStream.Target(host: host, port: address.port, security: address.security, database: database, trusted: trusted)
        return try await MySQLHangUp.within(min(max(timeout, 0.1), 3600)) { hangUp in
            do {
                let (line, remote) = try await signIn(target, user: user, password: password, hangUp)
                do {
                    let identity = try await MySQLIdentity.ask(line)
                    if let version = MySQLVersion(identity?.version ?? line.stream.greeting.version), version.isOldEnoughToRefuse { throw version.refusal }
                    try await line.run("SET NAMES utf8mb4")
                    try await line.run("SET SESSION TRANSACTION READ ONLY")
                    var side = target
                    side.database = ""
                    side.remote = remote
                    return MySQLSession(line, hasDatabase: !database.isEmpty, identity: identity, patience: patience) { [side] hangUp in
                        try await signIn(side, user: user, password: password, hangUp).line
                    }
                } catch {
                    line.close()
                    // One who has to choose a new password first (1820) is let in, but no further.
                    if let refusal = error as? MySQLRefusal, refusal.code != 1820 { throw refusal.queryError }
                    throw error
                }
            } catch let refusal as MySQLRefusal {
                throw refusal.signInError(database: database)
            } catch is MySQLProtocolError {
                throw DatabaseError.lost
            }
        }
    }

    private static func signIn(_ target: MySQLNetworkStream.Target, user: String, password: String,
                               _ hangUp: MySQLHangUp) async throws -> (line: MySQLLine, remote: NWEndpoint?) {
        let stream = try await MySQLNetworkStream.open(target, hangUp: hangUp)
        let line = MySQLLine(stream)
        do {
            try await MySQLSignIn.run(on: line, user: user, password: password, database: target.database)
        } catch {
            line.close()
            throw error
        }
        line.hasSignedIn()
        return (line, stream.remote)
    }
}
