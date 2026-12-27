import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// Proofs of a password, and what a server may ask for on the way.
struct MySQLSignInTests {
    private func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) }
    }

    // MARK: Proofs

    /// The first three of RFC 8032's own examples. MariaDB hashes the password itself, where the RFC hashes a key.
    @Test(arguments: [
        ("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
         "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
        ("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72",
         "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"),
        ("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82",
         "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"),
    ])
    func ed25519SignsAsItShould(secret: String, key: String, message: String, signature: String) {
        let signed = MySQLEd25519.sign(bytes(message), secret: SHA512.hash(data: bytes(secret)))
        #expect(signed.publicKey == bytes(key))
        #expect(signed.signature == bytes(signature))
    }

    /// What MariaDB keeps for the password "secret", as its own documentation has it.
    @Test func ed25519KeysAreMariaDBs() {
        let key = MySQLEd25519.sign([], password: "secret").publicKey
        #expect(Data(key).base64EncodedString().hasPrefix("ZIgUREUg5PVgQ6LskhXmO+eZLS0nC8be6HPjYWR4YJY"))
    }

    @Test func ed25519SignaturesHoldForAnyPassword() throws {
        for password in ["", "a", "Correct Horse 7!", "pässwörd 🔑", String(repeating: "long ", count: 60)] {
            let scramble = (0..<32).map { _ in UInt8.random(in: 0...255) }, signed = MySQLEd25519.sign(scramble, password: password)
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: signed.publicKey)
            #expect(key.isValidSignature(signed.signature, for: scramble))
            #expect(!key.isValidSignature(signed.signature, for: scramble + [0]))
        }
    }

    @Test func anEmptyPasswordHasNoProof() throws {
        for plugin in [MySQLPlugin.native, .cachingSHA2] { #expect(try plugin.proof(of: "", scramble: Array(1...20), isSecure: false).isEmpty) }
        #expect(try MySQLPlugin.native.proof(of: "a", scramble: Array(1...20), isSecure: false).count == 20)
        #expect(try MySQLPlugin.cachingSHA2.proof(of: "a", scramble: Array(1...20), isSecure: false).count == 32)
    }

    @Test func aPasswordIsNeverSentAsItIsWithoutTLS() throws {
        #expect(throws: DatabaseError.self) { try MySQLPlugin.plain.proof(of: "a", scramble: [], isSecure: false) }
        #expect(try MySQLPlugin.plain.proof(of: "ab", scramble: [], isSecure: true) == [0x61, 0x62, 0])
        #expect(try MySQLPlugin.sha256.proof(of: "ab", scramble: [], isSecure: false) == [1])
        #expect(try MySQLPlugin.sha256.proof(of: "ab", scramble: [], isSecure: true) == [0x61, 0x62, 0])
    }

    @Test func keysAreReadHoweverTheyreWritten() throws {
        _ = try MySQLPlugin.key(pem: MySQLTestKey.pem)
        for text in ["", "hello", "-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----", "-----BEGIN PUBLIC KEY-----\n-----END PUBLIC KEY-----"] {
            #expect(throws: MySQLProtocolError.self) { try MySQLPlugin.key(pem: Array(text.utf8)) }
        }
        // More than one block of RSA has room for.
        #expect(throws: MySQLProtocolError.self) { try MySQLPlugin.encrypted(String(repeating: "a", count: 300), scramble: Array(1...20), pem: MySQLTestKey.pem) }
    }

    // MARK: What a server asks

    private func run(_ says: [[UInt8]], plugin: String = "caching_sha2_password", isSecure: Bool = false, password: String = "secret") async throws -> MySQLToldStream {
        // Each of its packets comes after one of DogTags', but for the ones that say there's more.
        var coming: [[UInt8]] = [], number: UInt8 = isSecure ? 3 : 2
        for payload in says {
            coming.append(MySQLPacket.framed(payload, from: number).bytes)
            number &+= payload == [1, 3] ? 1 : 2
        }
        let greeting = MySQLGreeting(version: "8.4.7", scramble: Array(1...20), capabilities: [.protocol41], plugin: plugin)
        let stream = MySQLToldStream(coming, greeting: greeting, isSecure: isSecure)
        do {
            try await MySQLSignIn.run(on: MySQLLine(stream), user: "reader", password: password, database: "")
        } catch {
            #expect(!holds(stream.sent, password) || isSecure)
            throw error
        }
        #expect(!holds(stream.sent, password) || isSecure)
        return stream
    }

    private func holds(_ bytes: [UInt8], _ text: String) -> Bool { !text.isEmpty && Data(bytes).range(of: Data(text.utf8)) != nil }

    private static let ok: [UInt8] = [0, 0, 0, 2, 0, 0, 0]

    @Test func aServerThatSaysYesIsSignedInTo() async throws {
        _ = try await run([Self.ok])
        _ = try await run([[1, 3], Self.ok])
        let stream = try await run([[1, 4], [1] + MySQLTestKey.pem, Self.ok])
        #expect(stream.sent.count > 256)
    }

    /// One that isn't who it says it is could ask for the password itself, and gets it over TLS alone.
    @Test func askingForThePasswordItselfIsRefusedWithoutTLS() async throws {
        do {
            _ = try await run([[0xFE] + Array("mysql_clear_password".utf8) + [0]])
            Issue.record("It gave the password away.")
        } catch let error as DatabaseError {
            guard case .unsupported = error else { throw error }
        }
        let stream = try await run([[0xFE] + Array("mysql_clear_password".utf8) + [0], Self.ok], isSecure: true)
        #expect(holds(stream.sent, "secret"))
    }

    @Test func waysThatArentKnownAreNamed() async throws {
        for name in ["authentication_windows_client", "dialog", "parsec", "auth_gssapi_client", "authentication_ldap_sasl_client"] {
            do {
                _ = try await run([[0xFE] + Array(name.utf8) + [0] + Array(1...20) + [0]])
                Issue.record("There's no such way.")
            } catch let DatabaseError.unsupported(why) {
                #expect(why.contains(name))
            }
        }
        // The old way, from before 4.1, has no name.
        await #expect(throws: DatabaseError.self) { try await run([[0xFE]]) }
    }

    @Test func aRefusalIsPassedOn() async {
        await #expect(throws: MySQLRefusal(code: 1045, message: "Access denied")) { try await run([[0xFF, 0x15, 0x04] + Array("#28000Access denied".utf8)]) }
    }

    @Test func whatMakesNoSenseEndsIt() async {
        let hostile: [[[UInt8]]] = [
            [[]], [[7]], [[1]], [[1, 9]], [[1, 4], [1, 4]], [[1, 4], [1] + Array("not a key".utf8)], [[0xFB] + Array("/etc/passwd".utf8)],
            [[0xFE] + Array("client_ed25519".utf8) + [0, 1, 2, 3]], [[0xFE] + Array("mysql_native_password".utf8) + [0], [1, 4]],
            // It never stops asking.
            Array(repeating: [0xFE] + Array("mysql_native_password".utf8) + [0] + Array(1...20) + [0], count: 50), Array(repeating: [1, 3], count: 50),
        ]
        for says in hostile { await #expect(throws: (any Error).self) { try await run(says) } }
    }

    @Test func aPacketOutOfTurnIsRefused() async {
        let stream = MySQLToldStream([MySQLPacket.framed(Self.ok, from: 9).bytes])
        await #expect(throws: MySQLProtocolError.self) { try await MySQLSignIn.run(on: MySQLLine(stream), user: "reader", password: "a", database: "") }
    }

    @Test func aHugePacketIsRefusedBeforeSigningIn() async {
        let stream = MySQLToldStream([[0xFF, 0xFF, 0x7F, 2]])
        await #expect(throws: DatabaseError.tooLarge) { try await MySQLSignIn.run(on: MySQLLine(stream), user: "reader", password: "a", database: "") }
    }
}
