import Foundation

/// Where a server is, out of what a person typed: "db.example.com", "db.example.com\HR" or "db.example.com,1434".
struct TDSTarget: Hashable, Sendable {
    var host: String
    var port: Int
    /// The named instance, empty for the one that has the port.
    var instance = ""

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    init(_ address: DatabaseAddress) {
        var text = address.host.trimmed
        if text.lowercased().hasPrefix("tcp:") { text.removeFirst(4) }
        let usual = DatabaseKind.sqlServer.usualPort ?? 1433
        port = address.port
        if let comma = text.lastIndex(of: ","), let typed = Int(text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces)) {
            port = typed
            text = String(text[..<comma])
        }
        if let slash = text.firstIndex(of: "\\") {
            // An instance's port is asked for, unless there's one that isn't just the usual.
            if port == 0 || port == usual { instance = String(text[text.index(after: slash)...]).trimmed }
            text = String(text[..<slash])
        }
        if port == 0 { port = usual }
        text = text.trimmed
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        host = text
    }
}

/// Finds a server, agrees with it on how to encrypt, and signs in, following it wherever it sends DogTags.
struct TDSConnector: Sendable {
    /// The most often a connection is sent on.
    private static let mostRoutes = 10

    let address: DatabaseAddress
    let password: String

    func open() async throws -> TDSConnection {
        guard !TDSTarget(address).host.isEmpty else { throw DatabaseError.cantReach("There’s no address.") }
        do {
            do {
                return try await open(isReadOnly: true)
            } catch is Unreadable {
                // Reading from a copy is only a kindness: the database itself will do.
                return try await open(isReadOnly: false)
            }
        } catch let error as TDSOpenError {
            throw error.error
        } catch is TDSError {
            throw DatabaseError.cantReach("What answers there isn’t a SQL Server.")
        }
    }

    /// The copy for reading only that the server sends to can't be used.
    private struct Unreadable: Error {}

    private func open(isReadOnly: Bool) async throws -> TDSConnection {
        var target = TDSTarget(address), login = TDSLogin(user: address.user, password: password), routes = 0, triesLeft = 3
        login.server = address.host.trimmed
        login.database = address.database.trimmed
        login.isReadOnly = isReadOnly
        while true {
            try Task.checkCancellation()
            let connection: TDSConnection, entry: TDSConnection.Entry
            do {
                (connection, entry) = try await enter(target, login)
            } catch is TDSOpenError where routes > 0 && isReadOnly {
                throw Unreadable()
            }
            switch entry {
            case .signedIn: return connection
            case let .sentOn(host, port, database):
                await connection.close()
                routes += 1
                guard routes <= Self.mostRoutes else { throw DatabaseError.cantReach("It sends DogTags on and on.") }
                // The port says it all; a name behind the host's is only for people.
                target = TDSTarget(host: String(host.prefix { $0 != "\\" }), port: port)
                login.server = "\(host),\(port)"
                if let database, !database.isEmpty { login.database = database }
            case let .refused(messages):
                await connection.close()
                if TDSLogin.isPassing(messages), triesLeft > 0 {
                    triesLeft -= 1
                    try await Task.sleep(for: .seconds(3))
                    continue
                }
                if isReadOnly, TDSLogin.isForWriters(messages) { throw Unreadable() }
                throw TDSLogin.error(for: messages, database: login.database)
            }
        }
    }

    private func enter(_ target: TDSTarget, _ login: TDSLogin) async throws -> (TDSConnection, TDSConnection.Entry) {
        var target = target, login = login
        if !target.instance.isEmpty { target.port = try await TDSBrowser.port(of: target.instance, on: target.host) }
        let (stream, asksFirst) = try await stream(to: target)
        let connection = TDSConnection(stream)
        if asksFirst { login.version = TDSLogin.version80 }
        do {
            return try await withTaskCancellationHandler { [login, target] in
                if asksFirst { try await connection.ask(instance: target.instance) }
                return (connection, try await connection.signIn(login))
            } onCancel: {
                stream.end(.lost)
            }
        } catch {
            await connection.close()
            throw error
        }
    }

    /// Connects, encrypted as the person chose. The other result says that the first question is still to be asked, as TDS 8 has it.
    private func stream(to target: TDSTarget) async throws -> (TDSStream, Bool) {
        func open(_ encryption: TDSEncryption) async throws -> TDSStream {
            try await TDSStream.open(host: target.host, port: target.port, encryption: encryption, instance: target.instance)
        }
        let checks = address.security == .checked
        do {
            do {
                return (try await open(.asked(checksCertificate: checks, takesOldVersions: address.security == .none)), false)
            } catch let error as TDSOpenError where address.security == .none && [.disagreeing, .encrypting].contains(error.stage) {
                // The person can do without encryption, but the password is only sent as it is if there's no other way.
                return (try await open(.none), false)
            }
        } catch let error as TDSOpenError where error.stage == .asking {
            // SQL Server 2022 and later can be told to take nothing but TDS 8, and says nothing to anybody else.
            do {
                return (try await open(.first(checksCertificate: checks)), true)
            } catch let second as TDSOpenError {
                if case .untrusted = second.error { throw second }
                throw error
            }
        }
    }
}
