import CryptoKit
import DogTagsKit
import Foundation
import Security

/// A key that opens cards, as the app shows it: what it's called, and what it's for. The key itself stays where it's kept.
nonisolated struct SectorKey: Hashable, Identifiable, Sendable {
    /// What a key opens, which says how long it is.
    enum Kind: Hashable, Sendable, CaseIterable {
        /// Sectors of MIFARE Classic cards.
        case sector
        /// Files of MIFARE DESFire cards, and the applications they're in (AES).
        case file

        /// In bytes.
        var length: Int { self == .sector ? 6 : 16 }
        /// The cards it's for.
        var cards: String { self == .sector ? "MIFARE Classic" : "MIFARE DESFire" }
    }

    let id: UUID
    var name: String
    var kind = Kind.sector
}

/// The bytes of a card key. Nothing that prints it shows them.
nonisolated struct SectorSecret: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    let bytes: Data
    let kind: SectorKey.Kind

    /// Nil unless there are as many as some kind of key has.
    init?(_ bytes: Data) {
        guard let kind = SectorKey.Kind.allCases.first(where: { $0.length == bytes.count }) else { return nil }
        self.bytes = Data(bytes)
        self.kind = kind
    }

    /// A key as people type it: two hexadecimal digits for each byte, in any case, with spaces, hyphens or colons between them if they like.
    init?(digits: String, for kind: SectorKey.Kind = .sector) {
        let digits = Self.digits(in: digits)
        guard digits.count == kind.length * 2, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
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

    /// The key new cards' sectors come with, which everybody knows.
    static let factory = SectorSecret(Data(repeating: 0xFF, count: SectorKey.Kind.sector.length))!
    /// The one everything new on a MIFARE DESFire card has.
    static let fileFactory = SectorSecret(Data(count: SectorKey.Kind.file.length))!
    var isFactory: Bool { self == .factory || self == .fileFactory }

    /// A new key for files that nobody can guess.
    static func random() -> SectorSecret { SectorSecret(SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) })! }

    /// The key in full, to be written down: "A0B1 C2D3 …". For the one moment it's shown.
    var writtenOut: String {
        let digits = bytes.map { String(format: "%02X", $0) }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0..<min($0 + 2, digits.count)].joined() }.joined(separator: " ")
    }

    var description: String { "a card key" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Where card keys are kept between launches. Every call may wait, on the disk or on the person answering a question from macOS, so none is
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

/// The login Keychain: a generic password for each key, whose account is the key's id. Each kind has a service of its own, so that what a key's
/// for is known without reading it. Never synced.
nonisolated struct KeychainSectorKeyStore: SectorKeyStore {
    static let usualService = "com.pugglesoft.DogTags.sector-keys", usualFileService = "com.pugglesoft.DogTags.file-keys"

    private let sectorItems: KeychainItems, fileItems: KeychainItems

    init(service: String = usualService, fileService: String = usualFileService, calls: KeychainCalls = .system) {
        sectorItems = KeychainItems(service: service, calls: calls)
        fileItems = KeychainItems(service: fileService, calls: calls)
    }

    var isTemporary: Bool { false }

    private func items(_ kind: SectorKey.Kind) -> KeychainItems { kind == .sector ? sectorItems : fileItems }

    func keys() throws -> [SectorKey] {
        try SectorKey.Kind.allCases.flatMap { kind in
            try items(kind).list().compactMap { item in UUID(uuidString: item.account).map { SectorKey(id: $0, name: KeychainItems.name(inLabel: item.label), kind: kind) } }
        }
    }

    func secret(_ id: UUID) throws -> SectorSecret? {
        for kind in SectorKey.Kind.allCases {
            guard let data = try items(kind).read(id.uuidString) else { continue }
            guard let secret = SectorSecret(data), secret.kind == kind else { throw KeyStoreError.damaged }
            return secret
        }
        return nil
    }

    func keep(_ key: SectorKey, _ secret: SectorSecret) throws { try items(secret.kind).keep(secret.bytes, as: key.id.uuidString, label: Self.label(for: key.name)) }

    func remove(_ id: UUID) throws { for kind in SectorKey.Kind.allCases { try items(kind).remove(id.uuidString) } }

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
    func keep(_ key: SectorKey, _ secret: SectorSecret) throws { try use { $0.items[key.id] = (SectorKey(id: key.id, name: key.name, kind: secret.kind), secret) } }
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

    /// Something that's the same for the same keys and tells nothing about them, until DogTags quits.
    func fingerprint(of ids: [UUID]) -> Data {
        var hash = HMAC<SHA256>(key: Self.fingerprinting)
        for id in ids { hash.update(data: secrets[id]?.bytes ?? Data()) }
        return Data(hash.finalize())
    }
    private static let fingerprinting = SymmetricKey(size: .bits256)

    var description: String { secrets.count == 1 ? "1 card key" : "\(secrets.count) card keys" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
