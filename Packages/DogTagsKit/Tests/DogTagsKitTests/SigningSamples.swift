import Foundation
@testable import DogTagsKit

/// Keys and codes the signing tests share. Nothing here is anyone's: the key is one that RFC 8032 prints as an example.
enum SigningSamples {
    /// The first test key in RFC 8032, 7.1, and its id.
    static let privateKey = bytes("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    static let publicKey = bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    static let id = SigningKeyID(rawValue: "21fe31dfa154a261")

    /// "A-1042", good through June 30, 2027, and "José Müller; 日本語", good forever. Both were signed by a program that shares nothing with
    /// DogTags.
    static let numberText = "DT1:HD4WD6ZHKYNK7/4ZA8$96.Q6:6QD8E-DAFJ5OQDF56U0I8:6990HBGKEAXIFTQ0E+5GN1TC94Y40LEQBO 6C+/PAWDJEFW.35V4T+GLEOCS2Y/3E%D3VJ20B"
    static let nameText = "DT1:HD4WD6ZHKYNK000KI9PSE6HLH$9- NTVD%JE774V7J-6TT%LSPLB.RN7SDU92464SS4XJB0UF7B2VK/*HHFJ:65XJC%87 1JNKH+13%EG0U2UK7SOCVC6VFL$K7%VH+3HXPDA6D89N$C6G 0Q13"
    static let number = SignedCode(key: id, value: "A-1042", expiry: "2027-06-30")
    static let name = SignedCode(key: id, value: "José Müller; 日本語")

    /// December 24, 2026, at noon in Greenwich.
    static let today = RecordSamples.date
    static let greenwich = TimeZone(identifier: "GMT")!

    /// A keyring that can sign with the example key.
    static func keyring(named name: String = "Front Desk") throws -> SigningKeyring {
        let keyring = SigningKeyring()
        try keyring.add(privateKey: privateKey, name: name, created: today)
        return keyring
    }

    static func bytes(_ digits: String) -> Data {
        let digits = digits.utf8.map { UInt8(String(UnicodeScalar($0)), radix: 16)! }
        return Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }

    /// The ways a secret could show up in text: as digits, in base 64, or as a list of numbers.
    static func traces(of secret: Data, in text: String) -> [String] {
        let digits = secret.map { String(format: "%02x", $0) }.joined()
        let list = secret.prefix(8).map(String.init).joined(separator: ", ")
        return [String(digits.prefix(16)), String(digits.suffix(16)), String(secret.base64EncodedString().prefix(12)), list, list.replacingOccurrences(of: " ", with: "")]
            .filter { text.lowercased().contains($0.lowercased()) }
    }
}

extension CodeCheck {
    /// What was found, without the key.
    var summary: String {
        switch self {
        case let .genuine(code, _): "genuine \(code.value) \(code.expiry ?? "-")"
        case let .expired(code, _): "expired \(code.value) \(code.expiry ?? "-")"
        case let .forged(code, _): "forged \(code.value) \(code.expiry ?? "-")"
        case let .unknownKey(code): "unknown \(code.value) \(code.expiry ?? "-")"
        case .unreadable: "unreadable"
        case let .notSigned(text): "not signed \(text)"
        }
    }

    var isGenuine: Bool { if case .genuine = self { true } else { false } }
}
