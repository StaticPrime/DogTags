import Foundation
import Network
import os
import Security

/// The connection to a PostgreSQL server: what goes there and what comes back, encrypted unless the address says not to.
///
/// PostgreSQL starts encryption its own way: the client asks for it in the open, the server answers with one letter, and only then TLS begins.
/// `PostgresGreeting` does that below everything else, so whoever has a stream has one that's as private as it was asked to be.
final class PostgresStream: @unchecked Sendable {
    let isEncrypted: Bool
    /// The server's certificate, as it came, when it's encrypted.
    let certificate: [UInt8]?

    private let connection: NWConnection
    private let lock = NSLock()
    private var heard = ProcessInfo.processInfo.systemUptime
    /// What's being waited for since before the connection was made.
    private var opening: DatabaseOutcome<[UInt8]>?

    private init(_ connection: NWConnection, opening: DatabaseOutcome<[UInt8]>, isEncrypted: Bool, certificate: [UInt8]?) {
        self.connection = connection
        self.opening = opening
        self.isEncrypted = isEncrypted
        self.certificate = certificate
    }

    deinit { connection.forceCancel() }

    /// For how many seconds nothing has come.
    var silence: Double { ProcessInfo.processInfo.systemUptime - lock.withLock { heard } }

    /// Sends something, in the order it's asked to. A connection that can't is found out by `receive`.
    func send(_ bytes: [UInt8]) { connection.send(content: Data(bytes), completion: .contentProcessed { _ in }) }

    /// What comes next, a part of it at a time. Throws `DatabaseError.lost` when nothing more will.
    func receive() async throws -> [UInt8] {
        while true {
            let opening = lock.withLock {
                defer { self.opening = nil }
                return self.opening
            }
            let bytes: [UInt8] = try await withCheckedThrowingContinuation { done in
                if let opening { opening.wait(done) } else { Self.receive(from: connection) { bytes, _ in done.resume(with: bytes) } }
            }
            guard !bytes.isEmpty else { continue }
            lock.withLock { heard = ProcessInfo.processInfo.systemUptime }
            return bytes
        }
    }

    /// `take` also gets what macOS says went wrong, if it says so.
    private static func receive(from connection: NWConnection, _ take: @escaping @Sendable (Result<[UInt8], any Error>, NWError?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, isAll, error in
            if let data, !data.isEmpty { return take(.success([UInt8](data)), nil) }
            take(isAll || error != nil ? .failure(DatabaseError.lost) : .success([]), error)
        }
    }

    /// Hangs up at once: whoever waits for something from the server stops waiting. It can be done twice, from anywhere.
    func close() { connection.forceCancel() }

    /// Says a last thing, then hangs up.
    func close(saying bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { [connection] _ in connection.cancel() })
        // The server may never take it. Until then this has to stay: it hangs up when it goes.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { self.close() }
    }

    // MARK: Opening

    /// Reaches a server and starts encryption, in `timeout` seconds at most. `anchors` are the certificates to trust instead of this Mac's own,
    /// for tests.
    static func open(host: String, port: Int, security: DatabaseSecurity, timeout: Double, anchors: [SecCertificate]? = nil) async throws -> PostgresStream {
        try Task.checkCancellation()
        let host = host.trimmed
        guard !host.isEmpty else { throw DatabaseError.cantReach("There’s no address.") }
        guard let port = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)), port.rawValue > 0 else { throw DatabaseError.cantReach("There’s no such port.") }
        let queue = DispatchQueue(label: "DogTags.postgres"), trust = PostgresTrust(host: host, isChecked: security == .checked, anchors: anchors)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A server that's gone doesn't say so. One that's only busy still answers these.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 6
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        var negotiation: PostgresNegotiation?
        if security != .none {
            let greeting = NWProtocolFramer.Options(definition: PostgresGreeting.definition), started = PostgresNegotiation(encryption: trust.options(on: queue))
            greeting[PostgresGreeting.key] = started
            parameters.defaultProtocolStack.applicationProtocols.insert(greeting, at: 0)
            negotiation = started
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters), opening = DatabaseOutcome<[UInt8]>()
        do {
            try await start(connection, opening: opening, on: queue, timeout: timeout)
        } catch {
            connection.forceCancel()
            try Task.checkCancellation()
            throw problem(error, host: host, trust: trust, answer: negotiation?.answer)
        }
        guard security == .checked, !trust.hasPassed else {
            let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
            // Nothing is ever sent in the open that was to be encrypted.
            guard (tls != nil) == (security != .none) else {
                connection.forceCancel()
                throw DatabaseError.notEncrypted
            }
            return PostgresStream(connection, opening: opening, isEncrypted: tls != nil, certificate: tls.flatMap { firstCertificate($0.securityProtocolMetadata) })
        }
        // A connection taken up from an earlier one would skip the check. None should be: this makes sure.
        connection.forceCancel()
        throw DatabaseError.untrusted("Its certificate couldn’t be checked.")
    }

    private static func firstCertificate(_ metadata: sec_protocol_metadata_t) -> [UInt8]? {
        var certificate: [UInt8]?
        _ = sec_protocol_metadata_access_peer_certificate_chain(metadata) { link in
            guard certificate == nil else { return }
            certificate = [UInt8](SecCertificateCopyData(sec_certificate_copy_ref(link).takeRetainedValue()) as Data)
        }
        return certificate
    }

    /// Why a connection couldn't be made.
    private struct Trouble: Error {
        var error: NWError?
        /// macOS doesn't let the app onto the local network, or is still asking.
        var isDenied = false
    }

    private static func start(_ connection: NWConnection, opening: DatabaseOutcome<[UInt8]>, on queue: DispatchQueue, timeout: Double) async throws {
        let outcome = DatabaseOutcome<Void>(), denied = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                outcome.wait(done)
                connection.stateUpdateHandler = { [weak connection] state in
                    switch state {
                    case .ready: outcome.finish(.success(()))
                    case let .waiting(error):
                        // macOS would try again whenever the network changes, but somebody's waiting to hear. Only while it's asking about the
                        // local network it's given the whole time.
                        let isDenied = connection?.currentPath?.unsatisfiedReason == .localNetworkDenied
                        if isDenied { denied.withLock { $0 = true } } else { outcome.finish(.failure(Trouble(error: error))) }
                    case let .failed(error): outcome.finish(.failure(Trouble(error: error)))
                    case .cancelled: outcome.finish(.failure(CancellationError()))
                    default: break
                    }
                }
                // The only way to hear of a server that hangs up before encryption has started is to be waiting for something from it. That nobody
                // answered may be heard here first, too.
                receive(from: connection) { result, error in
                    opening.finish(result)
                    if case .failure = result { outcome.finish(.failure(Trouble(error: error ?? .posix(.ECONNRESET)))) }
                }
                queue.asyncAfter(deadline: .now() + max(timeout, 0)) { outcome.finish(.failure(Trouble(error: nil, isDenied: denied.withLock { $0 }))) }
                connection.start(queue: queue)
            }
        } onCancel: {
            outcome.finish(.failure(CancellationError()))
            connection.forceCancel()
        }
    }

    private static func problem(_ error: any Error, host: String, trust: PostgresTrust, answer: PostgresNegotiation.Answer?) -> any Error {
        if let refusal = trust.refusal { return DatabaseError.untrusted(refusal) }
        switch answer {
        case .refused: return DatabaseError.notEncrypted
        case let .problem(notice): return PostgresProblem.signingIn(notice, database: "")
        case .nonsense: return PostgresProblem.otherServer
        case .accepted, nil: break
        }
        guard let trouble = error as? Trouble else { return DatabaseError.lost }
        if trouble.isDenied {
            return DatabaseError.cantReach("macOS isn’t letting DogTags use your local network. If it’s asking, choose Allow. Otherwise turn DogTags on in System Settings ▸ Privacy & Security ▸ Local Network.")
        }
        switch trouble.error {
        case nil: return DatabaseError.timedOut
        case let .posix(code)?:
            if code == .ETIMEDOUT { return DatabaseError.timedOut }
            // It hung up when it was asked to encrypt.
            if answer != nil || [.ECONNRESET, .ENOTCONN, .EPIPE].contains(code) { return DatabaseError.lost }
            return DatabaseError.cantReach(String(cString: strerror(code.rawValue)))
        case let .dns(code)?:
            return DatabaseError.cantReach([-65554, -65538].contains(code) ? "There’s nothing called “\(host.shortened(to: 60))”" : "“\(host.shortened(to: 60))” couldn’t be looked up")
        case let .tls(status)?:
            return DatabaseError.unsupported("The encrypted connection to the server couldn’t be started: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")")
        case let other?: return DatabaseError.cantReach(other.localizedDescription)
        }
    }
}

// MARK: Encryption

/// Whether the server is the one that was asked for: its certificate has to come from somebody this Mac trusts, and be for that name.
private final class PostgresTrust: @unchecked Sendable {
    private let host: String
    private let isChecked: Bool
    private let anchors: [SecCertificate]?
    private let lock = NSLock()
    private var reason: String?
    private var isPassed = false

    init(host: String, isChecked: Bool, anchors: [SecCertificate]?) {
        self.host = host
        self.isChecked = isChecked
        self.anchors = anchors
    }

    /// Why the certificate wasn't taken.
    var refusal: String? { lock.withLock { reason } }
    var hasPassed: Bool { lock.withLock { isPassed } }

    func options(on queue: DispatchQueue) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options(), security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        // A connection that takes up an earlier one's session doesn't check the certificate again, and the earlier one may not have been asked to.
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        if IPv4Address(host) == nil, IPv6Address(host) == nil { sec_protocol_options_set_tls_server_name(security, host) }
        sec_protocol_options_set_verify_block(security, { [self] _, shown, complete in
            guard isChecked else { return complete(true) }
            let trust = sec_trust_copy_ref(shown).takeRetainedValue()
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
            if let anchors {
                SecTrustSetAnchorCertificates(trust, anchors as CFArray)
                SecTrustSetAnchorCertificatesOnly(trust, true)
            }
            let status = SecTrustEvaluateAsyncWithError(trust, queue) { [self] _, isTrusted, error in
                lock.withLock {
                    isPassed = isTrusted
                    if !isTrusted { reason = Self.words(for: error, host: host) }
                }
                complete(isTrusted)
            }
            guard status != errSecSuccess else { return }
            lock.withLock { reason = "Its certificate couldn’t be checked." }
            complete(false)
        }, queue)
        return options
    }

    private static func words(for error: CFError?, host: String) -> String {
        switch error.map({ OSStatus(truncatingIfNeeded: CFErrorGetCode($0)) }) {
        case errSecHostNameMismatch: "Its certificate is for another name than “\(host.shortened(to: 60))”."
        case errSecCertificateExpired: "Its certificate has expired."
        case errSecCertificateNotValidYet: "Its certificate isn’t valid yet: check this Mac’s date and time."
        case errSecNotTrusted, errSecCreateChainFailed, errSecInvalidRoot: "Its certificate doesn’t come from anybody this Mac trusts."
        default: error.map { CFErrorCopyDescription($0) as String } ?? "Its certificate couldn’t be checked."
        }
    }
}

/// What a server answered when it was asked to encrypt.
private final class PostgresNegotiation: @unchecked Sendable {
    enum Answer {
        case accepted
        /// It doesn't encrypt.
        case refused
        /// It has another problem altogether, such as too many connections.
        case problem(PostgresNotice)
        /// It isn't PostgreSQL, or somebody between is slipping something in before encryption starts.
        case nonsense
    }

    let encryption: NWProtocolTLS.Options
    private let lock = NSLock()
    private var recorded: Answer?

    init(encryption: NWProtocolTLS.Options) { self.encryption = encryption }

    var answer: Answer? {
        get { lock.withLock { recorded } }
        set { lock.withLock { recorded = newValue } }
    }
}

/// Asks the server to encrypt as soon as it's reached, below everything else, and has TLS begin once it says yes. On any other answer the
/// connection fails, and nothing was sent.
private final class PostgresGreeting: NWProtocolFramerImplementation {
    static let label = "PostgreSQL"
    static let definition = NWProtocolFramer.Definition(implementation: PostgresGreeting.self)
    static let key = "DogTags.negotiation"

    private var isSettled = false
    private var seen: [UInt8] = []

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        framer.writeOutput(data: Data(PostgresRequest.encryption))
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard !isSettled, let negotiation = framer.options[Self.key] as? PostgresNegotiation else { return 0 }
        var isOver = false
        while framer.parseInput(minimumIncompleteLength: 1, maximumLength: 1 << 16, parse: { [self] buffer, isAll in
            isOver = isOver || isAll
            guard let buffer, !buffer.isEmpty else { return 0 }
            seen += buffer
            return buffer.count
        }), !isOver, seen.count < 1 << 16 {}
        guard let letter = seen.first else { return isOver ? fail(framer, negotiation, nil) : 1 }
        switch letter {
        case UInt8(ascii: "S") where seen.count == 1:
            negotiation.answer = .accepted
            isSettled = true
            guard (try? framer.prependApplicationProtocol(options: negotiation.encryption)) != nil else { return fail(framer, negotiation, .nonsense) }
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
            return 0
        case UInt8(ascii: "N"): return fail(framer, negotiation, .refused)
        case UInt8(ascii: "E"):
            var inbox = PostgresInbox()
            inbox.add(seen)
            do {
                guard let message = try inbox.next() else { return isOver || seen.count >= 1 << 16 ? fail(framer, negotiation, .nonsense) : 1 }
                guard case let .refusal(notice) = message else { return fail(framer, negotiation, .nonsense) }
                return fail(framer, negotiation, .problem(notice))
            } catch {
                // One that couldn't even start on it only sends words.
                return fail(framer, negotiation, .problem(PostgresNotice(message: String(decoding: seen.dropFirst().prefix { $0 != 0 }, as: UTF8.self))))
            }
        default: return fail(framer, negotiation, .nonsense)
        }
    }

    /// Without an answer, it hung up.
    private func fail(_ framer: NWProtocolFramer.Instance, _ negotiation: PostgresNegotiation, _ answer: PostgresNegotiation.Answer?) -> Int {
        isSettled = true
        negotiation.answer = answer
        framer.markFailed(error: .posix(answer == nil ? .ECONNRESET : .EPROTO))
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        try? framer.writeOutputNoCopy(length: messageLength)
    }

    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
