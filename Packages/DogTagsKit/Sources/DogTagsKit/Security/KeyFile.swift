import CommonCrypto
import CryptoKit
import Foundation

/// A file that a signing key is passed on in: its public half, for whoever checks badges, or a backup of the private one, locked with a
/// password.
///
/// Both are JSON, and say which key they're for. A public key's file proves nothing about who made it, so whoever gets one compares its
/// number (`SigningKeyID.description`) with the maker of the badges.
public enum KeyFile: Hashable, Sendable {
    /// A key to check codes with. It can't sign any.
    case publicKey(SigningKey)
    /// A key to sign with, once it's unlocked.
    case backup(LockedKey)

    public static let publicExtension = "dogtagskey", backupExtension = "dogtagskeybackup"
    /// The most bytes a file is read of. Real ones are under one kilobyte.
    public static let largestSize = 64 * 1024
    /// The fewest characters a backup's password can have. Whoever finds the file can try as many passwords as they like.
    public static let shortestPassword = 8

    /// The key it's for, as someone who checks badges has it.
    public var key: SigningKey {
        switch self {
        case let .publicKey(key): key
        case let .backup(locked): locked.key
        }
    }

    // MARK: Writing

    /// A file with a key's public half and nothing else of it.
    public static func data(for key: SigningKey) throws -> Data {
        guard SigningKeyID(publicKey: key.publicKey) == key.id, SigningKeyring.verifier(key.publicKey) != nil else { throw SigningKeyError.notAKey }
        return try KeyFileContents(key, format: .publicKey).json
    }

    /// A file with a key's private half in it, locked with a password. Without the password nobody gets it back.
    ///
    /// It takes about half a second, on purpose, and so does unlocking it: keep both off the main thread.
    public static func backup(of id: SigningKeyID, in keyring: SigningKeyring, password: String) throws -> Data {
        try backup(of: id, in: keyring, password: password, rounds: KeyLock.usualRounds())
    }

    static func backup(of id: SigningKeyID, in keyring: SigningKeyring, password: String, rounds: Int) throws -> Data {
        guard password.count >= shortestPassword else { throw KeyFileError.passwordTooShort }
        guard let key = keyring.key(id), let privateKey = keyring.privateKey(id) else { throw KeyFileError.noPrivateKey }
        var contents = KeyFileContents(key, format: .backup)
        contents.lock = KeyLock(method: KeyLock.method, rounds: rounds, salt: Data((0..<16).map { _ in UInt8.random(in: 0...255) }), sealed: Data())
        let sealed = try contents.sealed(privateKey, password: password)
        contents.lock?.sealed = sealed
        return try contents.json
    }

    // MARK: Reading

    /// Reads a file of either sort. Throws a `KeyFileError`.
    public init(_ data: Data) throws { try self.init(data, rounds: KeyLock.rounds) }

    /// Reads a file on disk, and no more of it than a key's can be.
    public init(contentsOf url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try self.init(file.read(upToCount: Self.largestSize + 1) ?? Data())
    }

    init(_ data: Data, rounds: ClosedRange<Int>) throws {
        guard data.count <= Self.largestSize, let kind = try? JSONDecoder().decode(Kind.self, from: data) else { throw KeyFileError.notAKeyFile }
        guard let format = KeyFileContents.Format(rawValue: kind.format) else { throw KeyFileError.notAKeyFile }
        guard kind.version <= KeyFileContents.version else { throw KeyFileError.newerVersion }
        guard let contents = try? JSONDecoder().decode(KeyFileContents.self, from: data), let key = contents.key else { throw KeyFileError.damaged }
        switch format {
        case .publicKey:
            self = .publicKey(key)
        case .backup:
            guard let lock = contents.lock, lock.isSound(rounds: rounds) else { throw KeyFileError.damaged }
            self = .backup(LockedKey(key: key, contents: contents))
        }
    }

    /// What's read first, to tell what the rest should be.
    private struct Kind: Decodable {
        var format: String
        var version: Int
    }
}

/// A private key that takes a password to get at.
public struct LockedKey: Hashable, Sendable {
    /// The key as it is without its private half.
    public let key: SigningKey
    fileprivate let contents: KeyFileContents

    /// The private half. It takes about half a second, more for a backup from a faster Mac, and doesn't belong on the main thread.
    /// Throws a `KeyFileError`.
    public func privateKey(password: String) throws -> Data {
        let opened = try contents.opened(password: password)
        // Whoever made the file could have put any key in it.
        guard let signer = try? Curve25519.Signing.PrivateKey(rawRepresentation: opened), signer.publicKey.rawRepresentation == key.publicKey else {
            throw KeyFileError.damaged
        }
        return opened
    }
}

extension SigningKeyring {
    /// Unlocks a backup and adds its key, to sign with from now on. See `LockedKey.privateKey(password:)`.
    @discardableResult
    public func restore(_ backup: LockedKey, password: String) throws -> SigningKey {
        try add(privateKey: backup.privateKey(password: password), name: backup.key.name, created: backup.key.created)
    }
}

/// Why a key's file can't be read, unlocked or made.
public enum KeyFileError: Error, LocalizedError, Hashable, Sendable {
    case notAKeyFile
    case newerVersion
    case damaged
    case wrongPassword
    case passwordTooShort
    /// This Mac has only the public half, and there's nothing to back up.
    case noPrivateKey

    public var errorDescription: String? {
        switch self {
        case .notAKeyFile: "This file isn’t a DogTags signing key."
        case .newerVersion: "This key was saved by a newer version of DogTags. Update DogTags to use it."
        case .damaged: "This key’s file is damaged."
        case .wrongPassword: "The password isn’t right, or the file is damaged."
        case .passwordTooShort: "The password needs at least \(KeyFile.shortestPassword) characters."
        case .noPrivateKey: "This Mac can check codes with this key but not sign them, so there’s nothing to back up."
        }
    }
}

// MARK: - What's in the files

/// A key's file as it's written. What's in it never says more of a private key than that it's there.
private struct KeyFileContents: Hashable, Codable, Sendable {
    enum Format: String {
        case publicKey = "DogTags public key", backup = "DogTags key backup"
    }

    static let version = 1

    var format: String
    var version: Int
    var id: String
    var name: String
    /// "2026-12-25T10:30:00Z".
    var created: String
    var publicKey: Data
    var lock: KeyLock?

    init(_ key: SigningKey, format: Format) {
        self.format = format.rawValue
        version = Self.version
        id = key.id.rawValue
        name = Self.tidy(key.name)
        // Past these years there's no telling how a date is written.
        let isUsual = (0...100_000_000_000).contains(key.created.timeIntervalSince1970)
        created = (isUsual ? key.created : Date(timeIntervalSince1970: 0)).formatted(.iso8601)
        publicKey = key.publicKey
    }

    /// The key it says it's for; nil when its parts don't go together.
    var key: SigningKey? {
        guard SigningKeyring.verifier(publicKey) != nil, SigningKeyID(publicKey: publicKey).rawValue == id,
              let date = try? Date(created, strategy: .iso8601) else { return nil }
        return SigningKey(id: SigningKeyID(rawValue: id), name: Self.tidy(name), publicKey: publicKey, created: date)
    }

    /// A name on one line, and no longer than a list has room for.
    private static func tidy(_ name: String) -> String { name.shortened(to: 100) }

    var json: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self)
        }
    }

    // MARK: The lock

    /// Everything but the locked key, which can't be changed without the lock refusing to open. Each part has its length in front, so that
    /// none can pass for part of another.
    private var header: Data {
        var header = Data()
        let parts = [Data(format.utf8), Data("\(version)".utf8), Data(id.utf8), Data(name.utf8), Data(created.utf8), publicKey,
                     Data((lock?.method ?? "").utf8), Data("\(lock?.rounds ?? 0)".utf8), lock?.salt ?? Data()]
        for part in parts {
            withUnsafeBytes(of: UInt32(clamping: part.count).bigEndian) { header.append(contentsOf: $0) }
            header.append(part)
        }
        return header
    }

    func sealed(_ privateKey: Data, password: String) throws -> Data {
        guard let lock, let key = lock.key(from: password), let box = try? AES.GCM.seal(privateKey, using: key, authenticating: header).combined else {
            throw KeyFileError.damaged
        }
        return box
    }

    func opened(password: String) throws -> Data {
        guard let lock, let key = lock.key(from: password), let box = try? AES.GCM.SealedBox(combined: lock.sealed),
              let opened = try? AES.GCM.open(box, using: key, authenticating: header) else { throw KeyFileError.wrongPassword }
        return opened
    }
}

/// How a private key is locked: AES-256-GCM, with a key that takes many rounds of work to get from the password, so that trying one after
/// another is slow.
private struct KeyLock: Hashable, Codable, Sendable {
    var method: String
    var rounds: Int
    var salt: Data
    /// The nonce, the private key encrypted, and the tag that says neither it nor the rest of the file was changed.
    var sealed: Data

    static let method = "PBKDF2-HMAC-SHA256, AES-256-GCM"
    /// The rounds a file can ask for. More than these would keep the app waiting for as long as a hostile file likes.
    static let rounds = 600_000...10_000_000
    private static let sealedLength = 12 + 32 + 16

    /// As many as take this Mac about half a second.
    static func usualRounds() -> Int {
        let measured = CCCalibratePBKDF(CCPBKDFAlgorithm(kCCPBKDF2), 16, 16, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 32, 500)
        // A slower Mac has to open it too.
        return min(max(Int(measured), rounds.lowerBound), 5_000_000)
    }

    func isSound(rounds allowed: ClosedRange<Int>) -> Bool {
        method == Self.method && allowed.contains(rounds) && (16...64).contains(salt.count) && sealed.count == Self.sealedLength
    }

    /// The key for a password. The same password can be typed as different characters that look alike, an é in one part or two, and
    /// all are taken for one.
    func key(from password: String) -> SymmetricKey? {
        var typed = Array(password.precomposedStringWithCanonicalMapping.utf8), made = [UInt8](repeating: 0, count: 32)
        defer {
            Self.wipe(&typed)
            Self.wipe(&made)
        }
        guard !typed.isEmpty, let rounds = UInt32(exactly: rounds), rounds > 0 else { return nil }
        let status = typed.withUnsafeBytes { typed in
            salt.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), typed.baseAddress?.assumingMemoryBound(to: Int8.self), typed.count,
                                     salt.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                     rounds, &made, made.count)
            }
        }
        return status == kCCSuccess ? SymmetricKey(data: made) : nil
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { if let start = $0.baseAddress { _ = memset_s(start, $0.count, 0, $0.count) } }
    }
}
