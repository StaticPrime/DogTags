import Foundation

// Signed barcodes: a code holds its value and a signature made with a private key that only the badge's maker has. Anyone with the public
// key can check that the value is just what was signed. It says nothing of the card: a copy of a whole badge has a genuine code too, so
// whoever checks compares what the code says with the badge and the person.

/// What tells one signing key from another: the first 8 bytes of its public key's SHA-256, as 16 hexadecimal digits.
public struct SigningKeyID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// In groups of four, to read aloud and compare: "3F2A 91C0 …".
    public var description: String {
        stride(from: 0, to: rawValue.count, by: 4).map { String(rawValue.dropFirst($0).prefix(4)) }.joined(separator: " ")
    }
}

/// How a barcode is signed.
public struct CodeSigning: Hashable, Sendable {
    public var key: SigningKeyID
    /// What the key was called when it was chosen, to say which one is missing on a Mac without it.
    public var keyName: String
    /// The date field after which the code counts as expired; nil for a code that doesn't expire.
    public var expires: FieldID?
    /// The day it expires for the person it's merged for, "2027-06-30". Merging fills it in, and it isn't kept in the file.
    public var expiry: String?

    public init(key: SigningKeyID, keyName: String, expires: FieldID? = nil) {
        self.key = key
        self.keyName = keyName
        self.expires = expires
    }
}

extension CodeSigning: Codable {
    private enum CodingKeys: String, CodingKey { case key, keyName, expires }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(key: try container.decode(SigningKeyID.self, forKey: .key), keyName: container.decode(.keyName, or: ""), expires: container.decode(.expires, or: nil))
    }
}

/// What a signed code holds. In a barcode it's "DT1:" and then, in base 45 (which QR codes hold in the least room), these bytes:
///
/// - the key's id, 8 bytes;
/// - the last day it's good for, as a count of days from January 1, 2000, in 2 bytes, the larger first; 0 for a code that doesn't expire;
/// - the value, in UTF-8;
/// - an Ed25519 signature, 64 bytes, of "DogTags signed code 1", a line feed, and all the bytes before it.
///
/// Badges are printed with it, so it never changes: another format gets another number.
public struct SignedCode: Hashable, Sendable {
    public var key: SigningKeyID
    public var value: String
    /// The last day it's good for, as records keep days: "2027-06-30". Nil for one that doesn't expire.
    public var expiry: String?

    /// What a code of this format starts with.
    public static let prefix = "DT1:"

    public init(key: SigningKeyID, value: String, expiry: String? = nil) {
        self.key = key
        self.value = value
        self.expiry = expiry
    }
}

/// What checking a scanned code found.
public enum CodeCheck: Hashable, Sendable {
    /// Signed with a key this Mac knows, and just as it was signed.
    case genuine(SignedCode, by: SigningKey)
    /// The same, but its last day has passed.
    case expired(SignedCode, by: SigningKey)
    /// It names a key this Mac knows, but the signature isn't that key's for this value: changed, or made up.
    case forged(SignedCode, claims: SigningKey)
    /// Signed with a key this Mac hasn't got, so there's no telling.
    case unknownKey(SignedCode)
    /// It starts as a signed code does, but can't be read, or is of a newer format.
    case unreadable
    /// A code with no signature: its value.
    case notSigned(String)
}
