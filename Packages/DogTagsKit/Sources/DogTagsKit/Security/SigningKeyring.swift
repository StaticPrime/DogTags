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

/// The keys at hand, for signing codes as they're drawn and for checking scanned ones. The app fills `shared` from the Keychain; nothing here
/// keeps anything on disk. Safe to use from any thread.
///
/// A signature is different each time one is made, so what's been signed is kept: a code looks the same however often it's drawn.
public final class SigningKeyring: @unchecked Sendable {
    /// The one codes are drawn with.
    public static let shared = SigningKeyring()

    private let lock = NSLock()
    private var known: [SigningKey] = []

    public init() {}

    /// Every key, in the order they were added.
    public var keys: [SigningKey] { lock.withLock { known } }

    public func key(_ id: SigningKeyID) -> SigningKey? { keys.first { $0.id == id } }

    // PLACEHOLDER (signing worker): the rest of the keyring, `SignedCode`'s bytes, and the files keys are passed on in.

    /// Makes a new key. Its private half is only in the keyring until `privateKey(_:)` is asked for and kept.
    @discardableResult
    public func makeKey(named name: String) -> SigningKey { fatalError("PLACEHOLDER") }

    /// Adds a key by its private half (32 bytes), or its public one alone. A key already here gains what it lacks.
    @discardableResult
    public func add(privateKey: Data, name: String, created: Date = Date()) throws -> SigningKey { fatalError("PLACEHOLDER") }

    @discardableResult
    public func add(publicKey: Data, name: String, created: Date = Date()) throws -> SigningKey { fatalError("PLACEHOLDER") }

    public func rename(_ id: SigningKeyID, to name: String) {}

    public func remove(_ id: SigningKeyID) {}

    /// The private half, to keep in the Keychain.
    public func privateKey(_ id: SigningKeyID) -> Data? { nil }

    /// Signs a code, giving back what the barcode holds. The same code gives the same text for as long as the keyring lives.
    public func sign(_ code: SignedCode) throws -> String { throw BarcodeError.cannotSign(.noKey("")) }

    /// Checks a scanned text, as of a moment.
    public func check(_ text: String, on date: Date = Date(), in timeZone: TimeZone = .current) -> CodeCheck { .notSigned(text) }
}
