import DogTagsKit
import Foundation
import Observation

/// The signing keys, for the app: reads them from where they're kept the first time they're needed, fills the keyring codes are signed and
/// checked with, and keeps every change. A key is kept before it's ever used, so nothing is signed with one that would be lost.
///
/// Nobody who doesn't use signed codes ever has the Keychain read for them.
@Observable
final class SigningKeys {
    /// The app's own, which badges are drawn and printed with.
    static let shared: SigningKeys = {
        let keys = SigningKeys(store: KeyStores.usual(), keyring: .shared)
        keys.onChange = { BadgeWindowController.redrawSignedCodes() }
        return keys
    }()

    enum Phase: Equatable {
        /// Nothing has needed them yet.
        case notAsked
        case loading
        case ready
        case refused(KeyStoreError)
    }

    private(set) var phase = Phase.notAsked
    /// The keys on this Mac, oldest first.
    private(set) var keys: [SigningKey] = []
    /// The keys that are kept but couldn't be read.
    private(set) var troubles: [KeyTrouble] = []

    @ObservationIgnored let store: any KeyStore
    @ObservationIgnored let keyring: SigningKeyring
    /// Told each time keys come, go, or change.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var refreshIsDue = false
    /// Where the keys are read, kept, locked and unlocked, one thing at a time. The Keychain can wait on a question to the person, so it's a
    /// thread of its own.
    @ObservationIgnored private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.signing-keys", qos: .userInitiated)

    init(store: any KeyStore, keyring: SigningKeyring) {
        self.store = store
        self.keyring = keyring
        // A keyring says so on whichever thread changed it.
        observer = NotificationCenter.default.addObserver(forName: SigningKeyring.didChange, object: keyring, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.keyringChanged() }
        }
    }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    /// The keys that this Mac can sign with.
    var signers: [SigningKey] { keys.filter(\.canSign) }
    var isTemporary: Bool { store.isTemporary }
    var isReady: Bool { phase == .ready }
    /// Whether it isn't known yet which keys there are.
    var isWaiting: Bool { phase == .notAsked || phase == .loading }

    func key(_ id: SigningKeyID) -> SigningKey? { keys.first { $0.id == id } }
    func trouble(_ id: SigningKeyID) -> KeyTrouble? { troubles.first { $0.id == id } }

    // MARK: Reading them

    /// Reads the keys, if that hasn't been done. True once they're at hand; false when they were refused, which only `tryAgain` asks about
    /// again.
    @discardableResult
    func load() async -> Bool {
        if phase == .notAsked { start() }
        await loading?.value
        return isReady
    }

    /// Reads them once more: after a refusal, or when some couldn't be read.
    @discardableResult
    func tryAgain() async -> Bool {
        if loading == nil { start() }
        await loading?.value
        return isReady
    }

    private func start() {
        let store = store, keyring = keyring
        // Keys already at hand go on being used meanwhile.
        if phase != .ready { phase = .loading }
        loading = Task {
            do {
                let troubles = try await run { () throws -> [KeyTrouble] in
                    var (kept, troubles) = try store.keys()
                    kept.sort { ($0.key.created, $0.key.id.rawValue) < ($1.key.created, $1.key.id.rawValue) }
                    for item in kept {
                        do {
                            try Self.add(item, to: keyring)
                        } catch {
                            troubles.append(KeyTrouble(id: item.key.id, name: item.key.name, error: .damaged))
                        }
                    }
                    return troubles
                }
                self.troubles = troubles.sorted { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
                phase = .ready
            } catch {
                // What was read before is still at hand, and still right.
                if phase != .ready { phase = .refused(error as? KeyStoreError ?? .damaged) }
            }
            loading = nil
            refresh()
        }
    }

    private func keyringChanged() {
        // Many keys come at once when they're read. They're looked at together.
        guard !refreshIsDue else { return }
        refreshIsDue = true
        DispatchQueue.main.async { self.refresh() }
    }

    private func refresh() {
        refreshIsDue = false
        keys = keyring.keys.sorted { ($0.created, $0.name, $0.id.rawValue) < ($1.created, $1.name, $1.id.rawValue) }
        onChange()
    }

    /// Runs slow work with the keys, off the main thread.
    private func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    /// The same, for work that needs the keys to be there, and shows what it did at once.
    private func change<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        guard await load() else {
            if case let .refused(error) = phase { throw error }
            throw KeyStoreError.damaged
        }
        defer { refresh() }
        return try await run(work)
    }

    // MARK: Changing them

    /// The most characters a key's name has: what a key's file has room for.
    nonisolated static let longestName = 100

    /// A name as it's kept: on one line, no longer than there's room for, with nothing in it that can't be seen. Nil when there's nothing
    /// in it at all.
    nonisolated static func tidy(_ name: String) -> String? {
        let line = CodeAnswer.shown(String(name.prefix(longestName)))
        return line.isEmpty ? nil : line
    }

    /// What a key without a name is called.
    nonisolated static let usualName = "Signing Key"

    /// A key out of a file, with a name fit to show: whoever made the file wrote it.
    nonisolated static func tidy(_ key: SigningKey) -> SigningKey {
        var key = key
        key.name = tidy(key.name) ?? usualName
        return key
    }

    /// Makes a key and keeps it.
    func makeKey(named name: String) async throws -> SigningKey {
        let name = Self.tidy(name) ?? Self.usualName
        return try await change { [store, keyring] in
            // Out of sight until it's kept.
            let bench = SigningKeyring(), key = bench.makeKey(named: name)
            let kept = KeptKey(key, privateKey: bench.privateKey(key.id))
            try store.keep(kept)
            return try Self.add(kept, to: keyring)
        }
    }

    func rename(_ id: SigningKeyID, to name: String) async throws {
        guard let name = Self.tidy(name), name != key(id)?.name else { return }
        try await change { [store, keyring] in
            guard var key = keyring.key(id) else { return }
            key.name = name
            try Self.add(Self.keep(key, in: store, keyring), to: keyring)
            keyring.rename(id, to: name)
        }
    }

    /// Deletes a key, or one that couldn't be read. With `keepingPublicHalf`, only the half that signs goes.
    func delete(_ id: SigningKeyID, keepingPublicHalf: Bool = false) async throws {
        try await change { [store, keyring] in
            guard keepingPublicHalf, let key = keyring.key(id) else {
                try store.remove(id)
                return keyring.remove(id)
            }
            let half = KeptKey(key, privateKey: nil)
            try store.keep(half)
            keyring.remove(id)
            try Self.add(half, to: keyring)
        }
        troubles.removeAll { $0.id == id }
    }

    /// Adds a key that checks codes, from its file. One that's here already is left as it is.
    @discardableResult
    func add(_ key: SigningKey) async throws -> SigningKey {
        // Which ones couldn't be read is known only once the keys have been.
        await load()
        return try await change { [store, keyring, troubles] in
            if let known = keyring.key(key.id) {
                guard known.publicKey == key.publicKey else { throw SigningKeyError.idTaken }
                return known
            }
            // It may be here with its private half, which couldn't be read. This would take its place.
            guard !troubles.contains(where: { $0.id == key.id }) else { throw KeyAddingError.hereButUnread }
            return try Self.add(Self.keep(Self.tidy(key), in: store, keyring), to: keyring)
        }
    }

    /// Unlocks a backup and adds its key, to sign with. It takes about half a second.
    @discardableResult
    func restore(_ backup: LockedKey, password: String) async throws -> SigningKey {
        let key = try await change { [store, keyring] in
            let privateKey = try backup.privateKey(password: password)
            // One that's here to check with goes by the name it has here.
            let known = keyring.key(backup.key.id)
            guard known == nil || known?.publicKey == backup.key.publicKey else { throw SigningKeyError.idTaken }
            let whole = KeptKey(known ?? Self.tidy(backup.key), privateKey: privateKey)
            try store.keep(whole)
            return try Self.add(whole, to: keyring)
        }
        troubles.removeAll { $0.id == key.id }
        return key
    }

    /// A backup of a key, locked with a password. It takes about half a second.
    func backup(_ id: SigningKeyID, password: String) async throws -> Data {
        try await run { [keyring] in try KeyFile.backup(of: id, in: keyring, password: password) }
    }

    #if DEBUG
    /// Goes back to not having read any, for checks.
    func forget() {
        phase = .notAsked
        troubles = []
        for key in keyring.keys { keyring.remove(key.id) }
        refresh()
    }
    #endif

    /// Keeps a key with its private half, if there's one to be had. Another copy of DogTags may have restored that since the keys were read
    /// here, so half a key isn't kept without a look at what's there. Throws when that can't be read: it may be whole.
    private nonisolated static func keep(_ key: SigningKey, in store: any KeyStore, _ keyring: SigningKeyring) throws -> KeptKey {
        var privateKey = keyring.privateKey(key.id)
        if privateKey == nil, let kept = try store.read(key.id), kept.key.publicKey == key.publicKey { privateKey = kept.privateKey }
        let better = KeptKey(key, privateKey: privateKey)
        try store.keep(better)
        return better
    }

    @discardableResult
    private nonisolated static func add(_ kept: KeptKey, to keyring: SigningKeyring) throws -> SigningKey {
        guard let privateKey = kept.privateKey else { return try keyring.add(publicKey: kept.key.publicKey, name: kept.key.name, created: kept.key.created) }
        return try keyring.add(privateKey: privateKey, name: kept.key.name, created: kept.key.created)
    }
}

/// Why a key's file can't be added, though there's nothing wrong with it.
nonisolated enum KeyAddingError: Error, LocalizedError {
    case hereButUnread

    var errorDescription: String? {
        "This key is on this Mac already, but it couldn’t be read. Try again in the Signing Keys window, or delete it there first."
    }
}
