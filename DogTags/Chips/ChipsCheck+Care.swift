#if DEBUG
import AppKit
import DogTagsKit

// Whose card is whose: what can go wrong between two batches, or with a hand that's quicker than the screen.

extension ChipsCheck {
    /// Encode Smart Cards without its sheet, on the desk's readers.
    private static func model(_ design: BadgeDesign, keys: SectorKeys = SectorKeys(store: MemorySectorKeyStore())) async -> EncodeCardsModel {
        let model = EncodeCardsModel(run: BadgeRun(design: design, assets: AssetStore()), keys: keys)
        (model.settling, model.waking) = (.milliseconds(60), .milliseconds(250))
        await model.open()
        _ = await wait { model.reader != nil }
        return model
    }

    /// Begins, and waits until it's looked at what's on the reader.
    private static func begin(_ model: EncodeCardsModel, again: Bool = false) async {
        if again { await model.doTheRest() } else { await model.start() }
        try? await Task.sleep(for: .milliseconds(100))
    }

    private static func isAt(_ model: EncodeCardsModel, _ person: Int, _ stage: EncodeCardsModel.Stage) async -> Bool {
        await wait(10) { model.phase == .encoding && model.current == person && model.stage == stage }
    }

    private static func says(_ model: EncodeCardsModel, _ words: String) async -> Bool {
        await wait(10) { if case let .problem(problem) = model.stage { "\(problem.title) \(problem.detail)".contains(words) } else { false } }
    }

    static func checkCare() async {
        await checkClosedAsItBegins()
        await checkTwoBatches()
        await checkQuickHands()
        await checkTakenNumbers()
        await checkDoneAgain()
        await checkStrayFields()
    }

    /// The Keychain can wait on somebody for as long as they like, and the sheet can be gone by the time it answers.
    private static func checkClosedAsItBegins() async {
        let store = SlowKeyStore(), keys = SectorKeys(store: store), desk = CheckDesk("Desk Reader"), id = UUID()
        defer { desk.putAway() }
        try? store.keep(SectorKey(id: id, name: "Doors"), .factory)
        func sectors(_ people: [[String]]) -> BadgeDesign { design(people) { recipe, _ in recipe = ChipRecipe(sectors: [ChipSector(sector: 2, words: "{Full Name}", key: .kept(id, name: "Doors"))]) } }
        let first = await model(sectors([["Ana Silva", "E-001"]]), keys: keys)
        store.isSlow = true
        let starting = Task { await first.start() }
        check("it waits for the Keychain", await wait(until: { store.isWaiting && first.isStarting }))
        first.close()
        store.isSlow = false
        await starting.value
        check("closed meanwhile, it never begins", first.phase == .settingUp, "\(first.phase)")

        let second = await model(sectors([["Bo Chen", "E-002"]]), keys: keys)
        await begin(second)
        let card = CheckCard(.classic1K, "A1000001")
        check("the next batch asks for its first card", await isAt(second, 0, .waiting))
        // As long as the one before would take to know the reader's back.
        try? await Task.sleep(for: .milliseconds(400))
        desk.put(card)
        check("which is written for its own person", await isAt(second, 0, .done) && card.writtenSectors == [2: "Bo Chen"], "\(card.writtenSectors)")
        try? await Task.sleep(for: .milliseconds(300))
        check("and for nobody from the one before", card.writtenSectors == [2: "Bo Chen"] && first.doneCount == 0, "\(card.writtenSectors) \(first.people.map(\.outcome))")
        second.close()
        first.close()
    }

    /// Two badges' windows can each have the sheet open, and there's one card on the reader.
    private static func checkTwoBatches() async {
        let desk = CheckDesk("Desk Reader")
        defer { desk.putAway() }
        let first = await model(design([["Ana Silva", "E-001"], ["Bo Chen", "E-002"]])), second = await model(design([["Cleo Marsh", "E-003"]]))
        await begin(first)
        _ = await isAt(first, 0, .waiting)
        await begin(second)
        check("a second batch can't begin beside another", second.phase == .settingUp && second.startProblem?.contains("another badge") == true, "\(second.phase) \(second.startProblem ?? "nil")")
        let card = CheckCard(cards[0])
        desk.put(card)
        _ = await isAt(first, 0, .done)
        try? await Task.sleep(for: .milliseconds(300))
        check("a card is one person's, whoever else is waiting for one", card.written == ["https://example.com/badge/E-001", "Ana Silva"] && second.doneCount == 0, "\(card.written)")
        desk.takeAway()
        _ = await isAt(first, 1, .waiting)
        first.stop()
        _ = await wait { first.phase == .finished }
        await begin(second)
        check("once the first has stopped, it can", await isAt(second, 0, .waiting) && second.startProblem == nil, "\(second.phase)")
        await begin(first, again: true)
        check("and then the first waits for it", first.phase == .finished && first.startProblem?.contains("another badge") == true)
        second.close()
        await begin(first, again: true)
        check("until it's closed", await isAt(first, 1, .waiting), "\(first.phase)")
        first.close()
    }

    /// "Use It Anyway" is about the card it was asked of.
    private static func checkQuickHands() async {
        var people = people
        people[2].append("04C3000000000C")
        let desk = CheckDesk("Desk Reader"), model = await model(design(people))
        defer { desk.putAway() }
        await begin(model)
        let first = CheckCard(cards[0]), third = CheckCard(cards[2])
        desk.put(first)
        _ = await isAt(model, 0, .done)
        desk.takeAway()
        _ = await isAt(model, 1, .waiting)
        desk.put(first)
        check("a card that's somebody's is asked about", await says(model, "This is Ana Silva’s card"), "\(model.stage)")
        model.act()
        desk.takeAway()
        try? await Task.sleep(for: .milliseconds(100))
        desk.put(third)
        check("another put down in its place is asked about too", await says(model, "This card is Cleo Marsh’s") && third.written.isEmpty, "\(model.stage) \(third.written)")
        desk.takeAway()
        desk.put(first)
        _ = await says(model, "This is Ana Silva’s card")
        model.act()
        check("and the one that was asked about can be used", await isAt(model, 1, .done) && first.written.last == "Bo Chen", "\(first.written)")
        model.close()
    }

    /// A number typed or brought in from a file can be written another way than a card's is.
    private static func checkTakenNumbers() async {
        var people = people
        people[2].append("04c3000000000c")
        let bench = FieldsCheck.Bench(design(people)), records = bench.design.data.records, field = bench.field("Card Number")!.id
        defer { bench.end() }
        bench.controller.keepChipNumber("04C3000000000C", in: field, of: records[1].id, takingFrom: [records[2].id])
        check("a number's taken out of somebody's record however it's written there", number(bench, 1) == "04C3000000000C" && number(bench, 2).isEmpty, "\((0..<4).map { number(bench, $0) })")
        bench.controller.keepChipNumber("04D4000000000D", in: field, of: records[3].id, takingFrom: [records[1].id])
        check("and another number is left there", number(bench, 1) == "04C3000000000C" && number(bench, 3) == "04D4000000000D")
    }

    private static func checkDoneAgain() async {
        let desk = CheckDesk("Desk Reader"), model = await model(design())
        defer { desk.putAway() }
        await begin(model)
        for person in 0..<4 {
            _ = await isAt(model, person, .waiting)
            if person == 0 { model.skip() } else {
                desk.put(CheckCard(cards[person]))
                _ = await isAt(model, person, .done)
                desk.takeAway()
            }
        }
        check("everybody but the first is done", await wait(10, until: { model.phase == .finished }) && model.undone.map(\.id) == [0], "\(model.people.map(\.outcome))")
        await begin(model, again: true)
        _ = await isAt(model, 0, .waiting)
        check("nobody from before is offered to be done again in place of the first", !model.canDoAgain && model.againName == nil, model.againName ?? "nil")
        model.again()
        try? await Task.sleep(for: .milliseconds(100))
        check("and whoever's done stays done", model.undone.map(\.id) == [0], "\(model.people.map(\.outcome))")
        model.close()

        // Cards that are the same for everybody aren't anybody's.
        let same = await self.model(design([]) { recipe, _ in recipe = ChipRecipe(messages: [ChipMessage(words: "https://example.com/visit")]) }), card = CheckCard(cards[0])
        same.copies = 2
        await begin(same)
        desk.put(card)
        _ = await isAt(same, 0, .done)
        desk.takeAway()
        _ = await isAt(same, 1, .waiting)
        desk.put(card)
        check("a card that's put down twice is said to be done, and not to be somebody's", await says(same, "This card is done already.") && !same.title.contains("person"), same.title)
        same.close()
    }

    /// A field that was deleted, or misspelled, leaves its name in braces on everybody's card.
    private static func checkStrayFields() async {
        let bench = FieldsCheck.Bench(design() { recipe, _ in recipe.messages[1].words = "{Full Nmae}, {ID Number}" })
        defer { bench.end() }
        let desk = CheckDesk("Desk Reader")
        defer { desk.putAway() }
        bench.window.dtEncodeChips(nil)
        _ = await wait { EncodeCardsModel.latest?.canStart == true && bench.window.window?.attachedSheet != nil }
        check("a name in braces that no field has is said before anything begins", await wait(5, until: { ControlDriver.words(in: bench.window.window?.attachedSheet?.contentView).contains("There’s no field called “Full Nmae”") }),
              ControlDriver.words(in: bench.window.window?.attachedSheet?.contentView))
        if let sheet = bench.window.window?.attachedSheet { FieldsCheck.press("\u{1B}", 53, in: sheet) }
        _ = await wait(5) { bench.window.window?.attachedSheet == nil }
        EncodeCardsModel.latest?.close()

        // One that a newer version works out is as empty here.
        var newer = design() { recipe, _ in recipe.messages[1].words = "Until {Expires}" }
        var expires = DataField(name: "Expires", kind: .computed)
        expires.formula = nil
        newer.data.fields.append(expires)
        let people = ChipPeople(newer)
        check("a field this version can't work out counts as empty", people.emptyFields(for: newer.data.records[0]) == ["Expires"] && people.strayNames.isEmpty
              && ChipReport(people, records: newer.data.records, data: newer.data)?.blanks == 4, "\(people.emptyFields(for: newer.data.records[0]))")
    }
}

/// Keys that take as long to come as somebody takes to answer macOS.
private nonisolated final class SlowKeyStore: SectorKeyStore {
    private let store = MemorySectorKeyStore(), state = Locked((isSlow: false, isWaiting: false))
    var isTemporary: Bool { true }
    var isSlow: Bool {
        get { state.withLock { $0.isSlow } }
        set { state.withLock { $0.isSlow = newValue } }
    }
    var isWaiting: Bool { state.withLock { $0.isWaiting } }

    func keys() throws -> [SectorKey] { try store.keys() }
    func secret(_ id: UUID) throws -> SectorSecret? {
        while isSlow {
            state.withLock { $0.isWaiting = true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return try store.secret(id)
    }
    func keep(_ key: SectorKey, _ secret: SectorSecret) throws { try store.keep(key, secret) }
    func remove(_ id: UUID) throws { try store.remove(id) }
}
#endif
