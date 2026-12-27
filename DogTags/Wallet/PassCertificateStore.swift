import DogTagsKit
import Foundation
import Security

/// An organization's certificate for its passes, from Apple: who it's for and how long it's good. Its private half stays where it's kept.
typealias PassCertificate = WalletCertificateDetails

extension WalletCertificateDetails {
    /// Why it signs nothing that a phone would take on a day; nil when it does.
    nonisolated func trouble(on date: Date = Date()) -> String? {
        if date > goodUntil { return "It ran out on \(Self.day(goodUntil)). Get a new one from Apple for “\(passType)”: passes signed with that replace the ones people have." }
        if date < goodFrom { return "It isn’t good until \(Self.day(goodFrom)). If that’s in the past, this Mac’s clock is wrong." }
        return nil
    }

    /// What it's called on screen: whoever made the certificate wrote it.
    nonisolated var passType: String { CodeAnswer.shown(issuer.passType) }

    /// "Riverside Community Center, team ABCDE12345".
    nonisolated var owner: String {
        let name = CodeAnswer.shown(organization), team = "team \(CodeAnswer.shown(issuer.team))"
        return name.isEmpty ? team.prefix(1).uppercased() + team.dropFirst() : "\(name), \(team)"
    }

    /// "Good until December 27, 2027", or that it isn't.
    nonisolated func validity(on date: Date = Date()) -> String {
        if date > goodUntil { return "Ran out on \(Self.day(goodUntil))" }
        return date < goodFrom ? "Not good until \(Self.day(goodFrom))" : "Good until \(Self.day(goodUntil))"
    }

    nonisolated static func day(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }
}

/// Why a certificate can't be had, kept or read out of its file.
nonisolated enum PassCertificateError: Error, LocalizedError, Hashable, Sendable {
    case keychain(KeyStoreError)
    case wrongPassword
    /// Not a file of the kind Keychain Access exports.
    case unreadable
    case tooLarge
    /// There's no private half in it.
    case noPrivateKey
    /// It's a certificate for something else, called this.
    case notForPasses(String)
    /// It isn't in the Keychain any more.
    case gone

    init(_ status: OSStatus) {
        self = switch status {
        case errSecAuthFailed, errSecPkcs12VerifyFailure, errSecPassphraseRequired: .wrongPassword
        case errSecDecode, errSecUnknownFormat, errSecInvalidData, errSecUnsupportedFormat: .unreadable
        default: .keychain(KeyStoreError(status))
        }
    }

    var errorDescription: String? {
        switch self {
        case .keychain(.locked): "The Keychain is locked. Unlock it, then try again."
        case .keychain(.denied): "macOS didn’t let DogTags use the Keychain. Try again, and allow it when macOS asks."
        case .keychain(.damaged), .keychain(.newerVersion): "The Keychain’s answer couldn’t be read. Try again."
        case let .keychain(.other(status)): "The Keychain couldn’t be used. (\(status))"
        case .wrongPassword: "That isn’t the file’s password."
        case .unreadable: "This isn’t a certificate file that DogTags can read. Export the certificate from Keychain Access again, as a .p12 file."
        case .tooLarge: "This file is far too large to be a certificate."
        case .noPrivateKey: "This file has a certificate but not its private key, so nothing can be signed with it. In Keychain Access, open the certificate’s triangle, select the key along with it, and export both as a .p12 file."
        case let .notForPasses(name):
            (name.isEmpty ? "This certificate" : "“\(CodeAnswer.shown(name))”") + " isn’t a certificate for passes. DogTags needs one that Apple calls a Pass Type ID certificate."
        case .gone: "The certificate isn’t in this Mac’s Keychain any more. Choose another, or add it again from its file."
        }
    }
}

/// Where certificates for passes are kept with their private halves. Every call may wait, on the disk or on the person answering a question from
/// macOS, so none is made on the main thread. They throw `PassCertificateError`.
nonisolated protocol PassCertificateStore: Sendable {
    /// Whether what's added is gone once DogTags quits.
    var isTemporary: Bool { get }
    /// Every certificate for passes that's here with its private half, run out or not. None of any other kind.
    func certificates() throws -> [PassCertificate]
    /// What signs with one; nil when it isn't here any more.
    func signer(for id: PassCertificate.ID) throws -> (any WalletSigning)?
    /// What's in a .p12 file, without keeping anything of it.
    func look(in file: Data, password: String) throws -> PassCertificate
    /// Keeps what's in a .p12 file.
    func keep(_ file: Data, password: String) throws -> PassCertificate
}

// MARK: - The Keychain

/// What's asked of macOS about certificates, or a check's stand-ins for it.
nonisolated struct PassKeychainCalls: Sendable {
    /// Finds what's in the Keychain.
    var copy: @Sendable (_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus
    /// Puts what's in a .p12 file in the login Keychain.
    var add: @Sendable (_ file: Data, _ password: String) -> OSStatus

    /// The real ones. A launch to be checked is stopped before either.
    static let system = PassKeychainCalls(copy: KeychainCalls.system.copy) { file, password in
        guard KeychainCalls.isAllowed() else { return errSecNotAvailable }
        var found: CFArray?
        return SecPKCS12Import(file as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &found)
    }
}

/// The certificates in this Mac's Keychain. DogTags adds what somebody says to, from a file, and never changes or deletes any.
nonisolated struct KeychainPassCertificateStore: PassCertificateStore {
    var calls = PassKeychainCalls.system

    var isTemporary: Bool { false }

    /// The most that's looked through: far more than anybody has.
    private static let most = 1_000

    func certificates() throws -> [PassCertificate] {
        var seen = Set<PassCertificate.ID>()
        // The same one can be in two keychains.
        return try identities().compactMap { PassCertificateFile.certificate(of: $0) }.filter { seen.insert($0.id).inserted }
    }

    func signer(for id: PassCertificate.ID) throws -> (any WalletSigning)? {
        guard let identity = try identities().first(where: { PassCertificateFile.certificate(of: $0)?.id == id }) else { return nil }
        return try WalletCertificate(identity)
    }

    func look(in file: Data, password: String) throws -> PassCertificate { try PassCertificateFile.look(in: file, password: password) }

    func keep(_ file: Data, password: String) throws -> PassCertificate {
        let certificate = try look(in: file, password: password)
        let status = calls.add(file, password)
        // One that's there already is where it should be.
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw PassCertificateError(status) }
        guard let kept = try certificates().first(where: { $0.id == certificate.id }) else { throw PassCertificateError.gone }
        return kept
    }

    /// Certificates that have their private halves here. Finding them uses none of those, so macOS asks nobody anything.
    private func identities() throws -> [SecIdentity] {
        let query: [String: Any] = [kSecClass as String: kSecClassIdentity, kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnRef as String: true]
        var found: CFTypeRef?
        switch calls.copy(query as CFDictionary, &found) {
        case errSecSuccess: break
        case errSecItemNotFound: return []
        case let status: throw PassCertificateError.keychain(KeyStoreError(status))
        }
        guard let items = found as? [Any] else { throw PassCertificateError.keychain(.damaged) }
        return items.prefix(Self.most).compactMap { item in
            let item = item as CFTypeRef
            return CFGetTypeID(item) == SecIdentityGetTypeID() ? (item as! SecIdentity) : nil
        }
    }
}

// MARK: - Memory

/// Certificates kept only until DogTags quits, for checks.
nonisolated final class MemoryPassCertificateStore: PassCertificateStore {
    let isTemporary: Bool
    private struct Contents {
        var items: [(certificate: PassCertificate, signer: any WalletSigning)] = []
        var files: [Data: (password: String, certificate: PassCertificate, signer: any WalletSigning)] = [:]
        var refusal: PassCertificateError?
        var reads = 0
    }
    private let contents = Locked(Contents())

    /// `isTemporary` is false only to picture the sheets as they are with the Keychain.
    init(isTemporary: Bool = true) { self.isTemporary = isTemporary }

    private func use<Value>(_ work: (inout Contents) throws -> Value) throws -> Value {
        try contents.withLock { contents in
            if let refusal = contents.refusal { throw refusal }
            return try work(&contents)
        }
    }

    func certificates() throws -> [PassCertificate] {
        try use { contents in
            contents.reads += 1
            return contents.items.map(\.certificate)
        }
    }

    func signer(for id: PassCertificate.ID) throws -> (any WalletSigning)? { try use { $0.items.first { $0.certificate.id == id }?.signer } }

    func look(in file: Data, password: String) throws -> PassCertificate {
        // One of a check's own, or a real one, which is only read.
        guard let known = contents.withLock({ $0.files[file] }) else { return try PassCertificateFile.look(in: file, password: password) }
        guard known.password == password else { throw PassCertificateError.wrongPassword }
        return known.certificate
    }

    func keep(_ file: Data, password: String) throws -> PassCertificate {
        let certificate = try look(in: file, password: password)
        return try use { contents in
            guard let known = contents.files[file] else { throw PassCertificateError.unreadable }
            contents.items.removeAll { $0.certificate.id == certificate.id }
            contents.items.append((certificate, known.signer))
            return certificate
        }
    }

    // MARK: For checks

    func put(_ certificate: PassCertificate, _ signer: any WalletSigning) { contents.withLock { $0.items.append((certificate, signer)) } }
    /// Has some bytes be a file with a certificate in it.
    func setFile(_ file: Data, password: String, _ certificate: PassCertificate, _ signer: any WalletSigning) {
        contents.withLock { $0.files[file] = (password, certificate, signer) }
    }
    func take(_ id: PassCertificate.ID) { contents.withLock { $0.items.removeAll { $0.certificate.id == id } } }
    /// Has it refuse everything, or nothing more.
    func refuse(_ error: PassCertificateError?) { contents.withLock { $0.refusal = error } }
    /// How many times it was asked what's there.
    var readCount: Int { contents.withLock { $0.reads } }
}
