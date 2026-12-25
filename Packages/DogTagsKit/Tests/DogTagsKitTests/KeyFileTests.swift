import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// The files keys are passed on in. The passwords are only for these.
struct KeyFileTests {
    private static let password = "correct horse battery"
    /// The example key locked with that password, by a program that shares nothing with DogTags.
    private static let oldBackup = Data("""
        {"format": "DogTags key backup", "version": 1, "id": "21fe31dfa154a261", "name": "Empfang – 受付", "created": "2026-12-24T12:00:00Z",
         "publicKey": "11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=",
         "lock": {"method": "PBKDF2-HMAC-SHA256, AES-256-GCM", "rounds": 600000, "salt": "4PyrmHI2ywK7pJGfnqgoDQ==",
                  "sealed": "WYVxNuwz3RBEhnJKZGmPA+9EUdVM35wiKCpyjUs19TWh3skNXndDtnoNDTDh2INT1lR3Hq8EMDS3ieR3"}}
        """.utf8)
    /// So few rounds that a test can unlock thousands; files are never made with them, or read.
    private static let quick = 1...10_000_000

    private func backup(_ keyring: SigningKeyring, password: String = password) throws -> Data {
        try KeyFile.backup(of: SigningSamples.id, in: keyring, password: password, rounds: 2)
    }

    private func locked(_ data: Data) throws -> LockedKey {
        guard case let .backup(locked) = try KeyFile(data, rounds: Self.quick) else { throw KeyFileError.notAKeyFile }
        return locked
    }

    /// The file with some of its values changed.
    private func changed(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    // MARK: Public keys

    @Test func aPublicKeyIsPassedOn() throws {
        let keyring = try SigningSamples.keyring(), key = try #require(keyring.keys.first)
        let data = try KeyFile.data(for: key), file = try KeyFile(data)
        guard case let .publicKey(read) = file else { Issue.record("\(file)"); return }
        #expect(read.id == key.id && read.name == "Front Desk" && read.publicKey == key.publicKey && read.created == SigningSamples.today && !read.canSign)
        let other = SigningKeyring()
        try other.add(publicKey: read.publicKey, name: read.name, created: read.created)
        #expect(other.check(SigningSamples.numberText, on: SigningSamples.today).isGenuine)
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: String(decoding: data, as: UTF8.self)) == [])
        #expect(KeyFile.publicExtension == "dogtagskey" && KeyFile.backupExtension == "dogtagskeybackup")
    }

    /// A file made today opens in every later version.
    @Test func theFilesStayReadable() throws {
        let file = Data("""
            {"format": "DogTags public key", "version": 1, "id": "21fe31dfa154a261", "name": "Front Desk", "created": "2026-12-24T12:00:00Z",
             "publicKey": "11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo="}
            """.utf8)
        #expect(try KeyFile(file).key == SigningKey(id: SigningSamples.id, name: "Front Desk", publicKey: SigningSamples.publicKey, created: SigningSamples.today))
        let made = String(decoding: try KeyFile.data(for: try #require(try SigningSamples.keyring().keys.first)), as: UTF8.self)
        for part in ["\"DogTags public key\"", "\"11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=\"", "\"2026-12-24T12:00:00Z\"", "\"version\" : 1"] { #expect(made.contains(part)) }
        guard case let .backup(old) = try KeyFile(Self.oldBackup) else { Issue.record("not a backup"); return }
        #expect(try old.privateKey(password: Self.password) == SigningSamples.privateKey)
    }

    // MARK: Backups

    @Test func aBackupComesBackWithItsPassword() throws {
        let keyring = try SigningSamples.keyring()
        // As the app makes them, once: it's slow on purpose.
        let data = try KeyFile.backup(of: SigningSamples.id, in: keyring, password: Self.password), file = try KeyFile(data)
        guard case let .backup(locked) = file else { Issue.record("\(file)"); return }
        #expect(file.key == locked.key && locked.key.name == "Front Desk" && !locked.key.canSign && locked.key.created == SigningSamples.today)
        let other = SigningKeyring(), key = try other.restore(locked, password: Self.password)
        #expect(key == keyring.keys.first && other.privateKey(key.id) == SigningSamples.privateKey)
        #expect(try keyring.check(other.sign(SignedCode(key: key.id, value: "A"))).isGenuine)
        #expect(throws: KeyFileError.wrongPassword) { try locked.privateKey(password: "correct horse batter") }
        let rounds = try #require(((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["lock"] as? [String: Any])?["rounds"] as? Int)
        #expect(rounds >= 600_000 && rounds <= 5_000_000)
    }

    @Test func onlyThePasswordOpensIt() throws {
        let locked = try locked(try backup(try SigningSamples.keyring()))
        #expect(try locked.privateKey(password: Self.password) == SigningSamples.privateKey)
        for password in ["", " ", "Correct horse battery", "correct horse battery ", String(repeating: "x", count: 100_000)] {
            #expect(throws: KeyFileError.wrongPassword) { try locked.privateKey(password: password) }
        }
        #expect(KeyFileError.wrongPassword.localizedDescription == "The password isn’t right, or the file is damaged.")
        // The same letters typed another way are the same password.
        let accented = try self.locked(try backup(try SigningSamples.keyring(), password: "contraseña é 日本"))
        #expect(try accented.privateKey(password: "contrasen\u{303}a e\u{301} 日本") == SigningSamples.privateKey)
    }

    @Test func aBackupNeedsAPasswordAndAPrivateKey() throws {
        let keyring = try SigningSamples.keyring()
        for password in ["", "1234567", "éééé\u{301}\u{301}\u{301}\u{301}"] { #expect(throws: KeyFileError.passwordTooShort) { try backup(keyring, password: password) } }
        #expect(throws: KeyFileError.noPrivateKey) { try backup(SigningKeyring()) }
        let checks = SigningKeyring()
        try checks.add(publicKey: SigningSamples.publicKey, name: "Front Desk")
        #expect(throws: KeyFileError.noPrivateKey) { try backup(checks) }
    }

    @Test func noTwoBackupsAreAlike() throws {
        let keyring = try SigningSamples.keyring()
        let locks = try (0..<20).map { _ in try #require((try JSONSerialization.jsonObject(with: try backup(keyring)) as? [String: Any])?["lock"] as? [String: Any]) }
        #expect(Set(locks.compactMap { $0["salt"] as? String }).count == 20)
        #expect(Set(locks.compactMap { ($0["sealed"] as? String)?.prefix(16) }).count == 20, "the nonce is new each time")
    }

    @Test func theSecretIsNowhereInTheFile() throws {
        let data = try backup(try SigningSamples.keyring()), locked = try locked(data)
        var shown = String(decoding: data, as: UTF8.self) + "\(locked)" + String(reflecting: locked)
        dump(locked, to: &shown)
        for error in [KeyFileError.notAKeyFile, .newerVersion, .damaged, .wrongPassword, .passwordTooShort, .noPrivateKey] { shown += "\(error)" + error.localizedDescription }
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: shown) == [])
        #expect(!shown.contains(Self.password))
    }

    // MARK: Damage

    @Test func everyPartOfTheHeaderIsHeldToTheKey() throws {
        let data = try backup(try SigningSamples.keyring())
        // Another name or date doesn't look wrong until it's unlocked.
        for (part, value) in [("name", "Back Door"), ("created", "2020-01-01T00:00:00Z")] {
            let changed = try locked(try changed(data) { $0[part] = value })
            #expect(throws: KeyFileError.wrongPassword) { try changed.privateKey(password: Self.password) }
        }
        func lock(_ part: String, _ value: Any) throws -> Data {
            try changed(data) { object in
                var lock = object["lock"] as? [String: Any] ?? [:]
                lock[part] = value
                object["lock"] = lock
            }
        }
        for changed in [try lock("rounds", 3), try lock("salt", Data(count: 16).base64EncodedString()), try lock("sealed", Data(count: 60).base64EncodedString())] {
            #expect(throws: KeyFileError.wrongPassword) { try locked(changed).privateKey(password: Self.password) }
        }
        #expect(throws: KeyFileError.damaged) { try locked(try lock("method", "none")) }
        #expect(throws: KeyFileError.damaged) { try locked(try lock("salt", "")) }
        #expect(throws: KeyFileError.damaged) { try locked(try lock("sealed", SigningSamples.privateKey.base64EncodedString())) }
        #expect(throws: KeyFileError.damaged) { try locked(try changed(data) { $0["lock"] = nil }) }
        // What isn't in it changes nothing.
        #expect(try locked(try changed(data) { $0["note"] = "Kept in the safe" }).privateKey(password: Self.password) == SigningSamples.privateKey)
    }

    @Test func aFileCantAskForTooMuchWork() throws {
        let data = try backup(try SigningSamples.keyring())
        for rounds in [-1, 0, 2, 599_999, 10_000_001, Int(UInt32.max), Int.max] {
            let asks = try changed(data) { object in
                var lock = object["lock"] as? [String: Any] ?? [:]
                lock["rounds"] = rounds
                object["lock"] = lock
            }
            #expect(throws: KeyFileError.damaged) { try KeyFile(asks) }
        }
    }

    @Test func aKeyHasToMatchItself() throws {
        let keyring = try SigningSamples.keyring(), other = keyring.makeKey(named: "Other"), key = try #require(keyring.keys.first)
        // One key's id on another.
        #expect(throws: SigningKeyError.notAKey) { try KeyFile.data(for: SigningKey(id: key.id, name: "A", publicKey: other.publicKey)) }
        #expect(throws: SigningKeyError.notAKey) { try KeyFile.data(for: SigningKey(id: SigningKeyID(publicKey: Data(count: 32)), name: "A", publicKey: Data(count: 32))) }
        let data = try KeyFile.data(for: key)
        for (part, value) in [("publicKey", other.publicKey.base64EncodedString()), ("id", other.id.rawValue), ("id", "21FE31DFA154A261"), ("created", "yesterday"), ("publicKey", "")] {
            #expect(throws: KeyFileError.damaged) { try KeyFile(try changed(data) { $0[part] = value }) }
        }
        // A key anybody could sign for, with the id it would have.
        #expect(throws: KeyFileError.damaged) {
            try KeyFile(try changed(data) {
                $0["publicKey"] = Data(count: 32).base64EncodedString()
                $0["id"] = SigningKeyID(publicKey: Data(count: 32)).rawValue
            })
        }
        // A backup whose locked key is another's, made by someone who knows how.
        let mixed = try KeyFile.backup(of: other.id, in: keyring, password: Self.password, rounds: 2)
        #expect(throws: KeyFileError.damaged) { try locked(try changed(mixed) { $0["publicKey"] = key.publicKey.base64EncodedString() }) }
    }

    @Test func otherFilesSayWhatTheyAre() throws {
        let data = try KeyFile.data(for: try #require(try SigningSamples.keyring().keys.first))
        #expect(throws: KeyFileError.newerVersion) { try KeyFile(try changed(data) { $0["version"] = 2; $0["id"] = nil }) }
        #expect(throws: KeyFileError.notAKeyFile) { try KeyFile(try changed(data) { $0["format"] = "Something else" }) }
        let texts = ["", "{}", "[]", "null", "not JSON", "{\"format\":\"DogTags public key\"}", "{\"format\":\"DogTags public key\",\"version\":1e999}", String(repeating: "[", count: 60_000),
                     String(repeating: " ", count: KeyFile.largestSize) + String(decoding: data, as: UTF8.self)]
        for text in texts { #expect(throws: KeyFileError.notAKeyFile) { try KeyFile(Data(text.utf8)) } }
        // A name can be anything, and is shown on one line.
        let named = try KeyFile(try changed(data) { $0["name"] = "Front\nDesk " + String(repeating: "x", count: 5_000) })
        #expect(named.key.name.hasPrefix("Front Desk xxx") && named.key.name.count <= 100)
    }

    @Test func filesAreReadFromDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeyFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = try #require(try SigningSamples.keyring().keys.first), url = folder.appendingPathComponent("Front Desk.\(KeyFile.publicExtension)")
        try KeyFile.data(for: key).write(to: url)
        #expect(try KeyFile(contentsOf: url).key.id == key.id)
        // One that says it's 100 GB, and takes no room on the disk.
        let enormous = folder.appendingPathComponent("Enormous.\(KeyFile.backupExtension)")
        try Data().write(to: enormous)
        let handle = try FileHandle(forWritingTo: enormous)
        try handle.truncate(atOffset: 100 << 30)
        try handle.close()
        #expect(throws: KeyFileError.notAKeyFile) { try KeyFile(contentsOf: enormous) }
        #expect(throws: CocoaError.self) { try KeyFile(contentsOf: folder.appendingPathComponent("Nowhere")) }
    }

    @Test func randomDamageIsNeverTakenForAKey() throws {
        let keyring = try SigningSamples.keyring(), backup = try backup(keyring), file = try KeyFile.data(for: try #require(keyring.keys.first))
        var random = SeededRandom(2027), opened = 0
        for round in 0..<3_000 {
            let isBackup = round.isMultiple(of: 2)
            var bytes = Array(isBackup ? backup : file)
            switch Int.random(in: 0..<4, using: &random) {
            case 0: bytes.removeLast(Int.random(in: 1...bytes.count, using: &random))
            case 1: bytes.insert(contentsOf: bytes[Int.random(in: bytes.indices, using: &random)...], at: Int.random(in: bytes.indices, using: &random))
            default: for _ in 0..<Int.random(in: 1...4, using: &random) { bytes[Int.random(in: bytes.indices, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            }
            guard let read = try? KeyFile(Data(bytes), rounds: 1...100) else { continue }
            #expect(read.key.id == SigningSamples.id && read.key.publicKey == SigningSamples.publicKey)
            guard case let .backup(locked) = read, let key = try? locked.privateKey(password: Self.password) else { continue }
            opened += 1
            #expect(key == SigningSamples.privateKey)
        }
        #expect(opened < 400, "most damage is found")
    }
}
