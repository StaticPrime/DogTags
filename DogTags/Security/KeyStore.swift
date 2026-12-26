import DogTagsKit
import Foundation
import Security

/// A signing key as it's kept: what it's called, and its private half when this Mac has that. Nothing that prints one shows the private half.
nonisolated struct KeptKey: Hashable, Sendable, CustomStringConvertible, CustomReflectable {
    let key: SigningKey
    /// Nil for a key that only checks codes.
    let privateKey: Data?

    init(_ key: SigningKey, privateKey: Data?) {
        var key = key
        key.canSign = privateKey != nil
        // To the second, as files keep it, so it reads the same however often it's written.
        key.created = Date(timeIntervalSince1970: key.created.timeIntervalSince1970.rounded(.down))
        self.key = key
        self.privateKey = privateKey
    }

    var description: String { "\(key.name) (\(key.id), \(key.canSign ? "signs and checks" : "only checks"))" }
    var customMirror: Mirror { Mirror(self, children: ["key": key]) }

    // MARK: As data

    /// What's written, as JSON.
    private struct Contents: Codable {
        var version: Int
        var name: String
        /// "2026-12-25T10:30:00Z".
        var created: String
        var publicKey: Data
        var privateKey: Data?
    }

    static let version = 1

    var data: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(Contents(version: Self.version, name: key.name, created: key.created.formatted(.iso8601), publicKey: key.publicKey, privateKey: privateKey))
        }
    }

    /// Reads one back. It has to be the key it's filed under, and its halves have to belong together. Throws a `KeyStoreError`.
    init(_ data: Data, id: SigningKeyID) throws {
        guard let contents = try? JSONDecoder().decode(Contents.self, from: data) else { throw KeyStoreError.damaged }
        guard contents.version <= Self.version else { throw KeyStoreError.newerVersion }
        guard let created = try? Date(contents.created, strategy: .iso8601) else { throw KeyStoreError.damaged }
        // A keyring takes only what's really a key.
        let keyring = SigningKeyring()
        let read: SigningKey? = if let privateKey = contents.privateKey {
            try? keyring.add(privateKey: privateKey, name: contents.name, created: created)
        } else {
            try? keyring.add(publicKey: contents.publicKey, name: contents.name, created: created)
        }
        guard let read, read.id == id, read.publicKey == contents.publicKey else { throw KeyStoreError.damaged }
        self.init(read, privateKey: contents.privateKey)
    }
}

/// A key that's kept but couldn't be read, and why.
nonisolated struct KeyTrouble: Hashable, Identifiable, Sendable {
    var id: SigningKeyID
    var name: String
    var error: KeyStoreError
}

/// Where signing keys are kept between launches. Every call may wait, on the disk or on the person answering a question from macOS, so none
/// is made on the main thread.
nonisolated protocol KeyStore: Sendable {
    /// Whether the keys are gone once DogTags quits.
    var isTemporary: Bool { get }
    /// Every key that's kept, and those that couldn't be read. Throws a `KeyStoreError` when there's no telling what's there.
    func keys() throws -> (keys: [KeptKey], troubles: [KeyTrouble])
    /// One key as it's kept now; nil when it isn't. Throws a `KeyStoreError` when it can't be read.
    func read(_ id: SigningKeyID) throws -> KeptKey?
    /// Keeps a key, in place of what was kept of it before.
    func keep(_ key: KeptKey) throws
    /// Lets a key go. One that isn't there is no error.
    func remove(_ id: SigningKeyID) throws
}

/// Why keys can't be read or kept.
nonisolated enum KeyStoreError: Error, LocalizedError, Hashable, Sendable {
    /// The Keychain is locked, and macOS couldn't ask for its password.
    case locked
    /// Somebody said no, to unlocking the Keychain or to DogTags using it.
    case denied
    case damaged
    case newerVersion
    /// Anything else, by its number.
    case other(Int32)

    init(_ status: OSStatus) {
        self = switch status {
        case errSecInteractionNotAllowed, errSecInteractionRequired: .locked
        case errSecUserCanceled, errSecAuthFailed: .denied
        case errSecDecode, errSecInvalidData: .damaged
        default: .other(status)
        }
    }

    /// Whether macOS or a person said no, and may say yes the next time.
    var isRefusal: Bool { self == .locked || self == .denied }

    var errorDescription: String? {
        switch self {
        case .locked: "The Keychain, where signing keys are kept, is locked. Unlock it, then try again."
        case .denied: "macOS didn’t let DogTags use the Keychain, where signing keys are kept. Try again, and allow it when macOS asks."
        case .damaged: "The Keychain’s copy of this key is damaged. If the key was backed up, add it again from its backup."
        case .newerVersion: "This key was kept by a newer version of DogTags. Update DogTags to use it."
        case let .other(status):
            "The Keychain, where signing keys are kept, couldn’t be used: \((SecCopyErrorMessageString(status, nil) as String?) ?? "macOS doesn’t say why.") (\(status))"
        }
    }
}

// MARK: - Which one

/// Which store a launch uses.
nonisolated enum KeyStores {
    /// Whether DogTags was launched to be checked or pictured: with any `-DT…` flag. Such a launch never uses the Keychain.
    static let isDebugLaunch = usesMemory(ProcessInfo.processInfo.arguments)

    static func usesMemory(_ arguments: [String]) -> Bool { arguments.dropFirst().contains { $0.hasPrefix("-DT") } }

    static func usual(for arguments: [String] = ProcessInfo.processInfo.arguments) -> any KeyStore {
        usesMemory(arguments) ? MemoryKeyStore() : KeychainKeyStore()
    }
}

// MARK: - Memory

/// Keys kept only until DogTags quits, for checks and samples.
nonisolated final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    let isTemporary: Bool
    private let lock = NSLock()
    private var items: [SigningKeyID: KeptKey] = [:]
    private var refusal: KeyStoreError?
    private var troubles: [KeyTrouble] = []
    private var timesRead = 0

    /// `isTemporary` is false only to picture the windows as they are with the Keychain.
    init(isTemporary: Bool = true) { self.isTemporary = isTemporary }

    func keys() throws -> (keys: [KeptKey], troubles: [KeyTrouble]) {
        try lock.withLock {
            timesRead += 1
            if let refusal { throw refusal }
            let troubled = Set(troubles.map(\.id))
            return (items.values.filter { !troubled.contains($0.key.id) }, troubles)
        }
    }

    func read(_ id: SigningKeyID) throws -> KeptKey? {
        try lock.withLock {
            if let refusal { throw refusal }
            if let trouble = troubles.first(where: { $0.id == id }) { throw trouble.error }
            return items[id]
        }
    }

    func keep(_ key: KeptKey) throws {
        try lock.withLock {
            if let refusal { throw refusal }
            items[key.key.id] = key
            troubles.removeAll { $0.id == key.key.id }
        }
    }

    func remove(_ id: SigningKeyID) throws {
        try lock.withLock {
            if let refusal { throw refusal }
            items[id] = nil
            troubles.removeAll { $0.id == id }
        }
    }

    // MARK: For checks

    /// Has it refuse everything, or nothing more.
    func refuse(_ error: KeyStoreError?) { lock.withLock { refusal = error } }
    /// Has it say these can't be read.
    func setTroubles(_ list: [KeyTrouble]) { lock.withLock { troubles = list } }
    var readCount: Int { lock.withLock { timesRead } }
    func kept(_ id: SigningKeyID) -> KeptKey? { lock.withLock { items[id] } }
    var count: Int { lock.withLock { items.count } }
}

// MARK: - The Keychain

/// The login Keychain: a generic password for each key, whose account is the key's id. It's never synced: the login Keychain stays on this Mac.
nonisolated struct KeychainKeyStore: KeyStore {
    static let usualService = "com.pugglesoft.DogTags.signing-keys"

    private let items: KeychainItems

    init(service: String = usualService, calls: KeychainCalls = .system) { items = KeychainItems(service: service, calls: calls) }

    var isTemporary: Bool { false }

    func keys() throws -> (keys: [KeptKey], troubles: [KeyTrouble]) {
        var keys: [KeptKey] = [], troubles: [KeyTrouble] = [], refusal: KeyStoreError?
        for item in try items.list() {
            let id = SigningKeyID(rawValue: item.account), name = KeychainItems.name(inLabel: item.label)
            // Somebody who said no once isn't asked again for each of the rest.
            if let refusal {
                troubles.append(KeyTrouble(id: id, name: name, error: refusal))
                continue
            }
            do {
                // One that went meanwhile is nil.
                if let key = try read(id) { keys.append(key) }
            } catch let error as KeyStoreError {
                if error.isRefusal { refusal = error }
                troubles.append(KeyTrouble(id: id, name: name, error: error))
            }
        }
        // Nothing but refusals is one refusal.
        if keys.isEmpty, let refusal, troubles.allSatisfy(\.error.isRefusal) { throw refusal }
        return (keys, troubles)
    }

    func read(_ id: SigningKeyID) throws -> KeptKey? { try items.read(id.rawValue).map { try KeptKey($0, id: id) } }

    func keep(_ key: KeptKey) throws { try items.keep(try key.data, as: key.key.id.rawValue, label: Self.label(for: key.key.name)) }

    func remove(_ id: SigningKeyID) throws { try items.remove(id.rawValue) }

    /// What Keychain Access lists it as.
    static func label(for name: String) -> String { "DogTags signing key “\(name)”" }
}

/// One kind of secret in the login Keychain: a generic password for each, under a service of its own. Every call may wait on the person.
/// Throws `KeyStoreError`.
nonisolated struct KeychainItems: Sendable {
    let service: String
    let calls: KeychainCalls

    init(service: String, calls: KeychainCalls = .system) {
        self.service = service
        self.calls = calls
    }

    /// What's there, without the secrets: the login Keychain doesn't give out many at once, and may ask the person about each.
    func list() throws -> [(account: String, label: String)] {
        var query = query()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        switch calls.copy(query as CFDictionary, &found) {
        case errSecSuccess: break
        case errSecItemNotFound: return []
        case let status: throw KeyStoreError(status)
        }
        guard let items = found as? [[String: Any]] else { throw KeyStoreError.damaged }
        return items.compactMap { item in
            (item[kSecAttrAccount as String] as? String).map { ($0, item[kSecAttrLabel as String] as? String ?? "") }
        }
    }

    /// One secret; nil when it isn't there.
    func read(_ account: String) throws -> Data? {
        var query = query(account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        switch calls.copy(query as CFDictionary, &found) {
        case errSecSuccess: break
        case errSecItemNotFound: return nil
        case let status: throw KeyStoreError(status)
        }
        guard let data = found as? Data else { throw KeyStoreError.damaged }
        return data
    }

    /// Keeps a secret, in place of what was kept under its account before.
    func keep(_ data: Data, as account: String, label: String) throws {
        let query = query(account)
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrLabel as String: label]
        var status = calls.update(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound { status = calls.add(query.merging(attributes) { $1 } as CFDictionary) }
        guard status == errSecSuccess else { throw KeyStoreError(status) }
    }

    /// Lets a secret go. One that isn't there is no error.
    func remove(_ account: String) throws {
        let status = calls.delete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeyStoreError(status) }
    }

    /// The items under the service, or one of them.
    private func query(_ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    /// A key's name out of its label, for one that hasn't been read.
    static func name(inLabel label: String) -> String {
        guard let start = label.firstIndex(of: "“"), let end = label.lastIndex(of: "”"), start < end else { return "" }
        return String(label[label.index(after: start)..<end])
    }
}

/// The Keychain's own functions, or a check's stand-ins for them.
nonisolated struct KeychainCalls: Sendable {
    var copy: @Sendable (_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus
    var add: @Sendable (_ item: CFDictionary) -> OSStatus
    var update: @Sendable (_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus
    var delete: @Sendable (_ query: CFDictionary) -> OSStatus

    /// The real ones. Launched to be checked, DogTags stops before any of them: nothing of the person's may be touched then, whatever asked.
    static let system = KeychainCalls(
        copy: { query, result in
            guard isAllowed() else { return errSecNotAvailable }
            return SecItemCopyMatching(query, &result)
        },
        add: { item in isAllowed() ? SecItemAdd(item, nil) : errSecNotAvailable },
        update: { query, changes in isAllowed() ? SecItemUpdate(query, changes) : errSecNotAvailable },
        delete: { query in isAllowed() ? SecItemDelete(query) : errSecNotAvailable })

    private static func isAllowed() -> Bool {
        guard KeyStores.isDebugLaunch else { return true }
        stopped.withLock { $0 += 1 }
        return false
    }

    /// How many calls were stopped that way: none, unless something is wrong.
    static var stoppedCount: Int { stopped.withLock { $0 } }
    private static let stopped = Locked(0)
}

/// A value that several threads use, one at a time.
nonisolated final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result { try lock.withLock { try body(&value) } }
}
