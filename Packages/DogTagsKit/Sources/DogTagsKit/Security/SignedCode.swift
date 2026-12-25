import CryptoKit
import Foundation

// Signed barcodes: a code holds its value and a signature made with a private key that only the badge's maker has. Anyone with the public
// key can check that the value is just what was signed. It says nothing of the card: a copy of a whole badge has a genuine code too, so
// whoever checks compares what the code says with the badge and the person.

/// What tells one signing key from another: the first 8 bytes of its public key's SHA-256, as 16 hexadecimal digits.
public struct SigningKeyID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    /// The id of a key, from its public half.
    public init(publicKey: Data) { self.init(bytes: SHA256.hash(data: publicKey).prefix(Self.length)) }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// In groups of four, to read aloud and compare: "3F2A 91C0 …".
    public var description: String {
        // A damaged file's can be any length.
        let digits = Array(rawValue.prefix(32))
        return stride(from: 0, to: digits.count, by: 4).map { String(digits[$0..<min($0 + 4, digits.count)]) }.joined(separator: " ")
    }

    // MARK: Bytes

    /// How many bytes it is in a code.
    static let length = 8

    init(bytes: some Sequence<UInt8>) {
        let digits = Array("0123456789abcdef".utf8)
        rawValue = String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    /// Nil for one that isn't written as ids are, as a damaged file's may not be.
    var bytes: [UInt8]? {
        guard rawValue.utf8.count == Self.length * 2 else { return nil }
        let digits = rawValue.utf8.compactMap { digit -> UInt8? in
            switch digit {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
            default: nil
            }
        }
        guard digits.count == Self.length * 2 else { return nil }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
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
        // A field for the last day that can't be read isn't passed over: the codes would be good forever.
        self.init(key: try container.decode(SigningKeyID.self, forKey: .key), keyName: container.decode(.keyName, or: ""),
                  expires: try container.decodeIfPresent(FieldID.self, forKey: .expires))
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

// MARK: Writing and reading

extension SignedCode {
    /// The longest text that's read as a signed code, in characters. None is made longer, so every one that's printed can be checked.
    public static let longestText = 4096
    /// The most bytes of UTF-8 a value can be for its text to come to no more than that.
    public static let longestValue = (longestText - prefix.utf8.count) / 3 * 2 - headerLength - signatureLength

    /// The first and last days a code can expire, as records keep them.
    public static let firstExpiry = CivilDate(daysSince1970: dayZero + 1)?.stored ?? "", lastExpiry = CivilDate(daysSince1970: dayZero + 0xFFFF)?.stored ?? ""

    static let headerLength = SigningKeyID.length + 2, signatureLength = 64
    /// January 1, 2000, which days are counted from.
    private static let dayZero = 10_957
    /// What's signed starts with this, so nothing signed with the key for any other use can pass for a code.
    private static let purpose = Array("DogTags signed code 1\n".utf8)

    /// All of a code's bytes but its signature.
    func unsignedBytes() throws -> [UInt8] {
        guard !value.isEmpty else { throw BarcodeError.empty }
        // QR codes hold the most of any kind.
        guard value.utf8.count <= Self.longestValue else { throw BarcodeError.tooLong(.qr) }
        guard let id = key.bytes else { throw BarcodeError.cannotSign(.noKey("")) }
        var days = 0
        if let expiry {
            guard let day = CivilDate(stored: expiry) else { throw BarcodeError.cannotSign(.noExpiry) }
            days = day.daysSince1970 - Self.dayZero
            guard (1...0xFFFF).contains(days) else { throw BarcodeError.cannotSign(.expiryOutOfRange(expiry)) }
        }
        return id + [UInt8(days >> 8), UInt8(days & 0xFF)] + Array(value.utf8)
    }

    /// What's signed, for a code's bytes without their signature.
    static func message(for unsigned: some Sequence<UInt8>) -> Data { Data(purpose + unsigned) }

    static func text(_ unsigned: [UInt8], signature: some Sequence<UInt8>) -> String {
        prefix + String(decoding: Base45.encode(unsigned + signature), as: UTF8.self)
    }

    /// What a scanned text is, before its signature is checked.
    enum Reading {
        case signed(SignedCode, message: Data, signature: Data)
        case unreadable
        /// The text, without any space around it.
        case notSigned(String)
    }

    static func read(_ scanned: String) -> Reading {
        // Base 45 has a space in it, but no text ends in one: a last character is never worth more than 32, and a space is 36.
        let text = scanned.trimmed
        guard let version = version(of: text) else { return .notSigned(text) }
        guard version == prefix, text.utf8.count <= longestText, let bytes = Base45.decode(text.utf8.dropFirst(prefix.utf8.count)),
              bytes.count > headerLength + signatureLength else { return .unreadable }
        let unsigned = bytes.dropLast(signatureLength), written = unsigned.dropFirst(headerLength)
        let value = String(decoding: written, as: UTF8.self)
        // Anything in it that isn't UTF-8 would have been replaced.
        guard value.utf8.elementsEqual(written) else { return .unreadable }
        let days = Int(bytes[SigningKeyID.length]) << 8 | Int(bytes[SigningKeyID.length + 1])
        let code = SignedCode(key: SigningKeyID(bytes: bytes.prefix(SigningKeyID.length)), value: value,
                              expiry: days == 0 ? nil : CivilDate(daysSince1970: dayZero + days)?.stored)
        return .signed(code, message: message(for: unsigned), signature: Data(bytes.suffix(signatureLength)))
    }

    /// What a text starts with when it's a signed code of this version or another: "DT1:", "DT12:".
    private static func version(of text: String) -> String? {
        let start = text.utf8.prefix(6)
        guard start.starts(with: "DT".utf8), let colon = start.firstIndex(of: UInt8(ascii: ":")) else { return nil }
        let number = start[..<colon].dropFirst(2)
        guard !number.isEmpty, number.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
        return String(decoding: start[...colon], as: UTF8.self)
    }
}

// MARK: Checking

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
