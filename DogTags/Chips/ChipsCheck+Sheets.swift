#if DEBUG
import AppKit
import DogTagsKit

// The Smart Card sheet, and Encode Smart Cards, in the window they're opened from and with the keys people press.

extension ChipsCheck {
    // MARK: The recipe

    static func checkRecipe() async {
        let design = design(), keys = SectorKeys(store: MemorySectorKeyStore()), number = design.data.field(named: "Card Number")!
        func model(_ design: BadgeDesign = design) -> SmartCardSheetModel { SmartCardSheetModel(design: design, shown: nil, keys: keys) }
        func applied(_ design: BadgeDesign, _ change: (SmartCardSheetModel) -> Void) -> (design: BadgeDesign, model: SmartCardSheetModel) {
            let model = model(design)
            change(model)
            var design = design
            model.apply(to: &design)
            return (design, model)
        }
        var plain = design
        plain.chip = nil
        check("nothing chosen changes nothing", applied(plain) { _ in }.design == plain && applied(plain) { $0.addMessage(.link) }.design == plain && applied(design) { _ in }.design == design)
        let new = applied(plain) { $0.numberPlace = .new }
        check("a new field comes with it", new.design.data.fields.count == 4 && new.design.data.field(named: "Card Number 2")?.id == new.design.chip?.numberField && new.model.actionName == "Set Up Smart Card",
              "\(new.design.data.fields.map(\.name))")
        let taken = model(plain)
        taken.numberPlace = .new
        for (name, word) in [("full name", "called that already"), ("  ", "Give the new field a name"), ("a{b}", "can’t have")] {
            taken.newFieldName = name
            check("“\(name)” isn't a name for it", taken.numberProblem?.contains(word) == true && !taken.canApply, taken.numberProblem ?? "")
        }
        check("taking everything out leaves nothing", { let empty = applied(design) { model in
            model.numberPlace = .nowhere
            model.messages.forEach { model.setWords("  ", ofMessage: $0.id) }
        }; return empty.design.chip == nil && empty.model.actionName == "Remove Smart Card" }())

        let shown = model()
        check("the example is the first person's", shown.personName == "Ana Silva" && shown.example(ofMessage: shown.messages[0].id) == "https://example.com/badge/E-001" && shown.messages.allSatisfy { shown.problems(ofMessage: $0).isEmpty })
        func problems(_ words: String, _ kind: ChipMessage.Kind = .link) -> [String] {
            shown.setWords(words, ofMessage: shown.messages[kind == .link ? 0 : 1].id)
            return shown.problems(ofMessage: shown.messages[kind == .link ? 0 : 1])
        }
        check("a link has to be one", problems("{Full Name}").first?.hasPrefix("A link can’t be opened by a phone.") == true, "\(problems("{Full Name}"))")
        check("and is shown as it's written, however it's typed", problems("example.com/{ID Number}") == [] && shown.example(ofMessage: shown.messages[0].id) == "https://example.com/E-001"
              && problems("https://example.com/{Full Name}") == [] && shown.example(ofMessage: shown.messages[0].id) == "https://example.com/Ana%20Silva", shown.example(ofMessage: shown.messages[0].id))
        check("text can be anything", problems("{Full Name}, é", .text) == [])
        check("a field that isn't there is named", problems("{Badge}", .text) == ["There’s no field called “Badge”."])
        check("the number can be in the words before it's read", problems("https://example.com/{Card Number}") == [] && shown.example(ofMessage: shown.messages[0].id).hasSuffix("/04A2B3C4D5E680"), shown.example(ofMessage: shown.messages[0].id))
        shown.numberFormat = .decimal
        check("written as it's chosen to be", shown.example(ofMessage: shown.messages[0].id).hasSuffix("/" + ChipNumberFormat.decimal.example))
        shown.setWords(String(repeating: "a", count: 100_000), ofMessage: shown.messages[1].id)
        check("a book pasted in is cut short, and no card has room", shown.messages[1].words.count == SmartCardSheetModel.longest && ChipWords.fits(shown.messageBytes.count).contains("No card has room"))
        let first = shown.messages[0].id
        shown.moveMessage(first, by: 1)
        check("messages can be put in another order", shown.messages[1].id == first && !shown.canMoveMessage(first, by: 1) && shown.canMoveMessage(first, by: -1))
        for _ in 0..<50 { shown.addMessage(.text) }
        check("there's an end to them", shown.messages.count == SmartCardSheetModel.mostMessages)

        let sectors = model()
        sectors.addSector()
        sectors.addSector()
        let one = sectors.sectors[0].id, two = sectors.sectors[1].id
        check("sectors follow one another", sectors.sectors.map(\.sector) == [1, 2])
        check("an empty one has no problem", sectors.sectors.allSatisfy { sectors.problems(ofSector: $0).isEmpty } && !sectors.mixesKinds)
        sectors.changeSector(one) { $0.words = "{Full Name}" }
        check("no one card takes both kinds", sectors.mixesKinds)
        sectors.changeSector(two) { ($0.sector, $0.words) = (1, "{ID Number}") }
        check("two things in one block are noticed", sectors.problems(ofSector: sectors.sectors[1]).contains(ChipError.sectorsOverlap(1).localizedDescription))
        sectors.changeSector(two) { $0.block = 1 }
        check("and beside one another they're fine", sectors.problems(ofSector: sectors.sectors[1]) == [])
        sectors.changeSector(two) { $0.block = 99 }
        check("a block it hasn't got is the nearest it has", sectors.sectors[1].block == 2)
        sectors.changeSector(two) { $0.sector = 0; $0.block = 0 }
        check("the card's own number is never written over", sectors.sectors[1].block == 1)
        sectors.changeSector(two) { $0.words = String(repeating: "x", count: 33) }
        check("more than fits says how much does", sectors.problems(ofSector: sectors.sectors[1]) == [ChipError.sectorTooLong(sector: 0, count: 33, most: 32).localizedDescription], "\(sectors.problems(ofSector: sectors.sectors[1]))")
        for _ in 0..<100 { sectors.addSector() }
        check("there's an end to sectors too, each its own", sectors.sectors.count == SmartCardSheetModel.mostSectors && sectors.sectors.allSatisfy { ChipRoom.sectors.contains($0.sector) })

        guard let key = try? await keys.add(secret, named: "Front Door") else { return check("a key can be added", false) }
        sectors.changeSector(one) { $0.key = .kept(key.id, name: "What it was called") }
        let written = applied(design) { model in
            model.addSector()
            model.changeSector(model.sectors[0].id) { ($0.words, $0.key) = ("{ID Number}", .kept(key.id, name: "What it was called")) }
        }.design
        check("the badge says what a key's called now", written.chip?.sectors.first?.key == .kept(key.id, name: "Front Door"))
        let file = (try? JSONEncoder().encode(written)) ?? Data(), text = String(decoding: file, as: UTF8.self)
        check("and never has the key itself", !tells(text, secret.bytes) && text.contains("Front Door") && file.range(of: secret.bytes) == nil)
        let kept = Data(written.chip!.sectors.map { "\($0)" }.joined().utf8)
        check("nor does anything that prints it", !tells(String(decoding: kept, as: UTF8.self), secret.bytes))
        let away = SmartCardSheetModel(design: written, shown: nil, keys: SectorKeys(store: MemorySectorKeyStore()))
        await away.keys.load()
        check("a Mac that hasn't got it says so", away.showsSectors && away.missingKey(of: away.sectors[0])?.name == "Front Door" && away.problems(ofSector: away.sectors[0]).contains("The key “Front Door” isn’t on this Mac."))
        check("the number's field is the badge's own", away.numberPlace == .field(number.id))
    }

    // MARK: The Smart Card sheet

    /// A sheet's text fields, from the top down.
    static func fields(in sheet: NSWindow?) -> [NSTextField] {
        Support.views(NSTextField.self, in: sheet?.contentView).filter(\.isEditable).sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }

    @discardableResult
    static func type(_ text: String, in sheet: NSWindow, field: Int) async -> Bool {
        let fields = fields(in: sheet)
        guard fields.indices.contains(field) else { return false }
        sheet.makeFirstResponder(fields[field])
        try? await Task.sleep(for: .milliseconds(120))
        guard let editor = fields[field].currentEditor() as? NSTextView else { return false }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try? await Task.sleep(for: .milliseconds(120))
        return true
    }

    /// Presses a button by what it's called, once it can be.
    @discardableResult
    static func press(_ name: String, in window: NSWindow?) async -> Bool {
        guard await wait(until: { ControlDriver.control(name, in: window?.contentView) != nil }) else { return false }
        ControlDriver.control(name, in: window?.contentView)?.press()
        return true
    }

    static func checkSheet() async {
        var plain = design()
        plain.chip = nil
        let bench = FieldsCheck.Bench(plain), window = bench.window.window!, before = bench.design, edit = bench.item(#selector(BadgeCommands.dtEditChip(_:)))
        let encode = bench.item(#selector(BadgeCommands.dtEncodeChips(_:)))
        defer { bench.end() }
        bench.undo.removeAllActions()
        func inMenu(_ item: NSMenuItem) -> Bool { NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.action == item.action } == true } == true }
        check("both commands are in the menu bar, and ready", inMenu(edit) && inMenu(encode) && bench.window.validateMenuItem(edit) && bench.window.validateMenuItem(encode))

        // There's nothing to encode yet.
        bench.window.dtEncodeChips(nil)
        check("Encode Smart Cards asks what the cards hold first", await wait(until: { window.attachedSheet != nil }) && Support.views(NSTextField.self, in: window.attachedSheet?.contentView).contains { $0.stringValue.hasPrefix("First say") })
        check("both wait while a sheet's up", !bench.window.validateMenuItem(edit) && !bench.window.validateMenuItem(encode))
        if let alert = window.attachedSheet { window.endSheet(alert, returnCode: .alertFirstButtonReturn) }
        guard await wait(until: { ControlDriver.control("Add Link", in: window.attachedSheet?.contentView) != nil }), let sheet = window.attachedSheet else {
            return check("and opens the sheet that says it", false, "is the screen locked?")
        }
        check("and opens the sheet that says it", true)
        check("the sheet is inside the window", sheet.frame.width <= window.minSize.width && sheet.frame.height <= window.frame.height, "\(sheet.frame) in \(window.frame)")
        check("nothing in it is kept for the next launch", !sheet.isRestorable)
        check("a badge that has none has none to remove", ControlDriver.control("Remove Smart Card Data", in: sheet.contentView) == nil)
        await press("Add Link", in: sheet)
        check("a link can be added", await wait(until: { fields(in: sheet).count == 1 }))
        await type("https://example.com/x", in: sheet, field: 0)
        FieldsCheck.press("\u{1B}", 53, in: sheet)
        check("Escape closes it", await wait(until: { window.attachedSheet == nil }))
        await FieldsCheck.endEvent()
        check("and changes nothing", bench.design == before && !bench.undo.canUndo)

        bench.window.dtEditChip(nil)
        _ = await wait { ControlDriver.control("Add Link", in: window.attachedSheet?.contentView) != nil }
        guard let sheet = window.attachedSheet else { return check("Smart Card opens again", false) }
        if let place = ControlDriver.control("Keep it in", in: sheet.contentView) {
            let offered = await ControlDriver.choose(["A New Field"], from: place)
            check("the number can go in any text field, or a new one", offered?.contains("Nowhere") == true && offered?.contains("Card Number") == true && offered?.last == "A New Field", "\(String(describing: offered))")
        } else { check("there's a menu for where the number goes", false, ControlDriver.outline(of: sheet.contentView)) }
        check("a new one can be named", await wait(until: { fields(in: sheet).count == 1 }) && fields(in: sheet).first?.stringValue == "Card Number 2", "\(fields(in: sheet).map(\.stringValue))")
        await type("Chip", in: sheet, field: 0)
        await press("Add Link", in: sheet)
        await press("Add Text", in: sheet)
        check("links and text can be added", await wait(until: { fields(in: sheet).count == 3 }))
        await type("https://example.com/--", in: sheet, field: 1)
        check("a field goes in at the insertion point", FieldTyping.insert("{ID Number}", in: sheet))
        if let insert = ControlDriver.control("Insert Field in Text", in: sheet.contentView) { _ = await ControlDriver.choose(["Full Name"], from: insert) }
        check("and in the one whose menu it's chosen from", await wait(until: { fields(in: sheet).map(\.stringValue) == ["Chip", "https://example.com/--{ID Number}", "{Full Name}"] }), "\(fields(in: sheet).map(\.stringValue))")
        let words = ControlDriver.words(in: sheet.contentView)
        check("the first person's is shown as it'll be", words.contains("https://example.com/--E-001") && words.contains("Ana Silva: Ana Silva"), words)
        check("and how much room it takes", words.contains(" bytes. ") && words.contains("cards all have room for that."), words)
        FieldsCheck.post("\r", 36, in: sheet)
        check("Return finishes", await wait(until: { window.attachedSheet == nil }))
        await FieldsCheck.endEvent()
        let chip = bench.design.chip
        check("the badge has it", chip?.messages.map(\.words) == ["https://example.com/--{ID Number}", "{Full Name}"] && chip?.messages.map(\.kind) == [.link, .text] && chip?.numberField == bench.field("Chip")?.id && chip?.numberField != nil,
              "\(String(describing: chip))")
        check("in one undo step, with its new field", bench.undo.undoActionName == "Set Up Smart Card")
        bench.undo.undo()
        check("which undo takes back whole", bench.design == before && !bench.undo.canUndo)
        bench.undo.redo()
        await FieldsCheck.endEvent()

        let after = bench.design
        bench.window.dtEditChip(nil)
        check("opened again, it has what was kept", await wait(until: { fields(in: window.attachedSheet).map(\.stringValue) == ["https://example.com/--{ID Number}", "{Full Name}"] }))
        if let sheet = window.attachedSheet { FieldsCheck.post("\r", 36, in: sheet) }
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        check("and with nothing changed changes nothing", bench.design == after)
        bench.window.dtEditChip(nil)
        check("a badge with a smart card can lose it", await press("Remove Smart Card Data", in: window.attachedSheet))
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        check("which leaves the field and its numbers", bench.design.chip == nil && bench.field("Chip") != nil && bench.undo.undoActionName == "Remove Smart Card")
        bench.undo.undo()
        check("in one undo step", bench.design == after)
    }

    /// The sectors, and the sheets for keys on top of the sheet.
    static func checkSectors() async {
        let keys = SectorKeys.shared, bench = FieldsCheck.Bench(design()), window = bench.window.window!
        defer { bench.end() }
        bench.window.dtEditChip(nil)
        _ = await wait { ControlDriver.control("Add Link", in: window.attachedSheet?.contentView) != nil }
        guard let sheet = window.attachedSheet else { return check("Smart Card opens", false) }
        check("sectors are tucked away, and no key's been looked for", ControlDriver.control("Add Sector", in: sheet.contentView) == nil && keys.phase == .notAsked)
        // A disclosure triangle is AppKit's own.
        let triangle = ControlDriver.elements(in: sheet.contentView).first { $0.role == "AXDisclosureTriangle" }
        check("there's a triangle to bring them out", triangle != nil, ControlDriver.outline(of: sheet.contentView))
        triangle?.press()
        check("Add Sector adds one", all(await press("Add Sector", in: sheet), await wait(until: { ControlDriver.elements(in: sheet.contentView).contains { $0.name.hasPrefix("Key for sector 1") } })), ControlDriver.outline(of: sheet.contentView))
        _ = await wait { keys.phase == .ready }
        // The menu takes a moment to know that the keys are there.
        var offered: [String]?
        for _ in 0..<10 where offered == nil {
            if let menu = ControlDriver.control("Key for sector 1: Factory Key", in: sheet.contentView) { offered = await ControlDriver.choose(["New Key…"], from: menu) }
        }
        check("its key's chosen by name", offered?.contains("Factory Key") == true && offered?.contains("New Key…") == true, "\(String(describing: offered))")
        guard await wait(until: { fields(in: sheet.attachedSheet).count == 2 }), let asking = sheet.attachedSheet else { return check("New Key asks for it", false) }
        check("New Key asks for it", true)
        check("hiding what's typed", fields(in: asking).last is NSSecureTextField)
        check("and says it isn't backed up, or how long it's kept", ControlDriver.words(in: asking.contentView).contains("kept until DogTags quits"), ControlDriver.words(in: asking.contentView))
        await type("Front Door", in: asking, field: 0)
        await type("A0B1C2D3E4F5", in: asking, field: 1)
        FieldsCheck.post("\r", 36, in: asking)
        check("Return adds it", await wait(until: { sheet.attachedSheet == nil && keys.keys.map(\.name) == ["Front Door"] }))
        check("and the sector has it", await wait(until: { ControlDriver.elements(in: sheet.contentView).contains { $0.name == "Key for sector 1: Front Door" } }), ControlDriver.outline(of: sheet.contentView))
        check("the sheet under it is still there", window.attachedSheet === sheet)
        let count = fields(in: sheet).count
        await type("{ID Number}", in: sheet, field: count - 1)
        FieldsCheck.post("\r", 36, in: sheet)
        _ = await wait { window.attachedSheet == nil }
        await FieldsCheck.endEvent()
        let sector = bench.design.chip?.sectors.first
        check("Done keeps the sector, with its key by name", sector?.words == "{ID Number}" && sector.map { if case .kept(_, "Front Door") = $0.key { true } else { false } } == true, "\(String(describing: sector))")
        // The list of keys, on a sheet as it's opened from one.
        let list = FieldsCheck.Bench()
        defer { list.end() }
        SectorKeySheets(keys: keys).manage(on: list.window.window!)
        check("Manage Keys lists them", await wait(until: { Support.views(NSTableView.self, in: list.window.window?.attachedSheet?.contentView).first?.numberOfRows == 1 }))
        if let sheet = list.window.window?.attachedSheet { FieldsCheck.press("\u{1B}", 53, in: sheet) }
        check("Escape closes the list", await wait(until: { list.window.window?.attachedSheet == nil }))
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    // MARK: One person's card

    /// The step Print Directly has a printer hold a card for.
    static func checkStep() async {
        let design = design { recipe, _ in recipe.messages[0].words = "https://example.com/{ID Number}/{Card Number}" }, desk = CheckDesk("Printer")
        defer { desk.putAway() }
        let reader = ChipReaders.Reader(name: "Printer"), ana = design.data.records[0], field = design.data.field(named: "Card Number")!.id
        guard let encoding = try? await ChipEncoding(design) else { return check("a badge with a recipe can be encoded", false) }
        let card = CheckCard(.ntag213, "04A2B3C4D5E680")
        Task {
            // A printer takes a moment to bring it.
            try? await Task.sleep(for: .milliseconds(100))
            desk.put(card)
        }
        let done = try? await encoding.encode(ana, on: reader, within: .seconds(20))
        check("it waits for the card, and gives the number back in the record it prints", done?.number == "04A2B3C4D5E680" && done?.record?[field] == "04A2B3C4D5E680" && done?.record?.id == ana.id && done?.reading.kind == .ntag213,
              "\(done?.number ?? "nil")")
        check("the number's in the link it was read for", card.written == ["https://example.com/E-001/04A2B3C4D5E680", "Ana Silva"], "\(card.written)")
        check("and it leaves the badge alone", design.data.records[0] == ana)
        desk.takeAway()
        check("with no card in time, it says so", await caught { _ = try await encoding.encode(ana, on: reader, within: .milliseconds(100)) } as? ChipError == .cardGone)
        let small = CheckCard(.ultralight, "04000000000001")
        desk.put(small)
        let count = encoding.people.recipe(for: { var ana = ana; ana[field] = "04000000000001"; return ana }()).messageSize
        check("a card that's too small is left as it was", await caught { _ = try await encoding.encode(ana, on: reader) } as? ChipError == .tooLong(count: count, most: 46) && small.written.isEmpty)
        struct No: Error {}
        let refused = CheckCard("04000000000002")
        desk.takeAway()
        desk.put(refused)
        check("so is one that's turned down", await caught { _ = try await encoding.encode(ana, on: reader) { _, _ in throw No() } } is No && refused.written.isEmpty)
        var bad = design
        bad.chip?.messages[0].words = "{Full Name}"
        let asked = refused.commandCount, other = try? await ChipEncoding(bad)
        let trouble = await caught { _ = try await other?.encode(ana, on: reader) } as? ChipEncodingError
        check("what's wrong with the words is said before the card's asked anything", { if case .words(.badLink) = trouble { refused.commandCount == asked } else { false } }(), "\(String(describing: trouble))")

        // A card taken away after every number of commands there is.
        var steps = 0, isWhole = true, isSaid = true, isMended = true
        while steps < 200 {
            let card = CheckCard(steps.isMultiple(of: 2) ? .ntag215 : .ntag213, "04A2B3C4D5E680", pace: .zero)
            card.leave(after: steps)
            desk.takeAway()
            desk.put(card)
            let error = await caught { _ = try await encoding.encode(ana, on: reader) }
            if error == nil { break }
            if error as? ChipError != .cardGone { isSaid = false }
            if !card.written.isEmpty, card.written.count != 2 { isWhole = false }
            card.leave(after: nil)
            desk.takeAway()
            desk.put(card)
            if await caught({ _ = try await encoding.encode(ana, on: reader) }) != nil || card.written.count != 2 { isMended = false }
            steps += 1
        }
        check("a card taken away at any moment is said to be", isSaid && (10..<200).contains(steps), "\(steps)")
        check("has all of what's written or nothing, never a part", isWhole)
        check("and can be done over", isMended)
        // Canceled as it's written, as when a window closes.
        let kept = CheckCard("04000000000003")
        desk.takeAway()
        desk.put(kept)
        let work = Task { try await encoding.encode(ana, on: reader) }
        _ = await wait { kept.commandCount > 9 }
        work.cancel()
        _ = await work.result
        check("one that's begun is finished", kept.written.count == 2, "\(kept.written) \(kept.commandCount)")

        // Somebody who has nothing to write, on a card that's been used.
        var sparse = Self.design([["Ana Silva", ""], ["Bo Chen", "E-002"]])
        sparse.chip?.messages = [ChipMessage(kind: .text, words: "{ID Number}")]
        let used = CheckCard("04000000000004"), blank = try? await ChipEncoding(sparse)
        desk.takeAway()
        desk.put(used)
        _ = try? await blank?.encode(sparse.data.records[1], on: reader)
        let nothing = try? await blank?.encode(sparse.data.records[0], on: reader)
        check("a card somebody has nothing for keeps what it had, which is known", nothing?.number == "04000000000004" && used.written == ["E-002"] && blank?.people.leavesSomething(for: sparse.data.records[0]) == true
              && blank?.people.leavesSomething(for: sparse.data.records[1]) == false && encoding.people.leavesSomething(for: ana) == false, "\(used.written)")
        check("and is said", EncodeWords.empty(["ID Number"], for: "Ana Silva", leavesSomething: true).detail.contains("what was there stays"))
        // A blank Ultralight, which has to be set up first.
        let new = CheckCard(.ultralight, "04000000000005")
        desk.takeAway()
        desk.put(new)
        check("a blank Ultralight is set up, and written", await caught { _ = try await blank?.encode(sparse.data.records[1], on: reader) } == nil && new.written == ["E-002"])
        desk.unplug("Printer")
        check("and no reader is no reader", await caught { _ = try await encoding.encode(ana, on: reader, within: .milliseconds(50)) } as? ChipReaderError == .noReader)
        check("nobody's left watching", ChipReaders.shared.readers.isEmpty)
    }

    // MARK: A batch

    /// Encode Smart Cards open on a badge's window, and a desk to put cards on.
    final class Sitting {
        let bench: FieldsCheck.Bench, desk: CheckDesk, model: EncodeCardsModel
        private(set) var sounds: [EncodeCardsModel.Sound] = []
        private(set) var spoken: [String] = []
        var window: NSWindow { bench.window.window! }
        var sheet: NSWindow? { window.attachedSheet }
        var words: String { ControlDriver.words(in: sheet?.contentView) }

        init?(_ design: BadgeDesign, readers: [String] = ["Desk Reader"], choice: EncodeChoice? = nil) async {
            bench = FieldsCheck.Bench(design)
            desk = CheckDesk(readers)
            bench.undo.removeAllActions()
            bench.window.dtEncodeChips(nil)
            guard await wait(until: { [bench] in bench.window.window?.attachedSheet != nil && EncodeCardsModel.latest != nil }), let model = EncodeCardsModel.latest else {
                check("Encode Smart Cards opens its sheet", false, "is the screen locked?")
                return nil
            }
            self.model = model
            (model.settling, model.waking) = (.milliseconds(60), .milliseconds(250))
            model.play = { [weak self] in self?.sounds.append($0) }
            model.announce = { [weak self] in self?.spoken.append($0) }
            if let choice { model.choice = choice }
            if !readers.isEmpty { _ = await wait { model.reader != nil } }
        }

        /// Presses a key as the keyboard does.
        func key(_ characters: String, _ code: UInt16) async {
            // The buttons learn their keys a moment after they're in view, sooner than anybody could press one.
            try? await Task.sleep(for: .milliseconds(150))
            guard let sheet else { return }
            let arrows: Set<UInt16> = [123, 124]
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: arrows.contains(code) ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: sheet.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        func pressReturn() async { await key("\r", 36) }
        func pressEscape() async { await key("\u{1B}", 53) }
        func pressLeft() async { await key("\u{F702}", 123) }
        func pressRight() async { await key("\u{F703}", 124) }

        /// Presses Start, by its key, once it can be.
        func start() async -> Bool {
            guard await wait(until: { self.model.canStart }) else { return false }
            await pressReturn()
            return await wait(until: { self.model.phase == .encoding && self.model.stage != .working })
        }

        func isAt(_ person: Int, _ stage: EncodeCardsModel.Stage) async -> Bool { await wait { self.model.phase == .encoding && self.model.current == person && self.model.stage == stage } }
        /// Waits for a problem to be said that has these words in it.
        func says(_ words: String) async -> Bool {
            await wait { if case let .problem(problem) = self.model.stage { "\(problem.title) \(problem.detail)".contains(words) } else { false } }
        }
        /// Puts a card down for somebody, waits for it to be done, and takes it away.
        func encode(_ card: CheckCard, for person: Int) async -> Bool {
            desk.put(card)
            let isDone = await isAt(person, .done)
            desk.takeAway()
            return isDone
        }
        var outcomes: [EncodeCardsModel.Outcome?] { model.people.map(\.outcome) }
        /// Who the list at the end has, and what became of them: nothing unless the list's there with a row for each.
        var listed: [String] {
            let rows = Support.views(NSTableView.self, in: sheet?.contentView).first?.numberOfRows ?? 0
            return rows == model.undone.count ? model.undone.map { "\($0.name ?? ""): \(EncodeCardsModel.words(for: $0.outcome))" } : []
        }
        var state: String { "\(model.phase) \(model.current) \(model.stage) \(outcomes)" }

        func end() {
            if let sheet { window.endSheet(sheet) }
            model.close()
            desk.putAway()
            bench.end()
        }
    }

    static let cards = ["04A1000000000A", "04B2000000000B", "04C3000000000C", "04D4000000000D"]

    static func checkBatch() async {
        guard let sitting = await Sitting(design()) else { return }
        defer { sitting.end() }
        let bench = sitting.bench, model = sitting.model, before = bench.design
        check("it offers whose cards, as printing does, and those without a number", model.choices == [.badges(.all), .badges(.design), .withoutNumber] || model.choices.contains(.withoutNumber) && model.choices.contains(.badges(.all)), "\(model.choices)")
        check("the only reader's chosen", model.readerName == "Desk Reader" && model.canStart && model.count == 4)
        check("what's done to each card is said", sitting.words.contains("kept in “Card Number”") && sitting.words.contains("https://example.com/badge/{ID Number}"), sitting.words)
        check("it's no bigger than the smallest window", (sitting.sheet?.frame.width ?? 9_999) <= sitting.window.minSize.width && (sitting.sheet?.frame.height ?? 9_999) <= sitting.window.minSize.height, "\(sitting.sheet?.frame ?? .zero)")
        guard await sitting.start() else { return check("Return starts", false, sitting.state) }
        check("Return starts", true)
        check("it asks for the first person's card", await sitting.isAt(0, .waiting) && sitting.words.contains("Put Ana Silva’s card on the reader.") && sitting.words.contains("Card 1 of 4") && sitting.words.contains("Next: Bo Chen"), sitting.words)
        check("out loud, too", sitting.spoken.last?.contains("Put Ana Silva’s card on the reader.") == true, "\(sitting.spoken)")
        let made = cards.map { CheckCard($0) }
        sitting.desk.put(made[0])
        check("it's done, with a sound", await sitting.isAt(0, .done) && sitting.sounds.last == .yes && sitting.words.contains("Ana Silva’s card is done.") && sitting.words.contains("Take it away."), sitting.words)
        check("the card has the link, and the text", made[0].written == ["https://example.com/badge/E-001", "Ana Silva"], "\(made[0].written)")
        check("and the record has the number, as it's read", number(bench, 0) == cards[0] && number(bench, 1).isEmpty)
        sitting.desk.takeAway()
        check("taking it away brings the next person, with nothing pressed", await sitting.isAt(1, .waiting))
        for person in 1..<4 { check("person \(person + 1)'s card is done", await sitting.encode(made[person], for: person), sitting.state) }
        check("and then it's finished", await wait(until: { model.phase == .finished }) && model.undone.isEmpty && sitting.words.contains("All 4 cards are done."), sitting.words)
        check("everybody has a number", (0..<4).allSatisfy { number(bench, $0) == cards[$0] })
        check("each card is one person's", made.map(\.written.last) == people.map(\.first))
        check("there was a yes for each, and no no", sitting.sounds == Array(repeating: .yes, count: 4))
        check("the numbers are never read out", !cards.contains { card in sitting.spoken.contains { $0.contains(card) } })
        await sitting.pressReturn()
        check("Return closes it", await wait(until: { sitting.sheet == nil }))
        check("nobody's left watching the readers", ChipReaders.shared.readers.isEmpty)
        check("the edited badge is marked as changed", bench.document.isDocumentEdited)
        for person in (0..<4).reversed() {
            check("undo is a person at a time", bench.undo.undoActionName == "Read Card Number", bench.undo.undoActionName)
            bench.undo.undo()
            check("and takes out person \(person + 1)'s number, only", (0..<4).allSatisfy { number(bench, $0) == ($0 < person ? cards[$0] : "") }, "\((0..<4).map { number(bench, $0) })")
        }
        check("until the badge is as it was", bench.design == before && !bench.undo.canUndo)
        bench.undo.redo()
        check("and redo puts one back", number(bench, 0) == cards[0] && number(bench, 1).isEmpty)
    }

    static func checkMistakes() async {
        guard let sitting = await Sitting(design()), await sitting.start() else { return check("a batch begins", false) }
        defer { sitting.end() }
        let desk = sitting.desk, bench = sitting.bench
        let classic = CheckCard(.classic1K, "A1B2C3D4")
        desk.put(classic)
        check("the wrong kind of card is named, and what to use", await sitting.says("MIFARE Classic 1K") && sitting.words.contains("Use an NTAG"), sitting.words)
        check("whose turn it is stays in view, and is read out", sitting.words.contains("Card 1 of 4: Ana Silva") && sitting.spoken.last?.hasPrefix("Ana Silva: ") == true, "\(sitting.spoken.last ?? "")")
        check("with a sound", sitting.sounds == [.no])
        check("nothing's kept of it", number(bench, 0).isEmpty && !bench.undo.canUndo && classic.written.isEmpty)
        desk.takeAway()
        try? await Task.sleep(for: .milliseconds(150))
        check("it stays said once it's gone, and nobody's passed over", await sitting.says("MIFARE Classic 1K") && sitting.model.current == 0 && sitting.sounds == [.no])
        desk.put(CheckCard(.ntag215, "04000000000001", .locked))
        check("a locked one is said to be", await sitting.says("locked"))
        desk.takeAway()
        desk.put(CheckCard(.ntag215, "04000000000002", .worn))
        check("so is one that doesn't keep what's written", await sitting.says("didn’t read back the same"))
        check("which can be tried again", await wait(until: { sitting.model.way == .tryAgain }))
        let sounds = sitting.sounds.count
        await sitting.pressReturn()
        check("Return does, and says the same again", all(await wait(until: { sitting.model.stage != .working }), await sitting.says("didn’t read back the same")), "\(sounds) \(sitting.sounds.count)")
        desk.takeAway()
        desk.put(CheckCard(.ntag215, nil))
        check("one with a new number each time isn't used", await sitting.says("no number of its own"))
        desk.takeAway()
        desk.put(CheckCard(.ntag215, "04000000000003", .mute))
        check("one the reader can't make out says to lay it flat", await sitting.says("Lay it flat"))
        desk.takeAway()
        check("which goes when it does", await sitting.isAt(0, .waiting))

        // Taken away too soon, at each step there is.
        for (index, step) in [0, 2, 5, 9, 14].enumerated() {
            let card = CheckCard("04000000000A0\(index)")
            card.leave(after: step)
            desk.put(card)
            check("a card taken away after \(step) commands is asked for again", await sitting.says("taken away too soon"), sitting.state)
            check("and nothing's kept of it", number(bench, 0).isEmpty)
            desk.takeAway()
        }
        let early = CheckCard(cards[0])
        early.leave(after: 2)
        desk.put(early)
        _ = await sitting.says("Put it back on the reader")
        desk.takeAway()
        early.leave(after: nil)
        desk.put(early)
        check("put back, it's done", await sitting.isAt(0, .done) && early.written.last == "Ana Silva" && number(bench, 0) == cards[0])
        // Lost for an instant, as readers without contacts do.
        desk.takeAway()
        desk.put(early)
        try? await Task.sleep(for: .milliseconds(200))
        check("one that's back at once was never away", await sitting.isAt(0, .done) && !sitting.sounds.dropLast().contains(.yes), sitting.state)
        let lifted = CheckCard(cards[1])
        lifted.leave(after: 0)
        desk.takeAway()
        desk.put(lifted)
        try? await Task.sleep(for: .milliseconds(30))
        check("and one that's seen again on its way off is no mistake", sitting.sounds.last == .yes, sitting.state)
        desk.takeAway()
        check("and the next person comes", await sitting.isAt(1, .waiting))
        check("Escape stops", await { await sitting.pressEscape(); return await wait(until: { sitting.model.phase == .finished }) }())
        check("and says who isn't done", sitting.words.contains("1 of 4 cards is done.") && sitting.words.contains("These aren’t done:") && sitting.listed == ["Bo Chen: Not reached", "Cleo Marsh: Not reached", "Dev Rao: Not reached"], "\(sitting.words) \(sitting.listed)")
        await sitting.pressEscape()
        check("Escape closes that too", await wait(until: { sitting.sheet == nil }))
        check("one person's done is one undo step", { bench.undo.undo(); return !bench.undo.canUndo && number(bench, 0).isEmpty }())
    }

    static func checkSameCard() async {
        // Cleo has a card already, whose number is in the record.
        var people = people
        people[2].append("04C3000000000C")
        guard let sitting = await Sitting(design(people), choice: .badges(.all)) else { return }
        defer { sitting.end() }
        let desk = sitting.desk, bench = sitting.bench, model = sitting.model
        check("somebody who has a number is mentioned", await wait(until: { sitting.words.contains("already has something in “Card Number”") }), sitting.words)
        model.choice = .withoutNumber
        check("and can be left out", model.count == 3)
        model.choice = .badges(.all)
        // One that's there as it begins.
        let first = CheckCard(cards[0])
        desk.put(first)
        guard await sitting.start() else { return check("a batch begins", false, sitting.state) }
        check("a card that was there before is asked about", await sitting.says("If it’s for Ana Silva, use it."), sitting.state)
        check("without a sound", sitting.sounds.isEmpty)
        check("and not written until somebody says", first.written.isEmpty && number(bench, 0).isEmpty)
        await sitting.pressReturn()
        check("Return uses it", await sitting.isAt(0, .done) && first.written.last == "Ana Silva", sitting.state)
        desk.takeAway()
        _ = await sitting.isAt(1, .waiting)
        desk.put(first)
        check("the same card for the next person is noticed", await sitting.says("This is Ana Silva’s card, which is done."), sitting.state)
        check("and left as it was", first.written.last == "Ana Silva" && number(bench, 1).isEmpty)
        desk.takeAway()
        desk.put(CheckCard(cards[2]))
        check("so is one that's in somebody's record", await sitting.says("This card is Cleo Marsh’s"), sitting.state)
        await sitting.pressReturn()
        check("which can be used anyway", await sitting.isAt(1, .done) && number(bench, 1) == cards[2] && number(bench, 2).isEmpty, sitting.state)
        check("in one undo step", { bench.undo.undo(); let isBack = number(bench, 1).isEmpty && number(bench, 2) == cards[2]; bench.undo.redo(); return isBack && number(bench, 1) == cards[2] && number(bench, 2).isEmpty }())
        await FieldsCheck.endEvent()
        desk.takeAway()
        _ = await sitting.isAt(2, .waiting)
        desk.put(first)
        _ = await sitting.says("This is Ana Silva’s card")
        await sitting.pressReturn()
        check("one that was just done can be given to somebody else", await sitting.isAt(2, .done) && first.written.last == "Cleo Marsh" && number(bench, 2) == cards[0] && number(bench, 0).isEmpty, sitting.state)
        check("whose it was isn't done any more", sitting.outcomes[0] == .givenAway(to: "Cleo Marsh"))
        desk.takeAway()
        // Back to the last one, with another card.
        _ = await sitting.isAt(3, .waiting)
        await sitting.pressLeft()
        check("the left arrow does the last one again", await sitting.isAt(2, .waiting), sitting.state)
        let again = CheckCard("04C3000000001C")
        desk.put(again)
        check("with another card, whose number takes the first's place", await sitting.isAt(2, .done) && number(bench, 2) == "04C3000000001C" && again.written.last == "Cleo Marsh")
        let count = again.commandCount
        await sitting.pressLeft()
        check("again at once, with the card that's there", all(await wait(until: { again.commandCount > count + 8 }), await sitting.isAt(2, .done)), "\(count) \(again.commandCount)")
        desk.takeAway()
        _ = await sitting.isAt(3, .waiting)
        await sitting.pressRight()
        check("the right arrow skips one", await wait(until: { model.phase == .finished }) && sitting.outcomes[3] == .skipped, sitting.state)
        check("the end says what became of each", sitting.words.contains("2 of 4 cards are done.") && sitting.listed == ["Ana Silva: The card was used for Cleo Marsh", "Dev Rao: Skipped"], "\(sitting.words) \(sitting.listed)")
        check("Do the Rest goes on with them", all(await press("Do the Rest", in: sitting.sheet), await sitting.isAt(0, .waiting)), sitting.state)
        check("with a new card", all(await sitting.encode(CheckCard("04A1000000001A"), for: 0), await sitting.encode(CheckCard(cards[3]), for: 3)), sitting.state)
        check("until everybody's done", await wait(until: { model.phase == .finished }) && model.undone.isEmpty && Set((0..<4).map { number(bench, $0) }).count == 4, sitting.state)
    }

    static func checkUnplugged() async {
        guard let sitting = await Sitting(design(), readers: []) else { return }
        defer { sitting.end() }
        let desk = sitting.desk, model = sitting.model
        check("with no reader, it says to plug one in", await wait(until: { sitting.words.contains("No card reader is plugged in") }) && !model.canStart, sitting.words)
        desk.plugIn("Desk Reader")
        check("one that's plugged in is chosen by itself", await wait(until: { model.readerName == "Desk Reader" && model.canStart }))
        guard await sitting.start() else { return check("a batch begins", false, sitting.state) }
        check("the first card's done", all(await sitting.encode(CheckCard(cards[0]), for: 0), await sitting.isAt(1, .waiting)))
        desk.unplug("Desk Reader")
        check("a reader that's unplugged is said, with a sound", await sitting.isAt(1, .noReader) && sitting.sounds.last == .no && sitting.words.contains("Plug “Desk Reader” in again"), sitting.words)
        desk.plugIn("Desk Reader")
        check("plugged in again, it goes on where it was", await sitting.isAt(1, .waiting))
        // In the middle of a card.
        let card = CheckCard(cards[1])
        card.leave(after: 3)
        desk.put(card)
        _ = await wait { card.isAway }
        desk.unplug("Desk Reader")
        check("unplugged as a card's written, it isn't done", await sitting.isAt(1, .noReader) && number(sitting.bench, 1).isEmpty, sitting.state)
        card.leave(after: nil)
        desk.plugIn("Desk Reader", with: card)
        check("back with a card on it, it asks whose that is", await sitting.says("If it’s for Bo Chen, use it."), sitting.state)
        await sitting.pressReturn()
        check("and it can be used", await sitting.isAt(1, .done) && card.written.last == "Bo Chen")
        desk.unplug("Desk Reader")
        check("unplugged with a card that's done, the next person comes", await sitting.isAt(2, .noReader) && sitting.outcomes[1] == .done, sitting.state)
        desk.plugIn("Door Reader")
        check("another one can be used in its place", await wait(until: { ControlDriver.control("Choose Another Reader", in: sitting.sheet?.contentView) != nil }), sitting.words)
        model.readerName = "Door Reader"
        check("and it goes on there", all(await sitting.isAt(2, .waiting), await sitting.encode(CheckCard(cards[2]), for: 2), await sitting.isAt(3, .waiting)), sitting.state)
        // The window closes under it.
        sitting.window.close()
        check("a window that closes lets go of the readers", await wait(until: { ChipReaders.shared.readers.isEmpty }))
    }

    static func checkMissingKeys() async {
        let keys = SectorKeys.shared, missing = UUID()
        let design = design { recipe, _ in recipe.messages = []; recipe.sectors = [ChipSector(sector: 2, words: "{ID Number}", key: .kept(missing, name: "Front Door"))] }
        guard let sitting = await Sitting(design) else { return }
        defer { sitting.end() }
        let model = sitting.model
        check("a key that isn't on this Mac is named before anything begins", await wait(until: { sitting.words.contains("The key “Front Door” isn’t on this Mac.") }) && !model.canStart, sitting.words)
        await press("Add It…", in: sitting.sheet)
        guard await wait(until: { fields(in: sitting.sheet?.attachedSheet).count == 2 }), let asking = sitting.sheet?.attachedSheet else { return check("and can be added there", false) }
        check("under the name the badge has for it", fields(in: asking).first?.stringValue == "Front Door")
        await type("A0B1C2D3E4F5", in: asking, field: 1)
        FieldsCheck.post("\r", 36, in: asking)
        check("then it can begin", await wait(until: { sitting.sheet?.attachedSheet == nil && model.canStart }) && keys.key(missing)?.name == "Front Door")
        guard await sitting.start() else { return check("a batch begins", false, sitting.state) }
        let wrong = CheckCard(.classic1K, "A1000001", keys: [2: Data([1, 2, 3, 4, 5, 6])])
        sitting.desk.put(wrong)
        check("a key that doesn't open the sector is said", await sitting.says("The key chosen for sector 2 doesn’t open it") && wrong.writtenSectors.isEmpty)
        sitting.desk.takeAway()
        sitting.desk.put(CheckCard(.ntag215, "04000000000009"))
        check("so is a card with no sectors", await sitting.says("This card (NTAG 215) has no sectors.") && sitting.words.contains("Use a MIFARE Classic card."), sitting.words)
        sitting.desk.takeAway()
        let right = CheckCard(.classic1K, "A1000002", keys: [2: secret.bytes])
        check("the one it opens is written", await sitting.encode(right, for: 0) && right.writtenSectors == [2: "E-001"] && number(sitting.bench, 0) == "A1000002", sitting.state)
        check("no key's ever said", !tells(sitting.spoken.joined() + sitting.words, secret.bytes))
        model.stop()
        _ = await wait { model.phase == .finished }
        // The Keychain says no as the rest begin.
        (keys.store as? MemorySectorKeyStore)?.refuse(.locked)
        await press("Do the Rest", in: sitting.sheet)
        check("a Keychain that says no is said, and nothing begins", await wait(until: { model.startProblem?.contains("locked") == true }) && model.phase == .finished, model.startProblem ?? "nil")
        (keys.store as? MemorySectorKeyStore)?.refuse(nil)
        for key in keys.keys { try? await keys.delete(key.id) }
    }

    static func checkNobody() async {
        // The same for everybody.
        var design = design([]) { recipe, _ in recipe = ChipRecipe(messages: [ChipMessage(words: "https://example.com/visit")]) }
        guard let sitting = await Sitting(design) else { return }
        check("a badge without records is the same for everybody", sitting.model.choice == .badges(.design) && sitting.model.canStart && !sitting.model.choices.contains(.withoutNumber), "\(sitting.model.choices)")
        sitting.model.copies = 2
        check("it can be put on many", await sitting.start() && sitting.words.contains("Put a card on the reader.") && sitting.words.contains("Card 1 of 2"), sitting.words)
        let one = CheckCard(.ntag213, nil), two = CheckCard(.ntag213, "04000000000012")
        check("whatever their numbers", all(await sitting.encode(one, for: 0), await sitting.encode(two, for: 1)) && one.written == ["https://example.com/visit"] && two.written == one.written, sitting.state)
        check("and changes nothing in the badge", await wait(until: { sitting.model.phase == .finished }) && !sitting.bench.undo.canUndo && sitting.bench.design == design)
        sitting.end()

        design.chip?.messages[0].words = "https://example.com/{ID Number}"
        guard let sitting = await Sitting(design) else { return }
        check("but not when there are fields in it", await wait(until: { sitting.words.contains("nobody’s record yet") }) && !sitting.model.canStart, sitting.words)
        sitting.end()

        // Something empty, and something no card takes.
        var blank = Self.design([["Ana Silva", ""], ["Bo Chen", "E\n002"], ["Cleo Marsh", "E-003"]])
        blank.chip?.messages.removeLast()
        guard let sitting = await Sitting(blank) else { return }
        check("what can't be written is said before it begins", await wait(until: { sitting.words.contains("Bo Chen’s card can’t be written.") && sitting.words.contains("empty for 1 of 3 people") }), sitting.words)
        check("and again when their turn comes, before there's a card", all(await sitting.start(), await sitting.says("Ana Silva’s ID Number is empty.")), sitting.state)
        await sitting.pressReturn()
        check("somebody can have one without it", await sitting.isAt(0, .waiting), sitting.state)
        let card = CheckCard(cards[0])
        check("which is written so", await sitting.encode(card, for: 0) && card.written == ["https://example.com/badge/"], "\(card.written) \(sitting.state)")
        check("a link that isn't one can only be skipped", await sitting.says("Bo Chen’s card can’t be written.") && sitting.model.way == nil, sitting.state)
        await sitting.pressRight()
        check("and is", await sitting.isAt(2, .waiting) && sitting.outcomes[1] == .skipped, sitting.state)
        // Somebody deletes the record meanwhile, in another window.
        sitting.bench.controller.editData("Delete Record") { $0.records.remove(at: 2) }
        check("a record that's gone is said to be", await sitting.encode(CheckCard(cards[2]), for: 2) && sitting.outcomes[2] == .notInBadge, sitting.state)
        sitting.end()
    }

    static func checkStopping() async {
        guard let sitting = await Sitting(design()), await sitting.start() else { return check("a batch begins", false) }
        let card = CheckCard(cards[0])
        sitting.desk.put(card)
        _ = await wait { sitting.model.stage == .working }
        sitting.model.stop()
        check("stopped as a card's written, that one's finished first", await wait(until: { sitting.model.phase == .finished }) && sitting.outcomes == [.done, nil, nil, nil] && card.written.count == 2 && number(sitting.bench, 0) == cards[0],
              sitting.state)
        sitting.end()

        guard let other = await Sitting(design()), await other.start() else { return check("another batch begins", false) }
        let left = CheckCard(.ntag215, cards[1], pace: .milliseconds(20))
        other.desk.put(left)
        _ = await wait { left.writeCount > 0 }
        let isWriting = left.written.isEmpty
        other.window.close()
        check("a window that closes leaves no card half written", all(isWriting, await wait(until: { left.written.count == 2 })), "\(left.writeCount) \(left.written.count)")
        try? await Task.sleep(for: .milliseconds(200))
        check("and lets go of the readers", ChipReaders.shared.readers.isEmpty)
        check("and isn't doing anything any more", other.model.stage == .working && other.model.phase == .encoding && other.outcomes.allSatisfy { $0 == nil }, other.state)
        other.desk.putAway()
        // Nothing's remembered of whose card was whose once it's closed.
        guard let last = await Sitting(design(), readers: ["One", "Two"]) else { return }
        last.desk.put(CheckCard(cards[0]), on: "Two")
        check("with two readers there's a choice", last.model.readerName == "One" && ControlDriver.control("Reader", in: last.sheet?.contentView) != nil, ControlDriver.outline(of: last.sheet?.contentView))
        last.end()
    }

    static func checkMany() async {
        let people = (0..<5_000).map { ["Person \($0)", $0 == 4_321 ? "E\n\($0)" : "E-\($0)", String(format: "%08X", $0)] }, design = design(people)
        let sheet = SmartCardSheetModel(design: design, shown: nil), start = Date()
        async let looking: Void = sheet.check(sheet.subject)
        let model = EncodeCardsModel(run: BadgeRun(design: design, assets: AssetStore()))
        let made = Date().timeIntervalSince(start)
        var longest = 0.0, last = Date()
        while model.report == nil || sheet.report == nil, Date().timeIntervalSince(start) < 30 {
            try? await Task.sleep(for: .milliseconds(5))
            longest = max(longest, Date().timeIntervalSince(last))
            last = Date()
        }
        await looking
        check("5,000 people are looked at without holding a sheet up", made < 0.5 && longest < 0.5, String(format: "%.2f s, %.2f s", made, longest))
        check("and the one that can't be written is found", model.report?.failures == 1 && model.report?.firstFailure?.title == "Person 4321" && sheet.report?.failures == 1 && sheet.report?.count == 5_000, "\(String(describing: model.report))")
        model.close()
    }
}
#endif
