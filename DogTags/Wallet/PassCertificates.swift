import DogTagsKit
import Foundation
import Observation

/// Certificates for passes, for the app: which there are, which one was chosen on this Mac, and what signs with it. The badge never says.
///
/// The Keychain is looked through only when somebody opens the choice of them. Exporting asks it for the one that was chosen, and nothing else does.
@Observable
final class PassCertificates {
    static let shared = PassCertificates(store: KeyStores.isDebugLaunch ? MemoryPassCertificateStore() : KeychainPassCertificateStore())

    enum Phase: Equatable {
        /// Nobody has asked for them yet.
        case notAsked
        case loading
        case ready
        case refused(PassCertificateError)
    }

    private(set) var phase = Phase.notAsked
    /// The certificates on this Mac: those that are good now first, the one that's good longest at the top.
    private(set) var certificates: [PassCertificate] = []
    /// The one that passes are signed with, as it was when it was chosen. Whether it's still here, the Keychain says when it's to sign.
    private(set) var chosen: PassCertificate?

    @ObservationIgnored let store: any PassCertificateStore
    /// Remembers what's chosen for the next time.
    @ObservationIgnored private let remember: (PassCertificate?) -> Void
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// The Keychain can wait on a question to the person, so it's a thread of its own.
    @ObservationIgnored private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.pass-certificates", qos: .userInitiated)

    init(store: any PassCertificateStore, chosen: PassCertificate? = PassCertificateChoice.certificate,
         remember: @escaping (PassCertificate?) -> Void = { PassCertificateChoice.certificate = $0 }) {
        self.store = store
        self.remember = remember
        self.chosen = chosen
    }

    var isTemporary: Bool { store.isTemporary }
    func certificate(_ id: PassCertificate.ID) -> PassCertificate? { certificates.first { $0.id == id } }

    /// Looks at what's there, each time it's asked: certificates come and go in Keychain Access too. True once it's known.
    @discardableResult
    func load() async -> Bool {
        if loading == nil {
            if phase != .ready { phase = .loading }
            loading = Task {
                do { try await refresh() } catch { phase = .refused(Self.problem(error)) }
                loading = nil
            }
        }
        await loading?.value
        return phase == .ready
    }

    private func refresh() async throws {
        let found = try await run { [store] in try store.certificates() }, now = Date()
        certificates = found.sorted { one, other in
            let isGood = (one.trouble(on: now) == nil, other.trouble(on: now) == nil)
            guard isGood.0 == isGood.1 else { return isGood.0 }
            return (other.goodUntil, one.issuer.passType, one.id) < (one.goodUntil, other.issuer.passType, other.id)
        }
        phase = .ready
    }

    func choose(_ certificate: PassCertificate) {
        chosen = certificate
        remember(certificate)
    }

    /// What signs with a certificate, as it is in the Keychain now, tried out on something that's no pass. So whatever's in the way, macOS's own
    /// question about the key among it, comes up before anybody's pass is made.
    func signer(for certificate: PassCertificate, on date: Date = Date()) async throws -> PassSigner {
        try await run { [store] in
            guard let signer = try store.signer(for: certificate.id) else { throw PassCertificateError.gone }
            let one = PassSigner(signer)
            try one.tryOut(on: date)
            return one
        }
    }

    /// What's in a file, without keeping any of it.
    func look(in file: Data, password: String) async throws -> PassCertificate { try await run { [store] in try store.look(in: file, password: password) } }

    /// Keeps what's in a file.
    func keep(_ file: Data, password: String) async throws -> PassCertificate {
        let kept = try await run { [store] in try store.keep(file, password: password) }
        try await refresh()
        return kept
    }

    /// Runs slow work with the certificates, off the main thread.
    private func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    static func problem(_ error: any Error) -> PassCertificateError {
        error as? PassCertificateError ?? (error as? KeyStoreError).map(PassCertificateError.keychain) ?? .keychain(.damaged)
    }
}

/// Which certificate passes were signed with last, for this Mac: what's public in it, to say whose it is without looking through the Keychain.
enum PassCertificateChoice {
    private static let key = "WalletPassCertificate"

    static var certificate: PassCertificate? {
        get { KeyStores.isDebugLaunch ? nil : UserDefaults.standard.dictionary(forKey: key).flatMap(certificate(from:)) }
        set {
            // What's tried out in a check isn't anybody's choice.
            guard !KeyStores.isDebugLaunch else { return }
            UserDefaults.standard.set(newValue.map(preference), forKey: key)
        }
    }

    static func preference(of certificate: PassCertificate) -> [String: Any] {
        ["id": certificate.id, "passType": certificate.issuer.passType, "team": certificate.issuer.team, "organization": certificate.organization,
         "goodFrom": certificate.goodFrom, "goodUntil": certificate.goodUntil]
    }

    static func certificate(from preference: [String: Any]) -> PassCertificate? {
        guard let id = preference["id"] as? String, let type = preference["passType"] as? String, let team = preference["team"] as? String,
              let from = preference["goodFrom"] as? Date, let until = preference["goodUntil"] as? Date else { return nil }
        return PassCertificate(id: id, issuer: WalletIssuer(passType: type, team: team), organization: preference["organization"] as? String ?? "", goodFrom: from, goodUntil: until)
    }
}
