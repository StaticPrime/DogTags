import DogTagsKit
import Foundation
import Security

/// A key that opens sectors of MIFARE Classic cards, as the app shows it: what it's called. The key itself stays where it's kept.
nonisolated struct SectorKey: Hashable, Identifiable, Sendable {
    let id: UUID
    var name: String
}

/// The six bytes of a sector's key. Nothing that prints it shows them.
nonisolated struct SectorSecret: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    static let length = 6
    let bytes: Data

    /// Nil unless there are six.
    init?(_ bytes: Data) {
        guard bytes.count == Self.length else { return nil }
        self.bytes = Data(bytes)
    }

    /// A key as people type it: 12 hexadecimal digits, in any case, with spaces, hyphens or colons between them if they like.
    init?(digits: String) {
        let digits = Self.digits(in: digits)
        guard digits.count == Self.length * 2, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var bytes = Data(), rest = digits[...]
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        self.init(bytes)
    }

    /// What's left of something typed without what goes between digits.
    static func digits(in text: String) -> String { text.filter { !$0.isWhitespace && !"-:.".contains($0) } }

    /// The key new cards come with, which everybody knows.
    static let factory = SectorSecret(Data(repeating: 0xFF, count: length))!

    var description: String { "a sector key" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Where sector keys are kept between launches. Every call may wait, on the disk or on the person answering a question from macOS, so none is
/// made on the main thread. They throw `KeyStoreError`.
nonisolated protocol SectorKeyStore: Sendable {
    /// Whether the keys are gone once DogTags quits.
    var isTemporary: Bool { get }
    /// What's kept, by name. No key's read for it.
    func keys() throws -> [SectorKey]
    /// One key's bytes; nil when it isn't kept.
    func secret(_ id: UUID) throws -> SectorSecret?
    /// Keeps a key, in place of what was kept of it before.
    func keep(_ key: SectorKey, _ secret: SectorSecret) throws
    /// Lets a key go. One that isn't there is no error.
    func remove(_ id: UUID) throws
}

/// The login Keychain: a generic password for each key, under a service of their own, whose account is the key's id. Never synced.
nonisolated struct KeychainSectorKeyStore: SectorKeyStore {
    static let usualService = "com.pugglesoft.DogTags.sector-keys"

    private let items: KeychainItems

    init(service: String = usualService, calls: KeychainCalls = .system) { items = KeychainItems(service: service, calls: calls) }

    var isTemporary: Bool { false }

    func keys() throws -> [SectorKey] {
        try items.list().compactMap { item in UUID(uuidString: item.account).map { SectorKey(id: $0, name: KeychainItems.name(inLabel: item.label)) } }
    }

    func secret(_ id: UUID) throws -> SectorSecret? {
        guard let data = try items.read(id.uuidString) else { return nil }
        guard let secret = SectorSecret(data) else { throw KeyStoreError.damaged }
        return secret
    }

    func keep(_ key: SectorKey, _ secret: SectorSecret) throws { try items.keep(secret.bytes, as: key.id.uuidString, label: Self.label(for: key.name)) }

    func remove(_ id: UUID) throws { try items.remove(id.uuidString) }

    /// What Keychain Access lists it as.
    static func label(for name: String) -> String { "DogTags card key “\(name)”" }
}

/// Keys kept only until DogTags quits, for checks and samples.
nonisolated final class MemorySectorKeyStore: SectorKeyStore {
    let isTemporary: Bool
    private struct Contents {
        var items: [UUID: (key: SectorKey, secret: SectorSecret)] = [:]
        var refusal: KeyStoreError?
        var reads = 0
    }
    private let contents = Locked(Contents())

    /// `isTemporary` is false only to picture the sheets as they are with the Keychain.
    init(isTemporary: Bool = true) { self.isTemporary = isTemporary }

    private func use<Value>(_ work: (inout Contents) throws -> Value) throws -> Value {
        try contents.withLock { contents in
            if let refusal = contents.refusal { throw refusal }
            return try work(&contents)
        }
    }

    func keys() throws -> [SectorKey] {
        try use { contents in
            contents.reads += 1
            return contents.items.values.map(\.key)
        }
    }

    func secret(_ id: UUID) throws -> SectorSecret? { try use { $0.items[id]?.secret } }
    func keep(_ key: SectorKey, _ secret: SectorSecret) throws { try use { $0.items[key.id] = (key, secret) } }
    func remove(_ id: UUID) throws { try use { $0.items[id] = nil } }

    // MARK: For checks

    /// Has it refuse everything, or nothing more.
    func refuse(_ error: KeyStoreError?) { contents.withLock { $0.refusal = error } }
    /// How many times it was asked what's there.
    var readCount: Int { contents.withLock { $0.reads } }
}

/// The keys for one recipe, out of where they're kept for as long as its cards are written. Nothing that prints it shows them.
nonisolated struct OpenSectorKeys: Sendable, CustomStringConvertible, CustomReflectable {
    private let secrets: [UUID: SectorSecret]

    init(_ secrets: [UUID: SectorSecret] = [:]) { self.secrets = secrets }

    @Sendable func bytes(_ id: UUID) -> Data? { secrets[id]?.bytes }

    var description: String { secrets.count == 1 ? "1 sector key" : "\(secrets.count) sector keys" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
