import CoreGraphics
import Foundation
import ImageIO
import Security
import Testing
@testable import DogTagsKit

/// What the Wallet pass tests share. Every person, organization and key is made up. The certificates are made as the tests run, in the temporary folder,
/// and are never put in a keychain or trusted: their keys open nothing.
enum WalletSamples {
    struct Certificates: @unchecked Sendable {
        /// The one at the top, as text, for `openssl` to go by.
        let root: Data
        /// The one that stands in for Apple's.
        let authority: CertificateParts
        /// Another with the same name and a key of its own.
        let stranger: CertificateParts
        /// By file name: a pass certificate, one with another kind of key, and one for something else.
        let certificates: [String: SecCertificate]
        let keys: [String: SecKey]
        /// The first with its key, behind the password "throwaway".
        let archive: Data
        /// What `openssl` makes of `signed` with each of the first two, and the other certificate that belongs in it.
        let references: [String: Data]
    }

    static let signed = Data(#"{"pass.json":"ef3f648e787a16ac49fff2c0daa8615e1fa15df9"}"#.utf8)
    static let passType = "pass.com.example.badge", team = "TEAM123456"

    static func certificates() throws -> Certificates { try made.get() }
    private static let made = Result { try make() }

    static func signer(_ name: String = "pass") throws -> WalletCertificate {
        let made = try certificates()
        return try WalletCertificate(try #require(made.certificates[name]), key: made.keys[name], authorities: [made.authority]) { _ in nil }
    }

    private static func make() throws -> Certificates {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        try Data("""
        [req]
        distinguished_name = name
        [name]
        [authority]
        basicConstraints = critical, CA:TRUE
        keyUsage = critical, keyCertSign, cRLSign
        subjectKeyIdentifier = hash
        [pass]
        basicConstraints = critical, CA:FALSE
        keyUsage = critical, digitalSignature
        extendedKeyUsage = clientAuth, 1.2.840.113635.100.4.14
        """.utf8).write(to: file("openssl.cnf"))
        func run(_ arguments: String...) throws { _ = try openssl(arguments, in: folder) }
        /// A certificate with a new key, signed with another's.
        func certificate(_ name: String, _ subject: String, by signer: String, _ kind: String, number: Int) throws {
            try run("req", "-new", "-config", "openssl.cnf", "-key", "\(name).key", "-subj", subject, "-out", "\(name).csr")
            try run("x509", "-req", "-sha256", "-in", "\(name).csr", "-CA", "\(signer).pem", "-CAkey", "\(signer).key", "-set_serial", "\(number)", "-days", "3000",
                    "-extfile", "openssl.cnf", "-extensions", kind, "-out", "\(name).pem")
        }
        for name in ["root", "authority", "stranger", "curve"] { try run("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "\(name).key") }
        for name in ["pass", "other"] { try run("genrsa", "-out", "\(name).key", "2048") }
        try run("req", "-x509", "-new", "-config", "openssl.cnf", "-extensions", "authority", "-key", "root.key", "-subj", "/CN=Example Root/O=Example Tests",
                "-days", "3000", "-out", "root.pem")
        for (number, name) in ["authority", "stranger"].enumerated() {
            try certificate(name, "/CN=Example Relations/OU=X1/O=Example Tests/C=US", by: "root", "authority", number: number + 2)
        }
        try certificate("pass", "/UID=\(passType)/CN=Pass Type ID: \(passType)/OU=\(team)/O=Harbor Museum/C=US", by: "authority", "pass", number: 0x7F00_1122)
        // With no user ID, and more than usual in its name.
        try certificate("curve", "/CN=Pass Type ID with NFC: \(passType)/OU=\(team)/O=Harbor Museum/C=US", by: "authority", "pass", number: 5)
        try certificate("other", "/UID=\(team)/CN=Example Development: Ana Silva/OU=\(team)/O=Harbor Museum/C=US", by: "authority", "pass", number: 6)
        try run("pkcs12", "-export", "-inkey", "pass.key", "-in", "pass.pem", "-passout", "pass:throwaway", "-out", "pass.p12")

        try signed.write(to: file("signed"))
        var references: [String: Data] = [:]
        for name in ["pass", "curve"] {
            references[name] = try openssl(["cms", "-sign", "-binary", "-nosmimecap", "-md", "sha256", "-signer", "\(name).pem", "-inkey", "\(name).key",
                                            "-certfile", "authority.pem", "-in", "signed", "-outform", "der"], in: folder)
        }

        func der(_ name: String) throws -> Data { try openssl(["x509", "-in", "\(name).pem", "-outform", "der"], in: folder) }
        var certificates: [String: SecCertificate] = [:], keys: [String: SecKey] = [:]
        for name in ["pass", "curve", "other"] { certificates[name] = SecCertificateCreateWithData(nil, try der(name) as CFData) }
        for name in ["pass", "other"] {
            keys[name] = key(try openssl(["rsa", "-in", "\(name).key", "-outform", "der"], in: folder), kSecAttrKeyTypeRSA)
        }
        let curve = DERItem.first(in: try openssl(["ec", "-in", "curve.key", "-outform", "der"], in: folder))?.items
        let shared = try #require(curve?.first { $0.tag == 0xA1 }?.items?.first?.content.dropFirst()), own = try #require(curve?[1].content)
        keys["curve"] = key(shared + own, kSecAttrKeyTypeECSECPrimeRandom)
        return Certificates(root: try Data(contentsOf: file("root.pem")), authority: try #require(CertificateParts(try der("authority"))),
                            stranger: try #require(CertificateParts(try der("stranger"))), certificates: certificates, keys: keys,
                            archive: try Data(contentsOf: file("pass.p12")), references: references)
    }

    private static func key(_ data: Data, _ kind: CFString) -> SecKey? {
        SecKeyCreateWithData(data as CFData, [kSecAttrKeyType: kind, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil)
    }

    // MARK: Tools

    static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DogTagsWalletTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Runs the `openssl` that comes with macOS, giving back what it prints.
    static func openssl(_ arguments: [String], in folder: URL) throws -> Data { try run("/usr/bin/openssl", arguments, in: folder) }

    static func run(_ tool: String, _ arguments: [String], in folder: URL) throws -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ToolFailure(arguments: arguments, status: process.terminationStatus) }
        return data
    }

    struct ToolFailure: Error {
        let arguments: [String]
        let status: Int32
    }

    // MARK: Badges

    /// A picture of one color, or of two halves, so its crop can be told.
    static func picture(width: Int, height: Int, left: RGBAColor = .black, right: RGBAColor = .white) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo)!
        context.setFillColor(left.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(right.cgColor)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let data = NSMutableData(), destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static let fields = [DataField(name: "Full Name"), DataField(name: "Job Title"), DataField(name: "Room"), DataField(name: "ID Number"),
                         DataField(name: "Expires", kind: .date, format: "MM/yyyy"), DataField(name: "Photo", kind: .picture)]
    static var name: FieldID { fields[0].id }
    static var number: FieldID { fields[3].id }
    static var expires: FieldID { fields[4].id }
    static var photo: FieldID { fields[5].id }

    static func record(_ values: String...) -> BadgeRecord {
        BadgeRecord(id: UUID(uuidString: "6F1D2C3B-4A59-4E68-8F77-A1B2C3D4E5F6")!, values: Dictionary(zip(fields.map(\.id), values).filter { !$1.isEmpty }) { $1 })
    }

    /// Ana Silva's, with everything filled in.
    static var ana: BadgeRecord { record("Ana Silva", "Curator", "12", "000123", "2027-06-30") }

    static var pass: WalletPass {
        WalletPass(organization: "Harbor Museum", summary: "Staff badge", title: "Harbor", entries: [
            WalletEntry(place: .main, label: "Name", words: "{Full Name}"), WalletEntry(place: .below, label: "Title", words: "{Job Title}"),
            WalletEntry(place: .below, label: "Room", words: "Room {Room}"), WalletEntry(place: .bottom, label: "Expires", words: "{Expires}"),
            WalletEntry(place: .back, label: "Found it?", words: "Please bring it to the front desk.\nThank you."),
        ], code: WalletCode(kind: .qr, words: "{ID Number}", showsWords: true), background: RGBAColor(hex: "#123A6B")!, ink: .white, labelInk: RGBAColor(hex: "#C0D0E0")!,
        expiryField: expires)
    }

    static func design(_ pass: WalletPass? = pass, records: [BadgeRecord] = []) -> BadgeDesign {
        BadgeDesign(data: BadgeData(fields: fields, records: records), pass: pass)
    }

    /// Noon on December 24, 2026, in Greenwich, in English.
    static let context = RecordSamples.context(), day = RecordSamples.date

    /// The files in a pass, and what `pass.json` says.
    static func open(_ file: Data) throws -> (files: [String: Data], json: [String: Any]) {
        let archive = try ZipReader(data: file)
        var files: [String: Data] = [:]
        for entry in archive.entries { files[entry.path] = try archive.read(entry) }
        let json = try #require(files["pass.json"])
        return (files, try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any]))
    }
}

/// Signs with nothing, for what has nothing to do with certificates.
struct PretendSigner: WalletSigning {
    var issuer = WalletIssuer(passType: WalletSamples.passType, team: WalletSamples.team)
    func signature(for manifest: Data, on date: Date) throws -> Data { Data("not signed".utf8) }
}
