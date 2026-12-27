import Foundation
import Network
import os
import Security

/// How a connection is encrypted.
enum TDSEncryption: Hashable, Sendable {
    /// The way of TDS 7: DogTags asks first, and the TLS handshake travels in the same packets as the question.
    case asked(checksCertificate: Bool, takesOldVersions: Bool)
    /// Not at all.
    case none
    /// The way of TDS 8: TLS before anything else.
    case first(checksCertificate: Bool)

    var checksCertificate: Bool {
        switch self {
        case let .asked(checks, _), let .first(checks): checks
        case .none: false
        }
    }
}

/// Why a connection didn't open: what a person hears, and how far it got, which says whether another way is worth trying.
struct TDSOpenError: Error {
    enum Stage: Hashable, Sendable {
        case connecting
        /// The server took the connection, and closed it or kept silent instead of answering the first question.
        case asking
        /// Something else than a SQL Server answered it.
        case answering
        /// It can't encrypt, or won't do without.
        case disagreeing
        /// It has the port of another instance.
        case wrongInstance
        case encrypting
    }

    var stage: Stage
    var error: DatabaseError
}

/// The bytes that go to a server and come from it, over TCP, encrypted or not.
final class TDSStream: Sendable {
    /// How long a server may take to answer the first question.
    private static let patience = 8000
    private static let mostAtOnce = 256 << 10

    private struct State: Sendable {
        var ended: DatabaseError?
        var waiting: TDSOnce<[UInt8]>?
    }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let state = OSAllocatedUnfairLock(initialState: State())

    private init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    deinit { connection.forceCancel() }

    // MARK: Opening

    /// Connects, asks what the server can do and starts encrypting. With `instance`, it's an error when another one answers.
    static func open(host: String, port: Int, encryption: TDSEncryption, instance: String = "") async throws -> TDSStream {
        guard let port = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)), port != 0 else {
            throw TDSOpenError(stage: .connecting, error: .cantReach("Ports go from 1 to 65535."))
        }
        let queue = DispatchQueue(label: "DogTags.sqlserver")
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let trust = TDSTrust(host: host), negotiation: TDSNegotiation?, parameters: NWParameters
        if case .first = encryption {
            negotiation = nil
            parameters = NWParameters(tls: trust.options(for: encryption, on: queue), tcp: tcp)
        } else {
            let asked = TDSNegotiation(question: TDSPrelogin.question(encryption == .none ? .notSupported : .on, instance: instance),
                                       tls: encryption == .none ? nil : trust.options(for: encryption, on: queue), patience: patience)
            let framer = NWProtocolFramer.Options(definition: TDSPreloginFramer.definition)
            framer[TDSPreloginFramer.key] = asked
            negotiation = asked
            parameters = NWParameters(tls: nil, tcp: tcp)
            parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters), opened = TDSOnce<Void>()
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .ready: opened.give(.success(()))
            // It waits for the network to change, which nobody else would wait for.
            case let .failed(error), let .waiting(error):
                let isKept = connection?.currentPath?.unsatisfiedReason == .localNetworkDenied
                opened.give(.failure(Self.failure(error, isKeptFromNetwork: isKept, negotiation: negotiation, trust: trust)))
            case .cancelled: opened.give(.failure(CancellationError()))
            default: break
            }
        }
        connection.start(queue: queue)
        do {
            try await withTaskCancellationHandler {
                try await opened.value()
            } onCancel: {
                opened.give(.failure(CancellationError()))
            }
            // Whatever happened inside macOS' TLS, a certificate that nobody looked at isn't trusted.
            if encryption.checksCertificate, !trust.isTrusted { throw TDSOpenError(stage: .encrypting, error: .untrusted("")) }
        } catch {
            connection.stateUpdateHandler = nil
            connection.forceCancel()
            throw error
        }
        connection.stateUpdateHandler = nil
        return TDSStream(connection: connection, queue: queue)
    }

    private static func failure(_ error: NWError, isKeptFromNetwork: Bool, negotiation: TDSNegotiation?, trust: TDSTrust) -> TDSOpenError {
        if let why = trust.problem { return TDSOpenError(stage: .encrypting, error: .untrusted(why)) }
        if let error = negotiation?.failure { return error }
        if case let .tls(status) = error {
            // Said by this Mac, or by the server, when they have no version of TLS in common.
            guard [errSSLPeerProtocolVersion, errSSLNegotiation, errSSLPeerHandshakeFail, errSSLPeerInsufficientSecurity].contains(status) else {
                return TDSOpenError(stage: .encrypting, error: .cantReach("The encrypted connection couldn’t be made."))
            }
            return TDSOpenError(stage: .encrypting, error: .unsupported("""
            The server only knows ways of encrypting that aren’t safe any more. Ask whoever looks after it to turn on TLS 1.2.
            """))
        }
        if let negotiation, negotiation.wasAsked {
            return TDSOpenError(stage: negotiation.wasAnswered ? .encrypting : .asking, error: .cantReach("It closed the connection."))
        }
        guard !isKeptFromNetwork else {
            return TDSOpenError(stage: .connecting, error: .cantReach("""
            macOS keeps DogTags from the local network. Allow it in System Settings, under Privacy & Security.
            """))
        }
        let why = switch error {
        case .dns: "No server has that name."
        case let .posix(code): String(cString: strerror(code.rawValue)) + "."
        default: ""
        }
        return TDSOpenError(stage: .connecting, error: .cantReach(why))
    }

    // MARK: Sending and receiving

    /// Sends `bytes`, in the order of the calls. If that fails, receiving says so.
    func send(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    /// What comes next. When nothing does in `seconds`, or the server has closed the connection, it's of no more use.
    func receive(within seconds: Double) async throws -> [UInt8] {
        let received = TDSOnce<[UInt8]>()
        let ended = state.withLock { state in
            state.waiting = received
            return state.ended
        }
        if let ended { throw ended }
        let alarm = DispatchWorkItem { [weak self] in self?.end(.timedOut) }
        queue.asyncAfter(deadline: .now() + max(seconds, 0), execute: alarm)
        defer { alarm.cancel() }
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.mostAtOnce) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                received.give(.success([UInt8](data)))
            } else {
                received.give(isComplete || error != nil ? .failure(DatabaseError.lost) : .success([]))
            }
        }
        return try await received.value()
    }

    /// Ends the connection at once. Whoever waits for something hears why.
    func end(_ error: DatabaseError) {
        let waiting = state.withLock { state in
            state.ended = state.ended ?? error
            return state.waiting
        }
        waiting?.give(.failure(error))
        connection.forceCancel()
    }

    /// Closes the connection, telling the server.
    func close() {
        let waiting = state.withLock { state in
            state.ended = state.ended ?? .lost
            return state.waiting
        }
        waiting?.give(.failure(DatabaseError.lost))
        connection.cancel()
    }
}

// MARK: Certificates

/// Checks a server's certificate, if it's to be checked, and remembers what came of it.
final class TDSTrust: Sendable {
    /// Certificates to trust besides the Mac's own: tests' own, which nobody installs.
    @TaskLocal static var anchors: [Data] = []

    private struct State: Sendable {
        var isTrusted = false
        var problem: String?
    }

    private let host: String
    private let anchors = TDSTrust.anchors
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(host: String) { self.host = host }

    var isTrusted: Bool { state.withLock { $0.isTrusted } }
    /// Why the certificate isn't trusted.
    var problem: String? { state.withLock { $0.problem } }

    func options(for encryption: TDSEncryption, on queue: DispatchQueue) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options(), security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        switch encryption {
        case .first: sec_protocol_options_add_tls_application_protocol(security, "tds/8.0")
        case let .asked(_, takesOldVersions):
            // TDS 7's handshake has the steps of TLS 1.2 and before, one after the other. SQL Server 2014 without its updates only knows TLS 1.0,
            // which is better than nothing where nothing would do.
            if takesOldVersions, let oldest = tls_protocol_version_t(rawValue: 0x0301) { sec_protocol_options_set_min_tls_protocol_version(security, oldest) }
            sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
            sec_protocol_options_set_tls_false_start_enabled(security, false)
        case .none: break
        }
        // A session taken up again would skip the certificate.
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        if IPv4Address(host) == nil, IPv6Address(host) == nil { sec_protocol_options_set_tls_server_name(security, host) }
        let checks = encryption.checksCertificate
        sec_protocol_options_set_verify_block(security, { [self] _, trust, complete in
            guard checks else { return complete(true) }
            check(sec_trust_copy_ref(trust).takeRetainedValue(), on: queue, complete)
        }, queue)
        return options
    }

    private func check(_ trust: SecTrust, on queue: DispatchQueue, _ complete: @escaping sec_protocol_verify_complete_t) {
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
        if !anchors.isEmpty { SecTrustSetAnchorCertificates(trust, anchors.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) } as CFArray) }
        let status = SecTrustEvaluateAsyncWithError(trust, queue) { [self] _, isTrusted, error in
            state.withLock { state in
                state.isTrusted = isTrusted
                if !isTrusted { state.problem = Self.reason(error, host: host) }
            }
            complete(isTrusted)
        }
        guard status != errSecSuccess else { return }
        state.withLock { $0.problem = "" }
        complete(false)
    }

    private static func reason(_ error: CFError?, host: String) -> String {
        switch OSStatus(truncatingIfNeeded: error.map(CFErrorGetCode) ?? 0) {
        case errSecHostNameMismatch: "It’s for another server than \(host)."
        case errSecCertificateExpired: "It has expired."
        case errSecCertificateNotValidYet: "It isn’t valid yet."
        default: "Nobody this Mac trusts has signed it."
        }
    }
}

// MARK: Agreeing on encryption

/// What the framer asks and what came of it, for whoever opens the connection.
///
/// It's safe to share: `tls` is only used by the framer, on the connection's queue, and the rest is behind a lock or never changes.
private final class TDSNegotiation: @unchecked Sendable {
    private struct State: Sendable {
        var wasAsked = false
        var wasAnswered = false
        var failure: TDSOpenError?
    }

    let question: [UInt8]
    /// Nil when nothing is to be encrypted.
    let tls: NWProtocolTLS.Options?
    /// How many milliseconds the answer may take.
    let patience: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(question: [UInt8], tls: NWProtocolTLS.Options?, patience: Int) {
        self.question = question
        self.tls = tls
        self.patience = patience
    }

    var wasAsked: Bool { state.withLock { $0.wasAsked } }
    var wasAnswered: Bool { state.withLock { $0.wasAnswered } }
    var failure: TDSOpenError? { state.withLock { $0.failure } }

    func ask() { state.withLock { $0.wasAsked = true } }
    func answer() { state.withLock { $0.wasAnswered = true } }
    func fail(_ stage: TDSOpenError.Stage, _ error: DatabaseError) { state.withLock { $0.failure = TDSOpenError(stage: stage, error: error) } }
}

/// Asks the first question below everything else and reads the answer. If the two agree to encrypt, it puts TLS above itself, and carries what
/// TLS says in packets of the same kind until the handshake is over; from then on it lets everything through.
private final class TDSPreloginFramer: NWProtocolFramerImplementation {
    static let label = "TDS"
    static let definition = NWProtocolFramer.Definition(implementation: TDSPreloginFramer.self)
    static let key = "DogTags.negotiation"

    private enum Phase {
        case asking, shaking, open
    }

    private var phase = Phase.asking
    private var negotiation: TDSNegotiation?
    private var answer: [UInt8] = []
    /// What TLS has given that isn't a whole record yet, and the records that go out together.
    private var records: [UInt8] = []
    private var flight: [UInt8] = []
    /// The record after this one ends the flight.
    private var changesCipher = false

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        guard let negotiation = framer.options[Self.key] as? TDSNegotiation else { return .ready }
        self.negotiation = negotiation
        for packet in TDSPackets.split(negotiation.question, as: .prelogin, size: TDSPackets.firstSize) { framer.writeOutput(data: Data(packet)) }
        negotiation.ask()
        framer.scheduleWakeup(wakeupTime: .milliseconds(UInt64(negotiation.patience)))
        return .willMarkReady
    }

    func wakeup(framer: NWProtocolFramer.Instance) {
        if phase == .asking { fail(framer, .asking, .timedOut) }
    }

    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}

    private func fail(_ framer: NWProtocolFramer.Instance, _ stage: TDSOpenError.Stage, _ error: DatabaseError) {
        phase = .open
        negotiation?.fail(stage, error)
        framer.markFailed(error: .posix(.EPROTO))
    }

    // MARK: In

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while phase != .open {
            var header: [UInt8] = [], packet: [UInt8] = []
            _ = framer.parseInput(minimumIncompleteLength: TDSPackets.headerSize, maximumLength: TDSPackets.headerSize) { buffer, _ in
                if let buffer, buffer.count >= TDSPackets.headerSize { header = Array(buffer) }
                return 0
            }
            guard header.count == TDSPackets.headerSize else { return TDSPackets.headerSize }
            let length = Int(header[2]) << 8 | Int(header[3])
            // An answer has the kind of every answer, and some servers' has the question's.
            guard length >= TDSPackets.headerSize, [TDSMessage.answer.rawValue, TDSMessage.prelogin.rawValue].contains(header[0]) else {
                // TLS' own way to say it doesn't understand comes from a server that wants TLS before the question.
                let wantsTLS = phase == .asking && header[0] == 0x15
                fail(framer, wantsTLS ? .asking : phase == .asking ? .answering : .encrypting, .cantReach("What answers there isn’t a SQL Server."))
                return 0
            }
            _ = framer.parseInput(minimumIncompleteLength: length, maximumLength: length) { buffer, _ in
                guard let buffer, buffer.count >= length else { return 0 }
                packet = Array(buffer)
                return length
            }
            guard packet.count == length else { return length }
            let payload = packet.dropFirst(TDSPackets.headerSize)
            if phase == .shaking {
                if !payload.isEmpty { framer.deliverInput(data: Data(payload), message: NWProtocolFramer.Message(instance: framer), isComplete: false) }
            } else {
                answer += payload
                if header[1] & 1 != 0 { agree(framer) } else if answer.count > 1 << 16 { fail(framer, .answering, .cantReach("")) }
            }
        }
        return 0
    }

    private func agree(_ framer: NWProtocolFramer.Instance) {
        guard let negotiation else { return }
        guard let answer = try? TDSPrelogin.answer(answer) else {
            return fail(framer, .answering, .cantReach("What answers there isn’t a SQL Server."))
        }
        negotiation.answer()
        guard answer.isRightInstance else { return fail(framer, .wrongInstance, .cantReach("Another instance of SQL Server has that port.")) }
        let encrypts = answer.encryption == .on || answer.encryption == .required
        guard let tls = negotiation.tls else {
            guard !encrypts else { return fail(framer, .disagreeing, .cantReach("The server only takes encrypted connections.")) }
            phase = .open
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
            return
        }
        guard encrypts else { return fail(framer, .disagreeing, .notEncrypted) }
        do {
            try framer.prependApplicationProtocol(options: tls)
            phase = .shaking
            framer.markReady()
        } catch {
            fail(framer, .encrypting, .cantReach("The encrypted connection couldn’t be made."))
        }
    }

    // MARK: Out

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        guard phase == .shaking else {
            try? framer.writeOutputNoCopy(length: messageLength)
            return
        }
        _ = framer.parseOutput(minimumIncompleteLength: messageLength, maximumLength: messageLength) { buffer, _ in
            records += buffer ?? UnsafeMutableRawBufferPointer(start: nil, count: 0)
            return buffer?.count ?? 0
        }
        while records.count >= 5 {
            // A record of data: the handshake is over, on both sides.
            if records[0] == 0x17 {
                send(framer)
                phase = .open
                framer.passThroughInput()
                framer.passThroughOutput()
                framer.writeOutput(data: Data(records))
                records = []
                return
            }
            let length = 5 + (Int(records[3]) << 8 | Int(records[4]))
            guard records.count >= length else { return }
            let kind = records[0], isHello = kind == 0x16 && length > 5 && records[5] == 1
            flight += records.prefix(length)
            records.removeFirst(length)
            // What belongs together goes together: the hello alone, everything up to the first encrypted record, and what goes wrong.
            if isHello || kind == 0x15 || kind == 0x16 && changesCipher { send(framer) }
            changesCipher = kind == 0x14
        }
    }

    private func send(_ framer: NWProtocolFramer.Instance) {
        guard !flight.isEmpty else { return }
        for packet in TDSPackets.split(flight, as: .prelogin, size: TDSPackets.firstSize) { framer.writeOutput(data: Data(packet)) }
        flight = []
    }
}
