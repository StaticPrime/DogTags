import Foundation
import Network
import Security
@testable import DogTagsKit

// Stands in for a PostgreSQL server, on this Mac alone: it listens on 127.0.0.1, on whichever port is free, and says what a test has it say. Its
// certificates are made on the spot and only ever in memory.

/// Somebody who signs certificates, that only the tests trust.
struct PostgresTestAuthority {
    let certificate: SecCertificate
    private let key: SecKey
    private let name: [UInt8]

    init(_ name: String = "Test Authority") throws {
        key = try Self.newKey()
        self.name = Self.name(name)
        certificate = try Self.certificate(for: Self.name(name), key: key, signedBy: key, named: Self.name(name), extensions: [Self.addition([0x55, 0x1D, 0x13], isCritical: true, Self.item(0x30, [0x01, 0x01, 0xFF]))], days: -1...300)
    }

    /// A server's certificate with its key, for a name or an address.
    func identity(for host: String, days: ClosedRange<Int> = -1...300) throws -> SecIdentity {
        let own = try Self.newKey(), address = host.split(separator: ".").compactMap { UInt8($0) }
        let known = address.count == 4 ? Self.item(0x87, address) : Self.item(0x82, Array(host.utf8))
        let certificate = try Self.certificate(for: Self.name("Test Server"), key: own, signedBy: key, named: name, extensions: [
            Self.addition([0x55, 0x1D, 0x11], Self.item(0x30, known)),
            // For servers.
            Self.addition([0x55, 0x1D, 0x25], Self.item(0x30, Self.item(0x06, [0x2B, 6, 1, 5, 5, 7, 3, 1]))),
        ], days: days)
        guard let identity = SecIdentityCreate(nil, certificate, own) else { throw PostgresStandIn.Trouble.setup }
        return identity
    }

    private static func newKey() throws -> SecKey {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256, kSecAttrIsPermanent: false] as [CFString: Any]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else { throw PostgresStandIn.Trouble.setup }
        return key
    }

    private static func certificate(for subject: [UInt8], key: SecKey, signedBy signer: SecKey, named issuer: [UInt8], extensions: [[UInt8]], days: ClosedRange<Int>) throws -> SecCertificate {
        guard let open = SecKeyCopyPublicKey(key), let point = SecKeyCopyExternalRepresentation(open, nil) as Data? else { throw PostgresStandIn.Trouble.setup }
        let way = item(0x30, item(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3, 2]))
        let kind = item(0x30, item(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 2, 1]) + item(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 3, 1, 7]))
        let said = item(0x30, [
            item(0xA0, item(0x02, [2])), item(0x02, [1] + (0..<8).map { _ in UInt8.random(in: 0...255) }), way, issuer, item(0x30, time(days.lowerBound) + time(days.upperBound)), subject,
            item(0x30, kind + item(0x03, [0] + point)), item(0xA3, item(0x30, extensions.flatMap(\.self))),
        ].flatMap(\.self))
        guard let signature = SecKeyCreateSignature(signer, .ecdsaSignatureMessageX962SHA256, Data(said) as CFData, nil) as Data?,
              let certificate = SecCertificateCreateWithData(nil, Data(item(0x30, said + way + item(0x03, [0] + signature))) as CFData) else { throw PostgresStandIn.Trouble.setup }
        return certificate
    }

    private static func name(_ name: String) -> [UInt8] { item(0x30, item(0x31, item(0x30, item(0x06, [0x55, 0x04, 0x03]) + item(0x0C, Array(name.utf8))))) }

    private static func addition(_ kind: [UInt8], isCritical: Bool = false, _ contents: [UInt8]) -> [UInt8] {
        item(0x30, item(0x06, kind) + (isCritical ? [0x01, 0x01, 0xFF] : []) + item(0x04, contents))
    }

    private static func time(_ days: Int) -> [UInt8] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMddHHmmss'Z'"
        return item(0x18, Array(format.string(from: Date().addingTimeInterval(Double(days) * 86_400)).utf8))
    }

    static func item(_ tag: UInt8, _ contents: [UInt8]) -> [UInt8] {
        let count = contents.count
        let length: [UInt8] = count < 0x80 ? [UInt8(count)] : count < 0x100 ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 0xFF)]
        return [tag] + length + contents
    }
}

/// The stand-in. Every connection to it is handled by the same script, at the same time as the others.
final class PostgresStandIn: @unchecked Sendable {
    enum Trouble: Error { case setup, gone }

    let port: Int
    private let listener: NWListener
    private let lock = NSLock()
    private var notes: [String] = []
    private var lines: [PostgresStandInLine] = []

    /// With an identity, it takes up encryption before the script sees anything.
    init(identity: SecIdentity? = nil, _ script: @escaping @Sendable (PostgresStandIn, PostgresStandInLine) async throws -> Void) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        if let identity {
            let greeting = NWProtocolFramer.Options(definition: PostgresStandInGreeting.definition), encryption = NWProtocolTLS.Options()
            guard let shown = sec_identity_create(identity) else { throw Trouble.setup }
            sec_protocol_options_set_local_identity(encryption.securityProtocolOptions, shown)
            greeting[PostgresStandInGreeting.key] = encryption
            parameters.defaultProtocolStack.applicationProtocols.insert(greeting, at: 0)
        }
        let listener = try NWListener(using: parameters)
        let starting = PostgresStandInStart()
        listener.newConnectionHandler = { connection in starting.server?.take(connection, script) }
        self.listener = listener
        port = try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: starting.finish { done.resume(returning: Int(listener?.port?.rawValue ?? 0)) }
                case .failed, .cancelled: starting.finish { done.resume(throwing: Trouble.setup) }
                default: break
                }
            }
            listener.start(queue: DispatchQueue(label: "DogTags.postgres.stand-in"))
        }
        starting.server = self
    }

    deinit { stop() }

    func stop() {
        listener.cancel()
        for line in lock.withLock({ lines }) { line.hangUp() }
    }

    /// Keeps something a script has seen, for the test to look at.
    func note(_ text: String) { lock.withLock { notes.append(text) } }
    var noted: [String] { lock.withLock { notes } }
    /// Waits until a script has seen something.
    func waits(for note: String) async throws { try await DogTagsKitTests.waits(for: note) { noted.contains(note) } }

    private func take(_ connection: NWConnection, _ script: @escaping @Sendable (PostgresStandIn, PostgresStandInLine) async throws -> Void) {
        let line = PostgresStandInLine(connection)
        lock.withLock { lines.append(line) }
        Task.detached { [weak self] in
            if let self { try? await script(self, line) }
            line.hangUp()
        }
    }

    func address(security: DatabaseSecurity = .none, user: String = "ana", database: String = "people") -> DatabaseAddress {
        DatabaseAddress(kind: .postgreSQL, host: "127.0.0.1", port: port, database: database, user: user, security: security)
    }
}

private final class PostgresStandInStart: @unchecked Sendable {
    private let lock = NSLock()
    private var isDone = false
    weak var server: PostgresStandIn?

    func finish(_ work: () -> Void) {
        let isFirst = lock.withLock {
            defer { isDone = true }
            return !isDone
        }
        if isFirst { work() }
    }
}

/// One connection to the stand-in.
final class PostgresStandInLine: @unchecked Sendable {
    private let connection: NWConnection
    private var buffer: [UInt8] = []

    init(_ connection: NWConnection) {
        self.connection = connection
        connection.start(queue: DispatchQueue(label: "DogTags.postgres.stand-in.line"))
    }

    /// What was said last has gone out by then: `send` waits for it.
    func hangUp() { connection.cancel() }

    func send(_ bytes: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: Data(bytes), completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func bytes(_ count: Int) async throws -> [UInt8] {
        while buffer.count < count {
            buffer += try await withCheckedThrowingContinuation { (done: CheckedContinuation<[UInt8], any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
                    if let data, !data.isEmpty { done.resume(returning: [UInt8](data)) } else { done.resume(throwing: PostgresStandIn.Trouble.gone) }
                }
            }
        }
        defer { buffer.removeFirst(count) }
        return Array(buffer.prefix(count))
    }

    /// All that has come, or what comes next.
    func some() async throws -> [UInt8] {
        if buffer.isEmpty { buffer = try await bytes(1) + buffer }
        defer { buffer = [] }
        return buffer
    }

    /// Whether the other side hangs up without another word.
    func isLeft() async -> Bool { (try? await bytes(1)) == nil }

    // MARK: What the client says

    static let encryption: Int32 = 80_877_103, stop: Int32 = 80_877_102, start: Int32 = 196_608

    /// The first thing it says, which has no letter: what it is, and what's in it.
    func first() async throws -> (code: Int32, body: [UInt8]) {
        var length = PostgresReader(try await bytes(4)[...])
        var body = PostgresReader(try await bytes(Int(try length.number()) - 4)[...])
        return (try body.number(), Array(body.rest))
    }

    func message() async throws -> (letter: Character, body: PostgresReader) {
        let head = try await bytes(5)
        var length = PostgresReader(head[1...])
        return (Character(Unicode.Scalar(head[0])), PostgresReader(try await bytes(Int(try length.number()) - 4)[...]))
    }

    /// The settings of a start, as "name=value".
    static func settings(_ body: [UInt8]) -> [String] {
        let words = body.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        return stride(from: 0, to: words.count - 1, by: 2).map { "\(words[$0])=\(words[$0 + 1])" }.filter { $0 != "=" }
    }

    // MARK: What the server says

    static func say(_ letter: Character, _ fill: (inout PostgresWriter) -> Void = { _ in }) -> [UInt8] {
        var writer = PostgresWriter(letter)
        fill(&writer)
        return writer.message
    }

    static func signIn(_ code: Int32, _ more: [UInt8] = []) -> [UInt8] {
        say("R") {
            $0.number(code)
            $0.raw(more)
        }
    }

    static let ready = say("Z") { $0.raw([UInt8(ascii: "I")]) }
    static let finished = say("C") { $0.text("SELECT 1") }

    static func refusal(_ code: String, _ message: String, hint: String? = nil, severity: String = "ERROR") -> [UInt8] {
        say("E") {
            for (field, text) in [("S", severity), ("V", severity), ("C", code), ("M", message), ("H", hint)] {
                guard let text else { continue }
                $0.raw(field.utf8)
                $0.text(text)
            }
            $0.raw([0])
        }
    }

    static func columns(_ columns: [(name: String, type: UInt32)], modifier: Int32 = -1) -> [UInt8] {
        say("T") {
            $0.short(Int16(columns.count))
            for column in columns {
                $0.text(column.name)
                $0.raw([0, 0, 0, 0, 0, 0])
                $0.number(Int32(bitPattern: column.type))
                $0.short(-1)
                $0.number(modifier)
                $0.short(0)
            }
        }
    }

    static func row(_ cells: [String?]) -> [UInt8] {
        say("D") {
            $0.short(Int16(cells.count))
            for cell in cells {
                $0.number(cell.map { Int32($0.utf8.count) } ?? -1)
                $0.raw((cell ?? "").utf8)
            }
        }
    }

    static let key: [UInt8] = [0, 0, 0, 7, 1, 2, 3, 4]

    /// Lets the client in, once it has said who it is.
    func welcome(version: String = "16.4 (Test)") async throws {
        try await send(Self.signIn(0) + Self.say("S") {
            $0.text("server_version")
            $0.text(version)
        } + Self.say("K") { $0.raw(Self.key) } + Self.ready)
    }

    /// What a question gets.
    struct Answer: Sendable {
        var columns: [(name: String, type: UInt32)] = []
        var rows: [[String?]] = []
        /// Comes instead of the rows, or after them.
        var refusal: [UInt8]?
        /// It never runs out of rows, until `isStopped` says so.
        var isEndless = false
        /// It never says anything, until `isStopped` says so.
        var isSilent = false
        /// Sent as it is instead of everything.
        var raw: [UInt8]?
    }

    /// Answers questions until the client leaves. What's asked is noted by `server`, with "run: " or "rows (most): " in front.
    func serve(_ server: PostgresStandIn, isStopped: @escaping @Sendable () -> Bool = { false }, _ answer: @Sendable (String) -> Answer) async throws {
        var query = "", isSkipping = false
        while true {
            var (letter, body) = try await message()
            if isSkipping, letter != "S" { continue }
            switch letter {
            case "Q":
                query = try body.text()
                server.note("run: " + query)
                let statements = query
                if statements.hasPrefix("BEGIN") || statements.hasPrefix("ROLLBACK") {
                    try await send(Self.finished + Self.ready)
                } else {
                    let given = answer(query)
                    if given.refusal == nil { try await send(Self.columns(given.columns)) }
                    _ = try await rows(given, isStopped: isStopped, most: .max)
                    try await send(Self.ready)
                }
            case "P":
                _ = try body.text()
                query = try body.text()
                try await send(Self.say("1"))
            case "B": try await send(Self.say("2"))
            case "D":
                let isStatement = try body.bytes(1).first == UInt8(ascii: "S"), given = answer(query)
                if isStatement {
                    server.note("describe: " + query)
                    if let refusal = given.refusal, given.columns.isEmpty {
                        try await send(refusal)
                        isSkipping = true
                        continue
                    }
                    try await send(Self.say("t") { $0.short(0) })
                }
                try await send(given.columns.isEmpty ? Self.say("n") : Self.columns(given.columns))
            case "E":
                _ = try body.text()
                let most = Int(try body.number())
                server.note("rows (\(most)): " + query)
                isSkipping = try await rows(answer(query), isStopped: isStopped, most: most)
            case "S":
                isSkipping = false
                try await send(Self.ready)
            case "X":
                server.note("goodbye")
                return
            default: server.note("\(letter)")
            }
        }
    }

    /// Whether it ended in a refusal.
    private func rows(_ given: Answer, isStopped: () -> Bool, most: Int) async throws -> Bool {
        if let raw = given.raw {
            try await send(raw)
            return false
        }
        for row in given.rows.prefix(most == 0 ? .max : most) { try await send(Self.row(row)) }
        while given.isEndless || given.isSilent {
            if isStopped() {
                try await send(Self.refusal("57014", "canceling statement due to user request"))
                return true
            }
            if given.isEndless { try await send((given.rows.first.map(Self.row) ?? [])) } else { try await Task.sleep(for: .milliseconds(5)) }
        }
        if let refusal = given.refusal { try await send(refusal) } else { try await send(Self.finished) }
        return given.refusal != nil
    }
}

/// The server's half of how encryption starts.
private final class PostgresStandInGreeting: NWProtocolFramerImplementation {
    static let label = "PostgreSQL stand-in"
    static let definition = NWProtocolFramer.Definition(implementation: PostgresStandInGreeting.self)
    static let key = "encryption"
    private var isSettled = false

    required init(framer: NWProtocolFramer.Instance) {}
    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .willMarkReady }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard !isSettled else { return 0 }
        guard framer.parseInput(minimumIncompleteLength: 8, maximumLength: 8, parse: { buffer, _ in buffer?.count == 8 ? 8 : 0 }) else { return 8 }
        isSettled = true
        guard let encryption = framer.options[Self.key] as? NWProtocolTLS.Options else { return 0 }
        framer.writeOutput(data: Data("S".utf8))
        try? framer.prependApplicationProtocol(options: encryption)
        framer.passThroughInput()
        framer.passThroughOutput()
        framer.markReady()
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) { try? framer.writeOutputNoCopy(length: messageLength) }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
