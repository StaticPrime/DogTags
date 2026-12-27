import CryptoKit
import Foundation
import Network
import Security
import os
@testable import DogTagsKit

/// A MySQL or MariaDB server in the tests' own process, on a free port of 127.0.0.1. It checks passwords as a real one does, from what a real one
/// keeps of them, and answers queries from a script.
final class ScriptedMySQL: Sendable {
    /// Made up for the tests.
    static let password = "Correct Horse 7!"

    struct Settings: Sendable {
        var version = "8.4.7"
        /// The way the account signs in, and the one the greeting says.
        var plugin = "caching_sha2_password"
        var greetingPlugin: String?
        var password = ScriptedMySQL.password
        /// Whether `caching_sha2_password` takes a proof, or wants the password itself.
        var hasSeenPassword = true
        var identity: MySQLTestIdentity?
        var needsTLS = false
        var without: MySQLCapabilities = []
        var database = "people"
        /// Sent in place of a greeting, or an error in place of one.
        var greeting: [UInt8]?
        /// It accepts a connection and never says a thing.
        var isSilent = false
        /// The number it says connections have, when that isn't the greeting's.
        var renumbers = false
        /// The machine it says it is, the second connection and after.
        var laterHost = "db1"
        var refusesKill = false
        /// It doesn't say which server it is.
        var hidesIdentity = false
        var preparesNothing = false
        var answer: @Sendable (String) -> Answer = { _ in .rows([], []) }
    }

    enum Answer: Sendable {
        case ok
        case refused(Int, String)
        /// Columns, and rows as the text protocol has them; prepared, they go as `binary` when there is one.
        case rows([MySQLColumn], [[[UInt8]?]], binary: [[UInt8]]? = nil)
        /// Rows without end, until it's killed.
        case endless([MySQLColumn], [[UInt8]?])
        /// Nothing, until it's killed.
        case hangs
        /// These bytes, framed, whatever they are, and nothing more.
        case raw([[UInt8]])
        /// These bytes as they are, and then the connection's ended.
        case cut([UInt8])
    }

    let settings: Settings
    let port: Int
    private let listener: NWListener
    private let hasEnded = MySQLOnce<Void>()
    private let box: Box
    private struct State: Sendable {
        var said: [String] = []
        var sessions: [UInt32: Session] = [:]
        var signIns = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// All it has been asked, as "query …", "prepare …", "execute", "quit" and so on, in order.
    var said: [String] { state.withLock { $0.said } }
    fileprivate func note(_ text: String) { state.withLock { $0.said.append(text) } }
    var signIns: Int { state.withLock { $0.signIns } }

    init(_ change: (inout Settings) -> Void = { _ in }) async throws {
        var settings = Settings()
        change(&settings)
        self.settings = settings
        box = Box(settings)
        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let framer = NWProtocolFramer.Options(definition: GreetingFramer.definition)
        framer[GreetingFramer.boxKey] = box
        parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let ready = MySQLOnce<Int?>()
        listener.stateUpdateHandler = { [hasEnded] state in
            switch state {
            case .ready: ready.give(listener.port.map { Int($0.rawValue) })
            case .failed, .cancelled:
                ready.give(nil)
                hasEnded.give(())
            default: break
            }
        }
        let accept = MySQLOnce<@Sendable (NWConnection) -> Void>()
        listener.newConnectionHandler = { connection in accept.then { $0(connection) } }
        listener.start(queue: DispatchQueue(label: "ScriptedMySQL"))
        guard let port = await ready.value() else { throw CocoaError(.fileReadUnknown) }
        self.port = port
        accept.give { [weak self] connection in
            guard let self else { return connection.cancel() }
            Session(self, connection).start()
        }
    }

    deinit { stop() }

    func stop() {
        listener.cancel()
        for session in state.withLock({ Array($0.sessions.values) }) { session.end() }
    }

    /// Stops, and comes back once nobody's answering any more.
    func stopListening() async {
        stop()
        await hasEnded.value()
    }

    /// Ends every connection, as a server that's being shut down does.
    func dropAll() { for session in state.withLock({ Array($0.sessions.values) }) { session.end() } }

    func address(_ security: DatabaseSecurity = .none, host: String = "127.0.0.1", database: String = "people") -> DatabaseAddress {
        DatabaseAddress(kind: .mySQL, host: host, port: port, database: database, user: "reader", security: security)
    }

    func open(_ security: DatabaseSecurity = .none, host: String = "127.0.0.1", database: String = "people", password: String = ScriptedMySQL.password,
              timeout: Double = 600, patience: MySQLPatience = MySQLPatience(), trusted: [Data] = []) async throws -> MySQLSession {
        try await MySQLDatabase.open(address(security, host: host, database: database), password: password, timeout: timeout, patience: patience, trusted: trusted)
    }

    // MARK: The greeting

    fileprivate final class Box: Sendable {
        let settings: Settings
        /// The greetings given, by where they went.
        private let given = OSAllocatedUnfairLock(initialState: (next: UInt32(40), greetings: [String: MySQLGreeting](), secure: Set<String>()))

        init(_ settings: Settings) { self.settings = settings }

        func greet(_ remote: String) -> MySQLGreeting {
            var able = MySQLCapabilities.wanted.union([.localFiles, .multiStatements, .multiResults]).subtracting(settings.without)
            if settings.identity != nil { able.insert(.tls) }
            if settings.version.contains("MariaDB") { able.remove(.isMySQL) } else { able.remove(.typeNames) }
            let ready = able
            return given.withLock { given in
                given.next += 1
                let greeting = MySQLGreeting(version: settings.version, connection: given.next, scramble: Self.scramble(20), capabilities: ready,
                                             plugin: settings.greetingPlugin ?? settings.plugin)
                given.greetings[remote] = greeting
                return greeting
            }
        }

        func hasTLS(_ remote: String) { given.withLock { _ = $0.secure.insert(remote) } }
        func greeting(_ remote: String) -> (greeting: MySQLGreeting, isSecure: Bool)? {
            given.withLock { given in given.greetings[remote].map { ($0, given.secure.contains(remote)) } }
        }

        static func scramble(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: 1...127) } }
    }

    /// Says the greeting, and starts TLS when it's asked to.
    private final class GreetingFramer: NWProtocolFramerImplementation {
        static let label = "Scripted MySQL"
        static let definition = NWProtocolFramer.Definition(implementation: GreetingFramer.self)
        static let boxKey = "DogTagsTests.mysql"
        private var isDone = false

        required init(framer: NWProtocolFramer.Instance) {}

        /// Where it goes, which the connection above says the same way.
        private static func name(_ framer: NWProtocolFramer.Instance) -> String { framer.remote.map { "\($0)" } ?? "" }

        func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
            guard let box = framer.options[Self.boxKey] as? Box, !box.settings.isSilent else { return .willMarkReady }
            framer.writeOutput(data: Data(box.settings.greeting ?? MySQLPacket.framed(box.greet(Self.name(framer)).packet, from: 0).bytes))
            return .willMarkReady
        }

        func handleInput(framer: NWProtocolFramer.Instance) -> Int {
            guard !isDone, let box = framer.options[Self.boxKey] as? Box else { return 0 }
            var count: Int?
            _ = framer.parseInput(minimumIncompleteLength: 4, maximumLength: 4) { buffer, _ in
                if let buffer, buffer.count >= 4 { count = Int(buffer[0]) | Int(buffer[1]) << 8 | Int(buffer[2]) << 16 }
                return 0
            }
            guard let count else { return 4 }
            if count == 32, let identity = box.settings.identity {
                let isWhole = framer.parseInput(minimumIncompleteLength: 36, maximumLength: 36) { buffer, _ in buffer?.count ?? 0 >= 36 ? 36 : 0 }
                guard isWhole else { return 36 }
                box.hasTLS(Self.name(framer))
                try? framer.prependApplicationProtocol(options: identity.tls)
            }
            isDone = true
            // What's here already goes on up: the first of TLS, or the answer to the greeting.
            var pending = Data()
            _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 1 << 16) { buffer, _ in
                pending = buffer.map { Data($0) } ?? Data()
                return pending.count
            }
            if !pending.isEmpty { framer.deliverInput(data: pending, message: NWProtocolFramer.Message(instance: framer), isComplete: false) }
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
            return 0
        }

        func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
            try? framer.writeOutputNoCopy(length: messageLength)
        }

        func wakeup(framer: NWProtocolFramer.Instance) {}
        func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
        func cleanup(framer: NWProtocolFramer.Instance) {}
    }

    // MARK: One connection

    /// `@unchecked Sendable`: one task runs it, and what another may touch is behind a lock.
    fileprivate final class Session: @unchecked Sendable {
        private let server: ScriptedMySQL
        private let connection: NWConnection
        private var packets = MySQLPackets()
        private var number: UInt8 = 0
        private var able: MySQLCapabilities = []
        private var greeting = MySQLGreeting(version: "", scramble: [], capabilities: [], plugin: "")
        private var prepared: [UInt32: String] = [:]
        private let killed = OSAllocatedUnfairLock<MySQLOnce<Void>?>(initialState: nil)

        init(_ server: ScriptedMySQL, _ connection: NWConnection) {
            self.server = server
            self.connection = connection
        }

        func start() {
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready: Task { await run() }
                case .failed, .cancelled: kill()
                default: break
                }
            }
            connection.start(queue: DispatchQueue(label: "ScriptedMySQL.session"))
        }

        func end() {
            connection.forceCancel()
            kill()
        }

        /// Stops what it's doing. Like a real server, it takes no notice when it's doing nothing.
        func kill() { killed.withLock { $0 }?.give(()) }

        private func next() async throws -> [UInt8] {
            while true {
                if let packet = try packets.next() {
                    number = packet.number &+ 1
                    return packet.payload
                }
                let bytes: [UInt8] = try await withCheckedThrowingContinuation { done in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isLast, error in
                        if let data, !data.isEmpty { done.resume(returning: [UInt8](data)) } else { done.resume(throwing: error ?? NWError.posix(.ENOTCONN)) }
                    }
                }
                packets.add(bytes)
            }
        }

        private func send(_ payloads: [[UInt8]]) async throws {
            var bytes: [UInt8] = []
            for payload in payloads {
                let framed = MySQLPacket.framed(payload, from: number)
                bytes += framed.bytes
                number = framed.next
            }
            try await write(bytes)
        }

        private func write(_ bytes: [UInt8]) async throws {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                connection.send(content: Data(bytes), completion: .contentProcessed { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                })
            }
        }

        private static let ok: [UInt8] = [0, 0, 0, 2, 0, 0, 0]
        private static func error(_ code: Int, _ message: String) -> [UInt8] {
            [0xFF, UInt8(code & 0xFF), UInt8(code >> 8)] + Array("#HY000\(message)".utf8)
        }

        private var rowsEnd: [UInt8] { able.contains(.noEOF) ? [0xFE, 0, 0, 2, 0, 0, 0] : [0xFE, 0, 0, 2, 0] }

        private func run() async {
            guard let known = server.box.greeting("\(connection.endpoint)") else { return end() }
            greeting = known.greeting
            server.state.withLock { $0.sessions[greeting.connection] = self }
            defer { server.state.withLock { _ = $0.sessions.removeValue(forKey: greeting.connection) } }
            do {
                guard try await signIn(isSecure: known.isSecure) else { return end() }
                while try await answer(try await next()) {}
            } catch {}
            end()
        }

        // MARK: Signing in

        private func signIn(isSecure: Bool) async throws -> Bool {
            let settings = server.settings
            var reader = MySQLReader(try await next())
            let low = try reader.integer(4)
            try reader.skip(4 + 1 + 19)
            able = MySQLCapabilities(rawValue: low | (try reader.integer(4)) << 32).intersection(greeting.capabilities)
            let user = String(decoding: reader.terminated(), as: UTF8.self)
            var proof = able.contains(.longSignInAnswers) ? try reader.string() ?? [] : try reader.take(Int(try reader.byte()))
            let database = able.contains(.connectWithDatabase) ? String(decoding: reader.terminated(), as: UTF8.self) : ""
            let plugin = String(decoding: reader.terminated(), as: UTF8.self)
            server.note("sign in \(user) \(database.isEmpty ? "-" : database) \(plugin)\(isSecure ? " over TLS" : "")")
            if settings.needsTLS, !isSecure {
                try await send([Self.error(3159, "Connections using insecure transport are prohibited while --require_secure_transport=ON.")])
                return false
            }
            var scramble = greeting.scramble
            if plugin != settings.plugin {
                scramble = Box.scramble(settings.plugin == "client_ed25519" ? 32 : 20)
                try await send([[0xFE] + Array(settings.plugin.utf8) + [0] + scramble + (settings.plugin == "client_ed25519" ? [] : [0])])
                proof = try await next()
            }
            guard try await isRight(proof, scramble, isSecure: isSecure), user == "reader" else {
                try await send([Self.error(1045, "Access denied for user '\(user)'@'127.0.0.1' (using password: YES)")])
                return false
            }
            guard database.isEmpty || database == settings.database else {
                try await send([Self.error(1049, "Unknown database '\(database)'")])
                return false
            }
            server.state.withLock { $0.signIns += 1 }
            try await send([Self.ok])
            return true
        }

        /// Checks a proof against what a server keeps, which is never the password.
        private func isRight(_ proof: [UInt8], _ scramble: [UInt8], isSecure: Bool) async throws -> Bool {
            let password = Array(server.settings.password.utf8)
            switch server.settings.plugin {
            case "mysql_native_password":
                guard !password.isEmpty else { return proof.isEmpty }
                let kept = Array(Insecure.SHA1.hash(data: Array(Insecure.SHA1.hash(data: password))))
                let once = zip(proof, Insecure.SHA1.hash(data: scramble + kept)).map { $0 ^ $1 }
                return Array(Insecure.SHA1.hash(data: once)) == kept
            case "caching_sha2_password":
                guard !password.isEmpty else { return proof.isEmpty }
                let kept = Array(SHA256.hash(data: Array(SHA256.hash(data: password))))
                let once = zip(proof, SHA256.hash(data: kept + scramble)).map { $0 ^ $1 }
                guard Array(SHA256.hash(data: once)) == kept else { return false }
                if server.settings.hasSeenPassword {
                    try await send([[1, 3]])
                    return true
                }
                try await send([[1, 4]])
                let answer = try await next()
                return isSecure ? answer == password + [0] : try await isRightOnceDecrypted(answer == [2], scramble)
            case "sha256_password":
                return isSecure ? proof == password + [0] : try await isRightOnceDecrypted(proof == [1], scramble)
            case "client_ed25519":
                let kept = MySQLEd25519.sign([], password: server.settings.password).publicKey
                return try Curve25519.Signing.PublicKey(rawRepresentation: kept).isValidSignature(proof, for: scramble)
            case "mysql_clear_password": return proof == password + [0]
            default: return false
            }
        }

        private func isRightOnceDecrypted(_ hasAskedForKey: Bool, _ scramble: [UInt8]) async throws -> Bool {
            guard hasAskedForKey else { return false }
            server.note("sent its key")
            try await send([[1] + MySQLTestKey.pem])
            let encrypted = Data(try await next())
            guard let mixed = SecKeyCreateDecryptedData(MySQLTestKey.key, .rsaEncryptionOAEPSHA1, encrypted as CFData, nil) as Data? else { return false }
            return mixed.enumerated().map { $1 ^ scramble[$0 % scramble.count] } == Array(server.settings.password.utf8) + [0]
        }

        // MARK: Answering

        /// False once the connection's over.
        private func answer(_ payload: [UInt8]) async throws -> Bool {
            let command = payload.first.flatMap(MySQLCommand.init), body = Array(payload.dropFirst())
            switch command {
            case .query:
                let sql = String(decoding: body, as: UTF8.self)
                server.note("query \(sql)")
                return try await answer(sql, isPrepared: false)
            case .prepare:
                let sql = String(decoding: body, as: UTF8.self)
                server.note("prepare \(sql)")
                if server.settings.preparesNothing { return try await refuse(1295, "This command is not supported in the prepared statement protocol yet") }
                let columns: [MySQLColumn]
                switch script(sql) {
                case let .refused(code, message): return try await refuse(code, message)
                case let .rows(all, _, _): columns = all
                case let .endless(all, _): columns = all
                case .ok: columns = []
                case .hangs, .raw, .cut: columns = [MySQLColumn(name: "x", type: .varString)]
                }
                let id = UInt32(prepared.count + 1)
                prepared[id] = sql
                let blanks = sql.count { $0 == "?" }
                var writer = MySQLWriter()
                writer.add([0])
                writer.add(UInt64(id), bytes: 4)
                writer.add(UInt64(columns.count), bytes: 2)
                writer.add(UInt64(blanks), bytes: 2)
                writer.add([0, 0, 0])
                let end = able.contains(.noEOF) ? [] : [rowsEnd]
                try await send([writer.bytes] + (blanks > 0 ? Array(repeating: MySQLColumn(name: "?", type: .varString).packet(able), count: blanks) + end : [])
                    + (columns.isEmpty ? [] : columns.map { $0.packet(able) } + end))
            case .execute:
                var reader = MySQLReader(body)
                guard let sql = prepared[UInt32(try reader.integer(4))] else { return try await refuse(1243, "Unknown prepared statement handler") }
                server.note("execute")
                return try await answer(sql, isPrepared: true)
            case .closeStatement: server.note("forget")
            case .quit:
                server.note("quit")
                return false
            case nil: return false
            }
            return true
        }

        private func refuse(_ code: Int, _ message: String) async throws -> Bool {
            try await send([Self.error(code, message)])
            return true
        }

        private func script(_ sql: String) -> Answer {
            func text(_ name: String) -> MySQLColumn { MySQLColumn(name: name, type: .varString) }
            if sql.hasPrefix("SELECT VERSION()") {
                let settings = server.settings, isFirst = greeting.connection == 41
                if settings.hidesIdentity { return .refused(1193, "Unknown system variable 'server_id'") }
                let row = [settings.version, String(settings.renumbers ? 7 : greeting.connection), isFirst ? "db1" : settings.laterHost, "3306", "1"]
                return .rows(row.map(text), [row.map { Array($0.utf8) }])
            }
            if ["SET ", "START TRANSACTION", "ROLLBACK"].contains(where: sql.hasPrefix) { return .ok }
            if sql.hasPrefix("KILL QUERY ") {
                if server.settings.refusesKill { return .refused(1095, "You are not owner of thread") }
                let id = UInt32(sql.dropFirst(11)) ?? 0
                server.state.withLock { $0.sessions[id] }?.kill()
                return .ok
            }
            return server.settings.answer(sql)
        }

        private func answer(_ sql: String, isPrepared: Bool) async throws -> Bool {
            let kill = MySQLOnce<Void>()
            killed.withLock { $0 = kill }
            defer { killed.withLock { $0 = nil } }
            switch script(sql) {
            case .ok: try await send([Self.ok])
            case let .refused(code, message): return try await refuse(code, message)
            case let .rows(columns, rows, binary):
                let rows = isPrepared ? binary ?? rows.map { MySQLColumn.binaryRow(of: $0) } : rows.map(MySQLColumn.textRow)
                try await begin(columns)
                // A few at a time, as they'd come over a network.
                for start in stride(from: 0, to: rows.count, by: 500) { try await send(Array(rows[start..<min(start + 500, rows.count)])) }
                try await send([rowsEnd])
            case let .endless(columns, row):
                try await begin(columns)
                let rows = Array(repeating: isPrepared ? MySQLColumn.binaryRow(of: row) : MySQLColumn.textRow(row), count: 100)
                while !kill.isGiven { try await send(rows) }
                return try await refuse(1317, "Query execution was interrupted")
            case .hangs:
                await kill.value()
                return try await refuse(1317, "Query execution was interrupted")
            case let .raw(payloads): try await send(payloads)
            case let .cut(bytes):
                try await write(bytes)
                // Hung up in good order, so what was sent does get there.
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                _ = try await next()
            }
            return true
        }

        private func begin(_ columns: [MySQLColumn]) async throws {
            var count = MySQLWriter()
            count.add(columns.count < 0xFB ? [UInt8(columns.count)] : [0xFC, UInt8(columns.count & 0xFF), UInt8(columns.count >> 8)])
            try await send([count.bytes] + columns.map { $0.packet(able) } + (able.contains(.noEOF) ? [] : [rowsEnd]))
        }
    }
}

// MARK: What a server writes

extension MySQLGreeting {
    var packet: [UInt8] {
        var writer = MySQLWriter()
        writer.add([10])
        writer.addTerminated(version)
        writer.add(UInt64(connection), bytes: 4)
        writer.add(Array(scramble.prefix(8)) + [0])
        writer.add(capabilities.rawValue, bytes: 2)
        writer.add([255, 2, 0])
        writer.add(capabilities.rawValue >> 16, bytes: 2)
        writer.add([UInt8(scramble.count + 1)] + [UInt8](repeating: 0, count: 6))
        writer.add(capabilities.contains(.isMySQL) ? 0 : capabilities.rawValue >> 32, bytes: 4)
        writer.add(Array(scramble.dropFirst(8)) + [0])
        writer.addTerminated(plugin)
        return writer.bytes
    }
}

extension MySQLColumn {
    func packet(_ able: MySQLCapabilities) -> [UInt8] {
        var writer = MySQLWriter()
        for text in ["def", "people", "staff", "staff", name, name] { writer.addString(Array(text.utf8)) }
        if able.contains(.typeNames) {
            var extra = MySQLWriter()
            if let typeName {
                extra.add([0])
                extra.addString(Array(typeName.utf8))
            }
            writer.addString(extra.bytes)
        }
        writer.add([12])
        writer.add(UInt64(characterSet), bytes: 2)
        writer.add(UInt64(length), bytes: 4)
        writer.add([type.rawValue])
        writer.add(UInt64(flags), bytes: 2)
        writer.add([0, 0, 0])
        return writer.bytes
    }

    static func textRow(_ values: [[UInt8]?]) -> [UInt8] {
        var writer = MySQLWriter()
        for value in values {
            if let value { writer.addString(value) } else { writer.add([0xFB]) }
        }
        return writer.bytes
    }

    /// A prepared query's row, of columns whose values are strings there too.
    static func binaryRow(of values: [[UInt8]?]) -> [UInt8] {
        var writer = MySQLWriter(), missing = [UInt8](repeating: 0, count: (values.count + 9) / 8)
        for (index, value) in values.enumerated() {
            if let value { writer.addString(value) } else { missing[(index + 2) / 8] |= 1 << UInt8((index + 2) % 8) }
        }
        return [0] + missing + writer.bytes
    }
}

/// An RSA key a server without TLS gives out, made anew each time and kept nowhere.
enum MySQLTestKey {
    /// `nonisolated(unsafe)`: a key never changes once it's made.
    nonisolated(unsafe) static let key: SecKey = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!

    /// As a "PUBLIC KEY" block, which says what kind of key it is before the key itself.
    static let pem: [UInt8] = {
        let bare = [UInt8](SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data)
        let kind: [UInt8] = [0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]
        func wrapped(_ tag: UInt8, _ contents: [UInt8]) -> [UInt8] { [tag, 0x82, UInt8(contents.count >> 8), UInt8(contents.count & 0xFF)] + contents }
        let whole = Data(wrapped(0x30, kind + wrapped(0x03, [0] + bare)))
        return Array("-----BEGIN PUBLIC KEY-----\n\(whole.base64EncodedString(options: .lineLength64Characters))\n-----END PUBLIC KEY-----\n".utf8)
    }()
}

/// A certificate for localhost and its key, made with the Mac's own `openssl` in a temporary folder and only ever in memory after that: never in
/// a keychain, and never trusted.
struct MySQLTestIdentity: @unchecked Sendable {
    let identity: SecIdentity
    let certificate: Data

    var tls: NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        if let identity = sec_identity_create(identity) { sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity) }
        return options
    }

    /// Nil where macOS can only take one into a keychain.
    static let localhost: MySQLTestIdentity? = try? make(names: "DNS:localhost,IP:127.0.0.1")
    static let elsewhere: MySQLTestIdentity? = try? make(names: "DNS:db.example.com")

    static func make(names: String) throws -> MySQLTestIdentity? {
        guard #available(macOS 15, *) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dogtags-mysql-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func openssl(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.currentDirectoryURL = folder
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        }
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "key.pem", "-out", "cert.pem", "-days", "30", "-subj", "/CN=DogTags test",
                     "-addext", "subjectAltName=\(names)", "-addext", "extendedKeyUsage=serverAuth"])
        try openssl(["pkcs12", "-export", "-inkey", "key.pem", "-in", "cert.pem", "-out", "both.p12", "-passout", "pass:test"])
        var items: CFArray?
        let options = [kSecImportExportPassphrase: "test", kSecImportToMemoryOnly: true] as [CFString: Any] as CFDictionary
        guard SecPKCS12Import(try Data(contentsOf: folder.appendingPathComponent("both.p12")) as CFData, options, &items) == errSecSuccess,
              let entry = (items as? [[String: Any]])?.first, let value = entry[kSecImportItemIdentity as String] as CFTypeRef? else { throw CocoaError(.fileReadCorruptFile) }
        let identity = unsafeDowncast(value, to: SecIdentity.self)
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        guard let certificate else { throw CocoaError(.fileReadCorruptFile) }
        return MySQLTestIdentity(identity: identity, certificate: SecCertificateCopyData(certificate) as Data)
    }
}

/// A connection that says what it's told to, without a network.
final class MySQLToldStream: MySQLByteStream {
    let greeting: MySQLGreeting
    let capabilities: MySQLCapabilities
    let isSecure: Bool
    private let state: OSAllocatedUnfairLock<(coming: [[UInt8]], sent: [UInt8])>

    init(_ coming: [[UInt8]], greeting: MySQLGreeting? = nil, capabilities: MySQLCapabilities = [.protocol41, .noEOF], isSecure: Bool = false) {
        self.greeting = greeting ?? MySQLGreeting(version: "8.4.7", scramble: Array(1...20), capabilities: capabilities, plugin: "mysql_native_password")
        self.capabilities = capabilities
        self.isSecure = isSecure
        state = OSAllocatedUnfairLock(initialState: (coming, []))
    }

    var sent: [UInt8] { state.withLock { $0.sent } }
    func send(_ bytes: [UInt8]) async throws { state.withLock { $0.sent += bytes } }
    func receive() async throws -> [UInt8] {
        guard let next = state.withLock({ $0.coming.isEmpty ? nil : $0.coming.removeFirst() }) else { throw DatabaseError.lost }
        return next
    }
    func close() { state.withLock { $0.coming = [] } }
}
