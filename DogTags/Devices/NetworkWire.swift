import DogTagsKit
import Foundation
import Network

/// A connection to a printer over the network, on the port that takes jobs as they are.
nonisolated final class NetworkWire: PrinterWire, @unchecked Sendable {
    let hearsAnswers = true
    let pieceSize = 1 << 16

    private let connection: NWConnection
    let queue = DispatchQueue(label: "DogTags.network.printer")
    private let lock = NSLock()
    /// Why it ended, once it has.
    private var ending: (any Error)?
    private var isReady = false, isLettingGo = false, hasSaidAll = false

    // MARK: Reaching a printer

    /// Connects, or says in plain words why it can't. `name` is what the printer is called on screen.
    static func open(to endpoint: NWEndpoint, name: String, patience: Duration = .seconds(10)) async throws -> NetworkWire {
        // In a check, nothing past this Mac.
        guard DeviceAccess.isAllowed || endpoint.isThisMac else { throw DeviceAccess.refusal }
        let wire = NetworkWire(endpoint)
        do {
            try await wire.reach(name: name, patience: patience)
            return wire
        } catch {
            wire.connection.forceCancel()
            throw error
        }
    }

    private init(_ endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        // A printer that's switched off in the middle of a job doesn't say so. One that's only busy still answers these.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 6
        tcp.connectionDropTime = 60
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        connection = NWConnection(to: endpoint, using: parameters)
    }

    private func reach(name: String, patience: Duration) async throws {
        let clock = ContinuousClock(), end = clock.now + patience
        let outcome = Outcome()
        connection.stateUpdateHandler = { [weak self] state in self?.changed(to: state, outcome) }
        connection.start(queue: queue)
        // Some printers take one computer at a time, and refuse others meanwhile: worth another try or two.
        let nudge = Task { [connection] in
            while (try? await Task.sleep(for: .milliseconds(700))) != nil {
                if outcome.isRefused { connection.restart() }
            }
        }
        defer { nudge.cancel() }
        while true {
            switch outcome.now {
            case .ready: return
            case let .failed(error): throw NetworkTrouble.reaching(error, name: name)
            case let .waiting(error, isDenied):
                // Three seconds of refusals are enough. macOS may still be asking about the local network, so that's given the whole time.
                let isRefused = error == .posix(.ECONNREFUSED)
                if clock.now >= end || (isRefused && clock.now >= end - patience + min(patience, .seconds(3))) || (error.isNoSuchName && !isDenied) {
                    throw NetworkTrouble.reaching(error, isDenied: isDenied, name: name)
                }
            case .trying: if clock.now >= end { throw NetworkTrouble.reaching(.posix(.ETIMEDOUT), name: name) }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Where a connection that's being made has got to.
    private final class Outcome: @unchecked Sendable {
        enum State { case trying, ready, waiting(NWError, isDenied: Bool), failed(NWError) }
        private let lock = NSLock()
        private var state = State.trying
        var now: State {
            get { lock.withLock { state } }
            set { lock.withLock { state = newValue } }
        }
        var isRefused: Bool { if case .waiting(.posix(.ECONNREFUSED), _) = now { true } else { false } }
    }

    private func changed(to state: NWConnection.State, _ outcome: Outcome) {
        switch state {
        case .ready:
            lock.withLock { isReady = true }
            outcome.now = .ready
        case let .waiting(error):
            // One that had been made and has to wait again is lost: half a job can't be taken up again.
            if lock.withLock({ isReady }) { return end(error) }
            outcome.now = .waiting(error, isDenied: connection.currentPath?.unsatisfiedReason == .localNetworkDenied || error.isPolicy)
        case let .failed(error):
            outcome.now = .failed(error)
            end(error)
        case .cancelled: end(CancellationError())
        default: break
        }
    }

    private func end(_ error: any Error) {
        let isFirst = lock.withLock {
            defer { if ending == nil { ending = error } }
            return ending == nil
        }
        // Whatever is waiting on it ends too.
        if isFirst { connection.forceCancel() }
    }

    private var hasEnded: Bool { lock.withLock { ending != nil } }

    // MARK: Sending

    func write(_ piece: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            // It's finished once there's room for more, so a printer that isn't reading holds the job back here rather than in memory.
            connection.send(content: piece, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    /// How many bytes the printer hasn't said it has; nil once the connection can't tell.
    private var underway: UInt32? { (connection.metadata(definition: NWProtocolTCP.definition) as? NWProtocolTCP.Metadata)?.availableSendBuffer }

    func drain() async throws {
        var rest = 1, wasEmpty = false
        while true {
            if let ending = lock.withLock({ ending }) { throw ending }
            // One that has just been lost has nothing underway either, and only says a moment later that it's lost. By the second look, which
            // is made once `queue` has got that far, it has.
            let isEmpty = underway == 0
            if isEmpty, wasEmpty { return }
            wasEmpty = isEmpty
            await withCheckedContinuation { done in queue.asyncAfter(deadline: .now() + .milliseconds(isEmpty ? 5 : rest)) { done.resume() } }
            rest = min(rest * 2, 50)
        }
    }

    // MARK: Hearing

    func read() async throws -> Data? {
        if lock.withLock({ hasSaidAll }) { return nil }
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data?, any Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, isAll, error in
                if isAll || error != nil { lock.withLock { hasSaidAll = true } }
                if let data, !data.isEmpty { return done.resume(returning: data) }
                if let error { done.resume(throwing: error) } else { done.resume(returning: isAll ? nil : Data()) }
            }
        }
    }

    /// The network finds that out for itself, and ends the connection.
    func isThere() async -> Bool { !hasEnded }

    // MARK: Letting go

    func letGo() async {
        let isFirst = lock.withLock {
            defer { isLettingGo = true }
            return !isLettingGo
        }
        guard isFirst else { return }
        // Goodbye in good order, once the printer has everything; a job that was stopped partway ends at once.
        if !hasEnded, underway == 0 {
            let connection = connection
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await withCheckedContinuation { done in
                        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in done.resume() })
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(1))
                    // This ends the other one too, if it's still waiting.
                    if !Task.isCancelled { connection.forceCancel() }
                }
                await group.next()
                group.cancelAll()
            }
            connection.cancel()
        } else {
            connection.forceCancel()
        }
    }
}

nonisolated extension NWError {
    /// macOS's own rules stopped it: the local network permission.
    var isPolicy: Bool { if case let .dns(code) = self { code == -65570 } else { false } }
    /// There's nothing with that name.
    var isNoSuchName: Bool { if case let .dns(code) = self { [-65554, -65538].contains(code) } else { false } }
}

nonisolated extension NWEndpoint {
    /// Whether it leads back to this Mac, and nothing goes out on any network.
    var isThisMac: Bool {
        guard case let .hostPort(host, _) = self else { return false }
        return switch host {
        case let .ipv4(address): address.isLoopback
        case let .ipv6(address): address.isLoopback
        case let .name(name, _): name.lowercased() == "localhost"
        @unknown default: false
        }
    }
}

/// What the network's errors mean, in plain words.
nonisolated enum NetworkTrouble {
    static let denied = "macOS isn’t letting DogTags use your local network. If it’s asking, choose Allow. Otherwise turn DogTags on in System Settings ▸ Privacy & Security ▸ Local Network, then try again."

    static func reaching(_ error: NWError, isDenied: Bool = false, name: String) -> DirectError {
        if isDenied || error.isPolicy { return .notReached(denied) }
        if error.isNoSuchName { return .notReached("There’s nothing on the network called \(name). Check that it’s on, and that the name is right.") }
        guard case let .posix(code) = error else { return .notReached("\(name) couldn’t be reached. Check that it’s on, and on the same network as this Mac.") }
        switch code {
        case .ECONNREFUSED: return .notReached("\(name) is there, but isn’t taking prints right now. It may be busy with another computer’s. Try again in a moment.")
        case .ENETDOWN, .ENETUNREACH: return .notReached("This Mac isn’t on a network that leads to \(name).")
        case .EPERM, .EACCES: return .notReached("Something on this Mac, such as a firewall, isn’t letting DogTags reach \(name).")
        default: return .notReached("\(name) doesn’t answer. Check that it’s on, and on the same network as this Mac.")
        }
    }
}
