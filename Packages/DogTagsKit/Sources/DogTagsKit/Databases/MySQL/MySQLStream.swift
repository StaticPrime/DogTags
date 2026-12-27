import Foundation
import Network
import Security
import os

/// A connection over the network, through macOS's own Network framework.
///
/// A server says its greeting before anything's encrypted, so a framer below everything else reads that first. When it's to be encrypted, the
/// framer asks for TLS and puts it above itself; from then on it passes bytes through.
final class MySQLNetworkStream: MySQLByteStream {
    /// Where to connect, and how.
    struct Target: Sendable {
        var host: String
        var port: Int
        var security: DatabaseSecurity
        /// The database to begin in; "" for none.
        var database = ""
        /// Certificates trusted for this alone, for tests: nothing's ever added to those this Mac trusts.
        var trusted: [Data] = []
        /// The very machine an earlier connection reached, when a name leads to more than one.
        var remote: NWEndpoint?

        /// What's agreed with a server that can do all this. A server goes by what's said when TLS is asked for, so it's the same both times.
        func capabilities(with greeting: MySQLGreeting) -> MySQLCapabilities {
            var wanted = MySQLCapabilities.wanted.intersection(greeting.capabilities)
            if database.isEmpty { wanted.remove(.connectWithDatabase) }
            if security != .none { wanted.insert(.tls) }
            return wanted
        }
    }

    let greeting: MySQLGreeting
    let capabilities: MySQLCapabilities
    let isSecure: Bool
    /// The machine it reached.
    let remote: NWEndpoint?
    private let connection: NWConnection
    /// The first read, which was asked for before there was a connection, and whether it's been taken.
    private let firstRead: MySQLOnce<Read>
    private let hasReadFirst = OSAllocatedUnfairLock(initialState: false)
    private let lost: MySQLOnce<Void>

    private init(_ connection: NWConnection, _ opening: MySQLOpening, greeting: MySQLGreeting, firstRead: MySQLOnce<Read>, lost: MySQLOnce<Void>) {
        self.connection = connection
        self.greeting = greeting
        self.firstRead = firstRead
        self.lost = lost
        capabilities = opening.target.capabilities(with: greeting)
        isSecure = opening.isSecure
        remote = connection.currentPath?.remoteEndpoint
    }

    deinit { connection.forceCancel() }

    // MARK: Opening

    /// Connects, reads the greeting and starts TLS. `hangUp` ends it early.
    static func open(_ target: Target, hangUp: MySQLHangUp) async throws -> MySQLNetworkStream {
        guard let port = UInt16(exactly: target.port).flatMap(NWEndpoint.Port.init(rawValue:)), port.rawValue > 0 else {
            throw DatabaseError.cantReach("\(target.port) isn’t a port: they go from 1 to 65535.")
        }
        guard !target.host.isEmpty else { throw DatabaseError.cantReach("There’s no address.") }
        let queue = DispatchQueue(label: "DogTags.mysql")
        let opening = MySQLOpening(target, queue: queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A server that has gone without a word is found out, however long a query takes.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 6
        let parameters = NWParameters(tls: nil, tcp: tcp)
        let framer = NWProtocolFramer.Options(definition: MySQLGreetingFramer.definition)
        framer[MySQLGreetingFramer.openingKey] = opening
        parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        let connection = NWConnection(to: target.remote ?? .hostPort(host: NWEndpoint.Host(target.host), port: port), using: parameters)
        // Asked for before anything's connected: nothing else tells that a server has hung up without a greeting.
        let firstRead = MySQLOnce<Read>(), lost = MySQLOnce<Void>(), ready = MySQLOnce<Result<Void, DatabaseError>>()
        receive(on: connection) { read in
            if opening.greeting == nil, read.isEnd {
                // That nobody answered at all may be heard here first, too.
                if let error = read.error { ready.give(.failure(opening.failure(error))) } else { opening.fail(.unsupported(MySQLOpening.notMySQL)) }
                connection.forceCancel()
            }
            firstRead.give(read)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.give(.success(()))
            case let .waiting(error):
                // macOS may be asking the person about the local network, so that's given all the time there is. Anything else won't get better.
                let isDenied = connection.currentPath?.unsatisfiedReason == .localNetworkDenied || error == .dns(-65570)
                if isDenied { opening.isDenied = true } else { ready.give(.failure(opening.failure(error))) }
            case let .failed(error):
                ready.give(.failure(opening.failure(error)))
                lost.give(())
            case .cancelled:
                ready.give(.failure(opening.failure(nil)))
                lost.give(())
            default: break
            }
        }
        hangUp.set {
            if opening.isDenied { opening.fail(.cantReach(MySQLOpening.denied)) }
            connection.forceCancel()
        }
        connection.start(queue: queue)
        let outcome = await ready.value()
        guard case .success = outcome, let greeting = opening.greeting else {
            connection.forceCancel()
            // A server that wouldn't have this Mac at all says why instead of greeting it.
            if let refusal = opening.refusal { throw refusal }
            if case let .failure(error) = outcome { throw error }
            throw DatabaseError.lost
        }
        return MySQLNetworkStream(connection, opening, greeting: greeting, firstRead: firstRead, lost: lost)
    }

    // MARK: Sending and receiving

    func send(_ bytes: [UInt8]) async throws {
        let sent = MySQLOnce<Bool>()
        connection.send(content: Data(bytes), completion: .contentProcessed { sent.give($0 == nil) })
        // A connection that's lost may never say what became of what was being sent.
        lost.then { sent.give(false) }
        guard await sent.value() else { throw DatabaseError.lost }
    }

    func receive() async throws -> [UInt8] {
        while true {
            var next = firstRead
            let isFirst = hasReadFirst.withLock { hasRead in
                defer { hasRead = true }
                return !hasRead
            }
            if !isFirst {
                next = MySQLOnce()
                Self.receive(on: connection) { [next] in next.give($0) }
            }
            let read = await next.value()
            if !read.bytes.isEmpty { return read.bytes }
            if read.isEnd || read.error != nil { throw DatabaseError.lost }
        }
    }

    func close() { connection.forceCancel() }

    struct Read: Sendable {
        var bytes: [UInt8]
        var isLast: Bool
        var error: NWError?
        var isEnd: Bool { isLast && bytes.isEmpty }
    }

    private static func receive(on connection: NWConnection, _ done: @escaping @Sendable (Read) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 << 10) { data, _, isLast, error in
            done(Read(bytes: data.map([UInt8].init) ?? [], isLast: isLast, error: error))
        }
    }
}

// MARK: Opening one

/// What's known of a connection while it's being made, shared by its framer, its certificate check and whoever's waiting.
final class MySQLOpening: Sendable {
    static let notMySQL = "What answered isn’t a MySQL or MariaDB server. Check the address and the port."
    static let denied = "macOS isn’t letting DogTags use your local network. Turn DogTags on in System Settings ▸ Privacy & Security ▸ Local Network."

    private struct State: Sendable {
        var greeting: MySQLGreeting?
        var isSecure = false
        var refusal: MySQLRefusal?
        var failure: DatabaseError?
        var isDenied = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    let target: MySQLNetworkStream.Target
    private let queue: DispatchQueue

    init(_ target: MySQLNetworkStream.Target, queue: DispatchQueue) {
        self.target = target
        self.queue = queue
    }

    private var host: String { target.host }

    var greeting: MySQLGreeting? { state.withLock { $0.greeting } }
    var isSecure: Bool { state.withLock { $0.isSecure } }
    var refusal: MySQLRefusal? { state.withLock { $0.refusal } }
    var isDenied: Bool {
        get { state.withLock { $0.isDenied } }
        set { state.withLock { $0.isDenied = newValue } }
    }

    /// The first reason counts: what comes after is only its consequence.
    func fail(_ error: DatabaseError) { state.withLock { $0.failure = $0.failure ?? error } }

    fileprivate func refused(_ refusal: MySQLRefusal) { state.withLock { $0.refusal = refusal } }

    fileprivate func greeted(_ greeting: MySQLGreeting, isSecure: Bool) {
        state.withLock {
            $0.greeting = greeting
            $0.isSecure = isSecure
        }
    }

    /// Why it couldn't be made, given what the network said last.
    func failure(_ error: NWError?) -> DatabaseError {
        let (known, hasGreeting) = state.withLock { ($0.failure, $0.greeting != nil) }
        if let known { return known }
        switch error {
        case let .posix(code): return hasGreeting ? .lost : .cantReach(String(cString: strerror(code.rawValue)))
        case .dns(-65554), .dns(-65538): return .cantReach("There’s nothing called “\(host.shortened(to: 60))” on the network.")
        case let .tls(status):
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return .unsupported("This Mac and the server couldn’t agree on how to encrypt what’s sent: the server may be too old for that. (\(why))")
        case let error?: return .cantReach(error.localizedDescription)
        case nil: return .lost
        }
    }

    // MARK: TLS

    /// TLS 1.2 or later. macOS keeps earlier sessions for the whole app and doesn't check a certificate again when it takes one up, so none
    /// ever is: one made without checking would let the next one through.
    fileprivate var tls: NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options(), security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        if IPv4Address(host) == nil, IPv6Address(host) == nil { sec_protocol_options_set_tls_server_name(security, host) }
        let isChecked = target.security == .checked
        sec_protocol_options_set_verify_block(security, { [self] _, trust, done in
            guard isChecked else { return done(true) }
            check(sec_trust_copy_ref(trust).takeRetainedValue(), done)
        }, queue)
        return options
    }

    /// Whether this Mac trusts the certificate, as one for the server that was asked for.
    private func check(_ trust: SecTrust, _ done: @escaping (Bool) -> Void) {
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
        let trusted = target.trusted.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        if !trusted.isEmpty { SecTrustSetAnchorCertificates(trust, trusted as CFArray) }
        let status = SecTrustEvaluateAsyncWithError(trust, queue) { [self] _, isTrusted, error in
            if !isTrusted { fail(.untrusted(reason(error))) }
            done(isTrusted)
        }
        guard status != errSecSuccess else { return }
        fail(.untrusted("The certificate couldn’t be checked."))
        done(false)
    }

    private func reason(_ error: CFError?) -> String {
        switch error.map({ OSStatus(truncatingIfNeeded: CFErrorGetCode($0)) }) {
        case errSecHostNameMismatch: "The certificate is for another name than “\(host.shortened(to: 60))”."
        case errSecCertificateExpired: "The certificate has expired."
        case errSecCertificateNotValidYet: "The certificate isn’t valid yet: check this Mac’s date."
        case errSecNotTrusted, errSecCreateChainFailed: "Nobody this Mac trusts has signed the certificate."
        default: error.map { CFErrorCopyDescription($0) as String } ?? ""
        }
    }
}

/// Reads the greeting, and asks for TLS when what's sent is to be encrypted.
final class MySQLGreetingFramer: NWProtocolFramerImplementation {
    static let label = "MySQL greeting"
    static let definition = NWProtocolFramer.Definition(implementation: MySQLGreetingFramer.self)
    static let openingKey = "DogTags.mysqlOpening"

    private var isDone = false

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .willMarkReady }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard !isDone, let opening = framer.options[Self.openingKey] as? MySQLOpening else { return 0 }
        var head: [UInt8] = []
        _ = framer.parseInput(minimumIncompleteLength: 4, maximumLength: 4) { buffer, _ in
            head = buffer.map { Array($0.prefix(4)) } ?? []
            return 0
        }
        guard head.count == 4 else { return 4 }
        // A greeting is a hundred bytes or so, and the first packet of all.
        let count = Int(head[0]) | Int(head[1]) << 8 | Int(head[2]) << 16
        guard (1..<4096).contains(count), head[3] == 0 else { return fail(framer, opening, .unsupported(MySQLOpening.notMySQL)) }
        var payload: [UInt8] = []
        let isWhole = framer.parseInput(minimumIncompleteLength: 4 + count, maximumLength: 4 + count) { buffer, _ in
            guard let buffer, buffer.count >= 4 + count else { return 0 }
            payload = Array(buffer[4..<4 + count])
            return 4 + count
        }
        guard isWhole, payload.count == count else { return 4 + count }
        let greeting: MySQLGreeting
        do {
            greeting = try MySQLGreeting(payload)
        } catch let refusal as MySQLRefusal {
            opening.refused(refusal)
            return fail(framer, opening, .lost)
        } catch {
            return fail(framer, opening, .unsupported(MySQLOpening.notMySQL))
        }
        guard opening.target.security != .none else {
            opening.greeted(greeting, isSecure: false)
            passOn(framer)
            return 0
        }
        // Never without, whatever a server says, or somebody in between: the password goes next.
        guard greeting.capabilities.contains(.tls) else { return fail(framer, opening, .notEncrypted) }
        opening.greeted(greeting, isSecure: true)
        let request = MySQLGreeting.askForTLS(opening.target.capabilities(with: greeting))
        framer.writeOutput(data: Data(MySQLPacket.framed(request, from: 1).bytes))
        do {
            try framer.prependApplicationProtocol(options: opening.tls)
        } catch {
            return fail(framer, opening, .untrusted("Encrypting couldn’t start."))
        }
        passOn(framer)
        return 0
    }

    private func passOn(_ framer: NWProtocolFramer.Instance) {
        isDone = true
        framer.passThroughInput()
        framer.passThroughOutput()
        framer.markReady()
    }

    private func fail(_ framer: NWProtocolFramer.Instance, _ opening: MySQLOpening, _ error: DatabaseError) -> Int {
        isDone = true
        opening.fail(error)
        framer.markFailed(error: .posix(.EPROTO))
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        try? framer.writeOutputNoCopy(length: messageLength)
    }

    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
