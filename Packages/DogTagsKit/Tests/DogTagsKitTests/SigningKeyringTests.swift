import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// Keys, and the codes that have been signed with them.
struct SigningKeyringTests {
    private func code(_ value: String, _ key: SigningKeyID = SigningSamples.id, expiry: String? = nil) -> SignedCode { SignedCode(key: key, value: value, expiry: expiry) }

    // MARK: Keys

    @Test func aNewKeySigns() throws {
        let keyring = SigningKeyring(), key = keyring.makeKey(named: "Front Desk")
        #expect(keyring.keys == [key] && keyring.key(key.id) == key && key.canSign && key.name == "Front Desk" && key.publicKey.count == 32)
        #expect(key.id == SigningKeyID(publicKey: key.publicKey) && key.id.rawValue.count == 16 && key.id.bytes?.count == 8)
        let text = try keyring.sign(code("A-1042", key.id, expiry: "2027-06-30"))
        #expect(keyring.check(text, on: SigningSamples.today, in: SigningSamples.greenwich) == .genuine(code("A-1042", key.id, expiry: "2027-06-30"), by: key))
        // Its private half is all another Mac needs.
        let other = SigningKeyring(), added = try other.add(privateKey: try #require(keyring.privateKey(key.id)), name: "Front Desk", created: key.created)
        #expect(added == key && other.check(text, on: SigningSamples.today).isGenuine)
        #expect(keyring.makeKey(named: "Front Desk").id != key.id)
    }

    @Test func theIdIsThePublicKeys() throws {
        let key = try #require(try SigningSamples.keyring().keys.first)
        #expect(key.id == SigningSamples.id && key.publicKey == SigningSamples.publicKey && key.id.description == "21fe 31df a154 a261")
        #expect(SigningSamples.id.bytes == [0x21, 0xFE, 0x31, 0xDF, 0xA1, 0x54, 0xA2, 0x61])
        for id in ["", "21fe31dfa154a26", "21fe31dfa154a2611", "21FE31DFA154A261", "21fe31dfa154a26g", "éééééééé", String(repeating: "0", count: 100_000)] {
            #expect(SigningKeyID(rawValue: id).bytes == nil && SigningKeyID(rawValue: id).description.count < 50)
        }
        #expect(SigningKeyID(rawValue: "").description == "" && SigningKeyID(rawValue: "21fe3").description == "21fe 3")
    }

    @Test func aPublicKeyOnlyChecks() throws {
        let keyring = SigningKeyring(), key = try keyring.add(publicKey: SigningSamples.publicKey, name: "Front Desk")
        #expect(!key.canSign && keyring.privateKey(key.id) == nil)
        #expect(throws: BarcodeError.cannotSign(.noKey("Front Desk"))) { try keyring.sign(code("A")) }
        #expect(throws: BarcodeError.cannotSign(.noKey(""))) { try SigningKeyring().sign(code("A")) }
        #expect(keyring.check(SigningSamples.numberText, on: SigningSamples.today).isGenuine)
    }

    @Test func aKeyAlreadyHereGainsWhatItLacks() throws {
        let keyring = SigningKeyring(), first = keyring.makeKey(named: "First")
        try keyring.add(publicKey: SigningSamples.publicKey, name: "", created: SigningSamples.today)
        let named = try keyring.add(publicKey: SigningSamples.publicKey, name: "Front Desk")
        #expect(named.name == "Front Desk" && named.created == SigningSamples.today && !named.canSign)
        let signs = try keyring.add(privateKey: SigningSamples.privateKey, name: "Another Name")
        #expect(signs.canSign && signs.name == "Front Desk" && signs.created == SigningSamples.today)
        // And loses nothing.
        #expect(try keyring.add(publicKey: SigningSamples.publicKey, name: "Yet Another") == signs)
        #expect(keyring.keys == [first, signs] && keyring.privateKey(signs.id) == SigningSamples.privateKey)
    }

    @Test func whatIsntAKeyIsRefused() {
        let keyring = SigningKeyring()
        for length in [0, 1, 31, 33, 64, 1_000] {
            #expect(throws: SigningKeyError.notAKey) { try keyring.add(privateKey: Data(repeating: 7, count: length), name: "Bad") }
            #expect(throws: SigningKeyError.notAKey) { try keyring.add(publicKey: Data(repeating: 7, count: length), name: "Bad") }
        }
        #expect(keyring.keys.isEmpty)
    }

    /// Keys that a signature can be made up for by anyone. macOS takes them all.
    @Test func keysThatAnyoneCanSignForAreRefused() throws {
        /// Signs with nothing: a signature that passes when the message happens to come out right, as every eighth does at least.
        func isForged(_ key: Curve25519.Signing.PublicKey) -> Bool {
            let signature = Data([1]) + Data(count: 63)
            return (0..<400).contains { key.isValidSignature(signature, for: Data("Message \($0)".utf8)) }
        }
        #expect(SigningKeyring.anyones.count == 7)
        for key in SigningKeyring.anyones {
            for sign in [0, 0x80] as [UInt8] {
                let key = Data(key.dropLast() + [key[31] | sign])
                // The other two are the same points written another way, which macOS reads as something else.
                if let taken = try? Curve25519.Signing.PublicKey(rawRepresentation: key), sign == 0, key[31] & 0x7F != 0x7F || key[0] == 0xEC { #expect(isForged(taken)) }
                #expect(throws: SigningKeyError.notAKey) { try SigningKeyring().add(publicKey: key, name: "Anyone's") }
            }
        }
        #expect(!isForged(try Curve25519.Signing.PublicKey(rawRepresentation: SigningSamples.publicKey)))
    }

    @Test func keysAreRenamedAndRemoved() throws {
        let keyring = try SigningSamples.keyring(), other = keyring.makeKey(named: "Other"), text = try keyring.sign(code("A")), others = try keyring.sign(code("A", other.id))
        keyring.rename(SigningSamples.id, to: "Reception")
        #expect(keyring.key(SigningSamples.id)?.name == "Reception" && keyring.keys.map(\.name) == ["Reception", "Other"])
        #expect(try keyring.sign(code("A")) == text, "its codes are the same ones")
        #expect(keyring.signedCount == 2)
        keyring.remove(SigningSamples.id)
        #expect(keyring.keys == [other] && keyring.privateKey(SigningSamples.id) == nil && keyring.signedCount == 1)
        #expect(throws: BarcodeError.cannotSign(.noKey(""))) { try keyring.sign(code("A")) }
        #expect(keyring.check(text).summary == "unknown A -")
        #expect(try keyring.sign(code("A", other.id)) == others)
        // Back again, it signs anew, and what it signed before is still genuine.
        try keyring.add(privateKey: SigningSamples.privateKey, name: "Front Desk")
        let new = try keyring.sign(code("A"))
        #expect(new != text && keyring.check(new).isGenuine && keyring.check(text).isGenuine)
        keyring.rename(SigningKeyID(rawValue: "nobody"), to: "X")
        keyring.remove(SigningKeyID(rawValue: "nobody"))
        #expect(keyring.keys.count == 2)
    }

    @Test func changesAreTold() throws {
        let keyring = SigningKeyring(), told = Count()
        let watch = NotificationCenter.default.addObserver(forName: SigningKeyring.didChange, object: keyring, queue: nil) { _ in
            told.add()
            // Whoever's told can ask.
            _ = keyring.keys
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        func changes(_ change: () throws -> Void) rethrows -> Int {
            let before = told.number
            try change()
            return told.number - before
        }
        #expect(changes { keyring.makeKey(named: "A") } == 1)
        #expect(try changes { try keyring.add(publicKey: SigningSamples.publicKey, name: "Front Desk") } == 1)
        #expect(try changes { try keyring.add(publicKey: SigningSamples.publicKey, name: "Front Desk") } == 0)
        #expect(try changes { try keyring.add(privateKey: SigningSamples.privateKey, name: "Front Desk") } == 1)
        #expect(try changes { try keyring.add(privateKey: SigningSamples.privateKey, name: "Front Desk") } == 0)
        #expect(changes { keyring.rename(SigningSamples.id, to: "Front Desk") } == 0)
        #expect(changes { keyring.rename(SigningSamples.id, to: "Reception") } == 1)
        #expect(try changes { _ = try keyring.sign(code("A")) } == 0)
        #expect(changes { keyring.remove(SigningSamples.id) } == 1)
        #expect(changes { keyring.remove(SigningSamples.id) } == 0)
    }

    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var number: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    // MARK: Signing

    @Test func theSameCodeIsSignedOnce() throws {
        let keyring = try SigningSamples.keyring()
        let text = try keyring.sign(code("A-1042", expiry: "2027-06-30"))
        for _ in 0..<20 { #expect(try keyring.sign(code("A-1042", expiry: "2027-06-30")) == text) }
        #expect(keyring.signedCount == 1)
        #expect(try keyring.sign(code("A-1042")) != text && keyring.sign(code("A-1042", expiry: "2027-07-01")) != text)
        // Two texts that look the same are different codes, and each holds its own.
        let one = try keyring.sign(code("é")), two = try keyring.sign(code("e\u{301}"))
        #expect(one != two && keyring.signedCount == 5)
        for (text, value) in [(one, "é"), (two, "e\u{301}")] {
            guard case let .genuine(code, _) = keyring.check(text) else { Issue.record("\(value)"); continue }
            #expect(Array(code.value.utf8) == Array(value.utf8))
        }
        #expect(throws: BarcodeError.empty) { try keyring.sign(code("")) }
        #expect(throws: BarcodeError.cannotSign(.noKey(""))) { try keyring.sign(code("A", SigningKeyID(rawValue: "21FE31DFA154A261"))) }
    }

    @Test func everyonesCodesAreKeptForALongRun() throws {
        let keyring = try SigningSamples.keyring()
        func sign() throws -> [String] { try (0..<10_000).map { try keyring.sign(code("E-\($0)", expiry: "2027-06-30")) } }
        let first = try sign()
        #expect(Set(first).count == 10_000 && keyring.signedCount == 10_000)
        #expect(try sign() == first)
    }

    @Test func onlySoManyCodesAreKept() throws {
        let keyring = SigningKeyring(mostTexts: 100, mostBytes: 100_000)
        try keyring.add(privateKey: SigningSamples.privateKey, name: "Front Desk")
        let inUse = try keyring.sign(code("In use")), once = try keyring.sign(code("Once"))
        for number in 0..<1_000 {
            _ = try keyring.sign(code("X-\(number)"))
            #expect(keyring.signedCount <= 200)
            // One that's in use stays however many others are signed.
            if number.isMultiple(of: 50) { #expect(try keyring.sign(code("In use")) == inUse) }
        }
        #expect(try keyring.sign(code("In use")) == inUse && keyring.sign(code("X-999")) == keyring.sign(code("X-999")))
        let again = try keyring.sign(code("Once"))
        #expect(again != once && keyring.check(again).isGenuine && keyring.check(once).isGenuine)
        // Long ones count for more.
        for number in 0..<200 { _ = try keyring.sign(code(String(repeating: "A", count: 2_500) + "\(number)")) }
        #expect((10...32).contains(keyring.signedCount))
        keyring.remove(SigningSamples.id)
        #expect(keyring.signedCount == 0)
    }

    @Test func manyThreadsGetTheSameText() async throws {
        let keyring = try SigningSamples.keyring()
        let texts = try await withThrowingTaskGroup(of: [String].self) { group in
            for _ in 0..<16 {
                group.addTask { try (0..<200).map { try keyring.sign(SignedCode(key: SigningSamples.id, value: "E-\($0)")) } }
            }
            // Keys come and go meanwhile, and some of the codes are checked.
            group.addTask {
                for number in 0..<100 {
                    let key = keyring.makeKey(named: "\(number)")
                    let text = try keyring.sign(SignedCode(key: key.id, value: "A"))
                    #expect(keyring.check(text).isGenuine)
                    keyring.rename(key.id, to: "X")
                    keyring.remove(key.id)
                }
                return []
            }
            return try await group.reduce(into: Set<[String]>()) { if !$1.isEmpty { $0.insert($1) } }
        }
        #expect(texts.count == 1 && keyring.signedCount == 200 && keyring.keys.count == 1)
        #expect(texts.first?.allSatisfy { keyring.check($0).isGenuine } == true)
    }

    // MARK: Secrets

    @Test func thePrivateHalfShowsNowhere() throws {
        let keyring = try SigningSamples.keyring(named: "Front Desk"), key = try #require(keyring.keys.first)
        let text = try keyring.sign(code("A")), check = keyring.check(text)
        var shown = ["\(keyring)", String(reflecting: keyring), "\(key)", String(reflecting: key), "\(check)", text, "\(RenderOptions(keyring: keyring))", String(reflecting: RenderOptions(keyring: keyring))]
        for value in [keyring, key, check, RenderOptions(keyring: keyring)] as [Any] {
            var dumped = ""
            dump(value, to: &dumped)
            shown.append(dumped)
        }
        for error in [SigningKeyError.notAKey, .idTaken] as [any Error] + [BarcodeError.cannotSign(.noKey(key.name))] { shown += ["\(error)", error.localizedDescription, String(reflecting: error)] }
        #expect(shown.joined().contains("Front Desk"))
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: shown.joined(separator: "\n")) == [])
        // The check itself finds them.
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: "\(Array(SigningSamples.privateKey))").count == 1)
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: SigningSamples.privateKey.base64EncodedString()).count == 1)
    }
}
