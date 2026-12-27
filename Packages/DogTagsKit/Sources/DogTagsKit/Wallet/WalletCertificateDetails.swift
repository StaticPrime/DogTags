import CryptoKit
import Foundation
import Security

/// What a certificate says of itself, read without the private key that goes with it: enough to list the ones on a Mac, or to look at a `.p12` before
/// it's kept.
public struct WalletCertificateDetails: Hashable, Identifiable, Sendable {
    /// The certificate's SHA-256 as 64 hexadecimal digits, to know it by.
    public var id: String
    /// The pass type and the team it's for.
    public var issuer: WalletIssuer
    /// Whom Apple gave it to.
    public var organization: String
    public var goodFrom: Date
    public var goodUntil: Date

    public init(id: String, issuer: WalletIssuer, organization: String, goodFrom: Date, goodUntil: Date) {
        self.id = id
        self.issuer = issuer
        self.organization = organization
        self.goodFrom = goodFrom
        self.goodUntil = goodUntil
    }

    /// Throws `WalletPassError.badCertificate` for one that isn't a Pass Type ID certificate. One that has run out, or isn't good yet, is read as any
    /// other: `check(on:)` tells.
    public init(_ certificate: SecCertificate) throws {
        try self.init(CertificateParts(SecCertificateCopyData(certificate) as Data))
    }

    /// The longest pass type, team or organization read: far longer than any.
    private static let longestName = 500

    init(_ parts: CertificateParts?) throws {
        guard let parts else { throw WalletPassError.badCertificate("This certificate can’t be read. Download it again from Apple’s developer site.") }
        // "Pass Type ID: pass.com.example.badge", or for the ones that may work at a reader too, a little more before the colon.
        let named = parts.commonName.flatMap { name in name.hasPrefix("Pass Type ID") ? name.split(separator: ":", maxSplits: 1).dropFirst().first.map { String($0).trimmed } : nil }
        let type = [parts.userID, named].compactMap(\.self).first { $0.hasPrefix("pass.") && $0.utf8.count > 5 }
        guard let type, let team = parts.unit?.trimmed, !team.isEmpty, type.utf8.count <= Self.longestName, team.utf8.count <= Self.longestName else {
            throw WalletPassError.badCertificate("This isn’t a Pass Type ID certificate, the kind Apple gives out for Wallet passes. Choose another.")
        }
        self.init(id: SHA256.hash(data: parts.whole).map { String(format: "%02x", $0) }.joined(), issuer: WalletIssuer(passType: type, team: team),
                  organization: (parts.organization ?? "").shortened(to: Self.longestName), goodFrom: parts.goodFrom, goodUntil: parts.goodUntil)
    }

    /// Throws when it can't sign on a day: it has run out, or isn't good yet.
    public func check(on date: Date) throws {
        if date > goodUntil { throw WalletPassError.certificateExpired(goodUntil) }
        if date < goodFrom { throw WalletPassError.certificateNotYetGood(goodFrom) }
    }
}

/// The parts of a certificate (X.509) that DogTags goes by.
struct CertificateParts {
    let whole: Data
    /// Everything its issuer signed, how, and the signature.
    let signed: Data
    let algorithm: SecKeyAlgorithm?
    let signature: Data
    /// Its number and who signed it, as they're written in it.
    let serial: Data
    let issuer: Data
    let subject: Data
    let goodFrom: Date
    let goodUntil: Date
    let commonName: String?
    let organization: String?
    let unit: String?
    let userID: String?

    init?(_ data: Data) {
        guard let outer = DERItem.first(in: data), outer.tag == 0x30, let parts = outer.items, parts.count == 3, parts[0].tag == 0x30,
              var fields = parts[0].items, let algorithm = parts[1].items?.first, parts[2].tag == 0x03, parts[2].content.first == 0 else { return nil }
        // The version is left out of the oldest.
        if fields.first?.tag == 0xA0 { fields.removeFirst() }
        guard fields.count >= 6, fields[0].tag == 0x02, let dates = fields[3].items, dates.count == 2, let goodFrom = dates[0].date,
              let goodUntil = dates[1].date else { return nil }
        whole = outer.whole
        signed = parts[0].whole
        self.algorithm = Self.algorithms[algorithm.whole]
        signature = parts[2].content.dropFirst()
        serial = fields[0].whole
        issuer = fields[2].whole
        subject = fields[4].whole
        self.goodFrom = goodFrom
        self.goodUntil = goodUntil
        let names = (fields[4].items ?? []).flatMap { $0.items ?? [] }.compactMap(\.items)
        func name(_ kind: Data) -> String? { names.first { $0.count == 2 && $0[0].whole == kind }?[1].text }
        commonName = name(DER.Name.commonName)
        organization = name(DER.Name.organization)
        unit = name(DER.Name.unit)
        userID = name(DER.Name.userID)
    }

    /// Whether the signature on it was made with another certificate's key.
    func isSigned(by other: CertificateParts) -> Bool {
        guard let algorithm, issuer == other.subject, let certificate = SecCertificateCreateWithData(nil, other.whole as CFData),
              let key = SecCertificateCopyKey(certificate), SecKeyIsAlgorithmSupported(key, .verify, algorithm) else { return false }
        return SecKeyVerifySignature(key, algorithm, signed as CFData, signature as CFData, nil)
    }

    /// How certificates are signed, by the names of the ways.
    private static let algorithms: [Data: SecKeyAlgorithm] = {
        func rsa(_ last: UInt8) -> Data { Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, last]) }
        func ecdsa(_ last: UInt8) -> Data { Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, last]) }
        return [rsa(11): .rsaSignatureMessagePKCS1v15SHA256, rsa(12): .rsaSignatureMessagePKCS1v15SHA384, rsa(13): .rsaSignatureMessagePKCS1v15SHA512,
                ecdsa(2): .ecdsaSignatureMessageX962SHA256, ecdsa(3): .ecdsaSignatureMessageX962SHA384, ecdsa(4): .ecdsaSignatureMessageX962SHA512]
    }()
}
