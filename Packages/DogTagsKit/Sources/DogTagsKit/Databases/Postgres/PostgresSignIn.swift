import CommonCrypto
import CryptoKit
import Foundation

/// Answers what a server asks for while somebody signs in. The password only goes out as it is over an encrypted connection; otherwise the server
/// gets proof that it's known.
struct PostgresSignIn {
    private let user: String
    private let password: String
    private let isEncrypted: Bool
    private let certificate: [UInt8]?
    private var steps: PostgresProof?
    /// Whether the server has shown that it knows the password as well, when it was asked to.
    private var isProven = false

    init(user: String, password: String, isEncrypted: Bool, certificate: [UInt8]?) {
        self.user = user
        self.password = password
        self.isEncrypted = isEncrypted
        self.certificate = certificate
    }

    /// What to send back; nil when it's nothing.
    mutating func answer(to request: PostgresSignInRequest) throws -> [UInt8]? {
        switch request {
        case .done:
            // One that lets anybody in after asking for proof hasn't given its own.
            guard steps == nil || isProven else { throw Self.unproven }
            return nil
        case .plainPassword:
            guard isEncrypted else {
                throw DatabaseError.unsupported("The server wants the password as it is, and this connection isn’t encrypted. DogTags only sends one like that over an encrypted connection.")
            }
            return PostgresRequest.password(try known())
        case let .md5(salt): return PostgresRequest.password(Self.md5(user: user, password: try known(), salt: salt))
        case let .steps(ways):
            // A server asks once. One that keeps on asking would have this Mac work out proofs without end, and hear one after another.
            guard steps == nil else { throw DatabaseError.lost }
            let binding: PostgresProof.Binding, hash = certificate.flatMap(PostgresCertificate.hash)
            if let hash, ways.contains(PostgresProof.boundName) {
                binding = .certificate(hash)
            } else {
                guard ways.contains(PostgresProof.name) else { throw Self.unknown }
                // Says so when it could have been tied to the certificate, so a server that offered it notices that somebody took the offer out.
                binding = hash == nil || ways.contains(PostgresProof.boundName) ? .none : .notOffered
            }
            let proof = PostgresProof(password: try known(), binding: binding)
            steps = proof
            return PostgresRequest.signIn(with: proof.way, proof.first)
        case let .nextStep(words):
            guard var proof = steps, !proof.isGiven else { throw DatabaseError.lost }
            let answer = try proof.answer(to: words)
            steps = proof
            return PostgresRequest.signIn(answer)
        case let .lastStep(words):
            guard let proof = steps else { throw DatabaseError.lost }
            guard proof.isRight(words) else { throw Self.unproven }
            isProven = true
            return nil
        case .other: throw Self.unknown
        }
    }

    private func known() throws -> String {
        guard !password.isEmpty else { throw DatabaseError.signInRefused("It asks for a password.") }
        guard !password.utf8.contains(0) else { throw DatabaseError.signInRefused("") }
        return password
    }

    private static let unknown = DatabaseError.unsupported("The server wants a way of signing in that DogTags doesn’t have. It has to let this user in with a password.")
    /// It isn't about its certificate: there may not be one.
    private static let unproven = DatabaseError.unsupported("The server couldn’t show that it knows the password, so somebody else could be answering for it.")

    static func md5(user: String, password: String, salt: [UInt8]) -> String {
        func hash(_ bytes: [UInt8]) -> String { Insecure.MD5.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
        return "md5" + hash(Array(hash(Array((password + user).utf8)).utf8) + salt)
    }
}

/// SCRAM-SHA-256 (RFC 5802 and 7677), in which both sides show that they know the password and neither says it. Tied to the server's certificate
/// (RFC 5929), what's shown is worth nothing to anybody in between.
struct PostgresProof {
    enum Binding: Hashable {
        /// The connection has no certificate to tie it to.
        case none
        /// It has, and the server didn't offer to.
        case notOffered
        case certificate([UInt8])
    }

    static let name = "SCRAM-SHA-256", boundName = "SCRAM-SHA-256-PLUS"
    /// Fewer rounds than this would make the password too easy to find out from what's sent, and more would only keep this Mac busy.
    static let rounds = 4096...10_000_000

    private let password: String
    private let binding: Binding
    private let nonce: String
    private let user: String
    private var expected: [UInt8]?
    /// Whether the server has been answered.
    var isGiven: Bool { expected != nil }

    /// PostgreSQL takes the user's name from the start of the connection, so there's none here but in tests.
    init(password: String, binding: Binding, nonce: String = Self.randomNonce(), user: String = "") {
        self.password = PreparedPassword.text(password)
        self.binding = binding
        self.nonce = nonce
        self.user = user
    }

    var way: String { if case .certificate = binding { Self.boundName } else { Self.name } }

    private var head: String {
        switch binding {
        case .none: "n,,"
        case .notOffered: "y,,"
        case .certificate: "p=tls-server-end-point,,"
        }
    }

    private var bareFirst: String { "n=\(user),r=\(nonce)" }
    var first: String { head + bareFirst }

    /// The proof, for what the server sent: its part of the nonce, the salt and the rounds.
    mutating func answer(to words: String) throws -> String {
        guard let parts = Self.parts(of: words), parts["m"] == nil, let nonce = parts["r"], nonce.utf8.count > self.nonce.utf8.count, nonce.hasPrefix(self.nonce),
              let salt = parts["s"].flatMap({ Data(base64Encoded: $0) }), !salt.isEmpty, let rounds = parts["i"].flatMap({ Int($0) }), Self.rounds.contains(rounds) else {
            throw DatabaseError.lost
        }
        let salted = Self.salted(password, salt: [UInt8](salt), rounds: rounds)
        let clientKey = Self.sign("Client Key", with: salted), storedKey = Array(SHA256.hash(data: clientKey))
        var tied = Array(head.utf8)
        if case let .certificate(hash) = binding { tied += hash }
        let answer = "c=\(Data(tied).base64EncodedString()),r=\(nonce)"
        let everything = "\(bareFirst),\(words),\(answer)"
        let proof = zip(clientKey, Self.sign(everything, with: storedKey)).map { $0 ^ $1 }
        expected = Self.sign(everything, with: Self.sign("Server Key", with: salted))
        return "\(answer),p=\(Data(proof).base64EncodedString())"
    }

    /// Whether the server's own proof is right.
    func isRight(_ words: String) -> Bool {
        guard let expected, let shown = Self.parts(of: words)?["v"].flatMap({ Data(base64Encoded: $0) }), shown.count == expected.count else { return false }
        return zip(shown, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func parts(of words: String) -> [String: String]? {
        guard words.utf8.count <= 1 << 14 else { return nil }
        var parts: [String: String] = [:]
        for part in words.split(separator: ",", omittingEmptySubsequences: false) {
            guard part.count >= 2, part.dropFirst().first == "=" else { return nil }
            parts[String(part.prefix(1))] = parts[String(part.prefix(1))] ?? String(part.dropFirst(2))
        }
        return parts
    }

    private static func sign(_ words: String, with key: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: Array(words.utf8), using: SymmetricKey(data: key)))
    }

    private static func salted(_ password: String, salt: [UInt8], rounds: Int) -> [UInt8] {
        var key = [UInt8](repeating: 0, count: SHA256.byteCount)
        let bytes = Array(password.utf8).map { CChar(bitPattern: $0) }
        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes, bytes.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, key.count)
        return key
    }

    /// Something new for every sign-in, without a comma in it.
    static func randomNonce() -> String { SymmetricKey(size: .init(bitCount: 192)).withUnsafeBytes { Data($0).base64EncodedString() } }
}

/// SASLprep (RFC 4013): a password typed in another but equivalent way, with a wide letter or a different kind of space, is the same one.
enum PreparedPassword {
    /// The password as servers keep it. One with characters that can't be in one is kept as it was typed, by the server too.
    static func text(_ password: String) -> String {
        guard !password.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else { return password }
        var mapped = String.UnicodeScalarView()
        for scalar in password.unicodeScalars where !isNothing(scalar) { mapped.append(isSpace(scalar) ? " " : scalar) }
        let text = String(mapped).precomposedStringWithCompatibilityMapping, scalars = text.unicodeScalars
        guard !scalars.isEmpty, !scalars.contains(where: { isForbidden($0) || isTooNew($0) }) else { return password }
        guard scalars.contains(where: isRightToLeft) else { return text }
        // Right-to-left letters have to be at both ends, with no others among them.
        guard let first = scalars.first, let last = scalars.last, isRightToLeft(first), isRightToLeft(last), !scalars.contains(where: isLeftToRight) else { return password }
        return text
    }

    /// Hyphens that don't show, joiners and the like, which are left out.
    private static func isNothing(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAD, 0x34F, 0x1806, 0x180B...0x180D, 0x200B...0x200D, 0x2060, 0xFE00...0xFE0F, 0xFEFF: true
        default: false
        }
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xA0, 0x1680, 0x2000...0x200B, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    /// Control and private characters, those that say how others are shown, and what's no character at all.
    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0...0x1F, 0x7F...0x9F, 0x340, 0x341, 0x6DD, 0x70F, 0x180E, 0x200C...0x200F, 0x2028...0x202E, 0x2060...0x2063, 0x206A...0x206F, 0x2FF0...0x2FFB, 0xE000...0xF8FF, 0xFDD0...0xFDEF, 0xFEFF,
             0xFFF9...0xFFFF, 0x1D173...0x1D17A, 0xE0001, 0xE0020...0xE007F, 0xF0000...0x10FFFF: true
        case let value: isSpace(scalar) || value & 0xFFFE == 0xFFFE
        }
    }

    /// It came into Unicode after 3.2, which this goes by.
    private static func isTooNew(_ scalar: Unicode.Scalar) -> Bool {
        guard let age = scalar.properties.age else { return true }
        return age.major > 3 || (age.major == 3 && age.minor > 2)
    }

    private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x5BE, 0x5C0, 0x5C3, 0x5D0...0x5EA, 0x5F0...0x5F4, 0x61B, 0x61F, 0x621...0x63A, 0x640...0x64A, 0x66D...0x66F, 0x671...0x6D5, 0x6E5...0x6E6, 0x6FA...0x6FE, 0x700...0x70D, 0x710, 0x712...0x72C, 0x780...0x7A5,
             0x7B1, 0xFB1D, 0xFB1F...0xFB28, 0xFB2A...0xFB36, 0xFB38...0xFB3C, 0xFB3E, 0xFB40...0xFB41, 0xFB43...0xFB44, 0xFB46...0xFBB1, 0xFBD3...0xFD3D, 0xFD50...0xFD8F, 0xFD92...0xFDC7, 0xFDF0...0xFDFC, 0xFE70...0xFE74,
             0xFE76...0xFEFC: true
        default: false
        }
    }

    private static func isLeftToRight(_ scalar: Unicode.Scalar) -> Bool {
        guard !isRightToLeft(scalar) else { return false }
        return switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .spacingMark, .letterNumber: true
        default: false
        }
    }
}

/// What a sign-in is tied to: a hash of the server's certificate, made the way the certificate's own signature was.
enum PostgresCertificate {
    /// Nil when the certificate doesn't say how in a way that's known here.
    static func hash(_ certificate: [UInt8]) -> [UInt8]? {
        // A certificate is a list of three: what it says, how it's signed, and the signature.
        guard let whole = Item(certificate[...]), whole.tag == 0x30, let said = Item(whole.contents), let way = Item(said.rest), way.tag == 0x30,
              let name = Item(way.contents), name.tag == 0x06 else { return nil }
        switch Array(name.contents) {
        // RSA and ECDSA with SHA-256, and with the older MD5 and SHA-1, for which SHA-256 is to be taken as well.
        case rsa + [11], rsa + [4], rsa + [5], ecdsa + [3, 2], ecdsa + [1]: return Array(SHA256.hash(data: certificate))
        case rsa + [12], ecdsa + [3, 3]: return Array(SHA384.hash(data: certificate))
        case rsa + [13], ecdsa + [3, 4]: return Array(SHA512.hash(data: certificate))
        default: return nil
        }
    }

    /// 1.2.840.113549.1.1 and 1.2.840.10045.4.
    private static let rsa: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 1], ecdsa: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 4]

    /// A piece of a certificate: what kind it is, what's in it, and what comes after it.
    private struct Item {
        var tag: UInt8
        var contents: ArraySlice<UInt8>
        var rest: ArraySlice<UInt8>

        init?(_ bytes: ArraySlice<UInt8>) {
            guard bytes.count >= 2 else { return nil }
            tag = bytes[bytes.startIndex]
            var length = Int(bytes[bytes.startIndex + 1]), start = bytes.startIndex + 2
            if length >= 0x80 {
                let count = length - 0x80
                guard (1...4).contains(count), bytes.endIndex - start >= count else { return nil }
                length = bytes[start..<(start + count)].reduce(0) { $0 << 8 | Int($1) }
                start += count
            }
            guard length <= bytes.endIndex - start else { return nil }
            contents = bytes[start..<(start + length)]
            rest = bytes[(start + length)...]
        }
    }
}
