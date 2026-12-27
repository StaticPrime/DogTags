import CryptoKit
import Foundation
import Security

/// An organization's Pass Type ID certificate with its private key, which signs passes. The key stays where it is, in the Keychain or in memory:
/// this only asks for signatures. It can be used from any thread, and a signature waits for the person when macOS asks them whether DogTags may
/// use the key, so it isn't for the main one.
public final class WalletCertificate: WalletSigning, @unchecked Sendable {
    public let details: WalletCertificateDetails
    public var issuer: WalletIssuer { details.issuer }

    private let parts: CertificateParts
    /// Apple's certificate that this one was signed with.
    private let authority: CertificateParts
    /// Neither it nor what signs with it changes, and Security's functions take it from any thread.
    private let key: SecKey
    private let isRSA: Bool

    /// Throws a `WalletPassError` for one that isn't a Pass Type ID certificate, has no private key, or isn't from Apple as far as this Mac can
    /// tell. One that has run out is taken, and refuses to sign.
    public convenience init(_ identity: SecIdentity) throws {
        try self.init(identity, authorities: WalletAuthorities.apples, finding: WalletAuthorities.onThisMac)
    }

    convenience init(_ identity: SecIdentity, authorities: [CertificateParts], finding: (SecCertificate) -> CertificateParts?) throws {
        var certificate: SecCertificate?, key: SecKey?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else {
            throw WalletPassError.badCertificate("The certificate can’t be read. Choose it again.")
        }
        let status = SecIdentityCopyPrivateKey(identity, &key)
        if Self.isRefusal(status) { throw WalletPassError.refused }
        try self.init(certificate, key: key, authorities: authorities, finding: finding)
    }

    /// `authorities` are the certificates it may be signed with, and `finding` looks elsewhere on the Mac for one that isn't among them.
    init(_ certificate: SecCertificate, key: SecKey?, authorities: [CertificateParts], finding: (SecCertificate) -> CertificateParts?) throws {
        let parts = CertificateParts(SecCertificateCopyData(certificate) as Data)
        details = try WalletCertificateDetails(parts)
        guard let parts else { throw WalletPassError.badCertificate("The certificate can’t be read. Choose it again.") }
        guard let key else { throw WalletPassError.noPrivateKey }
        // Some keys don't give their public half away. Then it's taken at its word, and a pass it signs wrong is the certificate's to find.
        if let own = SecKeyCopyPublicKey(key), let its = SecCertificateCopyKey(certificate), let own = SecKeyCopyExternalRepresentation(own, nil) as Data?,
           let its = SecKeyCopyExternalRepresentation(its, nil) as Data?, own != its { throw WalletPassError.noPrivateKey }
        if SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA256) {
            isRSA = true
        } else if SecKeyIsAlgorithmSupported(key, .sign, .ecdsaSignatureMessageX962SHA256) {
            isRSA = false
        } else {
            throw WalletPassError.badCertificate("The certificate’s private key can’t sign Wallet passes. Make a new one, and a certificate for it on Apple’s developer site.")
        }
        guard let authority = WalletAuthorities.signer(of: parts, among: authorities) ?? finding(certificate) else {
            throw WalletPassError.badCertificate("This Mac doesn’t have the certificate of Apple’s that yours was signed with, or yours isn’t from Apple. Download the newest “Worldwide "
                + "Developer Relations” certificate from apple.com/certificateauthority, open it, and try again.")
        }
        self.parts = parts
        self.authority = authority
        self.key = key
    }

    /// The signature says it was made on `date`, and the certificate has to be good then.
    ///
    /// It's written out here, and only the last step is Security's: `CMSEncoder` doesn't tell a person who says no from any other failure, always
    /// takes the time from the clock, and looks for certificates in the Keychain by itself.
    public func signature(for manifest: Data, on date: Date) throws -> Data {
        try details.check(on: date)
        let digest = DER.sequence(DER.Name.sha256, DER.null)
        let facts = [DER.sequence(DER.Name.contentType, DER.set([DER.Name.data])), DER.sequence(DER.Name.signingTime, DER.set([DER.date(date)])),
                     DER.sequence(DER.Name.messageDigest, DER.set([DER.bytes(Data(SHA256.hash(data: manifest)))]))]
        let signer = DER.sequence(DER.one, DER.sequence(parts.issuer, parts.serial), digest, DER.set(facts, tag: 0xA0),
                                  isRSA ? DER.sequence(DER.Name.rsa, DER.null) : DER.sequence(DER.Name.ecdsaSHA256), DER.bytes(try sign(DER.set(facts))))
        let signed = DER.sequence(DER.one, DER.set([digest]), DER.sequence(DER.Name.data), DER.set([parts.whole, authority.whole], tag: 0xA0), DER.set([signer]))
        return DER.sequence(DER.Name.signedData, DER.item(0xA0, signed))
    }

    private func sign(_ data: Data) throws -> Data {
        var failure: Unmanaged<CFError>?
        if let signature = SecKeyCreateSignature(key, isRSA ? .rsaSignatureMessagePKCS1v15SHA256 : .ecdsaSignatureMessageX962SHA256, data as CFData, &failure) {
            return signature as Data
        }
        throw Self.error(for: failure?.takeRetainedValue())
    }

    // MARK: When it can't

    /// What a failure to sign is to somebody making passes. A refusal is the same for everybody's, so there's no use in asking again for the next.
    static func error(for failure: Error?) -> WalletPassError {
        var next = failure.map { $0 as NSError }
        // One can be wrapped in another, but not forever.
        for _ in 0..<5 {
            guard let error = next else { break }
            if isRefusal(error) { return .refused }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        guard let error = failure.map({ $0 as NSError }) else { return .cantSign("macOS didn’t say why.") }
        let reason = error.domain == NSOSStatusErrorDomain ? SecCopyErrorMessageString(OSStatus(truncatingIfNeeded: error.code), nil) as String? : nil
        return .cantSign("macOS says: \((reason ?? error.localizedDescription).shortened(to: 200)) (\(error.code))")
    }

    private static func isRefusal(_ error: NSError) -> Bool {
        switch error.domain {
        case NSOSStatusErrorDomain: isRefusal(OSStatus(truncatingIfNeeded: error.code))
        // A key that asks for a finger or a password: that failed, the person or the system took the question away, or nobody could be asked.
        case "com.apple.LocalAuthentication": [-1, -2, -4, -8, -9, -1004].contains(error.code)
        // The same of a key on a smart card.
        case "CryptoTokenKit": [-4, -5, -9].contains(error.code)
        default: false
        }
    }

    /// Whether macOS or the person said no to using the key.
    static func isRefusal(_ status: OSStatus) -> Bool { refusals.contains(status) }

    private static let refusals: Set<OSStatus> = [
        errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecInteractionRequired,
        // What keys in the older kind of keychain say: no use of the key is allowed, it was refused, or nobody could be asked.
        -2_147_416_032, -2_147_416_031, -2_147_415_839, -2_147_415_840,
    ]
}

/// Apple's own certificates that developers' ones are signed with. They're public, and each pass has the right one in it.
enum WalletAuthorities {
    /// The ones that came with DogTags, as Apple has them at apple.com/certificateauthority.
    static let apples: [CertificateParts] = {
        guard let folder = KitResources.folder("Wallet"), let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "cer" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(CertificateParts.init) }
    }()

    /// The one a certificate was signed with: the one that's good longest, if there are more with the same key.
    static func signer(of certificate: CertificateParts, among authorities: [CertificateParts]) -> CertificateParts? {
        authorities.filter(certificate.isSigned).max { $0.goodUntil < $1.goodUntil }
    }

    /// One that's newer than DogTags, when the Mac has it: it has to lead to a root of Apple's that macOS trusts. Nothing is fetched.
    static func onThisMac(for certificate: SecCertificate) -> CertificateParts? {
        guard let parts = CertificateParts(SecCertificateCopyData(certificate) as Data) else { return nil }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust else { return nil }
        SecTrustSetNetworkFetchAllowed(trust, false)
        // One that has run out has an issuer too.
        SecTrustSetVerifyDate(trust, parts.goodFrom.addingTimeInterval(max(parts.goodUntil.timeIntervalSince(parts.goodFrom), 0) / 2) as CFDate)
        guard SecTrustEvaluateWithError(trust, nil), let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], chain.count >= 3 else { return nil }
        let found = chain.compactMap { CertificateParts(SecCertificateCopyData($0) as Data) }
        guard found.count == chain.count, found.last?.organization == "Apple Inc.", parts.isSigned(by: found[1]) else { return nil }
        return found[1]
    }
}
