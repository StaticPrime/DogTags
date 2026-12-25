#if DEBUG
import AppKit
import DogTagsKit
import Security
import UniformTypeIdentifiers

/// `-DTKeysCheck YES` checks signing keys: how they're kept (in memory, and in a Keychain that's only a list), the files they come and go in,
/// their window and its sheets, signed codes on a badge, and what printing and exporting ask. It prints a line for anything wrong, then
/// `DTKeysCheck: n of m checks, passed`, and exits 1 if any failed. `-DTKeysOnly store,window` runs only some.
///
/// `-DTKeysSnapshots all` pictures every state instead, light and dark, each PNG as base64 after `DTKeysSnapshotsData name.png: `.
///
/// Like every launch with a `-DT…` flag, it keeps its keys in memory. The person's Keychain is never touched, and it checks that too.
enum KeysCheck {
    private typealias Support = SecurityCheckSupport
    private static let counter = Support.Counter("DTKeysCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard, checks = defaults.bool(forKey: "DTKeysCheck"), pictures = defaults.string(forKey: "DTKeysSnapshots")
        guard checks || pictures != nil else { return }
        // Asked for some other way than by a flag, it would be using the Keychain.
        guard KeyStores.isDebugLaunch else { return print("DTKeysCheck: only with a flag") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks {
                    await counter.run([("store", checkStore), ("keychain", checkKeychain), ("keys", checkKeys), ("files", checkFiles), ("passwords", checkPasswords),
                                       ("window", checkWindow), ("adding", checkAdding), ("insert", checkInserting), ("inspector", checkInspector),
                                       ("output", checkOutput), ("closing", checkClosing), ("untouched", checkUntouched)], only: defaults.string(forKey: "DTKeysOnly"))
                }
                if let pictures { await KeysSnapshots.take(pictures) }
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }

    private static func wait(_ seconds: Double = 10, until condition: () -> Bool) async -> Bool { await FieldsCheck.wait(seconds, until: condition) }

    private static func caught(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    /// Whether some text gives a private key away, in any of the ways bytes are written.
    private static func tells(_ text: String, _ secret: Data) -> Bool {
        let hex = secret.map { String(format: "%02x", $0) }.joined(), text = text.replacingOccurrences(of: "\\/", with: "/")
        return text.contains(secret.base64EncodedString()) || text.lowercased().contains(hex) || text.contains("\(Array(secret))") || text.contains("\(Array(secret.prefix(8)))".dropLast())
    }

    // MARK: Keeping them

    private static func checkStore() async {
        check("a launch with a -DT flag keeps keys in memory", KeyStores.usesMemory(["DogTags", "-DTSample", "YES"]) && KeyStores.usual(for: ["DogTags", "-DTKeysCheck"]) is MemoryKeyStore
              && KeyStores.usual(for: ["DogTags", "-NSQuitAlwaysKeepsWindows", "NO", "-DTSnapshotData", "x"]) is MemoryKeyStore)
        check("and any other uses the Keychain", !KeyStores.usesMemory(["DogTags", "-NSDocumentRevisionsDebugMode", "YES"]) && KeyStores.usual(for: ["DogTags"]) is KeychainKeyStore
              && KeyStores.usual(for: ["/Apps/-DTFolder/DogTags"]) is KeychainKeyStore)
        check("so the app's own keys are in memory now", SigningKeys.shared.store is MemoryKeyStore && SigningKeys.shared.isTemporary && SigningKeys.shared.keyring === SigningKeyring.shared)
        check("and nothing has read them before they're needed", SigningKeys.shared.phase == .notAsked && (SigningKeys.shared.store as? MemoryKeyStore)?.readCount == 0,
              "\(SigningKeys.shared.phase)")

        let bench = Support.bench("Entrée “A”"), kept = Support.kept(bench), secret = kept.privateKey ?? Data()
        let data = (try? kept.data) ?? Data(), again = try? KeptKey(data, id: bench.key.id)
        check("a key reads back as it was kept", again == kept && again?.key.canSign == true, "\(String(describing: again))")
        let half = KeptKey(bench.key, privateKey: nil), halfData = (try? half.data) ?? Data()
        check("and so does one that only checks", (try? KeptKey(halfData, id: bench.key.id)) == half && !half.key.canSign && !halfData.isEmpty)
        check("whose data has no private half in it", !tells(String(decoding: halfData, as: UTF8.self), secret) && tells(String(decoding: data, as: UTF8.self), secret))
        var dumped = ""
        dump(kept, to: &dumped)
        check("nothing that prints a key shows its private half", !tells("\(kept) \(String(reflecting: kept)) \(dumped)", secret), dumped)

        func error(_ data: Data, _ id: SigningKeyID? = nil) -> KeyStoreError? {
            do { _ = try KeptKey(data, id: id ?? bench.key.id); return nil } catch { return error as? KeyStoreError }
        }
        let text = String(decoding: data, as: UTF8.self), other = Support.bench()
        check("anything else is damaged", error(Data()) == .damaged && error(Data("{}".utf8)) == .damaged && error(Data(repeating: 0xFF, count: 5000)) == .damaged
              && error(data.dropLast(3)) == .damaged)
        check("and a key under another's number", error(data, other.key.id) == .damaged)
        let mixed = text.replacingOccurrences(of: secret.base64EncodedString().replacingOccurrences(of: "/", with: "\\/"),
                                              with: (other.keyring.privateKey(other.key.id) ?? Data()).base64EncodedString().replacingOccurrences(of: "/", with: "\\/"))
        check("and halves that don't belong together", mixed != text && error(Data(mixed.utf8)) == .damaged)
        check("one from a newer DogTags says so", error(Data(text.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)) == .newerVersion)
        for problem in [KeyStoreError.locked, .denied, .damaged, .newerVersion, .other(-25291), .other(12345678)] {
            let words = problem.localizedDescription
            check("\(problem) is said in words", words.count > 30 && words.hasSuffix(".") != words.hasSuffix(")") && !words.contains("KeyStoreError"), words)
        }
    }

    private static func checkKeychain() async {
        let invented = Support.InventedKeychain(), store = KeychainKeyStore(service: "invented", calls: invented.calls)
        check("an empty Keychain has no keys, and no trouble", (try? store.keys()).map { $0.keys.isEmpty && $0.troubles.isEmpty } == true)
        let first = Support.kept(Support.bench("Front Desk")), second = Support.kept(Support.bench("Side Door")), half = KeptKey(Support.bench("Next Door").key, privateKey: nil)
        for key in [first, second, half] { check("\(key.key.name) is kept", await caught { try store.keep(key) } == nil) }
        let read = try? store.keys()
        check("and all three read back", read.map { Set($0.keys) == [first, second, half] && $0.troubles.isEmpty } == true, "\(String(describing: read))")
        let item = invented.stored.first { $0[kSecAttrAccount as String] as? String == first.key.id.rawValue }
        check("each is a generic password of its own, by its number", invented.stored.count == 3 && item?[kSecClass as String] as? String == kSecClassGenericPassword as String
              && item?[kSecAttrService as String] as? String == "invented")
        check("that Keychain Access lists by its name", item?[kSecAttrLabel as String] as? String == "DogTags signing key “Front Desk”")
        check("DogTags' own service is named for it", KeychainKeyStore.usualService.hasPrefix("com.pugglesoft.DogTags") && KeychainKeyStore.usualService.contains("signing-keys"))
        check("nothing asks for it to be synced", invented.queries.allSatisfy { $0[kSecAttrSynchronizable as String] == nil && $0[kSecUseDataProtectionKeychain as String] == nil })
        let attributes = invented.stored.map { item in item.filter { $0.key != kSecValueData as String }.map { "\($0.value)" }.joined() }.joined()
        check("no private key is in what anybody can see of an item", !tells(attributes, first.privateKey!) && !tells(attributes, second.privateKey!))

        var renamed = first.key
        renamed.name = "Reception"
        let after = KeptKey(renamed, privateKey: first.privateKey)
        check("keeping one again takes the place of the first", await caught { try store.keep(after) } == nil && invented.stored.count == 3
              && (try? store.keys())?.keys.contains(after) == true && invented.stored.contains { ($0[kSecAttrLabel as String] as? String)?.contains("Reception") == true })
        check("one can be read by itself", (try? store.read(first.key.id)) == .some(after) && (try? store.read(half.key.id)) == .some(half))
        check("and one that isn't there is nobody's", (try? store.read(SigningKeyID(rawValue: "0123456789abcdef"))) == .some(nil))
        check("removing one leaves the rest", await caught { try store.remove(half.key.id) } == nil && invented.stored.count == 2)
        check("and one that's gone already is no error", await caught { try store.remove(half.key.id) } == nil)
        // Somebody else's items stay out of it.
        invented.put([kSecClass as String: kSecClassGenericPassword as String, kSecAttrService as String: "another app", kSecAttrAccount as String: "x", kSecValueData as String: Data([1])])
        check("another app's items are left alone", (try? store.keys())?.keys.count == 2)

        // Refusals.
        for (status, error) in [(errSecInteractionNotAllowed, KeyStoreError.locked), (errSecUserCanceled, .denied), (errSecAuthFailed, .denied), (errSecNotAvailable, .other(errSecNotAvailable))] {
            invented.refuse(status)
            let found = await caught { _ = try store.keys() } as? KeyStoreError, keeping = await caught { try store.keep(first) } as? KeyStoreError
            let removing = await caught { try store.remove(first.key.id) } as? KeyStoreError
            check("a Keychain that answers \(status) is \(error)", found == error && keeping == error && removing == error, "\(String(describing: found))")
        }
        invented.refuse(nil)
        for id in [after.key.id, second.key.id] { invented.refuse(id.rawValue, errSecUserCanceled) }
        invented.forgetQueries()
        let refused = await caught { _ = try store.keys() } as? KeyStoreError
        let asks = invented.queries.filter { $0[kSecReturnData as String] != nil }.count
        check("somebody who says no isn't asked again for the next key", refused == .denied && asks == 1, "\(asks) asks")
        invented.refuse(second.key.id.rawValue, nil)
        invented.refuse(after.key.id.rawValue, nil)
        // One damaged item among good ones.
        invented.put([kSecClass as String: kSecClassGenericPassword as String, kSecAttrService as String: "invented", kSecAttrAccount as String: "0123456789abcdef",
                      kSecAttrLabel as String: KeychainKeyStore.label(for: "Old Key"), kSecValueData as String: Data("scrambled".utf8)])
        let mixed = try? store.keys()
        check("a damaged item is named, and the rest still read", mixed?.keys.count == 2 && mixed?.troubles == [KeyTrouble(id: SigningKeyID(rawValue: "0123456789abcdef"), name: "Old Key", error: .damaged)],
              "\(String(describing: mixed))")
        invented.refuse("0123456789abcdef", errSecInteractionNotAllowed)
        check("so is one that's locked away by itself", (try? store.keys())?.troubles.first?.error == .locked)
    }

    // MARK: The app's keys

    private static func keys(_ kept: [KeptKey] = []) -> (keys: SigningKeys, store: MemoryKeyStore) {
        let store = MemoryKeyStore()
        for key in kept { try? store.keep(key) }
        return (SigningKeys(store: store, keyring: SigningKeyring()), store)
    }

    private static func checkKeys() async {
        let one = Support.kept(Support.bench("One")), two = Support.kept(Support.bench("Two"))
        let (keys, store) = keys([one, two])
        var changes = 0
        keys.onChange = { changes += 1 }
        check("nothing is read until it's needed", store.readCount == 0 && keys.phase == .notAsked && keys.keys.isEmpty)
        async let first = keys.load()
        async let second = keys.load()
        let both = await (first, second)
        check("two that need the keys at once read them once", both.0 && both.1 && store.readCount == 1 && keys.isReady)
        check("the keyring can sign with them", keys.signers.count == 2 && keys.keyring.privateKey(one.key.id) == one.privateKey && changes >= 1)
        _ = await keys.load()
        check("and they aren't read again", store.readCount == 1)

        // Making one.
        let made = try? await keys.makeKey(named: "  Front \n Desk\u{202E} ")
        check("a new key is kept, with its name on one line", made?.name == "Front Desk\u{FFFD}" && made?.canSign == true && store.count == 3 && keys.key(made?.id ?? one.key.id) == made, "\(String(describing: made))")
        check("as it's kept, it's the one in the keyring", made.flatMap { store.kept($0.id) }?.privateKey == made.flatMap { keys.keyring.privateKey($0.id) })
        store.refuse(.locked)
        let refused = await caught { _ = try await keys.makeKey(named: "Lost") } as? KeyStoreError
        check("one that can't be kept is never used", refused == .locked && keys.keys.count == 3 && keys.keyring.keys.count == 3)
        let before = keys.keys
        _ = await caught { try await keys.rename(one.key.id, to: "Other") }
        _ = await caught { try await keys.delete(one.key.id) }
        _ = await caught { try await keys.delete(one.key.id, keepingPublicHalf: true) }
        check("and a change that can't be kept isn't made", keys.keys == before)
        store.refuse(nil)

        // Renaming, and taking away a half.
        try? await keys.rename(one.key.id, to: "Reception")
        check("a key is renamed in both places", keys.key(one.key.id)?.name == "Reception" && store.kept(one.key.id)?.key.name == "Reception" && store.kept(one.key.id)?.privateKey == one.privateKey)
        try? await keys.rename(one.key.id, to: "  \n ")
        check("but not to nothing", keys.key(one.key.id)?.name == "Reception")
        let text = try? keys.keyring.sign(SignedCode(key: one.key.id, value: "A-1042"))
        try? await keys.delete(one.key.id, keepingPublicHalf: true)
        let half = keys.key(one.key.id)
        check("keeping the half that checks", half?.canSign == false && half?.name == "Reception" && half?.created == one.key.created && store.kept(one.key.id)?.privateKey == nil
              && keys.keyring.privateKey(one.key.id) == nil)
        check("still checks what was signed", text.map { if case .genuine = keys.keyring.check($0) { true } else { false } } == true)
        try? await keys.delete(one.key.id)
        check("and deleting it doesn't", text.map { if case .unknownKey = keys.keyring.check($0) { true } else { false } } == true && store.kept(one.key.id) == nil)

        // Said no, and then yes.
        let (later, laterStore) = Self.keys([one])
        laterStore.refuse(.denied)
        check("a refusal is known", await !later.load() && later.phase == .refused(.denied))
        let count = laterStore.readCount
        check("and isn't asked about again by itself", await !later.load() && laterStore.readCount == count)
        let making = await caught { _ = try await later.makeKey(named: "New") } as? KeyStoreError
        check("nothing is made meanwhile", making == .denied && later.keys.isEmpty)
        laterStore.refuse(nil)
        check("trying again reads them", await later.tryAgain() && later.keys.map(\.name) == ["One"])

        // One that's there but can't be read.
        let trouble = KeyTrouble(id: two.key.id, name: "Two", error: .denied)
        let (partly, partlyStore) = Self.keys([one, two])
        partlyStore.setTroubles([trouble])
        await partly.load()
        check("one that can't be read is listed, and the rest work", partly.isReady && partly.troubles == [trouble] && partly.keys.map(\.name) == ["One"])
        let adding = await caught { _ = try await partly.add(two.key) }
        check("its public half doesn't take the place of the whole", adding is KeyAddingError && partlyStore.kept(two.key.id)?.privateKey == two.privateKey)
        partlyStore.setTroubles([])
        await partly.tryAgain()
        check("until it can be read", partly.troubles.isEmpty && partly.keys.count == 2)
        let (early, earlyStore) = Self.keys([two])
        earlyStore.setTroubles([trouble])
        let hasty = await caught { _ = try await early.add(two.key) }
        check("nor when adding it is the first thing that needs the keys", hasty is KeyAddingError && earlyStore.kept(two.key.id)?.privateKey == two.privateKey, "\(String(describing: hasty))")

        // Another copy of DogTags, open at the same time, has restored the half that signs since this one read the keys.
        let (here, sameStore) = Self.keys([KeptKey(one.key, privateKey: nil)])
        await here.load()
        try? sameStore.keep(one)
        let renaming = await caught { try await here.rename(one.key.id, to: "Lobby") }
        check("renaming a half doesn't write over the whole key that's kept", renaming == nil && sameStore.kept(one.key.id)?.privateKey == one.privateKey && sameStore.kept(one.key.id)?.key.name == "Lobby",
              "\(String(describing: renaming)) \(String(describing: sameStore.kept(one.key.id)))")
        check("and has it here too", here.key(one.key.id)?.canSign == true && here.key(one.key.id)?.name == "Lobby" && here.keyring.privateKey(one.key.id) == one.privateKey)
        try? sameStore.keep(two)
        let joining = await caught { _ = try await here.add(two.key) }
        check("nor does adding one", joining == nil && sameStore.kept(two.key.id)?.privateKey == two.privateKey && here.key(two.key.id)?.canSign == true, "\(String(describing: joining))")
        // What's kept can't be read, so there's no telling that it isn't whole.
        let (blind, blindStore) = Self.keys([KeptKey(one.key, privateKey: nil)])
        await blind.load()
        try? blindStore.keep(one)
        blindStore.setTroubles([KeyTrouble(id: one.key.id, name: "One", error: .denied)])
        let refusedName = await caught { try await blind.rename(one.key.id, to: "Lobby") } as? KeyStoreError
        check("a half isn't renamed over a key that can't be read", refusedName == .denied && blindStore.kept(one.key.id) == one && blind.key(one.key.id)?.name == "One", "\(String(describing: refusedName))")
        let (sure, sureStore) = Self.keys([one])
        await sure.load()
        sureStore.setTroubles([KeyTrouble(id: one.key.id, name: "One", error: .damaged)])
        check("a whole one is, for nothing better can be there", await caught { try await sure.rename(one.key.id, to: "Lobby") } == nil && sureStore.kept(one.key.id)?.privateKey == one.privateKey
              && sureStore.kept(one.key.id)?.key.name == "Lobby")
    }

    // MARK: Files

    private static func checkFiles() async {
        let whole = Support.kept(Support.bench("Front Desk")), (keys, store) = keys([whole])
        await keys.load()
        let publicData = (try? KeyFile.data(for: keys.keys[0])) ?? Data(), publicText = String(decoding: publicData, as: UTF8.self)
        check("a public key's file has no private half", !tells(publicText, whole.privateKey!) && publicText.contains(whole.key.id.rawValue))
        let password = "four words nobody says", backup = (try? await keys.backup(whole.key.id, password: password)) ?? Data()
        check("nor does a backup, but locked", !backup.isEmpty && !tells(String(decoding: backup, as: UTF8.self), whole.privateKey!) && !String(decoding: backup, as: UTF8.self).contains(password))
        let short = await caught { _ = try await keys.backup(whole.key.id, password: "1234567") } as? KeyFileError
        check("a password that's too short is turned down", short == .passwordTooShort)

        // At the other end.
        let (other, otherStore) = Self.keys()
        if case let .publicKey(key)? = try? KeyFile(publicData) {
            let added = try? await other.add(key)
            check("a public key is added, to check with", added?.canSign == false && otherStore.kept(whole.key.id)?.privateKey == nil && other.keys.count == 1)
        }
        try? await other.rename(whole.key.id, to: "The Office")
        if case let .backup(locked)? = try? KeyFile(backup) {
            let wrong = await caught { _ = try await other.restore(locked, password: "not the password") } as? KeyFileError
            check("the wrong password opens nothing", wrong == .wrongPassword && other.signers.isEmpty)
            let restored = try? await other.restore(locked, password: password)
            check("the right one adds the half that signs, and the name here stays", restored?.canSign == true && restored?.name == "The Office" && otherStore.kept(whole.key.id)?.privateKey == whole.privateKey)
        } else {
            check("a backup reads", false)
        }
        _ = store

        // Files that aren't what they say.
        let folder = Support.folder("DTKeysCheck Files")
        func problem(_ data: Data) -> (any Error)? {
            let url = folder.appendingPathComponent(UUID().uuidString + ".dogtagskey")
            try? data.write(to: url)
            do { _ = try KeyFile(contentsOf: url); return nil } catch { return error }
        }
        func changed(_ change: (inout [String: Any]) -> Void, of data: Data = publicData) -> Data {
            var contents = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            change(&contents)
            return (try? JSONSerialization.data(withJSONObject: contents)) ?? Data()
        }
        let backupLock = ((try? JSONSerialization.jsonObject(with: backup)) as? [String: Any])?["lock"] as? [String: Any] ?? [:]
        let hostile: [(String, Data)] = [
            ("nothing", Data()), ("noise", Data((0..<5000).map { _ in UInt8.random(in: 0...255) })), ("a megabyte", Data(repeating: 0x20, count: 1 << 20)),
            ("sixty thousand brackets", Data(repeating: UInt8(ascii: "["), count: 60_000)), ("another format", changed { $0["format"] = "Something else" }),
            ("a newer version", changed { $0["version"] = 99 }), ("a version past counting", Data(publicText.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 1e999").utf8)),
            ("a key of zeros", changed { $0["publicKey"] = Data(count: 32).base64EncodedString() }), ("a short key", changed { $0["publicKey"] = "AAAA" }),
            ("another key's number", changed { $0["id"] = "0123456789abcdef" }), ("no date", changed { $0["created"] = "yesterday" }),
            ("ten million million rounds", changed({ contents in var lock = backupLock; lock["rounds"] = 10_000_000_000_000; contents["lock"] = lock }, of: backup)),
            ("no rounds", changed({ contents in var lock = backupLock; lock["rounds"] = -1; contents["lock"] = lock }, of: backup)),
            ("one round", changed({ contents in var lock = backupLock; lock["rounds"] = 1; contents["lock"] = lock }, of: backup)),
            ("no lock", changed({ $0["lock"] = nil }, of: backup)),
        ]
        for (name, data) in hostile {
            let start = Date(), error = problem(data)
            check("a file with \(name) is turned down in words", error is KeyFileError && Date().timeIntervalSince(start) < 1, "\(String(describing: error))")
        }
        check("so is a folder", { do { _ = try KeyFile(contentsOf: folder); return false } catch { return true } }())
        let strange = changed { $0["name"] = "Front\u{202E}ksed\u{0007}\n" + String(repeating: "x", count: 5000) }
        if case let .publicKey(key)? = try? KeyFile(strange) {
            let (fresh, _) = Self.keys()
            let added = try? await fresh.add(key)
            check("a name that hides something is shown plainly", added.map { $0.name.count <= 101 && !$0.name.contains("\u{202E}") && !$0.name.contains("\u{0007}") && !$0.name.contains("\n") } == true,
                  added?.name ?? "nothing")
        } else {
            check("a long name is cut", false)
        }
        check("a key's file is known by its name", KeyFiles.isKey(URL(fileURLWithPath: "/x/A.dogtagskey")) && KeyFiles.isKey(URL(fileURLWithPath: "/x/A.DOGTAGSKEYBACKUP"))
              && !KeyFiles.isKey(URL(fileURLWithPath: "/x/A.dogtags")) && !KeyFiles.isKey(URL(string: "https://example.com/A.dogtagskey")!))
        var slashed = whole.key
        slashed.name = "Front/Desk: 2"
        check("and is named after the key, safely", !KeyFiles.name(for: slashed, isBackup: false).contains("/") && KeyFiles.name(for: whole.key, isBackup: true) == "Front Desk.dogtagskeybackup",
              KeyFiles.name(for: slashed, isBackup: false))
        let declared = [UTType.dogTagsKey, .dogTagsKeyBackup]
        check("macOS knows both kinds as DogTags' own", declared.allSatisfy { $0.isDeclared && !$0.isDynamic } && UTType(filenameExtension: "dogtagskey") == .dogTagsKey
              && UTType(filenameExtension: "dogtagskeybackup") == .dogTagsKeyBackup, "\(String(describing: UTType(filenameExtension: "dogtagskey")))")
    }

    private static func checkPasswords() async {
        let expected: [(String, PasswordStrength)] = [
            ("", .tooShort), ("1234567", .tooShort), ("12345678", .weak), ("password", .weak), ("Password1!", .weak), ("aaaaaaaaaaaaaaaaaaaa", .weak), ("abcdefghijkl", .weak),
            ("qwertyuiop", .weak), ("frontdesk2026", .weak), ("2026-12-25", .weak), ("passwordpassword", .weak), ("correct horse battery staple", .strong),
            ("paper lamp river stone", .strong), ("hT4x-9Kq2-Lm7w-Rz3p", .strong), ("Tr0ub4dor&3", .fair),
            // Words don't get harder to guess for having no spaces between them.
            ("PasswordPassword", .weak), ("MyPassword1", .weak), ("JohnSmith1", .weak), ("FrontDeskKey2026", .weak), ("CorrectHorseBatteryStaple", .strong), ("xKqPvRtLmNbZ", .strong),
        ]
        for (password, strength) in expected {
            check("“\(password)” is \(strength)", PasswordStrength(password) == strength, "\(PasswordStrength(password)), \(PasswordStrength.bits(in: password)) bits")
        }
        check("a password of any length is looked at quickly", { let start = Date(); _ = PasswordStrength(String(repeating: "aB3$ é", count: 100_000)); return Date().timeIntervalSince(start) < 0.5 }())
        let model = BackUpKeyModel(keys: keys().keys, key: Support.bench().key)
        model.password = "paper lamp river stone"
        check("one that's typed once isn't enough", !model.canBackUp && !model.differs)
        model.again = "paper lamp"
        check("the start of it is no mistake yet", !model.canBackUp && !model.differs)
        model.again = "paper lamp river stane"
        check("another one is", !model.canBackUp && model.differs)
        model.again = model.password
        check("the same one is right", model.canBackUp)
    }

    // MARK: The window

    /// Where a check's files go, in place of the panels.
    private final class Panels {
        var toOpen: [URL] = []
        var saved: [(name: String, type: UTType)] = []
        var folder: URL
        var isCanceled = false
        init(_ folder: URL) { self.folder = folder }

        var panels: KeyPanels {
            KeyPanels(open: { _ in self.toOpen }, save: { name, type, _, _ in
                self.saved.append((name, type))
                return self.isCanceled ? nil : self.folder.appendingPathComponent(name)
            })
        }
    }

    /// As VoiceOver finds them from outside: a list's rows are only there for it.
    private static func words(_ window: NSWindow?) -> String { PrintBench.words(in: window) }

    private static func press(_ title: String, in window: NSWindow?) async -> Bool {
        guard await wait(5, until: { ControlDriver.control(title, in: window?.contentView) != nil }) else { return false }
        ControlDriver.control(title, in: window?.contentView)?.press()
        return true
    }

    /// Presses an alert's button.
    private static func answer(_ title: String, on window: NSWindow?) async -> Bool {
        guard await wait(5, until: { window?.attachedSheet != nil }), let sheet = window?.attachedSheet else { return false }
        guard let button = Support.views(NSButton.self, in: sheet.contentView).first(where: { $0.title == title }) else { return false }
        button.performClick(nil)
        return await wait(5, until: { window?.attachedSheet !== sheet })
    }

    /// The same, and then something comes of it.
    private static func answered(_ title: String, on window: NSWindow?, then condition: () -> Bool) async -> Bool {
        guard await answer(title, on: window) else { return false }
        return await wait(until: condition)
    }

    private static func field(_ index: Int = 0, in window: NSWindow?) -> NSTextField? {
        let fields = Support.views(NSTextField.self, in: window?.contentView).filter(\.isEditable)
        return fields.indices.contains(index) ? fields[index] : nil
    }

    /// Types into a sheet's field, as the keyboard does.
    private static func type(_ text: String, into index: Int = 0, of sheet: NSWindow?) async {
        guard let sheet, await wait(5, until: { field(index, in: sheet) != nil }), let field = field(index, in: sheet) else { return check("a field to type in", false) }
        sheet.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: 0, length: field.stringValue.utf16.count))
        try? await Task.sleep(for: .milliseconds(80))
    }

    private static func sheet(on window: NSWindow?, saying words: String) async -> NSWindow? {
        guard await wait(8, until: { window?.attachedSheet.map { Self.words($0).contains(words) } == true }) else {
            print("DTKeysCheck: no sheet saying “\(words)”, but: \(window?.attachedSheet.map(Self.words) ?? "none")")
            return nil
        }
        return window?.attachedSheet
    }

    private static func checkWindow() async {
        let folder = Support.folder("DTKeysCheck Window"), panels = Panels(folder), store = MemoryKeyStore()
        let keys = SigningKeys(store: store, keyring: SigningKeyring())
        store.refuse(.locked)
        let controller = SigningKeysWindowController(keys: keys, panels: panels.panels), window = controller.window!, model = controller.model
        defer { window.close() }
        controller.showWindow(nil)
        check("a refusal is said, with Try Again", await wait(until: { words(window).contains("is locked. Unlock it, then try again.") }) && !model.can(.make, nil), words(window))
        store.refuse(nil)
        _ = await press("Try Again", in: window)
        check("trying again gets them", await wait(until: { keys.isReady && words(window).contains("No Signing Keys") }), words(window))
        check("two sentences say what keys are for", words(window).contains("A signing key puts a signature") && words(window).contains("Give the key’s public half to whoever checks badges"))
        check("and that these don't last", words(window).contains("kept only until DogTags quits"))
        check("nothing chosen, nothing to do to it", [.rename, .exportPublicKey, .backUp, .copyNumber, .delete].allSatisfy { !model.can($0, nil) } && model.can(.make, nil) && model.can(.add, nil))

        // New Key, and the word about backing it up.
        _ = await press("New Key…", in: window)
        var sheet = await sheet(on: window, saying: "New Signing Key")
        check("Make Key waits for a name", ControlDriver.control("Make Key", in: sheet?.contentView) != nil && field(in: sheet)?.stringValue == "")
        await type("Front Desk", of: sheet)
        _ = await press("Make Key", in: sheet)
        sheet = await Self.sheet(on: window, saying: "Back it up now")
        check("a new key is made, and says once to back it up", sheet != nil && keys.signers.map(\.name) == ["Front Desk"])
        check("the one made is chosen", await wait(until: { model.chosen?.name == "Front Desk" }))
        guard let key = keys.keys.first else { return }
        _ = await press("Back Up…", in: sheet)
        sheet = await Self.sheet(on: window, saying: "Nobody can recover this password")
        check("the reminder goes on to a backup", sheet != nil)
        await type("paper lamp river stone", into: 0, of: sheet)
        check("how good a password is, in words", await wait(until: { words(sheet).contains(PasswordStrength.strong.words) }), words(sheet))
        await type("paper lamp river stand", into: 1, of: sheet)
        check("two that differ are said to", await wait(until: { words(sheet).contains("aren’t the same") }))
        await type("paper lamp river stone", into: 1, of: sheet)
        _ = await press("Back Up…", in: sheet)
        let backupURL = folder.appendingPathComponent("Front Desk.dogtagskeybackup")
        check("and the backup is saved", await wait(until: { FileManager.default.fileExists(atPath: backupURL.path) }) && panels.saved.last?.type == .dogTagsKeyBackup)
        check("that opens with the password", (try? KeyFile(contentsOf: backupURL)).map { file in
            if case let .backup(locked) = file { (try? locked.privateKey(password: "paper lamp river stone")) == keys.keyring.privateKey(key.id) } else { false }
        } == true)

        // The list.
        await FieldsCheck.wait { window.attachedSheet == nil }
        let shown = words(window)
        check("the list has its name, number, day and what it's for", shown.contains("Front Desk") && shown.contains(key.id.description) && shown.contains("Signs and checks") && shown.contains("Made "), shown)

        // Exporting, and renaming.
        controller.perform(.exportPublicKey, on: key.id)
        let publicURL = folder.appendingPathComponent("Front Desk.dogtagskey")
        check("the public half is exported", await wait(until: { FileManager.default.fileExists(atPath: publicURL.path) }) && panels.saved.last?.type == .dogTagsKey)
        check("and only that", (try? KeyFile(contentsOf: publicURL)).map { if case .publicKey = $0 { true } else { false } } == true)
        panels.isCanceled = true
        let saves = panels.saved.count
        controller.perform(.exportPublicKey, on: key.id)
        check("a canceled one writes nothing", await wait(until: { panels.saved.count == saves + 1 }) && window.attachedSheet == nil)
        panels.isCanceled = false
        panels.folder = folder.appendingPathComponent("Not There", isDirectory: true)
        controller.perform(.exportPublicKey, on: key.id)
        check("one that can't be written is said", await answer("OK", on: window))
        panels.folder = folder
        controller.perform(.rename, on: key.id)
        sheet = await Self.sheet(on: window, saying: "Rename “Front Desk”")
        await type("Reception", of: sheet)
        _ = await press("Rename", in: sheet)
        check("a key is renamed", await wait(until: { keys.key(key.id)?.name == "Reception" && words(window).contains("Reception") }))

        // Deleting: every answer.
        await FieldsCheck.wait { window.attachedSheet == nil }
        let question = KeySheets.deleteQuestion(keys.key(key.id), trouble: nil)
        check("deleting says what stops working", question.informativeText.contains("can’t be checked on this Mac any more") && question.informativeText.contains("no more can be made")
              && question.buttons.map(\.title) == ["Cancel", "Keep the Half That Checks", "Delete Key"])
        controller.perform(.delete, on: key.id)
        check("canceled, it stays", await answer("Cancel", on: window) && keys.key(key.id)?.canSign == true)
        controller.perform(.delete, on: key.id)
        check("keeping the half that checks", await answered("Keep the Half That Checks", on: window) { keys.key(key.id)?.canSign == false && words(window).contains("Only checks") })
        check("which can't be backed up any more", !model.can(.backUp, key.id) && model.can(.exportPublicKey, key.id))
        controller.perform(.delete, on: key.id)
        check("a half has only one way to go", await answered("Delete Key", on: window) { keys.keys.isEmpty && store.count == 0 })

        // It comes back whole, from another window, while the question about its half is up.
        let late = Support.bench("Late"), password = "paper lamp river stone"
        _ = try? await keys.add(late.key)
        controller.perform(.delete, on: late.key.id)
        _ = await Self.sheet(on: window, saying: "Delete “Late”?")
        if let data = try? KeyFile.backup(of: late.key.id, in: late.keyring, password: password), case let .backup(locked)? = try? KeyFile(data) {
            _ = try? await keys.restore(locked, password: password)
        }
        check("a key can come back whole while its half is asked about", keys.key(late.key.id)?.canSign == true)
        _ = await answer("Delete Key", on: window)
        check("which is asked again, for what goes now is more", await Self.sheet(on: window, saying: "no more can be made") != nil && store.kept(late.key.id)?.privateKey == late.keyring.privateKey(late.key.id),
              "\(String(describing: store.kept(late.key.id)))")
        check("and then done", await answered("Delete Key", on: window) { keys.keys.isEmpty && store.count == 0 })
        try? await keys.delete(late.key.id)

        // Two at once: the second waits its turn.
        controller.add([backupURL, publicURL])
        sheet = await Self.sheet(on: window, saying: "This is a backup of a whole key")
        await type("wrong password", of: sheet)
        _ = await press("Add Key", in: sheet)
        check("a wrong password is said, and can be typed again", await wait(until: { words(sheet).contains("The password isn’t right") }) && field(in: sheet)?.stringValue == "", words(sheet))
        await type("paper lamp river stone", of: sheet)
        _ = await press("Add Key", in: sheet)
        check("the backup comes back whole", await wait(until: { keys.signers.map(\.id) == [key.id] }))
        check("and the file after it says it's here already", await answer("OK", on: window) && keys.keys.count == 1)
        let trouble = KeyTrouble(id: SigningKeyID(rawValue: "0123456789abcdef"), name: "Old Key", error: .damaged)
        store.setTroubles([trouble])
        await keys.tryAgain()
        check("a key that can't be read is in the list, with why", await wait(until: { words(window).contains("Old Key") && words(window).contains("copy of this key is damaged") }), words(window))
        controller.perform(.delete, on: trouble.id)
        check("and can be deleted", await answered("Delete Key", on: window) { keys.troubles.isEmpty })
    }

    private static func checkAdding() async {
        let folder = Support.folder("DTKeysCheck Adding"), panels = Panels(folder), bench = Support.bench("Next Door")
        let good = folder.appendingPathComponent("Next Door.dogtagskey"), bad = folder.appendingPathComponent("Bad.dogtagskey"), text = folder.appendingPathComponent("Notes.txt")
        try? KeyFile.data(for: bench.key).write(to: good)
        try? Data("hello".utf8).write(to: bad)
        try? Data("hello".utf8).write(to: text)
        let (keys, _) = keys(), controller = SigningKeysWindowController(keys: keys, panels: panels.panels), window = controller.window!
        controller.showWindow(nil)
        await FieldsCheck.wait { keys.isReady }
        guard let frame = Support.dropFrame(in: window) else { return check("the window takes drops", false) }
        check("other files aren't taken", !Support.drop([text as NSURL], on: frame) && !controller.model.isTarget)
        check("a key's file dropped on the window is", Support.drop([good as NSURL], on: frame))
        var sheet = await sheet(on: window, saying: "compare this number with whoever sent it")
        check("and asks to compare its number", words(sheet).contains(bench.key.id.description), words(sheet))
        check("nothing is added until it's answered", keys.keys.isEmpty)
        check("another can't be dropped meanwhile", !Support.drop([good as NSURL], on: frame))
        if let sheet { FieldsCheck.press("\r", 36, in: sheet) }
        try? await Task.sleep(for: .milliseconds(200))
        check("Return alone doesn't add it", keys.keys.isEmpty && window.attachedSheet != nil)
        _ = await press("Cancel", in: sheet)
        await FieldsCheck.wait { window.attachedSheet == nil }
        check("canceled, it isn't added", keys.keys.isEmpty)
        panels.toOpen = [bad, good]
        controller.perform(.add, on: nil)
        check("a file that isn't a key says so", await answer("OK", on: window))
        sheet = await Self.sheet(on: window, saying: "compare this number")
        _ = await press("Add Key", in: sheet)
        check("and the next one is still asked about", await wait(until: { keys.keys.map(\.name) == ["Next Door"] && keys.signers.isEmpty }))
        check("the one added is chosen", await wait(until: { controller.model.chosen?.id == bench.key.id }))

        // Somebody else's key, by the name of the one that's here.
        let other = Support.bench("next  door"), falseFriend = folder.appendingPathComponent("Same Name.dogtagskey"), password = "paper lamp river stone"
        try? KeyFile.data(for: other.key).write(to: falseFriend)
        await FieldsCheck.wait { window.attachedSheet == nil }
        controller.add([falseFriend])
        sheet = await Self.sheet(on: window, saying: "This isn’t the key called “next door” that’s on this Mac already.")
        check("a key with the name of another is said to be another, with both numbers", words(sheet).contains("That one’s number is \(bench.key.id)") && words(sheet).contains(other.key.id.description), words(sheet))
        check("to be compared with whoever makes the badges, and nobody else", words(sheet).contains("compare the number above with whoever makes the badges") && !words(sheet).contains("whoever sent it"))
        if let sheet { FieldsCheck.press("\r", 36, in: sheet) }
        try? await Task.sleep(for: .milliseconds(200))
        check("Return doesn't add that either", keys.keys.count == 1 && window.attachedSheet != nil)
        _ = await press("Cancel", in: sheet)
        await FieldsCheck.wait { window.attachedSheet == nil }
        try? KeyFile.backup(of: other.key.id, in: other.keyring, password: password).write(to: falseFriend)
        controller.add([falseFriend])
        sheet = await Self.sheet(on: window, saying: "This isn’t the key called “next door”")
        await type(password, of: sheet)
        if let sheet { FieldsCheck.press("\r", 36, in: sheet) }
        try? await Task.sleep(for: .milliseconds(1500))
        check("nor a backup with its password typed", keys.keys.count == 1 && window.attachedSheet != nil)
        _ = await press("Add Key", in: sheet)
        check("it can be added all the same", await wait(until: { keys.key(other.key.id)?.canSign == true && keys.keys.count == 2 }))
        await FieldsCheck.wait { window.attachedSheet == nil }
        let unread = KeyTrouble(id: SigningKeyID(rawValue: "0123456789abcdef"), name: "Next Door", error: .damaged), (few, fewStore) = Self.keys()
        fewStore.setTroubles([unread])
        await few.load()
        check("a key that couldn't be read has its name too", AddKeyModel(keys: few, file: .publicKey(bench.key)).namesakes == [unread.id])
        check("a key isn't its own namesake, and other names aren't", AddKeyModel(keys: keys, file: .publicKey(bench.key)).namesakes == [other.key.id]
              && AddKeyModel(keys: keys, file: .publicKey(Support.bench("Next Door 2").key)).namesakeWarning == nil)
        check("several are counted", AddKeyModel(keys: keys, file: .publicKey(Support.bench("NEXT DOOR").key)).namesakeWarning?.contains("any of the 2 keys called “NEXT DOOR”") == true)
        window.close()

        // From the Finder: through the document controller, as a double-click comes.
        SigningKeys.shared.forget()
        var answered: (document: NSDocument?, error: (any Error)?)?
        let documents = NSDocumentController.shared.documents.count
        NSDocumentController.shared.openDocument(withContentsOf: good, display: true) { document, _, error in answered = (document, error) }
        let shared = SigningKeysWindowController.shared?.window
        check("a key's file opened opens the keys' window", shared?.isVisible == true && NSDocumentController.shared.documents.count == documents)
        check("with nothing to say about a badge", answered?.document == nil && (answered?.error as? CocoaError)?.code == .userCancelled)
        sheet = await Self.sheet(on: shared, saying: "Add “Next Door”?")
        _ = await press("Add Key", in: sheet)
        check("and is added there", await wait(until: { SigningKeys.shared.key(bench.key.id) != nil }))
        await FieldsCheck.wait { shared?.attachedSheet == nil }
        shared?.close()
        try? await SigningKeys.shared.delete(bench.key.id)
    }

    // MARK: On a badge

    /// A badge with people whose numbers and last days can go in a code.
    static func badge(signed: CodeSigning? = nil, people: Int = 3, symbology: Symbology = .qr) -> BadgeDesign {
        let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), ends = DataField(name: "Expires", kind: .date), start = DataField(name: "Issued", kind: .date)
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [name, number, start, ends])
        let names = ["Ana Silva", "Bo Chen", "Cal Reyes"]
        design.data.records = (0..<people).map { index in
            BadgeRecord(values: [name.id: names[index % 3], number.id: "A-\(1042 + index)", start.id: "2026-01-05", ends.id: index == 2 ? "" : "2099-06-30"])
        }
        design.front.layers = [Layer(name: "Name", content: .text(TextContent(string: "{Full Name}", font: .bold.withSize(14))), placement: Placement(x: 5, y: 5, width: 40, height: 9))]
        if var signed {
            if signed.expires != nil { signed.expires = ends.id }
            design.front.layers.append(Layer(name: "Signed Code", content: .barcode(BarcodeContent(symbology: symbology, value: "{ID Number}", signing: signed)),
                                             placement: Placement(x: 50, y: 15, width: 30, height: 30), channel: .resinBlack))
        }
        return design
    }

    /// The code on a card, as a camera would read it off a picture of it.
    private static func read(_ design: BadgeDesign, _ record: BadgeRecord?) async -> String? {
        let merged = record.map { design.merged(with: $0, context: ValueContext()) } ?? design
        guard let data = BadgeExport.pngData(of: .front, in: merged, assets: AssetStore(), dpi: 600), let image = try? RecordPhotoImport.decode(data, longEdge: 3000) else { return nil }
        return await Task.detached { CodeReader.texts(inPicture: image).first }.value
    }

    private static func checkInserting() async {
        SigningKeys.shared.forget()
        let store = SigningKeys.shared.store as! MemoryKeyStore, reads = store.readCount
        let bench = FieldsCheck.Bench(badge()), window = bench.window.window, action = #selector(BadgeCommands.dtInsertSignedCode(_:))
        try? await Task.sleep(for: .milliseconds(200))
        check("a badge with nothing signed never asks for keys", SigningKeys.shared.phase == .notAsked && store.readCount == reads)
        check("Insert ▸ Signed Code is there", bench.window.validateMenuItem(bench.item(action)))
        let start = bench.design
        bench.window.dtInsertSignedCode(nil)
        var sheet = await sheet(on: window, saying: "To sign codes, this Mac needs a key")
        check("with no key it offers to make one, and isn't there twice", sheet != nil && !bench.window.validateMenuItem(bench.item(action)))
        _ = await press("Cancel", in: sheet)
        await FieldsCheck.wait { window?.attachedSheet == nil }
        check("canceled, nothing changes", bench.design == start && SigningKeys.shared.keys.isEmpty)
        bench.window.dtInsertSignedCode(nil)
        sheet = await Self.sheet(on: window, saying: "To sign codes, this Mac needs a key")
        await type("Front Desk", of: sheet)
        _ = await press("Make Key", in: sheet)
        check("a key made there signs the code at once", await wait(until: { bench.layers.count == start.front.layers.count + 1 }))
        sheet = await Self.sheet(on: window, saying: "Back it up now")
        _ = await press("Later", in: sheet)
        await FieldsCheck.wait { window?.attachedSheet == nil }
        await FieldsCheck.endEvent()
        guard let key = SigningKeys.shared.signers.first, let layer = bench.layers.last, let barcode = layer.barcode else { return check("a code is there", false) }
        let ends = bench.field("Expires")
        check("it's a QR code of the ID number, signed, that expires with the badge", barcode.symbology == .qr && barcode.value == "{ID Number}" && barcode.signing?.key == key.id
              && barcode.signing?.keyName == "Front Desk" && barcode.signing?.expires == ends?.id && ends != nil && layer.channel == .resinBlack && layer.name == "Signed Code", "\(barcode)")
        let person = bench.design.data.records[0], code = bench.design.data.barcode(barcode, for: person)
        let module = try? code.moduleWidth(for: code.value, in: layer.placement.frame.size)
        check("large enough to scan", (module ?? 0) >= BarcodeContent.finestModule, "\(module ?? 0) mm")
        let text = await read(bench.design, person)
        check("and it reads off the card, genuine", text.map { if case let .genuine(code, by) = SigningKeyring.shared.check($0) { code.value == "A-1042" && code.expiry == "2099-06-30" && by.id == key.id } else { false } } == true,
              text ?? "not read")
        check("one undo step puts it in", bench.undo.undoMenuItemTitle.contains("Insert Signed Code"), bench.undo.undoMenuItemTitle)
        bench.undo.undo()
        check("and takes it out", bench.design == start)

        // With one key there's nothing to ask, and with two there is.
        bench.window.dtInsertSignedCode(nil)
        check("with one key it goes straight in", await wait(until: { bench.layers.count == start.front.layers.count + 1 }) && window?.attachedSheet == nil)
        bench.undo.undo()
        let second = try? await SigningKeys.shared.makeKey(named: "Side Door")
        bench.window.dtInsertSignedCode(nil)
        sheet = await Self.sheet(on: window, saying: "Sign With Which Key?")
        check("with two it asks which", words(sheet).contains("Front Desk") && words(sheet).contains("Side Door") && words(sheet).contains(key.id.description), words(sheet))
        ControlDriver.elements(in: sheet?.contentView).first { $0.role == "AXRadioButton" && $0.name.contains("Side Door") }?.press()
        try? await Task.sleep(for: .milliseconds(100))
        _ = await press("Insert", in: sheet)
        check("and signs with that one", await wait(until: { bench.layers.last?.barcode?.signing?.key == second?.id }), "\(String(describing: bench.layers.last?.barcode?.signing))")
        await FieldsCheck.wait { window?.attachedSheet == nil }
        await FieldsCheck.endEvent()
        bench.undo.undo()

        // Refused.
        SigningKeys.shared.forget()
        store.refuse(.denied)
        bench.window.dtInsertSignedCode(nil)
        check("keys that are refused are said, with a way to try again", await answer("Cancel", on: window) && bench.design == start)
        bench.window.dtInsertSignedCode(nil)
        guard await wait(until: { window?.attachedSheet != nil }) else { return check("the question comes back", false) }
        store.refuse(nil)
        _ = await answer("Try Again", on: window)
        sheet = await Self.sheet(on: window, saying: "Sign With Which Key?")
        check("and trying again goes on", sheet != nil)
        _ = await press("Cancel", in: sheet)
        await FieldsCheck.wait { window?.attachedSheet == nil }
        bench.end()
        for key in SigningKeys.shared.keys { try? await SigningKeys.shared.delete(key.id) }
    }

    private static func checkInspector() async {
        let keys = SigningKeys.shared
        SigningKeys.shared.forget()
        guard let one = try? await keys.makeKey(named: "Front Desk"), let two = try? await keys.makeKey(named: "Side Door") else { return check("two keys", false) }
        let bench = FieldsCheck.Bench(badge(signed: CodeSigning(key: one.id, keyName: "Front Desk", expires: UUID())))
        let other = FieldsCheck.Bench(badge(signed: CodeSigning(key: two.id, keyName: "Side Door")))
        defer {
            bench.end()
            other.end()
        }
        guard let layer = bench.layers.last else { return }
        bench.controller.select([layer.id])
        let panel = bench.window.inspectorItem.viewController.view
        func said() -> String { ControlDriver.words(in: panel) }
        check("the inspector says what a signature proves", await wait(until: { said().contains("A signature proves that the code says what was signed") }), said())
        check("and how large it has to print", said().contains("it has to print at least"), said())
        let target = InspectorTarget(controller: bench.controller)
        func shown() -> BarcodeContent? { bench.controller.side.layer(id: layer.id)?.barcode }
        func pick(_ title: String, _ choice: String) async -> [String]? {
            guard let control = ControlDriver.control(title, in: panel) else {
                check("a “\(title)” pop-up", false, ControlDriver.outline(of: panel))
                return nil
            }
            let offered = await ControlDriver.choose([choice], from: control)
            await FieldsCheck.endEvent()
            return offered
        }
        let offered = await pick("Signed with", "Side Door")
        check("Signed With has each key, and None", offered.map { Set(["None", "Front Desk", "Side Door", "New Key…"]).isSubset(of: $0) } == true, "\(offered ?? [])")
        check("another key signs it, and the day stays", shown()?.signing?.key == two.id && shown()?.signing?.expires == bench.field("Expires")?.id)
        let dates = await pick("Expires", "Issued")
        check("Expires has each date field, and Never", dates.map { Set(["Never", "Expires", "Issued"]).isSubset(of: $0) && !$0.contains("ID Number") } == true && shown()?.signing?.expires == bench.field("Issued")?.id,
              "\(dates ?? [])")
        _ = await pick("Expires", "Never")
        check("a code can never expire", shown()?.signing != nil && shown()?.signing?.expires == nil)
        _ = await pick("Signed with", "None")
        check("and not be signed at all", shown()?.signing == nil && shown() != nil)
        check("with no more about signatures then", await wait(until: { !said().contains("A signature proves") }))
        InspectorBarcodes.sign(with: one, target)
        check("signed again, it expires with the badge", shown()?.signing?.key == one.id && shown()?.signing?.expires == bench.field("Expires")?.id)
        InspectorBarcodes.setSymbology(.code128, of: target)
        check("a kind with no room says so, and can still be set to None", await wait(until: { said().contains("no room for a signature") && ControlDriver.control("Signed with", in: panel) != nil }), said())
        InspectorBarcodes.setSymbology(.code128, of: target)
        InspectorBarcodes.sign(with: two, target)
        check("and isn't signed with another key", shown()?.signing?.key == one.id)
        InspectorBarcodes.setSymbology(.qr, of: target)
        check("the person with no last day is named", await wait(until: { said().contains("Cal Reyes") }), said())

        // Keys that come and go redraw every badge that uses them.
        let revisions = (bench.controller.state.revision, other.controller.state.revision), design = bench.design
        let edited = bench.document.isDocumentEdited
        try? await keys.delete(one.id)
        check("a key that goes is missed at once", await wait(until: { said().contains("not on this Mac") || said().contains("isn’t on this Mac") }), said())
        check("in every window with signed codes", await wait(until: { bench.controller.state.revision > revisions.0 && other.controller.state.revision > revisions.1 }))
        check("without changing the badge", bench.design == design && bench.document.isDocumentEdited == edited)
        check("its code isn't drawn unsigned", await read(bench.design, bench.design.data.records[0]) == nil)
        check("and the pop-up still says which key it was", ControlDriver.control("Signed with", in: panel) != nil && said().contains("Front Desk"))
        try? await keys.delete(two.id)
        await FieldsCheck.wait { keys.keys.isEmpty }

        // Not called one that can't be signed while the keys are still coming.
        keys.forget()
        let waiting = FieldsCheck.Bench(badge(signed: CodeSigning(key: one.id, keyName: "Front Desk")))
        check("a badge with a signed code asks for the keys as it opens", keys.phase != .notAsked || bench.design.hasSignedCodes)
        check("and has them soon", await wait(until: { keys.isReady }))
        waiting.end()
    }

    // MARK: Printing and exporting

    private static func checkOutput() async {
        let keys = SigningKeys.shared, store = keys.store as! MemoryKeyStore
        keys.forget()
        guard let key = try? await keys.makeKey(named: "Front Desk") else { return check("a key", false) }
        let good = badge(signed: CodeSigning(key: key.id, keyName: "Front Desk"), people: 2), bench = FieldsCheck.Bench(good), window = bench.window.window
        func run(_ design: BadgeDesign) -> BadgeRun { BadgeRun(design: design, assets: AssetStore()) }
        check("codes that can be signed aren't asked about", await bench.window.askAboutSignedCodes(in: run(good), of: good.data.records, on: [.front]) == .goOn && window?.attachedSheet == nil)
        check("nor a badge with none signed", await bench.window.askAboutSignedCodes(in: run(badge()), of: badge().data.records, on: [.front]) == .goOn)

        // Somebody has no last day.
        let dated = badge(signed: CodeSigning(key: key.id, keyName: "Front Desk", expires: UUID()))
        check("a badge that leaves a code out is known to", dated.leavesOutACode && !good.leavesOutACode && !badge().leavesOutACode)
        func ask(_ design: BadgeDesign, _ records: [BadgeRecord], press title: String) async -> (words: String, answer: ProblemAnswer?) {
            var result: ProblemAnswer?
            let task = Task { result = await bench.window.askAboutSignedCodes(in: run(design), of: records, on: [.front]) }
            guard await wait(until: { window?.attachedSheet != nil }) else { return ("no question", result) }
            try? await Task.sleep(for: .milliseconds(150))
            let sheet = window?.attachedSheet, said = PrintBench.words(in: sheet)
            if Support.views(NSButton.self, in: sheet?.contentView).contains(where: { $0.title == title }) {
                _ = await answer(title, on: window)
            } else {
                _ = await press(title, in: sheet)
            }
            await task.value
            await FieldsCheck.wait { window?.attachedSheet == nil }
            return (said, result)
        }
        let people = await ask(dated, dated.data.records, press: "Cancel")
        check("an export says whose code can't be signed, and can be canceled", people.answer == .cancel && people.words.contains("1 of these 3 badges has a signed code that can’t be made") && people.words.contains("Cal Reyes"),
              people.words)
        check("or go on", await ask(dated, dated.data.records, press: "Export Anyway").answer == .goOn)
        check("for the people exported only", await bench.window.askAboutSignedCodes(in: run(dated), of: Array(dated.data.records.prefix(2)), on: [.front]) == .goOn)
        check("and the sides", await bench.window.askAboutSignedCodes(in: run(dated), of: dated.data.records, on: [.back]) == .goOn)
        var grouped = dated
        grouped.front.layers = [Layer(name: "Group", content: .group(GroupContent(layers: dated.front.layers)), placement: Placement(x: 5, y: 5, width: 75, height: 40))]
        check("a code in a group is found too", grouped.hasSignedCodes && grouped.leavesOutACode && grouped.withOnlySignedCodes.front.allLayers.count == 2)
        var alone = dated
        alone.data.records = []
        let design = await ask(alone, [], press: "Export Anyway")
        check("the design alone is asked about, in an export's words", design.answer == .goOn && design.words.contains("A signed code on this badge can’t be made"), design.words)
        check("printing's words stay printing's", BadgeWindowController.unsignedQuestion(alone.unsignedCodes()).buttons.map(\.title) == ["Cancel", "Print Anyway"]
              && ProblemsSheet.heading(2, of: 3).contains("won’t print right"))
        check("the print panel says so too", BadgePrintAccessory.note(for: [], on: [.front], in: ProblemCheck(run: run(alone))).contains("signed code on it can’t be made")
              && !BadgePrintAccessory.note(for: [], on: [.front], in: ProblemCheck(run: run(badge(people: 0)))).contains("signed code on it can’t be made"))

        // What needs the keys waits for them.
        var done = 0
        bench.window.whenKeysAreReady { done += 1 }
        check("with the keys at hand nothing waits", done == 1)
        // As when the badge has just been opened from the Finder to be exported.
        let secret = SigningKeyring.shared.privateKey(key.id)
        keys.forget()
        check("the key is gone from the keyring until it's read", SigningKeyring.shared.keys.isEmpty && secret != nil)
        bench.window.whenKeysAreReady { done += SigningKeyring.shared.privateKey(key.id) == secret ? 10 : 100 }
        check("without them it waits", done == 1)
        check("and goes on once they're read", await wait(until: { done > 1 }) && done == 11, "\(done)")
        keys.forget()
        store.refuse(.locked)
        bench.window.whenKeysAreReady { done += 100 }
        check("a refusal is asked about", await answer("Cancel", on: window))
        check("and canceling stops there", done == 11)
        bench.window.whenKeysAreReady { done += 100 }
        check("going on without them is a choice", await answered("Go On Without Them", on: window) { done == 111 }, "\(done)")
        // Printing then asks about each code it leaves out, before any panel.
        bench.window.printBadges()
        check("printing says the keys can't be read", await answer("Go On Without Them", on: window))
        check("and then that codes are left out", await wait(until: { window?.attachedSheet.map { PrintBench.words(in: $0).contains("2 of these 2 badges have something missing") } == true }),
              PrintBench.words(in: window?.attachedSheet))
        _ = await press("Cancel", in: window?.attachedSheet)
        await FieldsCheck.wait { window?.attachedSheet == nil }
        store.refuse(nil)
        await keys.tryAgain()
        bench.end()

        // The design alone, before a print panel would open.
        let plain = FieldsCheck.Bench(alone)
        plain.window.printBadges()
        check("printing the design alone asks about a code it would leave empty", await wait(until: { plain.window.window?.attachedSheet.map { PrintBench.words(in: $0).contains("the design by itself has none") } == true }),
              PrintBench.words(in: plain.window.window?.attachedSheet))
        check("and canceled, prints nothing", await answer("Cancel", on: plain.window.window))
        plain.end()
        try? await keys.delete(key.id)
    }

    // MARK: Letting go

    private static func checkClosing() async {
        weak var controller: SigningKeysWindowController?
        weak var model: SigningKeysModel?
        SigningKeysWindowController.show()
        controller = SigningKeysWindowController.shared
        model = controller?.model
        check("there's one window, however often it's asked for", SigningKeysWindowController.show() === controller)
        await FieldsCheck.wait { SigningKeys.shared.isReady }
        try? await Task.sleep(for: .milliseconds(300))
        controller?.window?.close()
        await FieldsCheck.endEvent()
        check("closed, the window is let go", await wait(until: { controller == nil && model == nil }) && SigningKeysWindowController.shared == nil, "\(String(describing: controller)) \(String(describing: model))")

        // With a question up.
        SigningKeysWindowController.show()
        controller = SigningKeysWindowController.shared
        controller?.perform(.make, on: nil)
        _ = await sheet(on: controller?.window, saying: "New Signing Key")
        controller?.window?.close()
        await FieldsCheck.endEvent()
        check("and with a sheet up, too", await wait(until: { controller == nil }), "\(String(describing: controller))")
    }

    private static func checkUntouched() async {
        check("the real Keychain was never asked for anything", KeychainCalls.stoppedCount == 0, "\(KeychainCalls.stoppedCount) times")
        // And couldn't have been.
        let refused = await caught { _ = try KeychainKeyStore().keys() } as? KeyStoreError
        check("and in a launch like this one it can't be", refused == .other(errSecNotAvailable) && KeychainCalls.stoppedCount == 1)
    }
}
#endif
