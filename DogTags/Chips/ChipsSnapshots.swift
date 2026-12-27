#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of the smart card sheets, in every state they have. See `ChipsCheck`.
enum ChipsSnapshots {
    private typealias Support = SecurityCheckSupport

    private enum Screen: String, CaseIterable {
        case cardEmpty, cardFilled, cardProblems, cardSectors, cardSectorProblems, cardRefused, cardSmall, cardFiles, cardFileNew, cardFileProblems, cardFileSmall
        case keyNew, keyKnown, keyWrong, keyFactory, keyTemporary, keyList, keyDelete, keyFile, keyFileMade
        case question, setUp, setUpNoReader, setUpLooking, setUpProblems, setUpKey, setUpNobody, setUpFiles
        case waiting, working, stopping, done, last, wrongKind, taken, isTheirs, wrongFileKey, alreadyThere, unreadable, tooSoon, empty, leaves, words, long, noReader, otherReader
        case finished, some, small
    }

    static func take(_ names: String) async {
        let only = names.components(separatedBy: ",")
        for (name, isDark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) { await picture(screen, "\(screen.rawValue)-\(name)") }
        }
    }

    private static func snapshot(_ window: NSWindow?, _ name: String, after milliseconds: Int = 500) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        Support.snapshot(window, name, for: "DTChipsSnapshots")
    }

    private static func picture(_ screen: Screen, _ name: String) async {
        if screen.rawValue.hasPrefix("card") { return await card(screen, name) }
        if screen.rawValue.hasPrefix("key") { return await key(screen, name) }
        await encode(screen, name)
    }

    /// Keys as they are with the Keychain.
    private static func keys(_ names: [String] = ["Front Door", "Car Park Barrier", "Lift"]) async -> SectorKeys {
        let keys = SectorKeys(store: MemorySectorKeyStore(isTemporary: false))
        for name in names { _ = try? await keys.add(ChipsCheck.secret, named: name) }
        return keys
    }

    /// A badge with two files, and the keys for them.
    private static func fileDesign(_ keys: SectorKeys, _ change: (inout ChipRecipe) -> Void = { _ in }) async -> BadgeDesign {
        await ChipsCheck.fileBench(keys) { recipe, _ in
            var name = recipe.files[0]
            (name.id, name.file, name.words, name.readKey) = (UUID(), 2, "{Full Name}", nil)
            recipe.files.append(name)
            change(&recipe)
        }
    }

    private static func window(_ design: BadgeDesign, isSmall: Bool = false) -> FieldsCheck.Bench {
        let bench = FieldsCheck.Bench(design), window = bench.window.window!
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 80), size: isSmall ? window.minSize : NSSize(width: 1_180, height: 860)), display: true)
        return bench
    }

    // MARK: Smart Card

    private static func card(_ screen: Screen, _ name: String) async {
        let keys = await keys(), missing = ChipSector.Key.kept(UUID(), name: "Warehouse"), door = keys.keys.first { $0.name == "Front Door" }!
        var design = ChipsCheck.design()
        if [.cardEmpty].contains(screen) { design.chip = nil }
        if [.cardSectors, .cardSectorProblems, .cardRefused].contains(screen) {
            design.chip?.messages = []
            design.chip?.sectors = [ChipSector(sector: 1, words: "{ID Number}", key: .kept(door.id, name: door.name)), ChipSector(sector: 1, block: 1, words: "{Full Name}", key: .kept(door.id, name: door.name), isKeyB: true)]
        }
        if screen == .cardSectorProblems {
            design.chip?.messages = [ChipMessage(words: "https://example.com")]
            design.chip?.sectors[0].words = "{Full Name}, Riverside Community Center, Volunteers"
            design.chip?.sectors.append(ChipSector(sector: 34, words: "{Badge}", key: missing))
        }
        if screen == .cardFiles || screen == .cardFileSmall { design = await fileDesign(keys) { recipe in for index in recipe.files.indices { recipe.files[index].hasOwnKeys = screen == .cardFiles } } }
        if screen == .cardFileNew { design.chip?.messages = [] }
        if screen == .cardFileProblems {
            design = await fileDesign(keys) { recipe in
                recipe.messages = [ChipMessage(words: "https://example.com")]
                (recipe.files[0].writeKey, recipe.files[1].file, recipe.files[1].hasOwnKeys) = (missing, 1, true)
            }
        }
        let bench = window(design, isSmall: screen == .cardSmall || screen == .cardFileSmall), window = bench.window.window!
        let model = SmartCardSheetModel(design: design, shown: nil, keys: keys)
        switch screen {
        case .cardProblems:
            model.numberPlace = .new
            model.newFieldName = "Full Name"
            model.setWords("{Full Name}", ofMessage: model.messages[0].id)
            model.setWords("{Full Name}, {Department}. " + String(repeating: "Please hand it in at the front desk. ", count: 24), ofMessage: model.messages[1].id)
        case .cardFilled:
            model.numberFormat = .decimalReversed
            model.setWords("example.com/badge/{ID Number}", ofMessage: model.messages[0].id)
        case .cardFileNew:
            model.showsFiles = true
            model.addFile()
            model.changeFile(model.files[0].id) { $0.words = "{ID Number}" }
        case .cardRefused:
            (keys.store as? MemorySectorKeyStore)?.refuse(.locked)
        default: break
        }
        let shown = screen == .cardRefused ? SmartCardSheetModel(design: design, shown: nil, keys: SectorKeys(store: keys.store)) : model
        let sheet = SmartCardSheet.present(on: window, model: shown) { _ in }
        try? await Task.sleep(for: .milliseconds(600))
        if screen.rawValue.hasPrefix("cardSector") || screen.rawValue.hasPrefix("cardFileP") || screen == .cardRefused || screen == .cardProblems {
            // Down to what's at the end.
            if let scroll = Support.views(NSScrollView.self, in: sheet.window.contentView).max(by: { $0.frame.height < $1.frame.height }), let content = scroll.documentView {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: max(content.frame.height - scroll.contentView.bounds.height, 0)))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        await snapshot(window, name)
        sheet.close()
        bench.end()
    }

    // MARK: Card keys

    private static func key(_ screen: Screen, _ name: String) async {
        let keys = screen == .keyTemporary ? SectorKeys(store: MemorySectorKeyStore()) : await keys(), bench = window(ChipsCheck.design()), window = bench.window.window!
        if screen == .keyList { _ = await ChipsCheck.fileBench(keys) }
        let sheets = SectorKeySheets(keys: keys)
        if screen == .keyList || screen == .keyDelete {
            sheets.manage(on: window)
            if screen == .keyDelete {
                _ = await ChipsCheck.wait { !Support.views(NSTableView.self, in: window.attachedSheet?.contentView).isEmpty }
                Support.views(NSTableView.self, in: window.attachedSheet?.contentView).first?.selectRowIndexes([1], byExtendingSelection: false)
                await ChipsCheck.press("Delete…", in: window.attachedSheet)
                try? await Task.sleep(for: .milliseconds(500))
                await snapshot(window.attachedSheet, name)
            }
        } else {
            sheets.add(screen == .keyKnown ? SectorKey(id: UUID(), name: "Warehouse") : nil, for: screen.rawValue.hasPrefix("keyFile") ? .file : .sector, on: window)
            _ = await ChipsCheck.wait { ChipsCheck.fields(in: window.attachedSheet).count == 2 }
            if let sheet = window.attachedSheet {
                switch screen {
                case .keyWrong:
                    await ChipsCheck.type("Garage", in: sheet, field: 0)
                    await ChipsCheck.press("Show the key", in: sheet)
                    await ChipsCheck.type("A0B1C2D3E4FX", in: sheet, field: 1)
                case .keyFactory:
                    await ChipsCheck.type("New Cards", in: sheet, field: 0)
                    await ChipsCheck.type("FFFFFFFFFFFF", in: sheet, field: 1)
                case .keyFileMade:
                    await ChipsCheck.type("Doors: Read", in: sheet, field: 0)
                    await ChipsCheck.press("Make a New Key", in: sheet)
                default: break
                }
            }
        }
        if screen != .keyDelete { await snapshot(window, name) }
        if let sheet = window.attachedSheet {
            if let question = sheet.attachedSheet { sheet.endSheet(question) }
            window.endSheet(sheet)
        }
        bench.end()
    }

    // MARK: Encode Smart Cards

    private static func encode(_ screen: Screen, _ name: String) async {
        var people = ChipsCheck.people
        if screen == .isTheirs { people[1].append("04B2000000000B") }
        if [.empty, .leaves, .setUpProblems].contains(screen) { people[0][1] = "" }
        if screen == .words || screen == .setUpProblems { people[1][1] = "E\n002" }
        if screen == .long { people[0][0] = "Maximiliana Alexandrina von Hohenberg-Lindenthal de la Fuente" }
        if screen == .setUpNobody { people = [] }
        let missing = UUID()
        var design = ChipsCheck.design(people) { recipe, _ in
            if screen == .setUpNobody { recipe = ChipRecipe(messages: [ChipMessage(words: "https://example.com/visit")]) }
            if screen == .leaves { recipe.messages = [ChipMessage(kind: .text, words: "{ID Number}")] }
            if screen == .setUpKey { (recipe.messages, recipe.sectors) = ([], [ChipSector(sector: 2, words: "{ID Number}", key: .kept(missing, name: "Front Door"))]) }
        }
        let keys = SectorKeys(store: MemorySectorKeyStore(isTemporary: false))
        if screen == .setUpFiles || screen == .wrongFileKey { design = await fileDesign(keys) }
        if screen == .question { design.chip = nil }
        let bench = window(design, isSmall: screen == .small), window = bench.window.window!
        defer { bench.end() }
        if screen == .question {
            bench.window.dtEncodeChips(nil)
            await snapshot(window, name)
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            return
        }
        let desk = CheckDesk(screen == .setUpNoReader || screen == .setUpLooking ? [] : ["ACS ACR122U PICC Interface"])
        defer { desk.putAway() }
        let slots = CheckSlots(), readers = screen == .setUpLooking ? ChipReaders(slots: slots) : .shared
        let model = EncodeCardsModel(run: bench.document.badgeRun(), readers: readers, keys: keys)
        model.settling = .milliseconds(50)
        let sheet = EncodeCardsSheet.present(on: window, model: model) {}
        defer { sheet.close() }
        if screen.rawValue.hasPrefix("setUp") { return await snapshot(window, name, after: screen == .setUpLooking ? 200 : 800) }
        _ = await ChipsCheck.wait { model.canStart }
        if screen == .alreadyThere { desk.put(CheckCard(ChipsCheck.cards[0])) }
        await model.start()
        // It asks for the first card first.
        try? await Task.sleep(for: .milliseconds(100))
        func done(_ person: Int) async {
            desk.put(CheckCard(ChipsCheck.cards[person]))
            _ = await ChipsCheck.wait { model.stage == .done && model.current == person }
            if person < 3 { desk.takeAway() }
            _ = await ChipsCheck.wait { person == 3 || model.current == person + 1 }
        }
        switch screen {
        case .working, .stopping:
            desk.put(CheckCard(.ntag215, ChipsCheck.cards[0], pace: .seconds(2)))
            _ = await ChipsCheck.wait { model.stage == .working }
            if screen == .stopping { model.stop() }
        case .done: desk.put(CheckCard(ChipsCheck.cards[0]))
        case .last, .finished:
            for person in 0..<4 { await done(person) }
            if screen == .finished {
                desk.takeAway()
                _ = await ChipsCheck.wait { model.phase == .finished }
            }
        case .wrongKind, .long, .small: desk.put(CheckCard(.classic1K, "A1000001"))
        case .taken:
            let card = CheckCard(ChipsCheck.cards[0])
            desk.put(card)
            _ = await ChipsCheck.wait { model.stage == .done }
            desk.takeAway()
            _ = await ChipsCheck.wait { model.current == 1 }
            desk.put(card)
        case .isTheirs: desk.put(CheckCard("04B2000000000B"))
        case .wrongFileKey:
            var card = SimulatedDESFire(.ev3, number: Data([4, 0xCC, 0, 0, 0, 0, name.hasSuffix("dark") ? 2 : 1]))
            card.applications[ChipsCheck.doors] = .init(keys: [.init(ChipsCheck.wrongKey.bytes)])
            desk.put(CheckCard(card))
        case .unreadable: desk.put(CheckCard(.ntag215, ChipsCheck.cards[0], .mute))
        case .tooSoon:
            let card = CheckCard(ChipsCheck.cards[0])
            card.leave(after: 2)
            desk.put(card)
            _ = await ChipsCheck.wait { card.isAway }
            desk.takeAway()
        case .words: await done(0)
        case .noReader: desk.unplug("ACS ACR122U PICC Interface")
        case .otherReader:
            desk.unplug("ACS ACR122U PICC Interface")
            desk.plugIn("HID Global OMNIKEY 5022 Smart Card Reader")
        case .some:
            await done(0)
            model.skip()
            _ = await ChipsCheck.wait { model.current == 2 }
            let card = CheckCard(ChipsCheck.cards[0])
            desk.put(card)
            _ = await ChipsCheck.wait { model.way == .giveCard }
            model.act()
            _ = await ChipsCheck.wait { model.stage == .done }
            model.stop()
            _ = await ChipsCheck.wait { model.phase == .finished }
        default: break
        }
        await snapshot(window, name, after: 700)
    }
}
#endif
