import CryptoKit
import Foundation

/// A key that codes are signed with, or only checked against. The private half is never part of it.
public struct SigningKey: Hashable, Identifiable, Sendable {
    public var id: SigningKeyID
    /// What its owner calls it.
    public var name: String
    /// The Ed25519 public key, 32 bytes.
    public var publicKey: Data
    public var created: Date
    /// Whether this Mac has the private half, and can sign with it.
    public var canSign: Bool

    public init(id: SigningKeyID, name: String, publicKey: Data, created: Date = Date(), canSign: Bool = false) {
        self.id = id
        self.name = name
        self.publicKey = publicKey
        self.created = created
        self.canSign = canSign
    }
}

/// Why something can't be a key. It never says what was given.
public enum SigningKeyError: Error, LocalizedError, Hashable, Sendable {
    /// It isn't 32 bytes, or it's one of the few keys that anybody can make signatures for.
    case notAKey
    /// Another key here has the same id.
    case idTaken

    public var errorDescription: String? {
        switch self {
        case .notAKey: "This isn’t a key that codes can be signed with or checked against."
        case .idTaken: "Another key has the same number, so the two couldn’t be told apart."
        }
    }
}

/// The keys at hand, for signing codes as they're drawn and for checking scanned ones. The app fills `shared` from the Keychain; nothing here
/// keeps anything on disk. Safe to use from any thread.
///
/// A signature is different each time one is made, so what's been signed is kept: a code looks the same however often it's drawn.
public final class SigningKeyring: @unchecked Sendable, CustomReflectable {
    /// The one codes are drawn with.
    public static let shared = SigningKeyring()

    /// Posted by a keyring (its object) once a key is added, renamed or removed, or can sign from now on, on the thread that did it. Codes
    /// that are on screen may have to be drawn again.
    public static let didChange = Notification.Name("SigningKeyringDidChange")

    private struct Entry {
        var key: SigningKey
        let verifier: Curve25519.Signing.PublicKey
        var signer: Curve25519.Signing.PrivateKey?
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var signed: SignedTexts

    public init() { signed = SignedTexts() }

    /// One that keeps fewer codes, to see what becomes of the rest.
    init(mostTexts: Int, mostBytes: Int) { signed = SignedTexts(mostTexts: mostTexts, mostBytes: mostBytes) }

    /// Every key, in the order they were added.
    public var keys: [SigningKey] { lock.withLock { entries.map(\.key) } }

    public func key(_ id: SigningKeyID) -> SigningKey? { lock.withLock { entries.first { $0.key.id == id }?.key } }

    /// Only the keys' names, for a debugger or a log.
    public var customMirror: Mirror { Mirror(self, children: ["keys": keys.map(\.name)]) }

    // MARK: Keys

    /// Makes a new key. Its private half is only in the keyring until `privateKey(_:)` is asked for and kept.
    @discardableResult
    public func makeKey(named name: String) -> SigningKey {
        while true {
            // Only another key with the same id would keep one out.
            if let key = try? add(Curve25519.Signing.PrivateKey(), name: name, created: Date()) { return key }
        }
    }

    /// Adds a key by its private half (32 bytes), or its public one alone. A key already here gains what it lacks: its private half, or a
    /// name. Throws a `SigningKeyError` for anything that isn't a key.
    @discardableResult
    public func add(privateKey: Data, name: String, created: Date = Date()) throws -> SigningKey {
        guard let signer = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKey) else { throw SigningKeyError.notAKey }
        return try add(signer, name: name, created: created)
    }

    @discardableResult
    public func add(publicKey: Data, name: String, created: Date = Date()) throws -> SigningKey {
        guard let verifier = Self.verifier(publicKey) else { throw SigningKeyError.notAKey }
        return try add(verifier, signer: nil, name: name, created: created)
    }

    private func add(_ signer: Curve25519.Signing.PrivateKey, name: String, created: Date) throws -> SigningKey {
        try add(signer.publicKey, signer: signer, name: name, created: created)
    }

    private func add(_ verifier: Curve25519.Signing.PublicKey, signer: Curve25519.Signing.PrivateKey?, name: String, created: Date) throws -> SigningKey {
        let publicKey = verifier.rawRepresentation, id = SigningKeyID(publicKey: publicKey)
        let (key, isChanged) = try lock.withLock { () -> (SigningKey, Bool) in
            guard let index = entries.firstIndex(where: { $0.key.id == id }) else {
                let key = SigningKey(id: id, name: name, publicKey: publicKey, created: created, canSign: signer != nil)
                entries.append(Entry(key: key, verifier: verifier, signer: signer))
                return (key, true)
            }
            guard entries[index].key.publicKey == publicKey else { throw SigningKeyError.idTaken }
            let before = entries[index].key
            if entries[index].signer == nil, let signer {
                entries[index].signer = signer
                entries[index].key.canSign = true
            }
            if before.name.isEmpty { entries[index].key.name = name }
            return (entries[index].key, entries[index].key != before)
        }
        if isChanged { tellOfChange() }
        return key
    }

    public func rename(_ id: SigningKeyID, to name: String) {
        let isChanged = lock.withLock {
            guard let index = entries.firstIndex(where: { $0.key.id == id }), entries[index].key.name != name else { return false }
            entries[index].key.name = name
            return true
        }
        if isChanged { tellOfChange() }
    }

    /// Takes a key away, and with it every code that was signed with it.
    public func remove(_ id: SigningKeyID) {
        let isChanged = lock.withLock {
            guard let index = entries.firstIndex(where: { $0.key.id == id }) else { return false }
            entries.remove(at: index)
            if let bytes = id.bytes { signed.removeAll(startingWith: bytes) }
            return true
        }
        if isChanged { tellOfChange() }
    }

    /// The private half, to keep in the Keychain.
    public func privateKey(_ id: SigningKeyID) -> Data? {
        lock.withLock { entries.first { $0.key.id == id }?.signer }?.rawRepresentation
    }

    private func tellOfChange() { NotificationCenter.default.post(name: Self.didChange, object: self) }

    /// A public key to check signatures with; nil for one that isn't 32 bytes, or that's no use.
    static func verifier(_ publicKey: Data) -> Curve25519.Signing.PublicKey? {
        guard publicKey.count == 32, !isAnyones(publicKey) else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
    }

    // MARK: Codes

    /// Signs a code, giving back what the barcode holds. The same code gives the same text for as long as the keyring lives, or until some
    /// 20,000 others have been signed since it was last asked for.
    ///
    /// Throws a `BarcodeError`: there's no private key here, nothing to sign, too much of it, or no such day.
    public func sign(_ code: SignedCode) throws -> String {
        let entry = lock.withLock { entries.first { $0.key.id == code.key } }
        let noKey = BarcodeError.cannotSign(.noKey(entry?.key.name ?? ""))
        guard let signer = entry?.signer else { throw noKey }
        let unsigned = try code.unsignedBytes()
        if let text = lock.withLock({ signed[unsigned] }) { return text }
        // Outside the lock, so nobody waits. When two threads sign the same code at once, the first one's is kept for both.
        guard let signature = try? signer.signature(for: SignedCode.message(for: unsigned)) else { throw noKey }
        let text = SignedCode.text(unsigned, signature: signature)
        return try lock.withLock {
            // The key can be gone by now.
            guard entries.contains(where: { $0.key.id == code.key && $0.signer != nil }) else { throw noKey }
            if let first = signed[unsigned] { return first }
            signed.keep(text, for: unsigned)
            return text
        }
    }

    /// Checks a scanned text, as of a moment. A code is good through the end of its last day where `timeZone` is.
    public func check(_ text: String, on date: Date = Date(), in timeZone: TimeZone = .current) -> CodeCheck {
        switch SignedCode.read(text) {
        case let .notSigned(value): return .notSigned(value)
        case .unreadable: return .unreadable
        case let .signed(code, message, signature):
            guard let entry = lock.withLock({ entries.first { $0.key.id == code.key } }) else { return .unknownKey(code) }
            guard entry.verifier.isValidSignature(signature, for: message) else { return .forged(code, claims: entry.key) }
            guard let last = code.expiry.flatMap(CivilDate.init(stored:)) else { return .genuine(code, by: entry.key) }
            guard let today = CivilDate(date, in: timeZone), today <= last else { return .expired(code, by: entry.key) }
            return .genuine(code, by: entry.key)
        }
    }

    /// How many codes' texts are kept.
    var signedCount: Int { lock.withLock { signed.count } }
}

// MARK: Keys to refuse

extension SigningKeyring {
    /// Whether a public key is one of those for which anybody can make a signature that passes, with no private key at all: the few points
    /// on the curve that come back to nothing when they're added to themselves eight times. A file of zeros is one. No key that's made as
    /// keys are comes out as any of them.
    static func isAnyones(_ publicKey: Data) -> Bool {
        // The last bit is only a sign, and each is as bad with either.
        var bytes = Array(publicKey)
        guard bytes.count == 32 else { return false }
        bytes[31] &= 0x7F
        return anyones.contains(bytes)
    }

    static let anyones: Set<[UInt8]> = {
        /// A number a little more or less than 2^255 - 19, which the curve's numbers wrap around at.
        func nearTop(_ lowest: UInt8) -> [UInt8] { [lowest] + [UInt8](repeating: 0xFF, count: 30) + [0x7F] }
        let zero = [UInt8](repeating: 0, count: 32), one = [1] + zero.dropFirst()
        return [zero, one, nearTop(0xEC), nearTop(0xED), nearTop(0xEE),
                [0xC7, 0x17, 0x6A, 0x70, 0x3D, 0x4D, 0xD8, 0x4F, 0xBA, 0x3C, 0x0B, 0x76, 0x0D, 0x10, 0x67, 0x0F,
                 0x2A, 0x20, 0x53, 0xFA, 0x2C, 0x39, 0xCC, 0xC6, 0x4E, 0xC7, 0xFD, 0x77, 0x92, 0xAC, 0x03, 0x7A],
                [0x26, 0xE8, 0x95, 0x8F, 0xC2, 0xB2, 0x27, 0xB0, 0x45, 0xC3, 0xF4, 0x89, 0xF2, 0xEF, 0x98, 0xF0,
                 0xD5, 0xDF, 0xAC, 0x05, 0xD3, 0xC6, 0x33, 0x39, 0xB1, 0x38, 0x02, 0x88, 0x6D, 0x53, 0xFC, 0x05]]
    }()
}

// MARK: What's been signed

/// The texts of codes that have been signed, by the bytes that were: the ones used lately, and never many more.
///
/// There are two lots. When the newer is full it becomes the older, and the older goes. A text that's asked for moves to the newer, so
/// none goes until as many others as a lot holds have been used since.
private struct SignedTexts {
    /// How many a lot holds: two codes for each of 10,000 people, or fewer when they're very long.
    var mostTexts = 20_000
    var mostBytes = 16 << 20

    private var newer: [[UInt8]: String] = [:]
    private var older: [[UInt8]: String] = [:]
    private var bytes = 0

    var count: Int { newer.count + older.count }

    /// Bytes and not a `SignedCode`: strings are equal when they only look the same, an é in one part or two, and their codes aren't.
    subscript(unsigned: [UInt8]) -> String? {
        mutating get {
            if let text = newer[unsigned] { return text }
            guard let text = older.removeValue(forKey: unsigned) else { return nil }
            keep(text, for: unsigned)
            return text
        }
    }

    mutating func keep(_ text: String, for unsigned: [UInt8]) {
        let size = unsigned.count + text.utf8.count
        if newer.count >= mostTexts || bytes + size > mostBytes {
            older = newer
            newer = [:]
            bytes = 0
        }
        newer[unsigned] = text
        bytes += size
    }

    mutating func removeAll(startingWith id: [UInt8]) {
        newer = newer.filter { !$0.key.starts(with: id) }
        older = older.filter { !$0.key.starts(with: id) }
        bytes = newer.reduce(0) { $0 + $1.key.count + $1.value.utf8.count }
    }
}
