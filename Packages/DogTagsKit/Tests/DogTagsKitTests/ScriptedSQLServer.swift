import CryptoKit
import Foundation
import Network
import os
import Security
import Testing
@testable import DogTagsKit

/// What SQL Server says, in its own bytes.
enum TDSWords {
    static func bytes(_ hex: String) -> [UInt8] {
        let digits = Array(hex.filter { !$0.isWhitespace })
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16)! }
    }

    static func short(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }
    static func long(_ value: Int) -> [UInt8] { short(value & 0xFFFF) + short(value >> 16 & 0xFFFF) }
    private static func shortText(_ text: String) -> [UInt8] { [UInt8(text.utf16.count)] + TDSText.utf16(text) }
    private static func longText(_ text: String) -> [UInt8] { short(text.utf16.count) + TDSText.utf16(text) }

    /// Types as a column has them.
    static let int = bytes("38"), nvarchar = bytes("E7 C800 0904D00034"), varbinary = bytes("A5 FFFF")

    /// What a value of those takes.
    static func text(_ text: String?) -> [UInt8] { text.map { short($0.utf16.count * 2) + TDSText.utf16($0) } ?? [0xFF, 0xFF] }

    static func columns(_ columns: [(name: String, type: [UInt8])]) -> [UInt8] {
        [0x81] + short(columns.count) + columns.flatMap { [0, 0, 0, 0, 1, 0] + $0.type + shortText($0.name) }
    }

    static func row(_ values: [[UInt8]]) -> [UInt8] { [0xD1] + values.joined() }

    static func done(_ status: Int = 0) -> [UInt8] { [0xFD] + short(status) + [0xC1, 0] + [UInt8](repeating: 0, count: 8) }

    static func message(_ number: Int, _ text: String, isError: Bool = true, severity: UInt8 = 16) -> [UInt8] {
        let body = long(number) + [1, isError ? severity : 10] + longText(text) + shortText("SCRIPTED") + shortText("") + long(1)
        return [isError ? 0xAA : 0xAB] + short(body.count) + body
    }

    static func change(_ kind: UInt8, _ body: [UInt8]) -> [UInt8] { [0xE3] + short(body.count + 1) + [kind] + body }

    static func signedIn(version: [UInt8] = [0x74, 0, 0, 4]) -> [UInt8] {
        let body = [1] + version + shortText("Microsoft SQL Server") + [16, 0, 0x10, 0]
        return change(4, shortText("8000") + shortText("4096")) + [0xAD] + short(body.count) + body + done()
    }

    static func route(_ host: String, _ port: Int) -> [UInt8] {
        let value = [0] + short(port) + longText(host)
        return change(20, short(value.count) + value + [0, 0])
    }

    /// A table of names, as most tests use it.
    static func names(_ names: [String?]) -> [UInt8] {
        columns([("Name", nvarchar)]) + names.flatMap { row([text($0)]) } + done(0x10)
    }
}

/// A SQL Server that lives in the test, on a port of 127.0.0.1, and says what the test tells it to.
final class ScriptedSQLServer: Sendable {
    enum Encryption: Sendable, Equatable {
        /// It has none.
        case none
        /// TDS 7's, with a newest version of TLS.
        case asked(newest: UInt16 = 0x0303)
        /// It only takes TDS 8.
        case first
    }

    /// What it says to a request.
    enum Answer: Sendable {
        case tokens([UInt8])
        /// Something, and then the same again and again until it's asked to stop.
        case endless(first: [UInt8], again: [UInt8])
        /// Nothing, until it's asked to stop.
        case silence
        /// Nothing, whatever it's asked.
        case deafness
        /// Bytes that aren't put into packets.
        case raw([UInt8])
        /// Some of an answer, and then it's gone.
        case half([UInt8])
    }

    struct Login: Sendable, Equatable {
        var computer = "", user = "", password = "", app = "", server = "", database = ""
        var isReadOnly = false, isWindows = false
        var version: UInt32 = 0
    }

    struct Script: Sendable {
        var encryption = Encryption.none
        var identity: SQLServerIdentity?
        /// What it says instead of an answer to the first question.
        var greeting: Answer?
        /// What it says to somebody who signs in, the first time, the second and so on; the last one again after that. Empty lets everybody in.
        var logins: [Answer] = []
        /// The port of 127.0.0.1 it sends everybody to.
        var route: @Sendable () -> Int? = { nil }
        /// A Windows account it asks for.
        var account: (user: String, domain: String, password: String)?
        /// The most a packet has in it.
        var packetSize = 4096
        var answer: @Sendable (String) -> Answer = { _ in .tokens(TDSWords.done()) }
        /// What it says when it's to look at a query without running it.
        var look: Answer = .tokens(TDSWords.done())
    }

    struct State: Sendable {
        var logins: [Login] = []
        /// The ways it was asked to encrypt.
        var questions: [UInt8] = []
        var batches: [String] = []
        var transactions: [UInt64] = []
        var stops = 0
        /// Whether what somebody with a Windows account answered was right.
        var windowsAnswers: [Bool] = []
        var isEncrypted: [Bool] = []
        fileprivate var sessions: [ScriptedSQLSession] = []
    }

    let port: Int
    let script: Script
    private let listener: NWListener
    private let state: OSAllocatedUnfairLock<State>

    var seen: State { state.withLock { $0 } }
    /// What the test asked for, without what DogTags always asks.
    var queries: [String] { seen.batches.filter { !$0.hasPrefix("SET ") && !$0.contains("TRANSACTION") && !$0.contains("sp_cursorprepare") } }

    fileprivate func note(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }

    init(_ change: (inout Script) -> Void = { _ in }) async throws {
        var script = Script()
        change(&script)
        let parameters: NWParameters, tls = NWProtocolTLS.Options(), security = tls.securityProtocolOptions
        if let identity = script.identity.flatMap({ sec_identity_create($0.identity) }) { sec_protocol_options_set_local_identity(security, identity) }
        switch script.encryption {
        case .none: parameters = NWParameters(tls: nil)
        case .first:
            sec_protocol_options_add_tls_application_protocol(security, "tds/8.0")
            parameters = NWParameters(tls: tls)
        case let .asked(newest):
            sec_protocol_options_set_min_tls_protocol_version(security, tls_protocol_version_t(rawValue: 0x0301)!)
            sec_protocol_options_set_max_tls_protocol_version(security, tls_protocol_version_t(rawValue: newest)!)
            parameters = NWParameters(tls: nil)
            let framer = NWProtocolFramer.Options(definition: ScriptedSQLFramer.definition)
            framer["tls"] = ScriptedSQLTLS(options: tls)
            parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters), started = TDSOnce<UInt16>()
        let state = OSAllocatedUnfairLock(initialState: State()), box = OSAllocatedUnfairLock<@Sendable (NWConnection) -> Void>(initialState: { $0.cancel() })
        listener.newConnectionHandler = { connection in box.withLock { $0 }(connection) }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: started.give(.success(listener.port?.rawValue ?? 0))
            case let .failed(error): started.give(.failure(error))
            default: break
            }
        }
        listener.start(queue: DispatchQueue(label: "ScriptedSQLServer"))
        port = Int(try await started.value())
        self.script = script
        self.listener = listener
        self.state = state
        box.withLock { accept in
            accept = { [weak self] connection in
                guard let self else { return connection.cancel() }
                let session = ScriptedSQLSession(self, connection)
                self.note { $0.sessions.append(session) }
                session.start()
            }
        }
    }

    deinit {
        listener.cancel()
        for session in seen.sessions { session.close() }
    }

    func address(_ security: DatabaseSecurity = .none, host: String = "127.0.0.1", port: Int? = nil, database: String = "People", user: String = "sa") -> DatabaseAddress {
        DatabaseAddress(kind: .sqlServer, host: host, port: port ?? self.port, database: database, user: user, security: security)
    }
}

/// One connection to it. Everything happens on its queue.
private final class ScriptedSQLSession: @unchecked Sendable {
    private weak var server: ScriptedSQLServer?
    private let script: ScriptedSQLServer.Script
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "ScriptedSQLSession")
    private var splitter = TDSPacketSplitter()
    private var payload: [UInt8] = []
    private var challenge: [UInt8] = []
    /// It's saying something over and over.
    private var isAnswering = false
    private var isStopped = false

    init(_ server: ScriptedSQLServer, _ connection: NWConnection) {
        self.server = server
        script = server.script
        self.connection = connection
    }

    func start() {
        connection.start(queue: queue)
        receive()
    }

    func close() { connection.forceCancel() }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { splitter.add([UInt8](data)) }
            while let packet = try? splitter.next() {
                payload += packet.payload
                guard packet.isLast else { continue }
                let message = payload
                payload = []
                take(message, type: packet.type)
            }
            if !isComplete, error == nil { receive() }
        }
    }

    private func take(_ message: [UInt8], type: UInt8) {
        guard let server else { return }
        switch TDSMessage(rawValue: type) {
        case .prelogin:
            let asked = message[Int(message[6]) << 8 | Int(message[7])]
            server.note { $0.questions.append(asked) }
            say(script.greeting ?? .tokens(TDSPrelogin.table([(0, [16, 0, 0, 0, 0, 0]), (1, [2])])))
        case .login:
            let login = Self.login(message)
            let isEncrypted = connection.metadata(definition: NWProtocolTLS.definition) != nil
            server.note {
                $0.logins.append(login)
                $0.isEncrypted.append(isEncrypted)
            }
            if script.account != nil {
                challenge = Self.challenge
                say(.tokens([0xED] + TDSWords.short(challenge.count) + challenge))
            } else {
                enter(server, version: login.version)
            }
        case .windowsSignIn:
            guard let account = script.account else { return }
            let isRight = Self.isRight(message, to: challenge, account)
            server.note { $0.windowsAnswers.append(isRight) }
            if isRight { enter(server, version: TDSLogin.version74) } else { say(.tokens(TDSWords.message(18452, "Login failed.") + TDSWords.done(2))) }
        case .batch:
            let sql = TDSText.utf16(message[22...]), transaction = (0..<8).reduce(UInt64(0)) { $0 | UInt64(message[10 + $1]) << (8 * UInt64($1)) }
            server.note {
                $0.batches.append(sql)
                $0.transactions.append(transaction)
            }
            switch sql {
            case "BEGIN TRANSACTION": say(.tokens(TDSWords.change(8, [8, 1, 2, 3, 4, 5, 6, 7, 8, 0]) + TDSWords.done()))
            case let sql where sql.contains("ROLLBACK"): say(.tokens(TDSWords.change(10, [0, 8, 1, 2, 3, 4, 5, 6, 7, 8]) + TDSWords.done()))
            case let sql where sql.hasPrefix("SET "): say(.tokens(TDSWords.done()))
            case let sql where sql.contains("sp_cursorprepare"): say(script.look)
            default: say(script.answer(sql))
            }
        case .attention:
            server.note { $0.stops += 1 }
            isStopped = true
            if !isAnswering { send(TDSWords.done(0x20)) }
        default: break
        }
    }

    private func enter(_ server: ScriptedSQLServer, version: UInt32) {
        let count = server.seen.logins.count
        if let port = script.route() { return say(.tokens(TDSWords.signedIn() + TDSWords.route("127.0.0.1", port))) }
        guard !script.logins.isEmpty else {
            return say(.tokens(TDSWords.signedIn(version: version == TDSLogin.version80 ? [8, 0, 0, 0] : [0x74, 0, 0, 4])))
        }
        say(script.logins[min(count, script.logins.count) - 1])
    }

    // MARK: Saying

    private func say(_ answer: ScriptedSQLServer.Answer) {
        isStopped = false
        switch answer {
        case let .tokens(tokens): send(tokens)
        case let .endless(first, again):
            isAnswering = true
            send(first, isLast: false) { [weak self] in self?.goOn(again) }
        case .silence: break
        case .deafness: isAnswering = true
        case let .raw(bytes): connection.send(content: Data(bytes), completion: .idempotent)
        case let .half(tokens): send(tokens, isLast: false) { [weak self] in self?.connection.cancel() }
        }
    }

    private func goOn(_ tokens: [UInt8]) {
        guard isStopped else { return send(tokens, isLast: false) { [weak self] in self?.goOn(tokens) } }
        isAnswering = false
        send(TDSWords.done(0x20))
    }

    private func send(_ tokens: [UInt8], isLast: Bool = true, then next: (@Sendable () -> Void)? = nil) {
        var packets = TDSPackets.split(tokens, as: .answer, size: max(script.packetSize, 512))
        if script.packetSize < 512 {
            packets = stride(from: 0, to: max(tokens.count, 1), by: script.packetSize).map { start in
                let part = tokens[start..<min(start + script.packetSize, tokens.count)], length = part.count + 8
                return [4, start + script.packetSize >= tokens.count ? 1 : 0, UInt8(length >> 8), UInt8(length & 0xFF), 0, 0, 0, 0] + part
            }
        }
        if !isLast { packets[packets.count - 1][1] = 0 }
        connection.send(content: Data(packets.joined()), completion: .contentProcessed { error in if error == nil { next?() } })
    }

    // MARK: Signing in

    private static func login(_ message: [UInt8]) -> ScriptedSQLServer.Login {
        func number(_ offset: Int) -> Int { Int(message[offset]) | Int(message[offset + 1]) << 8 }
        func text(_ offset: Int, isPassword: Bool = false) -> String {
            let bytes = message[number(offset)..<(number(offset) + number(offset + 2) * 2)]
            return TDSText.utf16((isPassword ? bytes.map { ($0 ^ 0xA5) << 4 | ($0 ^ 0xA5) >> 4 } : Array(bytes))[...])
        }
        #expect(number(0) | number(2) << 16 == message.count && message.last == 0xFF)
        return ScriptedSQLServer.Login(computer: text(36), user: text(40), password: text(44, isPassword: true), app: text(48), server: text(52), database: text(68),
                                       isReadOnly: message[26] & 0x20 != 0, isWindows: message[25] & 0x80 != 0,
                                       version: UInt32(number(4)) | UInt32(number(6)) << 16)
    }

    /// What a Windows server asks, naming itself and its time.
    static let challenge: [UInt8] = {
        func fact(_ id: Int, _ value: [UInt8]) -> [UInt8] { TDSWords.short(id) + TDSWords.short(value.count) + value }
        let name = TDSText.utf16("PUGS")
        let facts = fact(2, name) + fact(1, TDSText.utf16("SQL1")) + fact(9, name) + fact(7, [0, 0x80, 0x3E, 0xD5, 0xDE, 0xB1, 0x9D, 1]) + fact(0, [])
        let lengths = TDSWords.short(name.count) + TDSWords.short(name.count) + TDSWords.long(56), sizes = TDSWords.short(facts.count) + TDSWords.short(facts.count)
        return Array("NTLMSSP".utf8) + [0, 2, 0, 0, 0] + lengths + TDSWords.bytes("158289E2 0123456789ABCDEF 0000000000000000") + sizes
            + TDSWords.long(56 + name.count) + [10, 0, 0, 0, 0, 0, 0, 15] + name + facts
    }()

    /// Works out the answer the way a server does, from the account's password and what came.
    static func isRight(_ message: [UInt8], to challenge: [UInt8], _ account: (user: String, domain: String, password: String)) -> Bool {
        func field(_ offset: Int) -> [UInt8] {
            let length = Int(message[offset]) | Int(message[offset + 1]) << 8, start = Int(message[offset + 4]) | Int(message[offset + 5]) << 8
            return Array(message[start..<(start + length)])
        }
        func hmac(_ data: [UInt8], _ key: [UInt8]) -> [UInt8] { Array(HMAC<Insecure.MD5>.authenticationCode(for: data, using: SymmetricKey(data: key))) }
        let answer = field(20), key = TDSNTLM.key(user: account.user, domain: account.domain, password: account.password)
        let proof = hmac(Array(challenge[24..<32]) + answer.dropFirst(16), key)
        var unsealed = message
        unsealed.replaceSubrange(72..<88, with: [UInt8](repeating: 0, count: 16))
        return proof == Array(answer.prefix(16)) && field(28) == TDSText.utf16(account.domain) && field(36) == TDSText.utf16(account.user)
            && Array(message[72..<88]) == hmac(TDSNTLM.hello + challenge + unsealed, hmac(proof, key))
    }
}

private struct ScriptedSQLTLS: @unchecked Sendable {
    var options: NWProtocolTLS.Options
}

/// The server's side of TDS 7's encryption: it answers the first question, and carries TLS' handshake in packets.
private final class ScriptedSQLFramer: NWProtocolFramerImplementation {
    static let label = "Scripted SQL Server"
    static let definition = NWProtocolFramer.Definition(implementation: ScriptedSQLFramer.self)

    private var isShaking = false, isOpen = false

    required init(framer: NWProtocolFramer.Instance) {}
    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .willMarkReady }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while !isOpen {
            var bytes: [UInt8] = []
            _ = framer.parseInput(minimumIncompleteLength: 8, maximumLength: 8) { buffer, _ in
                bytes = Array(buffer ?? UnsafeMutableRawBufferPointer(start: nil, count: 0))
                return 0
            }
            guard bytes.count == 8 else { return 8 }
            if bytes[0] == 0x17 {
                // What's signed in with comes as TLS has it.
                isOpen = true
                _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 1 << 16) { buffer, _ in
                    bytes = Array(buffer ?? UnsafeMutableRawBufferPointer(start: nil, count: 0))
                    return bytes.count
                }
                framer.deliverInput(data: Data(bytes), message: NWProtocolFramer.Message(instance: framer), isComplete: false)
                framer.passThroughInput()
                framer.passThroughOutput()
                return 0
            }
            let length = Int(bytes[2]) << 8 | Int(bytes[3])
            _ = framer.parseInput(minimumIncompleteLength: length, maximumLength: length) { buffer, _ in
                guard let buffer, buffer.count >= length else { return 0 }
                bytes = Array(buffer)
                return length
            }
            guard bytes.count == length else { return length }
            if isShaking {
                framer.deliverInput(data: Data(bytes.dropFirst(8)), message: NWProtocolFramer.Message(instance: framer), isComplete: false)
                continue
            }
            write(TDSPrelogin.table([(0, [16, 0, 0, 0, 0, 0]), (1, [1])]), as: .answer, framer)
            isShaking = true
            if let tls = framer.options["tls"] as? ScriptedSQLTLS { try? framer.prependApplicationProtocol(options: tls.options) }
            framer.markReady()
        }
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        guard !isOpen else {
            try? framer.writeOutputNoCopy(length: messageLength)
            return
        }
        var bytes: [UInt8] = []
        _ = framer.parseOutput(minimumIncompleteLength: messageLength, maximumLength: messageLength) { buffer, _ in
            bytes = Array(buffer ?? UnsafeMutableRawBufferPointer(start: nil, count: 0))
            return bytes.count
        }
        write(bytes, as: .prelogin, framer)
    }

    private func write(_ payload: [UInt8], as type: TDSMessage, _ framer: NWProtocolFramer.Instance) {
        for packet in TDSPackets.split(payload, as: type, size: 4096) { framer.writeOutput(data: Data(packet)) }
    }
}

/// A certificate with its key, made for one run of the tests with macOS' own `openssl` and kept in memory: never in anybody's keychain.
struct SQLServerIdentity: @unchecked Sendable {
    let identity: SecIdentity
    let certificate: Data

    /// Keys can only be read into memory alone from macOS 15 on.
    static var canBeMade: Bool { if #available(macOS 15, *) { true } else { false } }

    init(for name: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dogtags-sqlserver-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func openssl(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/openssl")
            process.arguments = arguments
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        }
        try openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-keyout", "key.pem", "-out", "server.pem", "-days", "30", "-subj", "/CN=DogTags test",
                    "-addext", "subjectAltName=\(name)", "-addext", "extendedKeyUsage=serverAuth")
        try openssl("pkcs12", "-export", "-inkey", "key.pem", "-in", "server.pem", "-out", "server.p12", "-passout", "pass:test")
        var options: [CFString: Any] = [kSecImportExportPassphrase: "test"]
        guard #available(macOS 15, *) else { throw CocoaError(.featureUnsupported) }
        options[kSecImportToMemoryOnly] = true
        var items: CFArray?
        let status = SecPKCS12Import(try Data(contentsOf: folder.appending(path: "server.p12")) as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[CFString: Any]])?.first, let found = first[kSecImportItemIdentity] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        identity = found as! SecIdentity
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        self.certificate = try SecCertificateCopyData(#require(certificate)) as Data
    }

    /// One for 127.0.0.1, and one for another server.
    static let here = Result { try SQLServerIdentity(for: "IP:127.0.0.1,DNS:localhost") }
    static let elsewhere = Result { try SQLServerIdentity(for: "DNS:db.example.com") }
}
