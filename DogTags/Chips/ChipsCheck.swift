#if DEBUG
import AppKit
import DogTagsKit
import Security

/// `-DTChipsCheck YES` checks smart cards from end to end, with readers and cards that aren't there: how a card is opened and let go of, card
/// keys (in memory, and in a Keychain that's only a list), the Smart Card sheet, and Encode Smart Cards with a whole batch and everything that
/// can go wrong in one. It prints a line for anything wrong, then `DTChipsCheck: n of m checks, passed`, and exits 1 if any failed.
/// `-DTChipsOnly readers,batch` runs only some.
///
/// `-DTChipsSnapshots all` pictures every state instead, light and dark, each PNG as base64 after `DTChipsSnapshotsData name.png: `.
///
/// The Mac's own readers are asked for nothing but whether DogTags may use them, and the Keychain for nothing at all.
enum ChipsCheck {
    typealias Support = SecurityCheckSupport
    private static let counter = Support.Counter("DTChipsCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard, checks = defaults.bool(forKey: "DTChipsCheck"), pictures = defaults.string(forKey: "DTChipsSnapshots")
        guard checks || pictures != nil else { return }
        // Asked for some other way than by a flag, it would be using the Keychain and the Mac's readers.
        guard KeyStores.isDebugLaunch else { return print("DTChipsCheck: only with a flag") }
        _ = remembered
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks {
                    await counter.run([("readers", checkReaders), ("opening", checkOpening), ("keys", checkKeys), ("keychain", checkKeychain), ("words", checkWords), ("recipe", checkRecipe),
                                       ("sheet", checkSheet), ("sectors", checkSectors), ("step", checkStep), ("batch", checkBatch), ("mistakes", checkMistakes), ("same", checkSameCard), ("care", checkCare),
                                       ("filekeys", checkFileKeys), ("files", checkFiles), ("filesheet", checkFileSheet), ("filebatch", checkFileBatch), ("refused", checkRefusedCards), ("unnumbered", checkUnnumberedCards), ("bywords", checkCardsByWords),
                                       ("unplugged", checkUnplugged), ("missing", checkMissingKeys), ("nobody", checkNobody), ("stopping", checkStopping), ("many", checkMany), ("untouched", checkUntouched)],
                                      only: defaults.string(forKey: "DTChipsOnly"))
                }
                if let pictures { await ChipsSnapshots.take(pictures) }
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    /// The reader somebody chose for themselves, before any of this.
    private static let remembered = UserDefaults.standard.string(forKey: "SmartCardReader")

    private static func checkUntouched() async {
        check("the reader that's remembered is as it was", UserDefaults.standard.string(forKey: "SmartCardReader") == remembered)
        check("the real Keychain was never asked for anything", KeychainCalls.stoppedCount == 0, "\(KeychainCalls.stoppedCount) times")
        check("and no reader's left in the way", ChipReaders.standIn == nil && ChipReaders.shared.readers.isEmpty)
    }

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }
    static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool { await FieldsCheck.wait(seconds, until: condition) }

    static func caught(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    /// Whether everything's so, one after another. (`&&` can't wait.)
    static func all(_ answers: Bool...) -> Bool { !answers.contains(false) }

    /// Whether some text gives bytes away, in any of the ways they're written.
    static func tells(_ text: String, _ secret: Data) -> Bool {
        let hex = secret.map { String(format: "%02x", $0) }.joined(), text = text.replacingOccurrences(of: "\\/", with: "/")
        return text.contains(secret.base64EncodedString()) || text.lowercased().contains(hex) || text.contains("\(Array(secret))")
    }

    // MARK: Readers

    private static func checkReaders() async {
        check("this is DogTags as it's signed, in its sandbox", ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)
        check("macOS lets it use card readers", MacCardSlots.isAllowed)
        let shared = ChipReaders.shared
        shared.watch()
        try? await Task.sleep(for: .milliseconds(200))
        check("a launch with a -DT flag never sees the Mac's own readers", shared.readers.isEmpty && ChipReaders.standIn == nil)
        shared.stop()

        let slots = CheckSlots(), readers = ChipReaders(slots: slots, patience: .milliseconds(150))
        check("nothing's looked at until somebody watches", slots.starts == 0 && readers.readers.isEmpty)
        readers.watch()
        check("it's looking at first", readers.isLooking && slots.starts == 1)
        readers.watch()
        check("and looks once, however many watch", slots.starts == 1)
        slots.show([CardSlot(name: "Desk", state: .empty, arrivals: 0), CardSlot(name: "Door", state: .asking, arrivals: 0)])
        check("a reader that's plugged in shows by itself", await wait(until: { readers.readers.map(\.name) == ["Desk", "Door"] }) && !readers.isLooking && !readers.readers.contains { $0.hasCard || $0.isUnreadable })
        slots.show([CardSlot(name: "Desk", state: .card, arrivals: 1), CardSlot(name: "Door", state: .unreadable, arrivals: 0)])
        check("so does a card, and one that says nothing", await wait(until: { readers.reader(named: "Desk")?.hasCard == true && readers.reader(named: "Door")?.isUnreadable == true }) && readers.arrivals["Desk"] == 1)
        slots.show([CardSlot(name: "Desk", state: .card, arrivals: 2)])
        check("a card changed for another is another", await wait(until: { readers.arrivals["Desk"] == 2 && readers.readers.count == 1 }))
        slots.show([])
        check("and one that's unplugged goes", await wait(until: { readers.readers.isEmpty }))
        slots.show([CardSlot(name: "Desk", state: .card, arrivals: 1)])
        check("a card on one that's plugged in again is another", await wait(until: { readers.readers.count == 1 }) && readers.arrivals["Desk"] == 3, "\(readers.arrivals)")
        slots.show([])
        readers.stop()
        check("it goes on while anybody's watching", slots.stops == 0)
        slots.show([CardSlot(name: "Desk", state: .empty, arrivals: 0)])
        readers.stop()
        try? await Task.sleep(for: .milliseconds(50))
        check("and then stops, whatever was still to be said", slots.stops == 1 && readers.readers.isEmpty && readers.arrivals.isEmpty && !readers.isLooking)
        readers.stop()
        check("stopping once more is nothing", slots.stops == 1)
        readers.watch()
        check("it can begin again", await wait(until: { readers.readers.count == 1 }) && slots.starts == 2)
        readers.stop()
        let none = ChipReaders(slots: CheckSlots())
        none.watch()
        check("with no reader, it says so after a moment", await wait(until: { !none.isLooking }) && none.readers.isEmpty)
        none.stop()
    }

    private static func checkOpening() async {
        typealias Card = CheckSlots.Card
        let slots = CheckSlots(), readers = ChipReaders(slots: slots, patience: .milliseconds(150)), desk = ChipReaders.Reader(name: "Desk"), hello = Data([0xFF, 0xCA, 0, 0, 0])
        /// Opens a card on the desk and sends it something, twice.
        func open(_ card: Card?, state: CardSlot.State = .card, _ body: @escaping (any ChipChannel) async throws -> Void) async -> (any Error)? {
            slots.show([CardSlot(name: "Desk", state: state, arrivals: 1)], card: card)
            return await caught { try await readers.withCard(on: desk, within: .milliseconds(150), body) }
        }
        let good = Card()
        var answer = Data(), kept: (any ChipChannel)?
        let nothing = await open(good) { channel in
            answer = try await channel.send(hello)
            kept = channel
        }
        check("a card's opened, asked, and let go of", nothing == nil && answer == Data([0x90, 0x00]) && good.log == ["begin", "command", "end"], "\(good.log)")
        let after = await caught { _ = try await kept?.send(hello) } as? ChipError
        check("nothing's sent to it after that", after == .cardGone && good.log.count == 3)
        let failing = Card()
        check("it's let go of when something goes wrong", await open(failing) { _ in throw ChipError.isLocked } as? ChipError == .isLocked && failing.log == ["begin", "end"], "\(failing.log)")
        let taken = Card(.taken)
        check("one that another app has isn't waited for forever", await open(taken) { _ in } as? ChipReaderError == .inUse && taken.log == [])
        let slow = Card(.slowToOpen)
        check("one that opens too late", await open(slow) { _ in } as? ChipReaderError == .inUse)
        check("is let go of all the same", await wait(until: { slow.log == ["begin", "end"] }), "\(slow.log)")
        let silent = Card(.silent)
        var second: ChipError?
        let silence = await open(silent) { channel in
            do { _ = try await channel.send(hello) } catch {
                second = await caught { _ = try await channel.send(hello) } as? ChipError
                throw error
            }
        }
        check("one that never answers counts as gone", silence as? ChipError == .cardGone && second == .cardGone && silent.log == ["begin", "command", "end"], "\(silent.log)")
        check("an answer that isn't one does too", await open(Card(.short)) { _ = try await $0.send(hello) } as? ChipError == .cardGone)
        check("whatever macOS calls it", await open(Card(.broken)) { _ = try await $0.send(hello) } as? ChipError == .cardGone)
        check("no card on the reader is no card", await open(nil, state: .empty) { _ in } as? ChipError == .cardGone)
        check("nor is one that goes as it's opened", await open(nil) { _ in } as? ChipError == .cardGone)
        slots.show([])
        check("and no reader is no reader", await caught { try await readers.withCard(on: desk, within: .milliseconds(50)) { _ in } } as? ChipReaderError == .noReader)
        let late = Card()
        slots.show([CardSlot(name: "Desk", state: .empty, arrivals: 0)])
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            slots.show([CardSlot(name: "Desk", state: .card, arrivals: 1)], card: late)
        }
        check("one that comes while it's waited for is used", await caught { try await readers.withCard(on: desk, within: .seconds(20)) { _ in } } == nil && late.log == ["begin", "end"])
        let left = Card(.silent)
        slots.show([CardSlot(name: "Desk", state: .card, arrivals: 1)], card: left)
        let patient = ChipReaders(slots: slots), work = Task { try await patient.withCard(on: desk, within: .seconds(1)) { _ = try await $0.send(hello) } }
        _ = await wait { left.log.contains("command") }
        work.cancel()
        let canceled = await caught { _ = try await work.value }
        check("a sheet that closes lets go at once", canceled is CancellationError && left.log == ["begin", "command", "end"], "\(left.log)")
        check("nobody's left watching", slots.starts == slots.stops, "\(slots.starts) \(slots.stops)")
    }

    // MARK: Keys

    static let secret = SectorSecret(digits: "A0B1C2D3E4F5")!

    private static func checkKeys() async {
        check("a key can be typed as it's written down", [" a0b1c2d3e4f5 ", "A0 B1 C2 D3 E4 F5", "a0:b1:c2:d3:e4:f5", "A0-B1-C2-D3-E4-F5", "A0B1 C2D3 E4F5"].allSatisfy { SectorSecret(digits: $0) == secret })
        check("and nothing else is one", ["", "A0B1C2D3E4", "A0B1C2D3E4F5A6", "A0B1C2D3E4FG", "+1-2+3+4+5+6+7", "+A+B+C+D+E+F", "٠١٢٣٤٥٦٧٨٩٠١", "Ａ0B1C2D3E4F5"].allSatisfy { SectorSecret(digits: $0) == nil })
        let id = UUID(), open = OpenSectorKeys([id: secret])
        var dumped = ""
        dump(secret, to: &dumped)
        dump(open, to: &dumped)
        dumped += "\(secret) \(String(reflecting: secret)) \(open) \(String(reflecting: open)) \(CheckKeys.debug(open))"
        check("nothing that prints a key shows it", !tells(dumped, secret.bytes) && open.bytes(id) == secret.bytes && open.bytes(UUID()) == nil, dumped)
        check("the app's own are in memory in a launch like this", SectorKeys.shared.store is MemorySectorKeyStore && SectorKeys.shared.isTemporary && SectorKeys.shared.phase == .notAsked)

        let store = MemorySectorKeyStore(), keys = SectorKeys(store: store)
        let plain = ChipRecipe(messages: [ChipMessage(words: "https://example.com")], sectors: [ChipSector(words: "x"), ChipSector(words: "", key: .kept(UUID(), name: "Unused"))])
        check("a badge without keys never has them read", await caught { _ = try await keys.open(for: plain) } == nil && store.readCount == 0 && keys.missing(for: plain) == nil)
        let door = try? await keys.add(secret, named: "  Front\nDoor "), gate = try? await keys.add(.factory, named: "Back Gate")
        guard let door, let gate else { return check("keys can be added", false) }
        check("keys are listed by name", keys.keys == [gate, door] && door.name == "Front Door" && keys.phase == .ready, "\(keys.keys.map(\.name))")
        check("a name is one key's", keys.isTaken("front door") && !keys.isTaken("front door", besides: door.id) && !keys.isTaken("Side Door") && !keys.isTaken("  "))
        let gone = UUID()
        let recipe = ChipRecipe(sectors: [ChipSector(words: "a", key: .kept(door.id, name: "Old Name")), ChipSector(sector: 2, words: "b", key: .kept(gone, name: "Garage"))])
        check("one that isn't here is named", keys.missing(for: recipe) == "Garage", keys.missing(for: recipe) ?? "nil")
        check("and nothing's opened without it", await caught { _ = try await keys.open(for: recipe) } as? ChipError == .missingKey("Garage"))
        _ = try? await keys.add(.factory, named: "Garage", id: gone)
        let opened = try? await keys.open(for: recipe)
        check("added again, it keeps its place in the badge", opened?.bytes(gone) == SectorSecret.factory.bytes && opened?.bytes(door.id) == secret.bytes && keys.missing(for: recipe) == nil)
        try? await keys.delete(door.id)
        check("a key that's deleted is gone", keys.key(door.id) == nil && (try? store.secret(door.id)) == .some(nil) && keys.missing(for: recipe) == "Old Name")
        for error in [KeyStoreError.locked, .denied, .damaged, .other(-25291)] {
            store.refuse(error)
            let problem = await caught { _ = try await keys.open(for: recipe) } as? SectorKeyProblem, words = problem?.localizedDescription ?? ""
            check("\(error) is said in words", problem?.error == error && words.count > 40 && !words.contains("KeyStoreError") && !words.contains("signing"), words)
        }
        let fresh = SectorKeys(store: store)
        check("a Keychain that says no can be asked again", await fresh.load() == false && fresh.phase == .refused(SectorKeyProblem(KeyStoreError.other(-25291))))
        store.refuse(nil)
        check("and then says yes", await fresh.load() && fresh.keys.count == 2)

        let model = NewSectorKeyModel(keys: fresh)
        check("a new key takes a name and 12 digits", !model.canAdd)
        model.name = "Lift"
        for (typed, words) in [("A0B1C2D3E4", "10 of 12"), ("A0B1C2D3E4F5A6", "14 digits"), ("A0B1C2D3E4FX", "letters A to F"), ("ffffffffffff", "everybody knows")] {
            model.digits = typed
            check("“\(words)” is said about one like it", model.note.words.contains(words) && model.canAdd == (typed.count == 12 && !typed.contains("X")), model.note.words)
            check("without repeating it", typed.count == 12 && !typed.contains("X") || !model.note.words.lowercased().contains(typed.lowercased()))
        }
        model.name = "garage"
        check("a name that's taken is said", !model.canAdd && model.note.words.contains("called that already"))
        model.digits = String(repeating: "A", count: 10_000)
        check("a book pasted in is cut short", model.digits.count == 40)
        model.forget()
        check("and it's all gone when the sheet is", model.digits.isEmpty)
    }

    private static func checkKeychain() async {
        let invented = Support.InventedKeychain(), store = KeychainSectorKeyStore(service: "invented", calls: invented.calls), key = SectorKey(id: UUID(), name: "Front “Door”")
        check("an empty Keychain has no keys", (try? store.keys()) == [] && (try? store.secret(key.id)) == .some(nil))
        check("a key is kept, and read back", await caught { try store.keep(key, secret) } == nil && (try? store.keys()) == [key] && (try? store.secret(key.id)) == .some(secret))
        let item = invented.stored.first ?? [:]
        check("as a generic password under its own number", item[kSecClass as String] as? String == kSecClassGenericPassword as String && item[kSecAttrAccount as String] as? String == key.id.uuidString
              && item[kSecAttrService as String] as? String == "invented")
        check("whose service is DogTags' and not the signing keys'", KeychainSectorKeyStore.usualService.hasPrefix("com.pugglesoft.DogTags") && KeychainSectorKeyStore.usualService != KeychainKeyStore.usualService)
        check("nothing anybody can see of it has the key", !tells(item.filter { $0.key != kSecValueData as String }.map { "\($0.value)" }.joined(), secret.bytes))
        check("and it's never synced", invented.queries.allSatisfy { $0[kSecAttrSynchronizable as String] == nil })
        invented.forgetQueries()
        _ = try? store.keys()
        check("a list of them reads no key", invented.queries.allSatisfy { $0[kSecReturnData as String] == nil } && !invented.queries.isEmpty)
        check("keeping it again takes its place", await caught { try store.keep(SectorKey(id: key.id, name: "Side Door"), .factory) } == nil && (try? store.keys())?.map(\.name) == ["Side Door"]
              && (try? store.secret(key.id)) == .some(.factory))
        invented.put([kSecClass as String: kSecClassGenericPassword as String, kSecAttrService as String: "invented", kSecAttrAccount as String: "not a number", kSecValueData as String: Data([1])])
        let short = UUID()
        invented.put([kSecClass as String: kSecClassGenericPassword as String, kSecAttrService as String: "invented", kSecAttrAccount as String: short.uuidString, kSecValueData as String: Data([1])])
        let damage = await caught { _ = try store.secret(short) } as? KeyStoreError
        check("anything else there is passed over, and a damaged one said", (try? store.keys())?.count == 2 && damage == .damaged)
        check("removing one leaves the rest", await caught { try store.remove(key.id) } == nil && (try? store.keys())?.map(\.id) == [short])
        check("and one that's gone already is no error", await caught { try store.remove(key.id) } == nil)
        for (status, error) in [(errSecInteractionNotAllowed, KeyStoreError.locked), (errSecUserCanceled, .denied), (errSecNotAvailable, .other(errSecNotAvailable))] {
            invented.refuse(status)
            let found = await caught { _ = try store.keys() } as? KeyStoreError, keeping = await caught { try store.keep(key, secret) } as? KeyStoreError
            check("a Keychain that answers \(status) is \(error)", found == error && keeping == error)
        }
    }

    // MARK: Words

    private static func checkWords() async {
        check("each way to write a number has its example", ChipNumberFormat.allCases.map(\.example) == ["04A2B3C4D5E680", "80E6D5C4B3A204", "1304792892040832", "36282602821493252"], "\(ChipNumberFormat.allCases.map(\.example))")
        check("and a name of its own", Set(ChipNumberFormat.allCases.map(\.title)).count == ChipNumberFormat.allCases.count)
        check("which cards have room is said", ChipWords.fits(20).contains("all have room") && ChipWords.fits(100) == "NTAG 213, NTAG 215, and NTAG 216 cards have room for that. MIFARE Ultralight cards don’t."
              && ChipWords.fits(2_000).contains("No card has room"), ChipWords.fits(100))
        check("sectors have the room they have", ChipRoom.bytes(from: 0, in: 1) == 48 && ChipRoom.bytes(from: 1, in: 0) == 32 && ChipRoom.bytes(from: 0, in: 0) == 0 && ChipRoom.bytes(from: 3, in: 1) == 0
              && ChipRoom.bytes(from: 0, in: 39) == 240 && ChipRoom.sectors == 0...39 && ChipRoom.firstLargeSector == 16)
        // The engine says the same of every place there is.
        check("as the engine has it", ChipRoom.sectors.allSatisfy { sector in
            (0..<16).allSatisfy { block in
                let room = ChipRoom.bytes(from: block, in: sector)
                func fits(_ count: Int) -> Bool { ChipRecipe(sectors: [ChipSector(sector: sector, block: block, words: String(repeating: "x", count: count))]).problems.isEmpty }
                return room == 0 ? !fits(1) : fits(room) && !fits(room + 1)
            }
        })
        check("a reader's name can't be more than a line", ChipWords.name(ofReader: "") == "Card Reader" && ChipWords.name(ofReader: "ACR\n\u{202E}122\u{0}") .unicodeScalars.allSatisfy { !$0.properties.isBidiControl && $0.value >= 32 }
              && ChipWords.name(ofReader: String(repeating: "x", count: 100_000)).count == 60)

        let errors: [any Error] = [ChipError.cardGone, ChipError.wrongKind(.classic1K), ChipError.wrongKind(.other(nil)), ChipError.tooLong(count: 200, most: 137), ChipError.badLink("It’s empty."), ChipError.sectorsOverlap(2), ChipError.messagesAndSectors,
                                   ChipError.sectorTooLong(sector: 2, count: 60, most: 48), ChipError.badSector(20), ChipError.wrongKey(sector: 3), ChipError.missingKey("Front Door"), ChipError.isLocked, ChipError.notKept,
                                   ChipError.refused(0x6300), ChipError.filesAndOthers, ChipError.badFile(application: 0, file: 40), ChipError.filesOverlap(application: 1, file: 0), ChipError.needsKey(application: 1),
                                   ChipError.keysDiffer(application: 1), ChipError.tooManyKeys(application: 1), ChipError.needsDESFire(.ntag213), ChipError.wrongFileKey(application: 1, .write), ChipError.otherApplication(1),
                                   ChipError.otherFile(application: 1, file: 0), ChipError.noRoom(needed: 64, left: 32), ChipError.isFull, ChipError.isClosed, ChipError.needsNumber, ChipError.isWaiting,
                                   ChipEncodingError.mayHaveRefused(.wrongFileKey(application: 1, .write)), ChipReaderError.inUse, ChipReaderError.noReader, ChipEncodingError.noNumber, ChipEncodingError.words(.badLink("It’s empty.")), SectorKeyProblem(KeyStoreError.locked),
                                   CardIsTaken(name: "Bo Chen", isJustDone: true), CardIsTaken(name: "Bo Chen", isJustDone: false), CardIsTaken(name: nil, isJustDone: true), CardIsTaken(name: "Bo Chen", isJustDone: true, isByWords: true), CocoaError(.fileNoSuchFile)]
        var said = Set<String>()
        for error in errors {
            let problem = EncodeWords.problem(error, for: "Ana Silva"), nobody = EncodeWords.problem(error, for: nil)
            let words = "\(problem.title) \(problem.detail)", all = "\(words) \(nobody.title) \(nobody.detail)"
            check("it says what went wrong, and what to do", problem.title.hasSuffix(".") && problem.detail.hasSuffix(".") && problem.detail.count > 10 && !all.contains("Error") && !all.contains("nil") && !all.contains("  "), words)
            check("and nobody's named on a card that's nobody's", !"\(nobody.title) \(nobody.detail)".contains("Ana"), nobody.detail)
            said.insert(words)
        }
        check("each in its own words", said.count >= errors.count - 2, "\(said.count) of \(errors.count)")
    }

    // MARK: A badge to work on

    static let people = [["Ana Silva", "E-001"], ["Bo Chen", "E-002"], ["Cleo Marsh", "E-003"], ["Dev Rao", "E-004"]]

    /// A badge whose cards each hold a link of their person's own, and whose chips' numbers are kept.
    static func design(_ people: [[String]] = people, _ change: (inout ChipRecipe, BadgeData) -> Void = { _, _ in }) -> BadgeDesign {
        var design = BadgeDesign.blank()
        let name = DataField(name: "Full Name"), id = DataField(name: "ID Number"), number = DataField(name: "Card Number")
        design.data = BadgeData(fields: [name, id, number], records: people.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip([name.id, id.id, number.id], $0))) })
        design.front.background = .solid(RGBAColor(hex: "#1F6F78") ?? .white)
        design.front.layers = [Layer(name: "Name", content: .text(TextContent(string: "{Full Name}", font: .bold.withSize(16), color: .white)), placement: Placement(x: 6, y: 8, width: 72, height: 10)),
                               Layer(name: "Number", content: .text(TextContent(string: "{ID Number}", font: .bold.withSize(11), color: .white)), placement: Placement(x: 6, y: 20, width: 72, height: 7))]
        var recipe = ChipRecipe(numberField: number.id, messages: [ChipMessage(words: "https://example.com/badge/{ID Number}"), ChipMessage(kind: .text, words: "{Full Name}")])
        change(&recipe, design.data)
        design.chip = recipe
        return design
    }

    static func number(_ bench: FieldsCheck.Bench, _ person: Int) -> String { bench.controller.data.records[person][bench.field("Card Number")!.id] }
}

/// What a card keys' list shows a debugger that asks for its parts.
private enum CheckKeys {
    static func debug(_ keys: OpenSectorKeys) -> String { Mirror(reflecting: keys).children.map { "\($0.value)" }.joined() }
}
#endif
