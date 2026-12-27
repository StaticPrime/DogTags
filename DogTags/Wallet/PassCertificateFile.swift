import DogTagsKit
import Foundation
import Security

/// What's read out of certificates and the `.p12` files they come in. Nothing here keeps anything, or asks the Keychain for anything.
nonisolated enum PassCertificateFile {
    /// More than any certificate's file takes, with the ones that lead to Apple's in it.
    static let largest = 1 << 20

    /// Reads a file somebody chose, and not a whole disk if that's what it is.
    static func read(_ url: URL) throws -> Data {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? FileHandle(forReadingFrom: url) else { throw PassCertificateError.unreadable }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: largest + 1), !data.isEmpty else { throw PassCertificateError.unreadable }
        guard data.count <= largest else { throw PassCertificateError.tooLarge }
        return data
    }

    /// The certificate for passes in a `.p12` file, which is only looked at: it's put nowhere.
    static func look(in file: Data, password: String) throws -> PassCertificate {
        guard file.count <= largest else { throw PassCertificateError.tooLarge }
        let certificates = try certificates(in: file, password: password)
        // Last year's can be in it too, and macOS gives them in no order. It's the one that's good now, and of those the one that's good longest.
        let forPasses = certificates.compactMap(certificate(from:)), good = forPasses.filter { $0.trouble() == nil }
        if let certificate = (good.isEmpty ? forPasses : good).max(by: { $0.goodUntil < $1.goodUntil }) { return certificate }
        throw PassCertificateError.notForPasses(certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? "")
    }

    /// The certificates in a file that come with their private halves.
    private static func certificates(in file: Data, password: String) throws -> [SecCertificate] {
        if #available(macOS 15.0, *) {
            let certificates = try identities(in: file, password: password).compactMap(certificate(in:))
            guard !certificates.isEmpty else { throw PassCertificateError.noPrivateKey }
            return certificates
        }
        // Without a keychain to put them in, macOS gives the file's items and keeps none.
        var parameters = SecItemImportExportKeyParameters(), format = SecExternalFormat.formatPKCS12, type = SecExternalItemType.itemTypeAggregate, found: CFArray?
        let phrase = password as CFString
        parameters.passphrase = Unmanaged.passUnretained(phrase)
        let status = withExtendedLifetime(phrase) { SecItemImport(file as CFData, nil, &format, &type, [], &parameters, nil, &found) }
        guard status == errSecSuccess else { throw PassCertificateError(status) }
        let items = (found as? [Any] ?? []).map { $0 as CFTypeRef }, kinds = Set(items.map(CFGetTypeID))
        guard kinds.contains(SecKeyGetTypeID()) || kinds.contains(SecIdentityGetTypeID()) else { throw PassCertificateError.noPrivateKey }
        return items.compactMap { item in
            switch CFGetTypeID(item) {
            case SecCertificateGetTypeID(): (item as! SecCertificate)
            case SecIdentityGetTypeID(): certificate(in: item as! SecIdentity)
            default: nil
            }
        }
    }

    /// The identities in a file, in memory and nowhere else.
    @available(macOS 15.0, *)
    static func identities(in file: Data, password: String) throws -> [SecIdentity] {
        var found: CFArray?
        let options: [String: Any] = [kSecImportExportPassphrase as String: password, kSecImportToMemoryOnly as String: true]
        let status = SecPKCS12Import(file as CFData, options as CFDictionary, &found)
        guard status == errSecSuccess else { throw PassCertificateError(status) }
        return (found as? [[String: Any]] ?? []).compactMap { item in
            guard let identity = item[kSecImportItemIdentity as String] as CFTypeRef?, CFGetTypeID(identity) == SecIdentityGetTypeID() else { return nil }
            return (identity as! SecIdentity)
        }
    }

    private static func certificate(in identity: SecIdentity) -> SecCertificate? {
        var certificate: SecCertificate?
        return SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess ? certificate : nil
    }

    /// What an identity's certificate says; nil when it isn't one for passes.
    static func certificate(of identity: SecIdentity) -> PassCertificate? { certificate(in: identity).flatMap(certificate(from:)) }

    static func certificate(from certificate: SecCertificate) -> PassCertificate? { try? WalletCertificateDetails(certificate) }
}
