import Foundation
import os

/// The server refused a statement.
struct TDSRefusal: Error {
    var message: TDSServerMessage
}

/// Asks a server to stop, at any moment and from anywhere, but never before a request has gone out or after its answer has ended. A server that
/// goes on regardless is hung up on, so whoever asks next doesn't wait for it.
private final class TDSBrake: Sendable {
    /// How many seconds a server has to stop.
    static let patience = 10.0

    private enum State: Sendable {
        case resting, running, braking, ended
    }

    private let stream: TDSStream
    private let state = OSAllocatedUnfairLock(initialState: State.resting)

    init(_ stream: TDSStream) { self.stream = stream }

    /// Sends the request, unless it's to stop already. Each packet goes on its own: a server hangs up on two in one TLS record.
    func start(_ request: [[UInt8]]) throws {
        try state.withLock { state in
            guard case .resting = state else { throw CancellationError() }
            state = .running
            for packet in request { stream.send(packet) }
        }
    }

    func stop() {
        let isAsked = state.withLock { state in
            switch state {
            case .resting: state = .ended
            case .running:
                state = .braking
                stream.send(TDSPackets.attention.joined().map { $0 })
                return true
            case .braking, .ended: break
            }
            return false
        }
        guard isAsked else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            if let self, isStopping { stream.end(.timedOut) }
        }
    }

    var isStopping: Bool { state.withLock { $0 == .braking } }

    /// Called when an answer has ended. True unless the server still has to say that it stopped.
    func end(hasStopped: Bool) -> Bool {
        state.withLock { state in
            if case .braking = state, !hasStopped { return false }
            state = .ended
            return true
        }
    }
}

/// One connection to a server, signed in or about to be. It does one thing after another, in the order they're asked for.
actor TDSConnection {
    /// The longest a server may say nothing, and everything asked for at once may take, in seconds.
    private static let longestSilence = 120.0, longestRequest = 1800.0

    /// What came of signing in.
    enum Entry: Sendable {
        case signedIn
        case sentOn(host: String, port: Int, database: String?)
        case refused([TDSServerMessage])
    }

    private let stream: TDSStream
    private var splitter = TDSPacketSplitter()
    private var packetSize = TDSPackets.firstSize
    /// The transaction requests belong to; 0 for none.
    private var transaction: UInt64 = 0
    /// Ends when everything asked for so far has.
    private var last: Task<Void, Never>?

    init(_ stream: TDSStream) { self.stream = stream }

    // MARK: Signing in

    /// Asks the first question where TLS comes before it.
    func ask(instance: String) async throws {
        send(TDSPrelogin.question(.notSupported, instance: instance), as: .prelogin)
        var payload: [UInt8] = []
        while true {
            let packet = try await packet(within: Self.longestSilence)
            payload += packet.payload
            guard payload.count < 1 << 16 else { throw TDSError.nonsense }
            if packet.isLast { break }
        }
        guard try TDSPrelogin.answer(payload).isRightInstance else {
            throw TDSOpenError(stage: .wrongInstance, error: .cantReach("Another instance of SQL Server has that port."))
        }
    }

    func signIn(_ login: TDSLogin) async throws -> Entry {
        var windows = login.domain.map { TDSNTLM(user: login.user, domain: $0, password: login.password) }
        send(login.message(windows: windows == nil ? [] : TDSNTLM.hello), as: .login)
        while true {
            var version: UInt32?, route: Entry?, refusals: [TDSServerMessage] = [], challenge: [UInt8]?
            try await read(until: .now + .seconds(Self.longestSilence)) { token in
                switch token {
                case let .signedIn(agreed): version = agreed
                case let .route(host, port, database): route = .sentOn(host: host, port: port, database: database)
                case let .message(message) where message.isError: if refusals.count < 10 { refusals.append(message) }
                case let .challenge(bytes): challenge = bytes
                default: break
                }
            }
            if let route { return route }
            if let version {
                guard version >= TDSLogin.version74 || version == TDSLogin.version80 else {
                    throw DatabaseError.unsupported("The server is older than SQL Server 2012, which DogTags can’t read from.")
                }
                return .signedIn
            }
            // One question, one answer: a server that keeps asking wants something else.
            guard refusals.isEmpty, let challenge, let answer = try windows?.answer(to: challenge) else { return .refused(refusals) }
            windows = nil
            send(answer, as: .windowsSignIn)
        }
    }

    // MARK: Turns

    /// Does `work` when everything asked for before has ended. If the one who asks is canceled, they needn't wait for the server to stop.
    func inTurn<Value: Sendable>(_ work: @escaping @Sendable (isolated TDSConnection) async throws -> Value) async throws -> Value {
        let before = last
        let task = Task {
            await before?.value
            try Task.checkCancellation()
            return try await work(self)
        }
        last = Task { _ = await task.result }
        return try await task.answer()
    }

    /// Closes the connection, whatever it's doing. The server undoes what's open.
    func close() async { stream.close() }

    // MARK: Requests

    /// Runs `sql` and hands on the columns and rows of its results, until `take` returns false: then the server is asked to stop. When the task
    /// is canceled it is too, unless `isTidying`.
    func run(_ sql: String, isTidying: Bool = false, _ take: (TDSToken) throws -> Bool = { _ in true }) async throws {
        var request = TDSWriter()
        // What comes before every statement: which transaction it belongs to, and that nothing else is going on.
        request.number(UInt32(22))
        request.number(UInt32(18))
        request.number(UInt16(2))
        request.number(transaction)
        request.number(UInt32(1))
        request.text(sql)
        let packets = TDSPackets.split(request.bytes, as: .batch, size: packetSize)
        let brake = TDSBrake(stream)
        var refusal: TDSServerMessage?, problem: (any Error)?, hasStopped = false
        try await withTaskCancellationHandler {
            try brake.start(packets)
            let end = ContinuousClock.now + .seconds(Self.longestRequest)
            repeat {
                try await read(until: end, brake: brake) { token in
                    switch token {
                    case let .message(message) where message.isError: refusal = refusal ?? message
                    case let .done(done): if done.isStopped { hasStopped = true }
                    case .columns, .row:
                        guard problem == nil, !brake.isStopping else { break }
                        do {
                            if try !take(token) { brake.stop() }
                        } catch {
                            problem = error
                            brake.stop()
                        }
                    default: break
                    }
                }
            } while !brake.end(hasStopped: hasStopped)
        } onCancel: {
            if !isTidying { brake.stop() }
        }
        if let problem { throw problem }
        if !isTidying { try Task.checkCancellation() }
        if let refusal { throw TDSRefusal(message: refusal) }
    }

    // MARK: Messages

    private func send(_ payload: [UInt8], as type: TDSMessage) {
        for packet in TDSPackets.split(payload, as: type, size: TDSPackets.firstSize) { stream.send(packet) }
    }

    /// Reads one message of the server's, token by token. If that fails, there's no telling what comes next: the connection is closed.
    private func read(until end: ContinuousClock.Instant, brake: TDSBrake? = nil, _ take: (TDSToken) throws -> Void) async throws {
        var reader = TDSTokenReader(), end = end, isStopping = false
        do {
            while true {
                while let token = try reader.next() {
                    if case let .packetSize(size) = token { packetSize = size }
                    if case let .transaction(descriptor) = token { transaction = descriptor }
                    try take(token)
                }
                if reader.isWhole { return }
                if !isStopping, brake?.isStopping == true {
                    isStopping = true
                    reader.passesRows = true
                    end = min(end, .now + .seconds(TDSBrake.patience))
                }
                let left = ContinuousClock.now.duration(to: end)
                guard left > .zero else { throw DatabaseError.timedOut }
                reader.add(try await packet(within: min(Double(left.components.seconds) + 1, Self.longestSilence)))
            }
        } catch {
            stream.end(error as? DatabaseError ?? .lost)
            throw error is TDSError ? DatabaseError.lost : error
        }
    }

    private func packet(within seconds: Double) async throws -> TDSPacket {
        while true {
            if let packet = try splitter.next() {
                guard packet.type == TDSMessage.answer.rawValue else { throw TDSError.nonsense }
                return packet
            }
            splitter.add(try await stream.receive(within: seconds))
        }
    }
}
