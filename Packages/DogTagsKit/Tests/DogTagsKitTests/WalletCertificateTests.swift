import CryptoKit
import Foundation
import Security
import Testing
@testable import DogTagsKit

/// Reading Pass Type ID certificates and signing with them.
struct WalletCertificateTests {
    typealias S = WalletSamples

    private static func error(_ work: () throws -> Void) -> WalletPassError? {
        do { try work() } catch { return error as? WalletPassError }
        return nil
    }

    private static func isBad(_ error: WalletPassError?, _ words: String) -> Bool {
        if case let .badCertificate(reason)? = error { reason.contains(words) } else { false }
    }

    // MARK: Reading

    @Test func aCertificateSaysWhomItsFor() throws {
        let made = try S.certificates(), certificate = try #require(made.certificates["pass"])
        let details = try WalletCertificateDetails(certificate)
        #expect(details.issuer == WalletIssuer(passType: S.passType, team: S.team) && details.organization == "Harbor Museum")
        #expect(details.id == SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined())
        #expect(abs(details.goodUntil.timeIntervalSince(details.goodFrom) - 3000 * 86_400) < 2 && abs(details.goodFrom.timeIntervalSinceNow) < 3600)
        // One whose name has more in it, and no user ID.
        #expect(try WalletCertificateDetails(try #require(made.certificates["curve"])).issuer == details.issuer)
    }

    @Test func anotherKindIsToldApartFromOneThatHasRunOut() throws {
        let made = try S.certificates(), other = try #require(made.certificates["other"])
        #expect(Self.isBad(Self.error { _ = try WalletCertificateDetails(other) }, "Pass Type ID"))
        #expect(Self.isBad(Self.error { _ = try S.signer("other") }, "Pass Type ID"))
        let details = try WalletCertificateDetails(try #require(made.certificates["pass"]))
        try details.check(on: Date())
        let late = details.goodUntil.addingTimeInterval(1), early = details.goodFrom.addingTimeInterval(-1)
        #expect(Self.error { try details.check(on: late) } == .certificateExpired(details.goodUntil))
        #expect(Self.error { try details.check(on: early) } == .certificateNotYetGood(details.goodFrom))
        // It can still be chosen, and says so when it's asked to sign.
        let signer = try S.signer()
        #expect(Self.error { _ = try signer.signature(for: Data(), on: late) } == .certificateExpired(details.goodUntil))
        #expect(Self.error { _ = try signer.signature(for: Data(), on: early) } == .certificateNotYetGood(details.goodFrom))
    }

    @Test func itNeedsItsOwnPrivateKey() throws {
        let made = try S.certificates(), certificate = try #require(made.certificates["pass"])
        func problem(_ key: SecKey?) -> WalletPassError? { Self.error { _ = try WalletCertificate(certificate, key: key, authorities: [made.authority]) { _ in nil } } }
        #expect(problem(nil) == .noPrivateKey && problem(made.keys["other"]) == .noPrivateKey && problem(made.keys["pass"]) == nil)
    }

    @Test func itHasToLeadToAnAuthority() throws {
        let made = try S.certificates(), certificate = try #require(made.certificates["pass"]), key = made.keys["pass"]
        func problem(_ authorities: [CertificateParts], finding: CertificateParts? = nil) -> WalletPassError? {
            Self.error { _ = try WalletCertificate(certificate, key: key, authorities: authorities) { _ in finding } }
        }
        // One with the right name but another key didn't sign it, and nor did any of Apple's.
        #expect(Self.isBad(problem([]), "apple.com/certificateauthority") && Self.isBad(problem([made.stranger] + WalletAuthorities.apples), "Apple"))
        #expect(problem([made.stranger, made.authority]) == nil && problem([], finding: made.authority) == nil)
    }

    /// Apple's certificates as they are at apple.com/certificateauthority, checked against the roots macOS has when they were added.
    @Test func applesOwnAreHere() {
        let known = [
            "G3": "dcf21878c77f4198e4b4614f03d696d89c66c66008d4244e1b99161aac91601f",
            "G4": "ea4757885538dd8cb59ff4556f676087d83c85e70902c122e42c0808b5bce14c",
            "G6": "bdd4ed6e74691f0c2bfd01be0296197af1379e0418e2d300efa9c3bef642ca30",
        ]
        let found = WalletAuthorities.apples
        #expect(Dictionary(found.map { ($0.unit ?? "", SHA256.hash(data: $0.whole).map { String(format: "%02x", $0) }.joined()) }) { $1 } == known)
        #expect(found.count == 3 && found.allSatisfy { $0.organization == "Apple Inc." && $0.commonName == "Apple Worldwide Developer Relations Certification Authority" })
        #expect(found.allSatisfy { $0.algorithm != nil && $0.goodUntil > RecordSamples.date })
    }

    // MARK: Signing

    /// What Security makes of a signature.
    private func read(_ signature: Data, of content: Data) throws -> (status: CMSSignerStatus, certificates: [Data], date: Date?) {
        var decoder: CMSDecoder?
        try #require(CMSDecoderCreate(&decoder) == errSecSuccess)
        let message = try #require(decoder)
        try #require(signature.withUnsafeBytes { CMSDecoderUpdateMessage(message, $0.baseAddress!, $0.count) } == errSecSuccess)
        CMSDecoderSetDetachedContent(message, content as CFData)
        try #require(CMSDecoderFinalizeMessage(message) == errSecSuccess)
        var count = 0, status = CMSSignerStatus.unsigned, certificates: CFArray?, seconds: CFAbsoluteTime = 0
        CMSDecoderGetNumSigners(message, &count)
        try #require(count == 1)
        // Whether anybody trusts the certificate isn't looked at: nobody does.
        CMSDecoderCopySignerStatus(message, 0, SecPolicyCreateBasicX509(), false, &status, nil, nil)
        CMSDecoderCopyAllCerts(message, &certificates)
        let isDated = CMSDecoderCopySignerSigningTime(message, 0, &seconds) == errSecSuccess
        return (status, (certificates as? [SecCertificate] ?? []).map { SecCertificateCopyData($0) as Data }, isDated ? Date(timeIntervalSinceReferenceDate: seconds) : nil)
    }

    @Test(arguments: ["pass", "curve"]) func securityReadsTheSignature(_ name: String) throws {
        let made = try S.certificates(), manifest = Data(#"{"pass.json":"1234"}"#.utf8), date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) + 3600)
        let signature = try S.signer(name).signature(for: manifest, on: date)
        let found = try read(signature, of: manifest)
        #expect(found.status == .valid && found.date == date)
        #expect(Set(found.certificates) == [SecCertificateCopyData(try #require(made.certificates[name])) as Data, made.authority.whole])
        // It has the signature alone in it, not what was signed, and is no good for anything else.
        #expect(signature.range(of: manifest) == nil)
        #expect(try read(signature, of: manifest + [32]).status != .valid)
    }

    @Test(arguments: ["pass", "curve"]) func opensslAcceptsTheSignature(_ name: String) throws {
        let folder = try S.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = Data(#"{"icon.png":"ab","pass.json":"1234"}"#.utf8)
        try manifest.write(to: folder.appendingPathComponent("manifest.json"))
        try S.certificates().root.write(to: folder.appendingPathComponent("root.pem"))
        try S.signer(name).signature(for: manifest, on: Date()).write(to: folder.appendingPathComponent("signature"))
        let arguments = ["cms", "-verify", "-binary", "-inform", "der", "-in", "signature", "-content", "manifest.json", "-CAfile", "root.pem", "-purpose", "any"]
        #expect(try S.openssl(arguments, in: folder) == manifest)
        try (manifest + [32]).write(to: folder.appendingPathComponent("manifest.json"))
        #expect(throws: S.ToolFailure.self) { try S.openssl(arguments, in: folder) }
    }

    /// The parts with nothing more in them, in order. The ways things are hashed may have an empty part after their names or not.
    private func parts(of item: DogTagsKit.DERItem) throws -> [Data] {
        guard item.tag & 0x20 != 0 else { return item.whole == DER.null ? [] : [item.whole] }
        return try #require(item.items).flatMap(parts)
    }

    /// Someone else's idea of the same signature: the same parts in the same order, and with RSA, which signs the same thing in the same way each
    /// time, the same signature. And it's written in the one way the standard allows, so taking it apart and writing it again changes nothing.
    @Test(arguments: ["pass", "curve"]) func opensslWritesTheSame(_ name: String) throws {
        let theirs = try #require(try S.certificates().references[name]), dated = try #require(theirs.range(of: DER.Name.signingTime)).upperBound
        let date = try #require(DERItem.first(in: Data(theirs[dated...]))?.items?.first?.date), ours = try S.signer(name).signature(for: S.signed, on: date)
        var expected = try parts(of: try #require(DERItem.first(in: theirs))), found = try parts(of: try #require(DERItem.first(in: ours)))
        if name == "curve" { (expected, found) = (expected.dropLast(), found.dropLast()) }
        #expect(found == expected && found.count > 50)

        let folder = try S.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try ours.write(to: folder.appendingPathComponent("signature"))
        #expect(try S.openssl(["cms", "-cmsout", "-inform", "der", "-in", "signature", "-outform", "der"], in: folder) == ours)
    }

    /// The way the app has one: a certificate and its key together, from a file with a password. It's in memory only: no keychain has it.
    @Test func anIdentitySigns() throws {
        guard #available(macOS 15, *) else { return }
        let made = try S.certificates()
        var items: CFArray?
        let options = [kSecImportExportPassphrase: "throwaway", kSecImportToMemoryOnly: true] as [CFString: Any]
        try #require(SecPKCS12Import(made.archive as CFData, options as CFDictionary, &items) == errSecSuccess)
        let item = try #require((items as? [[String: Any]])?.first?[kSecImportItemIdentity as String])
        let signer = try WalletCertificate(item as! SecIdentity, authorities: [made.authority]) { _ in nil }
        let manifest = Data("{}".utf8)
        #expect(try read(try signer.signature(for: manifest, on: Date()), of: manifest).status == .valid)
        #expect(signer.issuer == WalletIssuer(passType: S.passType, team: S.team))
    }

    @Test func severalThreadsCanSignAtOnce() async throws {
        let signer = try S.signer("curve"), manifest = Data("{}".utf8)
        let signatures = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<16 { group.addTask { try signer.signature(for: manifest, on: Date()) } }
            return try await group.reduce(into: [Data]()) { $0.append($1) }
        }
        #expect(try signatures.count == 16 && signatures.allSatisfy { try read($0, of: manifest).status == .valid })
    }

    // MARK: Refusals

    @Test func aRefusalIsToldApart() {
        func error(_ domain: String, _ code: Int, _ under: NSError? = nil) -> NSError {
            NSError(domain: domain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        }
        let status = NSOSStatusErrorDomain
        for code in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, -2_147_416_032, -2_147_415_839] {
            #expect(WalletCertificate.error(for: error(status, Int(code))) == .refused, "\(code)")
            #expect(WalletCertificate.error(for: error("Other", 7, error(status, Int(code)))) == .refused, "\(code)")
        }
        #expect(WalletCertificate.error(for: error("com.apple.LocalAuthentication", -2)) == .refused)
        #expect(WalletCertificate.error(for: error("CryptoTokenKit", -4)) == .refused)
        for other in [error(status, Int(errSecParam)), error("Other", -128), error(status, .max), nil] {
            guard case .cantSign = WalletCertificate.error(for: other) else { Issue.record("\(String(describing: other)) was taken for a refusal"); continue }
        }
    }

    @Test func errorsSayWhatToDo() {
        let errors: [WalletPassError] = [.noPass, .noOrganization, .noExpiry, .tooMuch, .noPrivateKey, .certificateExpired(RecordSamples.date),
                                         .certificateNotYetGood(RecordSamples.date), .refused, .cantSign("Why."), .tooManyPasses, .badCode("Why."), .badCertificate("Why.")]
        for error in errors { #expect(error.errorDescription?.hasSuffix(".") == true && error.localizedDescription == error.errorDescription) }
        #expect(WalletPassError.certificateExpired(RecordSamples.date).localizedDescription.contains("2026"))
    }

    // MARK: Damage

    @Test func damagedCertificatesAreRefused() throws {
        let whole = try #require(try S.certificates().certificates["pass"].map { SecCertificateCopyData($0) as Data })
        let signer = try S.certificates().authority, signed = CertificateParts(whole)?.signed
        var random = SeededRandom(7)
        for _ in 0..<2000 {
            var data = whole
            for _ in 0..<Int.random(in: 1...4, using: &random) { data[Int.random(in: 0..<data.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            if Bool.random(using: &random) { data = data.prefix(Int.random(in: 0...data.count, using: &random)) }
            guard let parts = CertificateParts(data) else { continue }
            _ = try? WalletCertificateDetails(parts)
            // Nothing that's signed can be changed.
            if parts.signed != signed { #expect(!parts.isSigned(by: signer)) }
        }
        #expect(CertificateParts(Data()) == nil && CertificateParts(Data([0x30, 0x84, 0xFF, 0xFF, 0xFF, 0xFF])) == nil && CertificateParts(Data([0x30, 0x80])) == nil)
    }

    @Test func datesAreReadAsTheyAreWritten() throws {
        for seconds in [0.0, 951_782_399, 1_798_113_600, 2_524_607_999, 2_524_608_000, 4_102_444_800] {
            let date = Date(timeIntervalSince1970: seconds), item = try #require(DERItem.first(in: DER.date(date)))
            #expect(item.date == date && item.tag == (seconds < 2_524_608_000 ? 0x17 : 0x18))
        }
        for text in ["", "Z", "2612241200Z", "26122412000Z", "261324120000Z", "26122412000aZ", "2612241200001"] {
            #expect(DERItem.first(in: DER.item(0x17, Data(text.utf8)))?.date == nil, "\(text)")
        }
        #expect(DERItem.first(in: DER.date(Date(timeIntervalSince1970: .infinity)))?.date != nil)
    }

    /// Written as the standard has them, byte for byte, on both sides of where another byte is needed. An optimized build once got these wrong.
    @Test func longItemsKeepTheirLength() throws {
        let heads: [(count: Int, head: [UInt8])] = [
            (0, [0x04, 0x00]), (1, [0x04, 0x01]), (127, [0x04, 0x7F]), (128, [0x04, 0x81, 0x80]), (255, [0x04, 0x81, 0xFF]), (256, [0x04, 0x82, 0x01, 0x00]),
            (65_535, [0x04, 0x82, 0xFF, 0xFF]), (65_536, [0x04, 0x83, 0x01, 0x00, 0x00]), (16_777_216, [0x04, 0x84, 0x01, 0x00, 0x00, 0x00]),
        ]
        for (count, head) in heads {
            let content = Data(repeating: 0xA5, count: count), written = DER.bytes(content)
            #expect(written == Data(head) + content, "\(count)")
            let item = try #require(DERItem.first(in: written + [1, 2, 3]), "\(count)")
            #expect(item.content == content && item.whole == written && item.tag == 4, "\(count)")
        }
    }
}
