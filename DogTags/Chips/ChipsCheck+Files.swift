#if DEBUG
import AppKit
import DogTagsKit
import Security

// Files on MIFARE DESFire cards: their keys, how they're set up, and writing them, with cards that remember every wrong key they were given.

extension ChipsCheck {
    /// Keys of an invented organization's.
    static let ownKey = SectorSecret(digits: "00112233445566778899AABBCCDDEEFF", for: .file)!, writeKey = SectorSecret(digits: "0F1E2D3C4B5A69788796A5B4C3D2E1F0", for: .file)!
    static let readKey = SectorSecret(digits: "A1B2C3D4E5F60718293A4B5C6D7E8F90", for: .file)!, wrongKey = SectorSecret(digits: "5555AAAA5555AAAA5555AAAA5555AAAA", for: .file)!
    static let doors = 0xF51800

    /// The three keys, as a Mac has them, and a badge whose cards have everybody's ID in a file.
    static func fileBench(_ keys: SectorKeys, hasOwnKeys: Bool = false, _ change: (inout ChipRecipe, [SectorKey]) -> Void = { _, _ in }) async -> BadgeDesign {
        var added: [SectorKey] = []
        for (secret, name) in [(ownKey, "Doors: Own"), (writeKey, "Doors: Write"), (readKey, "Doors: Read")] {
            if let known = keys.keys.first(where: { $0.name == name }) { added.append(known) } else if let key = try? await keys.add(secret, named: name) { added.append(key) }
        }
        let kept = added.map { ChipSector.Key.kept($0.id, name: $0.name) }
        return design { recipe, _ in
            recipe.messages = []
            recipe.files = [ChipFile(application: doors, file: 1, words: "{ID Number}", masterKey: kept[0], writeKey: kept[1], readKey: kept[2], hasOwnKeys: hasOwnKeys)]
            change(&recipe, added)
        }
    }

    private static func card(_ number: String, _ generation: SimulatedDESFire.Generation = .ev2, _ change: (inout SimulatedDESFire) -> Void = { _ in }) -> CheckCard {
        var card = SimulatedDESFire(generation, number: Data(stride(from: 0, to: number.count, by: 2).map { UInt8(number.dropFirst($0).prefix(2), radix: 16)! }))
        change(&card)
        return CheckCard(card)
    }

    /// A card whose application has another key to write with than the badge's.
    private static func strangers(_ number: String, givesRandomNumbers: Bool = false) -> CheckCard {
        let digits = Data(stride(from: 0, to: number.count, by: 2).map { UInt8(number.dropFirst($0).prefix(2), radix: 16)! })
        var card = SimulatedDESFire(.ev3, number: digits, givesRandomNumbers: givesRandomNumbers)
        card.applications[doors] = .init(keys: [.init(ownKey.bytes), .init(wrongKey.bytes), .init(readKey.bytes)], files: [1: .init(read: 2, write: 1, bytes: Data("E-900".utf8) + Data(count: 27))])
        return CheckCard(card)
    }

    // MARK: Keys

    static func checkFileKeys() async {
        let typed = ["00112233445566778899aabbccddeeff", "00 11 22 33 44 55 66 77 88 99 AA BB CC DD EE FF", "0011:2233:4455:6677:8899:AABB:CCDD:EEFF", "00112233-44556677-8899AABB-CCDDEEFF"]
        check("a key for files has 32 digits, typed as it's written down", typed.allSatisfy { SectorSecret(digits: $0, for: .file) == ownKey } && ownKey.kind == .file && secret.kind == .sector)
        check("and one kind is never taken for the other", SectorSecret(digits: "A0B1C2D3E4F5", for: .file) == nil && SectorSecret(digits: typed[0]) == nil && SectorSecret(Data(count: 8)) == nil && SectorSecret(Data(count: 0)) == nil)
        let made = (0..<50).map { _ in SectorSecret.random() }
        check("a new one is a file's, and never the same", Set(made.map(\.bytes)).count == 50 && made.allSatisfy { $0.kind == .file && !$0.isFactory })
        check("and reads back as it's shown", made.allSatisfy { SectorSecret(digits: $0.writtenOut, for: .file) == $0 } && ownKey.writtenOut == "0011 2233 4455 6677 8899 AABB CCDD EEFF", ownKey.writtenOut)

        let store = MemorySectorKeyStore(), keys = SectorKeys(store: store)
        let door = try? await keys.add(secret, named: "Front Door"), design = await fileBench(keys), recipe = design.chip!
        check("keys for both kinds of card are kept side by side", keys.keys.count == 4 && keys.keys(.sector) == [door] && keys.keys(.file).map(\.name) == ["Doors: Own", "Doors: Read", "Doors: Write"], "\(keys.keys.map(\.name))")
        check("a name is one key's, whatever it's for", keys.isTaken("front door") && keys.isTaken("DOORS: OWN"))
        let open = try? await keys.open(for: recipe), ids = SectorKeys.kept(in: recipe)
        check("a badge's three keys are opened", ids.map(\.kind) == [.file, .file, .file] && ids.map { open?.bytes($0.id) } == [ownKey.bytes, writeKey.bytes, readKey.bytes] && keys.missing(for: recipe) == nil)
        var dumped = "\(open.map { "\($0) \(String(reflecting: $0))" } ?? "")"
        dump(ownKey, to: &dumped)
        dump(open, to: &dumped)
        check("nothing that prints them shows them", ![ownKey, writeKey, readKey].contains { tells(dumped, $0.bytes) }, dumped)
        check("a fingerprint is the same for the same keys, and tells nothing", open?.fingerprint(of: [ids[0].id]) == OpenSectorKeys([ids[0].id: ownKey]).fingerprint(of: [ids[0].id])
              && open?.fingerprint(of: [ids[0].id]) != open?.fingerprint(of: [ids[1].id]) && open?.fingerprint(of: [ids[0].id]) != ownKey.bytes)

        // A badge that asks for a sector's key where a file's should be.
        var crossed = recipe
        crossed.files[0].writeKey = .kept(door?.id ?? UUID(), name: "Front Door")
        check("a sector's key isn't a file's", keys.missing(for: crossed) == "Front Door" && keys.addable(for: crossed) == nil)
        check("and is never opened as one", await caught { _ = try await keys.open(for: crossed) } as? ChipError == .missingKey("Front Door"))
        try? await keys.delete(ids[2].id)
        check("one that's gone can be added in its place", keys.missing(for: recipe) == "Doors: Read" && keys.addable(for: recipe) == ids[2])
        _ = try? await keys.add(readKey, named: "Doors: Read", id: ids[2].id)
        check("and then it's there", keys.missing(for: recipe) == nil && keys.key(ids[2].id)?.kind == .file)

        // The sheet that asks for one.
        let model = NewSectorKeyModel(keys: keys, kind: .file)
        model.name = "Gym"
        for (typed, words, isGood) in [("00112233", "8 of 32", false), (String(repeating: "A", count: 34), "34 digits, and a key has 32", false), ("00112233445566778899AABBCCDDEEFG", "letters A to F", false),
                                       (String(repeating: "0", count: 32), "everybody knows", false), (ownKey.writtenOut, "looks after your readers", true)] {
            model.digits = typed
            check("“\(words)” is said about one like it", model.note.words.contains(words) && model.canAdd == isGood, model.note.words)
        }
        check("a new one can be made", model.canMake && !NewSectorKeyModel(keys: keys).canMake)
        model.makeKey()
        let first = model.made
        check("which takes the place of what was typed", first != nil && model.digits.isEmpty && model.note.words.contains("Write it down now"), model.note.words)
        check("and isn't kept until somebody says it's written down", all(await model.add() == nil, !model.canAdd))
        model.typeInstead()
        check("one can be typed after all", model.made == nil && !model.canAdd)
        model.makeKey()
        check("and the next one made is another", model.made != nil && model.made != first)
        model.isWrittenDown = true
        let bytes = model.made?.bytes, gym = await model.add()
        check("written down, it's kept", gym?.kind == .file && gym.map { (try? store.secret($0.id))??.bytes == bytes } == true)
        model.forget()
        check("and it's never shown again", model.made == nil && model.digits.isEmpty)
        let known = NewSectorKeyModel(keys: keys, known: SectorKey(id: UUID(), name: "Pool", kind: .file))
        check("one that's on people's cards already can't be made up", known.kind == .file && !known.canMake && { known.makeKey(); return known.made == nil }())

        // The Keychain.
        let invented = Support.InventedKeychain(), chain = KeychainSectorKeyStore(service: "sectors", fileService: "files", calls: invented.calls)
        let sector = SectorKey(id: UUID(), name: "Lift"), file = SectorKey(id: UUID(), name: "Doors", kind: .file)
        check("each kind is kept under a service of its own", all(await caught { try chain.keep(sector, secret) } == nil, await caught { try chain.keep(file, ownKey) } == nil)
              && Set(invented.stored.compactMap { $0[kSecAttrService as String] as? String }) == ["sectors", "files"] && KeychainSectorKeyStore.usualService == "com.pugglesoft.DogTags.sector-keys"
              && KeychainSectorKeyStore.usualFileService != KeychainSectorKeyStore.usualService)
        invented.forgetQueries()
        check("so what each is for is known without reading it", (try? chain.keys()).map(Set.init) == [sector, file] && invented.queries.allSatisfy { $0[kSecReturnData as String] == nil })
        check("both read back", (try? chain.secret(sector.id)) == .some(secret) && (try? chain.secret(file.id)) == .some(ownKey))
        let damaged = UUID()
        invented.put([kSecClass as String: kSecClassGenericPassword as String, kSecAttrService as String: "files", kSecAttrAccount as String: damaged.uuidString, kSecValueData as String: secret.bytes])
        check("a sector's key among the files' is damage", await caught { _ = try chain.secret(damaged) } as? KeyStoreError == .damaged)
        check("one that's removed leaves the other", await caught { try chain.remove(file.id) } == nil && (try? chain.secret(file.id)) == .some(nil) && (try? chain.secret(sector.id)) == .some(secret))
    }

    // MARK: How they're set up

    static func checkFiles() async {
        for (text, hexadecimal, decimal) in [("F51800", 0xF51800, nil), ("0xf5 18 00", 0xF51800, nil), ("F5:18:00", 0xF51800, nil), ("f51800h", 0xF51800, nil), ("16062464", 0x16062464, 16_062_464),
                                             ("16.062.464", 0x16062464, 16_062_464), ("10", 16, 10), ("0", nil, nil), ("-1", 1, 1), ("", nil, nil), ("٣", nil, nil), ("1000000", nil, 1_000_000)] as [(String, Int?, Int?)] {
            let range = ChipFile.applications
            check("“\(text)” is the number it looks like", FileNumbering.hexadecimal.number(from: text, in: range) == hexadecimal.flatMap { range.contains($0) ? $0 : nil }
                  && FileNumbering.decimal.number(from: text, in: range) == decimal, "\(String(describing: FileNumbering.hexadecimal.number(from: text, in: range)))")
        }
        check("and is shown as door systems do", FileNumbering.hexadecimal.text(for: 0xF51800, digits: 6) == "F51800" && FileNumbering.hexadecimal.text(for: 1, digits: 6) == "000001" && FileNumbering.decimal.text(for: 0xF51800, digits: 6) == "16062464")

        let keys = SectorKeys(store: MemorySectorKeyStore()), design = await fileBench(keys)
        var plain = design
        plain.chip?.files = []
        let model = SmartCardSheetModel(design: plain, shown: nil, keys: keys)
        check("files are tucked away until there are some", !model.showsFiles && SmartCardSheetModel(design: design, shown: nil, keys: keys).showsFiles)
        model.addFile()
        let first = model.files[0].id
        check("a new one has no keys chosen, not even for reading", model.files[0].masterKey == .factory && model.files[0].writeKey == .factory && model.files[0].readKey == .factory && model.name(ofFileKey: model.files[0].readKey) == "Choose a Key")
        model.changeFile(first) { $0.words = "{ID Number}" }
        check("which it has to have", model.problems(ofFile: model.files[0]) == [ChipError.needsKey(application: 1).localizedDescription] && model.doorWords(for: model.files[0]) == nil, "\(model.problems(ofFile: model.files[0]))")
        // Saved like that, it doesn't come back as one anybody may read.
        var unfinished = plain
        model.apply(to: &unfinished)
        let reopened = (try? JSONEncoder().encode(unfinished)).flatMap { try? JSONDecoder().decode(BadgeDesign.self, from: $0) }
        check("saved without one, it still says so", reopened?.chip?.files.first?.readKey == .some(.factory) && reopened?.chip == unfinished.chip)

        let kept = design.chip!.files[0]
        model.changeFile(first) { ($0.application, $0.file, $0.masterKey, $0.writeKey, $0.readKey) = (doors, 1, kept.masterKey, kept.writeKey, kept.readKey) }
        check("with them it's fine", model.problems(ofFile: model.files[0]) == [] && model.example(ofFile: first) == "E-001")
        check("and the doors are told the keys' numbers", model.doorWords(for: model.files[0]) == "For your doors: AES keys. Key 0 changes the application, key 1 writes this file, and key 2 reads it, encrypted.", model.doorWords(for: model.files[0]) ?? "nil")
        check("the number is given the other way too", model.otherNumbers(of: model.files[0]) == "In decimal, that’s application 16062464 and file 1.", model.otherNumbers(of: model.files[0]) ?? "nil")
        model.numbering = .decimal
        check("whichever that is", model.otherNumbers(of: model.files[0]) == "In hexadecimal, that’s application F51800 and file 01.", model.otherNumbers(of: model.files[0]) ?? "nil")
        model.addFile()
        let second = model.files[1].id
        check("the next goes beside it, with the same keys", model.files[1].application == doors && model.files[1].file == 2 && model.files[1].masterKey == kept.masterKey && model.files[1].readKey == kept.readKey)
        model.changeFile(second) { ($0.words, $0.readKey) = ("{Full Name}", nil) }
        check("one anybody may read says so", model.doorWords(for: model.files[1])?.hasSuffix("any reader can read it with no key at all.") == true && model.name(ofFileKey: nil) == "Anybody")
        model.changeFile(first) { $0.words = "" }
        check("the numbers are the ones the badge will have, without what's still empty", model.doorWords(for: model.files[1])?.contains("key 1 writes this file") == true
              && model.result.map { $0.files.count == 1 && $0.applications[0].number(of: kept.writeKey) == 1 } == true)
        model.changeFile(first) { $0.words = "{ID Number}" }
        model.changeFile(second) { $0.hasOwnKeys = true }
        check("what's chosen for a whole application is for all its files", model.files.allSatisfy(\.hasOwnKeys) && model.files.allSatisfy { model.problems(ofFile: $0).isEmpty })
        model.changeFile(second) { $0.application = 7; $0.hasOwnKeys = false }
        check("and not for another's", model.files[0].hasOwnKeys && !model.files[1].hasOwnKeys && model.problems(ofFile: model.files[1]).isEmpty)
        model.changeFile(second) { $0.application = doors }
        check("two that don't agree are noticed", model.files.allSatisfy { model.problems(ofFile: $0) == [ChipError.keysDiffer(application: doors).localizedDescription] })
        model.changeFile(first) { $0.hasOwnKeys = false }
        model.changeFile(second) { $0.file = 1 }
        check("so are two in one file", model.problems(ofFile: model.files[0]) == [ChipError.filesOverlap(application: doors, file: 1).localizedDescription], "\(model.problems(ofFile: model.files[0]))")
        model.changeFile(second) { $0.words = "{Badge}" }
        check("a field that isn't there is named", model.problems(ofFile: model.files[1]).contains("There’s no field called “Badge”."))
        check("no card takes files and messages", !model.mixesFiles && { model.addMessage(.text); model.setWords("Hello", ofMessage: model.messages[0].id); return model.mixesFiles }())
        for _ in 0..<100 { model.addFile() }
        check("there's an end to them, each its own", model.files.count == SmartCardSheetModel.mostFiles && model.files.allSatisfy { ChipFile.files.contains($0.file) })
        model.changeFile(second) { $0.words = "  " }
        check("the badge keeps only those with something in them", model.result?.files.map(\.id) == [first])
        // Other keys than cards can have already.
        let used = SmartCardSheetModel(design: design, shown: nil, keys: keys), sole = used.files[0].id
        check("nothing's said of keys that stay", !used.changesKeys(of: used.files[0]) && !model.changesKeys(of: model.files[0]))
        used.changeFile(sole) { $0.readKey = kept.writeKey }
        check("another key is only for new cards, which is known", used.changesKeys(of: used.files[0]))
        used.changeFile(sole) { $0.readKey = .kept(SectorKeys.kept(in: design.chip!)[2].id, name: "Another Name") }
        check("another name isn't another key", !used.changesKeys(of: used.files[0]))
        used.changeFile(sole) { $0.hasOwnKeys = true }
        check("each card's own keys are others", used.changesKeys(of: used.files[0]))
        let away = SmartCardSheetModel(design: design, shown: nil, keys: SectorKeys(store: MemorySectorKeyStore()))
        await away.keys.load()
        check("a Mac without the keys names all three", away.missingKeys(of: away.files[0]).map(\.name) == ["Doors: Own", "Doors: Write", "Doors: Read"] && away.problems(ofFile: away.files[0]).count == 3, "\(away.problems(ofFile: away.files[0]))")
        let file = String(decoding: (try? JSONEncoder().encode(design)) ?? Data(), as: UTF8.self)
        check("a badge file never has a key itself", file.contains("Doors: Write") && ![ownKey, writeKey, readKey].contains { tells(file, $0.bytes) })
        check("what's done to a card is said", EncodeSteps.steps(for: design.chip!, data: design.data, keys: keys).last?.words == "File 1 of application F51800 is written with the key “Doors: Write”.",
              EncodeSteps.steps(for: design.chip!, data: design.data, keys: keys).last?.words ?? "nil")
    }

    /// Set up in the sheet as somebody would, with a key that's made there.
    static func checkFileSheet() async {
        let keys = SectorKeys.shared, bench = FieldsCheck.Bench(design { recipe, _ in recipe.messages = [] }), window = bench.window.window!
        defer { bench.end() }
        _ = await fileBench(keys)
        bench.window.dtEditChip(nil)
        _ = await wait { ControlDriver.control("Add Link", in: window.attachedSheet?.contentView) != nil }
        guard let sheet = window.attachedSheet else { return check("Smart Card opens", false) }
        let triangles = ControlDriver.elements(in: sheet.contentView).filter { $0.role == "AXDisclosureTriangle" }
        check("files are tucked away beside sectors", triangles.count == 2 && ControlDriver.control("Add File", in: sheet.contentView) == nil, ControlDriver.outline(of: sheet.contentView))
        triangles.last?.press()
        check("Add File adds one", all(await press("Add File", in: sheet), await wait(until: { fields(in: sheet).count == 3 })), ControlDriver.outline(of: sheet.contentView))
        check("it says to keep the keys, and that nobody has tried it", await wait(until: { let words = ControlDriver.words(in: sheet.contentView); return words.contains("DogTags can’t get a lost key back") && words.contains("Nobody has tried DogTags with a real MIFARE DESFire card yet") }),
              ControlDriver.words(in: sheet.contentView))
        check("and what the card's own key and the radio let others do", await wait(until: { let words = ControlDriver.words(in: sheet.contentView); return words.contains("anybody with a card writer can erase them") && words.contains("somewhere private") }),
              ControlDriver.words(in: sheet.contentView))
        // Two are side by side, so they're told apart by which is on the left.
        let left = fields(in: sheet).prefix(2).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        for (field, text) in zip(left, ["F51800", "1"]) { if let index = fields(in: sheet).firstIndex(of: field) { await type(text, in: sheet, field: index) } }
        await type("{ID Number}", in: sheet, field: 2)
        for (title, name) in [("Key that changes the application of file 1", "Doors: Own"), ("Key that writes file 1", "Doors: Write")] {
            var offered: [String]?
            for _ in 0..<10 where offered == nil {
                if let menu = ControlDriver.control("\(title): Choose a Key", in: sheet.contentView) { offered = await ControlDriver.choose([name], from: menu) } else { try? await Task.sleep(for: .milliseconds(100)) }
            }
            check("“\(title)” offers the keys for files, and no key everybody knows", offered?.contains(name) == true && offered?.contains("Factory Key") == false && offered?.contains("Anybody") == false, "\(String(describing: offered)) \(ControlDriver.outline(of: sheet.contentView))")
        }
        if let menu = ControlDriver.control("Key that reads file 1: Choose a Key", in: sheet.contentView) {
            let offered = await ControlDriver.choose(["New Key…"], from: menu)
            check("anybody can be let read it", offered?.contains("Anybody") == true, "\(String(describing: offered))")
        }
        guard await wait(until: { fields(in: sheet.attachedSheet).count == 2 }), let asking = sheet.attachedSheet else { return check("New Key asks for one", false, ControlDriver.outline(of: sheet.contentView)) }
        await type("Doors: New", in: asking, field: 0)
        await press("Make a New Key", in: asking)
        check("a key is made and shown", await wait(until: { ControlDriver.words(in: asking.contentView).contains("DogTags never shows it again.") && fields(in: asking).count == 1 }), ControlDriver.outline(of: asking.contentView))
        /// Nil when there's no such button. The sheet's asked itself: one on another sheet isn't found among the app's windows.
        func canAdd() -> Bool? {
            let button = ControlDriver.control("Add Key", in: asking.contentView)?.object
            return button?.responds(to: #selector(NSAccessibilityProtocol.isAccessibilityEnabled)) == true ? button?.value(forKey: "accessibilityEnabled") as? Bool : nil
        }
        check("and has to be written down first", canAdd() == false)
        await press("I’ve written it down", in: asking)
        check("then it can be added", await wait(until: { canAdd() == true }))
        FieldsCheck.post("\r", 36, in: asking)
        check("and the file has it", await wait(until: { sheet.attachedSheet == nil && ControlDriver.elements(in: sheet.contentView).contains { $0.name == "Key that reads file 1: Doors: New" } }), ControlDriver.outline(of: sheet.contentView))
        check("what the doors need is said", await wait(until: { ControlDriver.words(in: sheet.contentView).contains("key 2 reads it, encrypted.") }), ControlDriver.words(in: sheet.contentView))
        FieldsCheck.post("\r", 36, in: sheet)
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        let file = bench.design.chip?.files.first
        check("Done keeps it, with its keys by name", file?.application == doors && file?.file == 1 && file?.words == "{ID Number}" && [file?.masterKey, file?.writeKey, file?.readKey].map { if case let .kept(_, name)? = $0 { name } else { "" } } == ["Doors: Own", "Doors: Write", "Doors: New"],
              "\(String(describing: file))")
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    // MARK: Writing them

    static func checkFileBatch() async {
        let keys = SectorKeys.shared, design = await fileBench(keys)
        guard let sitting = await Sitting(design) else { return }
        defer { sitting.end() }
        let desk = sitting.desk
        check("it says to begin with one card", await wait(until: { sitting.words.contains("begin with one you can spare") && sitting.words.contains("File 1 of application F51800 is written with the key “Doors: Write”.") }), sitting.words)
        guard await sitting.start() else { return check("a batch begins", false, sitting.state) }
        desk.put(CheckCard(.ntag215, "04000000000001"))
        check("another kind of card is said to be", await sitting.says("Use a MIFARE DESFire card"), sitting.words)
        desk.takeAway()
        desk.put(card("04AA0000000001", .first))
        check("so is one from before AES", await sitting.says("MIFARE DESFire without AES"), sitting.words)
        desk.takeAway()
        desk.put(card("04AA0000000002") { $0.settings = 0x01 })
        check("and one that's closed", await sitting.says("lets nobody add anything to it") && sitting.model.way == nil, sitting.words)
        desk.takeAway()
        let first = card("04AA0000000003")
        check("a new card is written", await sitting.encode(first, for: 0), sitting.state)
        check("a door finds the first person's number in it", await first.words(inFile: 1, of: doors, with: readKey.bytes) == "E-001" && number(sitting.bench, 0) == "04AA0000000003")
        check("and nobody without the key does", await first.words(inFile: 1, of: doors, with: nil) == nil)
        // Taken away in the middle, and put back.
        let second = card("04AA0000000004", .ev1)
        second.leave(after: 24)
        desk.put(second)
        check("one that's taken away too soon is asked for again", await sitting.says("Put it back on the reader"), sitting.state)
        check("though something was made on it", await second.chip.desfire?.applications.isEmpty == false)
        desk.takeAway()
        second.leave(after: nil)
        desk.put(second)
        check("put back, it's finished", all(await sitting.isAt(1, .done), await second.words(inFile: 1, of: doors, with: readKey.bytes) == "E-002", await second.refusedKeys() == 0), sitting.state)
        desk.takeAway()
        check("a card from before gets new words", all(await sitting.isAt(2, .waiting), await { desk.put(first); return await sitting.says("which is done") }()), sitting.state)
        await sitting.pressReturn()
        check("when it's said to be theirs", all(await sitting.isAt(2, .done), await first.words(inFile: 1, of: doors, with: readKey.bytes) == "E-003"), sitting.state)
        check("no key's ever said", ![ownKey, writeKey, readKey].contains { tells(sitting.spoken.joined() + sitting.words, $0.bytes) })
        sitting.model.stop()
        _ = await wait { sitting.model.phase == .finished }

        // Keys of each card's own.
        let ownDesign = await fileBench(keys, hasOwnKeys: true), people = ownDesign.data.records
        guard let encoding = try? await ChipEncoding(ownDesign) else { return check("a badge with each card's own keys can be encoded", false) }
        let own = card("04AA0000000005", .ev3), reader = ChipReaders.Reader(name: "Desk Reader")
        func words() async -> Data? { await own.chip.desfire?.applications[doors]?.files[1]?.bytes.prefix(5) }
        desk.takeAway()
        desk.put(own)
        let trouble = await caught { _ = try await encoding.encode(people[0], on: reader) }
        check("a card can have keys of its own", all(trouble == nil, await own.words(inFile: 1, of: doors, with: readKey.bytes) == nil, await words() == Data("E-001".utf8)), "\(String(describing: trouble))")
        let again = await caught { _ = try await encoding.encode(people[1], on: reader) }
        check("and be written again with them", all(again == nil, await words() == Data("E-002".utf8), await own.refusedKeys() == 0), "\(String(describing: again))")
        // Somebody with nothing to write.
        var sparse = design
        sparse.data.records[0][sparse.data.field(named: "ID Number")!.id] = ""
        let some = ChipPeople(sparse)
        check("a file somebody has nothing for stays as it was, which is known", some.leavesSomething(for: sparse.data.records[0]) && !some.leavesSomething(for: sparse.data.records[1]) && some.recipe.writes)
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    /// A card is never given the same wrong key twice: some close for good.
    static func checkRefusedCards() async {
        let keys = SectorKeys.shared, design = await fileBench(keys)
        guard let sitting = await Sitting(design), await sitting.start() else { return check("a batch begins", false) }
        defer { sitting.end() }
        let desk = sitting.desk, stranger = strangers("04BB0000000001")
        desk.put(stranger)
        check("a card with another key says so, and what can come of it", await sitting.says("isn’t the one this card has") && sitting.words.contains("close for good"), sitting.words)
        check("there's no button to try it again", sitting.model.way == nil)
        check("it was given the key once", await stranger.refusedKeys() == 1)
        for _ in 0..<6 {
            // Lost for a moment and found again, or put down again by hand.
            desk.takeAway()
            try? await Task.sleep(for: .milliseconds(80))
            let before = stranger.commandCount
            desk.put(stranger)
            _ = await wait(until: { stranger.commandCount > before && sitting.model.stage != .working })
        }
        check("and never again, however often it comes back", all(await sitting.says("isn’t the one this card has"), await stranger.refusedKeys() == 1), sitting.state)
        check("what was on it is still there", await stranger.words(inFile: 1, of: doors, with: readKey.bytes) == "E-900")
        desk.takeAway()
        check("the next card is written all the same", await sitting.encode(card("04BB0000000002"), for: 0), sitting.state)
        sitting.model.stop()
        _ = await wait { sitting.model.phase == .finished }

        // Another way to the same card, such as a printer's: it's known there too.
        let reader = ChipReaders.Reader(name: "Desk Reader"), ana = design.data.records[0]
        desk.takeAway()
        desk.put(stranger)
        let again = await caught { _ = try await ChipEncoding(design).encode(ana, on: reader) } as? ChipError
        check("nor by anybody else", all(again == .wrongFileKey(application: doors, .write), await stranger.refusedKeys() == 1), "\(String(describing: again))")
        // The right key under the same name is another key.
        let id = SectorKeys.kept(in: design.chip!)[1].id
        try? await keys.delete(id)
        _ = try? await keys.add(wrongKey, named: "Doors: Write", id: id)
        check("the key it does have opens it", all(await caught { _ = try await ChipEncoding(design).encode(ana, on: reader) } == nil, await stranger.words(inFile: 1, of: doors, with: readKey.bytes) == "E-001"))
        try? await keys.delete(id)
        _ = try? await keys.add(writeKey, named: "Doors: Write", id: id)
        sitting.end()

        // One that doesn't say which card it is.
        var plain = design
        plain.chip?.numberField = nil
        guard let next = await Sitting(plain), await next.start() else { return check("another batch begins", false) }
        defer { next.end() }
        let hidden = strangers("04BB0000000003", givesRandomNumbers: true)
        next.desk.put(hidden)
        check("one that gives other numbers each time says the same", await next.says("isn’t the one this card has"), next.words)
        next.desk.takeAway()
        next.desk.put(hidden)
        check("and is asked about when it's back", all(await next.says("This may be the card whose key was wrong."), await hidden.refusedKeys() == 1), next.words)
        next.desk.takeAway()
        var number = SimulatedDESFire(.ev2, number: Data([4, 0xBB, 0, 0, 0, 0, 4]), givesRandomNumbers: true)
        number.settings = 0x0F
        let other = CheckCard(number)
        next.desk.put(other)
        check("as is another like it", await next.says("This may be the card whose key was wrong.") && next.model.way == .isAnother, next.words)
        await next.pressReturn()
        check("which is written once somebody says that it is one", all(await next.isAt(0, .done), await other.words(inFile: 1, of: doors, with: readKey.bytes) == "E-001"), next.state)
        // Both questions about one card, one after the other.
        next.desk.takeAway()
        _ = await next.isAt(1, .waiting)
        next.desk.put(other)
        _ = await next.says("This may be the card whose key was wrong.")
        await next.pressReturn()
        check("and then asked about again, for what's on it", all(await next.says("what was written for Ana Silva."), await other.words(inFile: 1, of: doors, with: readKey.bytes) == "E-001"), next.state)
        await next.pressReturn()
        check("two answers are enough", all(await next.isAt(1, .done), await other.words(inFile: 1, of: doors, with: readKey.bytes) == "E-002", await other.refusedKeys() == 0), next.state)
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    /// Cards that give another number each time can only be known by what's on them.
    static func checkUnnumberedCards() async {
        let keys = SectorKeys.shared
        var design = await fileBench(keys)
        design.chip?.numberField = nil
        // A key no card like these has refused yet: it would be asked about first.
        if let other = try? await keys.add(wrongKey, named: "Doors: Other") { design.chip?.files[0].writeKey = .kept(other.id, name: other.name) }
        guard let sitting = await Sitting(design), await sitting.start() else { return check("a batch begins", false) }
        defer { sitting.end() }
        func hidden(_ last: UInt8) -> CheckCard { CheckCard(SimulatedDESFire(.ev2, number: Data([4, 0xCD, 0, 0, 0, 0, last]), givesRandomNumbers: true)) }
        func words(_ card: CheckCard) async -> String? { await card.words(inFile: 1, of: doors, with: readKey.bytes) }
        let desk = sitting.desk, first = hidden(1), second = hidden(2)
        check("a card that gives other numbers is written", await sitting.encode(first, for: 0), sitting.state)
        _ = await sitting.isAt(1, .waiting)
        desk.put(first)
        check("put down again for the next person, it's asked about", await sitting.says("This card has what was written for Ana Silva.") && sitting.model.way == .giveCard, sitting.state)
        check("and nothing's written over", all(await words(first) == "E-001", sitting.outcomes[1] == nil))
        desk.takeAway()
        check("another one like it isn't asked about", all(await sitting.encode(second, for: 1), await words(second) == "E-002"), sitting.state)
        _ = await sitting.isAt(2, .waiting)
        desk.put(second)
        check("each is known by whose it is", await sitting.says("what was written for Bo Chen."), sitting.state)
        desk.takeAway()
        desk.put(first)
        check("whichever comes back", await sitting.says("what was written for Ana Silva."), sitting.state)
        await sitting.pressReturn()
        check("it can be used anyway", all(await sitting.isAt(2, .done), await words(first) == "E-003"), sitting.state)
        check("whose it was isn't done any more", sitting.outcomes == [.givenAway(to: "Cleo Marsh"), .done, .done, nil], sitting.state)
        desk.takeAway()
        // The last one over again, on the same card.
        _ = await sitting.isAt(3, .waiting)
        await sitting.pressLeft()
        _ = await sitting.isAt(2, .waiting)
        check("the same person's card can be done over", all(await sitting.encode(first, for: 2), await words(first) == "E-003"), sitting.state)
        // Button and card have to be about the same one.
        _ = await sitting.isAt(3, .waiting)
        desk.put(second)
        _ = await sitting.says("what was written for Bo Chen.")
        desk.takeAway()
        desk.put(first)
        check("what's said of one isn't taken for another", all(await sitting.says("what was written for Cleo Marsh."), await words(second) == "E-002", await words(first) == "E-003"), sitting.state)
        check("nothing on a card is ever read out", !["E-001", "E-002", "E-003"].contains { words in sitting.spoken.contains { $0.contains(words) } })
        sitting.model.stop()
        _ = await wait { sitting.model.phase == .finished }

        // Where it's the same for everybody nothing's lost, so nothing's asked.
        design.chip?.files[0].words = "Riverside"
        desk.takeAway()
        let same = hidden(3), reader = ChipReaders.Reader(name: "Desk Reader")
        desk.put(same)
        let encoding = try? await ChipEncoding(design), trouble = await caught { for record in design.data.records.prefix(2) { _ = try await encoding?.encode(record, on: reader) } }
        check("the same words go over themselves", all(encoding != nil, trouble == nil, await words(same) == "Riverside"), "\(String(describing: trouble))")
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    /// The same cards where less is known of them: people with fewer files than others, a second go for the rest, and a card that's taken away
    /// as somebody else's words go over it.
    static func checkCardsByWords() async {
        let keys = SectorKeys.shared, room = DataField(name: "Room")
        var design = await fileBench(keys)
        design.chip?.numberField = nil
        if let other = try? await keys.add(wrongKey, named: "Doors: Other") { design.chip?.files[0].writeKey = .kept(other.id, name: other.name) }
        func hidden(_ last: UInt8) -> CheckCard { CheckCard(SimulatedDESFire(.ev2, number: Data([4, 0xCE, 0, 0, 0, 0, last]), givesRandomNumbers: true)) }
        func words(_ card: CheckCard, _ file: Int = 1) async -> String? { await card.words(inFile: file, of: doors, with: readKey.bytes) }

        // Only the first has a room, so nobody else's card has the second file looked at.
        var roomy = design
        roomy.data.fields.append(room)
        roomy.data.records[0][room.id] = "Room 4"
        if var second = roomy.chip?.files[0] {
            (second.id, second.file, second.words) = (UUID(), 2, "{Room}")
            roomy.chip?.files.append(second)
        }
        if let sitting = await Sitting(roomy), await sitting.start() {
            let first = hidden(1)
            check("a card with two files is written", all(await sitting.encode(first, for: 0), await words(first) == "E-001", await words(first, 2) == "Room 4"), sitting.state)
            _ = await sitting.says("is empty")
            await sitting.pressReturn()
            _ = await sitting.isAt(1, .waiting)
            sitting.desk.put(first)
            check("it's known when the next person has only one of them", await sitting.says("This card has what was written for Ana Silva."), sitting.state)
            check("and has what it had", await words(first) == "E-001", sitting.state)
            sitting.end()
        } else { check("a batch with two files begins", false) }

        // Stopped after the first, and gone on with.
        if let sitting = await Sitting(design), await sitting.start() {
            let first = hidden(2), desk = sitting.desk
            _ = await sitting.encode(first, for: 0)
            _ = await sitting.isAt(1, .waiting)
            sitting.model.stop()
            _ = await wait { sitting.model.phase == .finished }
            let said = sitting.spoken.count
            await sitting.model.doTheRest()
            _ = await wait { sitting.spoken.count > said && sitting.model.stage == .waiting }
            desk.put(first)
            let isKnown = await sitting.says("This card has what was written for Ana Silva.")
            check("a card's known in a second go too", isKnown, sitting.state)
            check("and has what it had, with whoever it's for done", all(await words(first) == "E-001", sitting.outcomes[0] == .done), sitting.state)
            // Taken away once some of the next person's is on it, however many commands that takes.
            var isTouched = false
            for steps in 4..<60 where !isTouched && isKnown {
                first.leave(after: nil)
                desk.takeAway()
                desk.put(first)
                _ = await sitting.says("This card has what was written for Ana Silva.")
                first.leave(after: steps)
                await sitting.pressReturn()
                _ = await sitting.says("Put it back")
                isTouched = await words(first) != "E-001"
            }
            check("taken away halfway, it isn't theirs any more", isTouched && sitting.outcomes[0] == .givenAway(to: "Bo Chen"), "\(isTouched) \(sitting.state)")
            first.leave(after: nil)
            desk.takeAway()
            check("nor once it's done", all(await sitting.encode(first, for: 1), await words(first) == "E-002", sitting.outcomes[0] == .givenAway(to: "Bo Chen")), sitting.state)
            sitting.end()
        } else { check("a batch that's stopped begins", false) }

        // The same with a card that has a number, and the next person skipped after all.
        if let sitting = await Sitting(ChipsCheck.design()), await sitting.start() {
            let first = CheckCard("04A1B2C3D4E5F6"), isDone = await sitting.encode(first, for: 0), before = first.writeCount
            _ = await sitting.isAt(1, .waiting)
            for steps in 2..<40 where isDone && first.writeCount == before {
                first.leave(after: nil)
                sitting.desk.takeAway()
                sitting.desk.put(first)
                _ = await sitting.says("This is Ana Silva’s card")
                first.leave(after: steps)
                await sitting.pressReturn()
                _ = await sitting.says("Put it back")
            }
            first.leave(after: nil)
            sitting.desk.takeAway()
            sitting.model.skip()
            _ = await sitting.isAt(2, .waiting)
            check("a card with a number that's half written isn't anybody's", first.writeCount > before && sitting.outcomes.prefix(2) == [.givenAway(to: "Bo Chen"), .skipped], "\(first.writeCount - before) \(sitting.state)")
            sitting.end()
        } else { check("a batch with numbers begins", false) }
        for key in keys.keys { try? await keys.delete(key.id) }
    }
}
#endif
