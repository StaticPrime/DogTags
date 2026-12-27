import Foundation
import Testing
@testable import DogTagsKit

/// What a badge says about its smart card, with each person's details, and in its file.
@Suite struct ChipRecordTests {
    typealias S = ChipSamples
    private let context = RecordSamples.context()
    private static let fields = [DataField(name: "Full Name"), DataField(name: "ID Number"), DataField(name: "Expires", kind: .date), DataField(name: "Card Number"),
                                 DataField(name: "Label", kind: .computed, formula: .combined("{Full Name} {ID Number}"))]
    private var ids: [FieldID] { Self.fields.map(\.id) }

    private func design(_ chip: ChipRecipe, _ values: [String] = ["Ana Silva", "000123", "2028-12-31"]) -> BadgeDesign {
        BadgeDesign(data: RecordSamples.data(Self.fields, [values]), chip: chip)
    }

    /// Every use there is of a field. No card takes all of it.
    private func everyUse() -> ChipRecipe {
        ChipRecipe(numberField: ids[3], numberFormat: .decimal,
                   messages: [ChipMessage(words: "example.org/{id number}?until={Expires}"), ChipMessage(kind: .text, words: "{Full Name}, until {Expires}")],
                   sectors: [ChipSector(sector: 2, words: "{ID Number}={Expires|yyMM}")])
    }

    private func onlyMessages() -> ChipRecipe {
        var recipe = everyUse()
        recipe.sectors = []
        return recipe
    }

    // MARK: One person's

    /// Links and sectors come out the same on every Mac, and text the way people here read it.
    @Test func detailsGoInItsWords() throws {
        let design = design(everyUse())
        for (locale, day) in [("en_US", "Dec 31, 2028"), ("de_DE", "31.12.2028")] {
            let chip = try #require(design.merged(with: design.data.records[0], context: RecordSamples.context(locale)).chip)
            #expect(chip.messages.map(\.words) == ["example.org/000123?until=2028-12-31", "Ana Silva, until \(day)"])
            #expect(chip.sectors.map(\.words) == ["000123=2812"])
            // Nothing else about it changes.
            #expect(chip.messages.map(\.id) == design.chip?.messages.map(\.id) && chip.numberField == ids[3] && chip.numberFormat == .decimal && chip.sectors[0].sector == 2)
        }
        #expect(BadgeDesign(data: design.data).merged(with: design.data.records[0], context: context).chip == nil)
    }

    /// What somebody's details are after "name=" in a link is all of it theirs: "R&D" doesn't end there, and "7#2" isn't 7, who's somebody else.
    @Test(arguments: [
        ("example.org/?dept={Full Name}&id={ID Number}", "https://example.org/?dept=R%26D&id=7%232%2B1"), ("mailto:ana@example.org?subject={Full Name} {ID Number}", "mailto:ana@example.org?subject=R%26D%207%232%2B1"),
        ("sms:+15550100?body={Full Name}", "sms:+15550100?body=R%26D"), ("example.org/a{ID Number}?b=1&{Full Name}={Full Name}", "https://example.org/a7#2+1?b=1&R&D=R&D"),
        // Before that, it can be the end of an address, or all of it, and stays as it's typed.
        ("example.org/{Full Name}", "https://example.org/R&D"), ("example.org/?{Full Name}", "https://example.org/?R&D"), ("example.org/#a={Full Name}", "https://example.org/#a=R&D"),
        ("example.org/?a=1#{Full Name}", "https://example.org/?a=1#R&D"), ("{Card Number}", "https://example.org/?a=b&c=d#e"), ("{Card Number}?x={Full Name}", "https://example.org/?a=b&c=d#e?x=R&D")
    ])
    func detailsStayWholeInALink(_ words: String, _ address: String) throws {
        let design = design(ChipRecipe(messages: [ChipMessage(words: words), ChipMessage(kind: .text, words: words)], sectors: [ChipSector(words: words)]), ["R&D", "7#2+1", "", "https://example.org/?a=b&c=d#e"])
        let chip = try #require(design.merged(with: design.data.records[0], context: context).chip)
        #expect(chip.messages[0].address == address)
        // Only a link's.
        #expect(!chip.messages[1].words.contains("%26") && !chip.sectors[0].words.contains("%26"))
    }

    /// From a card on the reader to a card written, as one step after another.
    @Test func aNumberCanGoInWhatsWritten() async throws {
        var design = design(ChipRecipe(numberField: ids[3], messages: [ChipMessage(words: "https://example.org/card/{Card Number}")]))
        #expect(design.problems(for: design.data.records[0], context: context).isEmpty)
        let card = SimulatedChip(.ntag213, number: S.number), session = ChipSession(card)
        let (field, value) = try #require(design.chipNumber(from: try await session.identify()))
        design.data.records[0][field] = value
        let recipe = try #require(design.merged(with: design.data.records[0], context: context).chip)
        try await session.write(recipe, key: S.noKeys)
        #expect(await card.messages?.map(\.words) == ["https://example.org/card/04A1B2C3D4E5F6"])
    }

    // MARK: Fields

    @Test func fieldsInItAreInUse() {
        let design = design(everyUse())
        #expect(design.usedFields == Array(Self.fields.prefix(4)))
        #expect(self.design(ChipRecipe(numberField: ids[3])).usedFields.map(\.name) == ["Card Number"])
        // Through a computed one, and one that isn't there.
        #expect(self.design(S.text("{Label}{Nobody}")).usedFields.map(\.name) == ["Full Name", "ID Number", "Label"])
        #expect(self.design(ChipRecipe(numberField: UUID())).usedFields.isEmpty)
        #expect(design.chipUses(of: ids[1]) == [.chip] && design.chipUses(of: ids[3]) == [.chipNumber] && design.chipUses(of: ids[4]).isEmpty && design.chipUses(of: UUID()).isEmpty)
    }

    @Test func renamingAFieldReachesIt() {
        let design = design(everyUse()), renamed = design.renamingField(ids[1], to: "Badge").renamingField(ids[3], to: "Chip")
        #expect(renamed.chip?.messages.map(\.words) == ["example.org/{Badge}?until={Expires}", "{Full Name}, until {Expires}"])
        #expect(renamed.chip?.sectors.map(\.words) == ["{Badge}={Expires|yyMM}"] && renamed.chip?.numberField == ids[3])
        // A name that's taken changes nothing.
        #expect(design.renamingField(ids[1], to: "Expires") == design)
    }

    @Test func removingAFieldLetsGoOfIt() {
        let design = design(everyUse()), removed = design.removingField(ids[3])
        #expect(removed.chip?.numberField == nil && removed.chip?.messages == design.chip?.messages)
        // Words that name one stay as they were typed.
        #expect(design.removingField(ids[1]).chip == design.chip)
        // With nothing left to read or write, there's no recipe.
        #expect(self.design(ChipRecipe(numberField: ids[3])).removingField(ids[3]).chip == nil)
    }

    @Test func theFieldSheetSaysWhatItsFor() throws {
        let design = design(everyUse(), ["Ana Silva", "000123", "2028-12-31", "04A1"])
        var draft = FieldDraft(design)
        #expect(draft.uses(of: ids[1]) == [.chip, .field("Label")] && draft.uses(of: ids[3]) == [.chipNumber])
        #expect(draft.deletionWarning(for: ids[1]) == "It’s used by what’s written to the smart card and the field “Label”. 1 record has a value for it, which will be deleted. "
            + "Where it’s named, {ID Number} stays as typed.")
        #expect(draft.deletionWarning(for: ids[3]) == "It’s used by the smart card’s number. 1 record has a value for it, which will be deleted.")
        draft.rename(ids[1], to: "Badge")
        draft.setKind(.picture, of: ids[3])
        let applied = draft.applied(to: design, context: context)
        #expect(applied.chip?.sectors.map(\.words) == ["{Badge}={Expires|yyMM}"] && applied.chip?.numberField == nil)
        // One that can still be typed in keeps it.
        var other = FieldDraft(design)
        other.setKind(.number, of: ids[3])
        #expect(other.applied(to: design, context: context).chip?.numberField == ids[3])
    }

    // MARK: Problems

    private func problems(_ chip: ChipRecipe, _ values: [String] = ["Ana Silva", "000123", "2028-12-31"]) -> [RecordProblem] {
        let design = design(chip, values)
        return design.problems(for: design.data.records[0], context: context)
    }

    @Test func whatsMissingIsFound() {
        #expect(problems(onlyMessages()).isEmpty && problems(ChipRecipe()).isEmpty && problems(everyUse()).map(\.kind) == [.chip(.messagesAndSectors)])
        let empty = problems(onlyMessages(), ["Ana Silva", "", "2028-12-31"])
        #expect(empty.map(\.kind) == [.emptyField(ids[1])] && empty.map(\.message) == ["Ana Silva’s ID Number is empty."])
        #expect(empty.allSatisfy { $0.layer == nil && $0.matters(on: [.back]) && $0.matters(on: [.front]) && !$0.matters(on: []) })
        #expect(problems(S.text("{Full Nmae}")).map(\.kind) == [.unknownField("Full Nmae")])
        #expect(design(everyUse()).problems(for: BadgeRecord(), on: [], context: context).isEmpty)
    }

    @Test func whatCantBeWrittenIsFound() throws {
        let link = problems(S.links("{Full Name}"))
        #expect(link.map(\.kind) == [.chip(.badLink("It isn’t a web address, a phone number or an email address."))])
        #expect(link.first?.message == "Ana Silva’s smart card can’t be written. A link can’t be opened by a phone. It isn’t a web address, a phone number or an email address.")
        #expect(problems(S.text("{Full Name}"), [String(repeating: "x", count: 900)]).map(\.kind) == [.chip(.tooLong(count: 910, most: 868))])
        let sectors = ChipRecipe(messages: [ChipMessage(kind: .text, words: "x")], sectors: [ChipSector(words: "{ID Number}"), ChipSector(words: "7"), ChipSector(sector: 40, words: "7")])
        #expect(problems(sectors, ["Ana", String(repeating: "7", count: 49)]).map(\.kind)
            == [.chip(.sectorTooLong(sector: 1, count: 49, most: 48)), .chip(.badSector(40)), .chip(.messagesAndSectors)])
        // With something wrong, what's empty isn't gone into.
        #expect(problems(S.links("https://{ID Number}"), ["Ana", ""]).map(\.kind) == [.chip(.badLink("It doesn’t say which site."))])
    }

    /// A card's number is read before anything's written, so it isn't missing, and there's room to be left for it.
    @Test func theCardsNumberIsntMissing() {
        #expect(problems(ChipRecipe(numberField: ids[3], messages: [ChipMessage(words: "tel:{Card Number}")])).isEmpty)
        #expect(problems(ChipRecipe(messages: [ChipMessage(words: "example.org/{Card Number}")])).map(\.kind) == [.emptyField(ids[3])])
        // Shown on the card, it is.
        var design = design(ChipRecipe(numberField: ids[3], messages: [ChipMessage(words: "example.org/{Card Number}")]))
        design.front.layers = [RecordSamples.text("{Card Number}")]
        #expect(design.problems(for: design.data.records[0], context: context).map(\.kind) == [.emptyField(ids[3])])
        // Somebody with no name isn't called by a number that was made up.
        var nameless = self.design(ChipRecipe(numberField: ids[3], messages: [ChipMessage(words: "{ID Number}")]), ["", "", "", ""])
        nameless.data.fields.swapAt(0, 3)
        #expect(nameless.problems(for: nameless.data.records[0], context: context).first?.message.hasPrefix("Record 1’s") == true)
    }

    @Test func itsOnTheChipsSide() {
        func side(_ front: [ZoneKind], _ back: [ZoneKind]?) -> SideKind {
            BadgeDesign(front: CardSide(zones: front.map { Zone(kind: $0) }), back: back.map { CardSide(zones: $0.map { Zone(kind: $0) }) }).chipSide
        }
        #expect(side([], nil) == .front && side([.contactChip], []) == .front && side([], [.magneticStripe]) == .front && side([.contactChip], [.contactChip]) == .front)
        #expect(side([.magneticStripe], [.contactChip]) == .back)
    }

    @Test func onePersonsProblemsCanBeAskedFor() {
        let design = design(ChipRecipe()), ana = design.data.records[0]
        #expect(design.data.chipProblems(onlyMessages(), for: ana, context: context).isEmpty)
        #expect(design.data.chipProblems(S.links("{Card Number}"), for: ana, context: context) == [.emptyField(ids[3])])
    }

    @Test func recipesSayWhichCardsTakeThem() {
        #expect(ChipRecipe(numberField: UUID()).kinds == ChipKind.writable && S.links("example.org").kinds == [.ntag213, .ntag215, .ntag216, .ultralight])
        #expect(S.links("example.org").messageSize == 16 && ChipRecipe().messageSize == 0 && S.links("Ana Silva").messageSize == 0)
        #expect(S.text(String(repeating: "x", count: 50)).kinds == [.ntag213, .ntag215, .ntag216] && S.text(String(repeating: "x", count: 200)).kinds == [.ntag215, .ntag216])
        #expect(S.text(String(repeating: "x", count: 600)).kinds == [.ntag216] && S.text(String(repeating: "x", count: 900)).kinds.isEmpty && S.links("x").kinds.isEmpty)
        func sectors(_ sectors: Int...) -> [ChipKind] { ChipRecipe(sectors: sectors.map { ChipSector(sector: $0, words: "7") }).kinds }
        #expect(sectors(1, 15) == [.classic1K, .classic4K] && sectors(1, 16) == [.classic4K] && sectors(40).isEmpty)
    }

    @Test func thousandsAreQuick() {
        let data = RecordSamples.data(Self.fields, (0..<5_000).map { ["Person \($0)", "\($0)", "2028-12-31"] }), design = BadgeDesign(data: data, chip: everyUse())
        var found = 0
        let seconds = WorkTimer.seconds { for record in data.records { found += design.problems(for: record, context: context).count } }
        // Its messages and its sector don't go on one card, which is all that's wrong.
        #expect(found == 5_000 && seconds < 3, "\(seconds) s")
    }

    // MARK: Words

    private static let errors: [ChipError] = [.cardGone, .wrongKind(.classic1K), .wrongKind(.ntag213), .wrongKind(.other(nil)), .wrongKind(.other("FeliCa")), .tooLong(count: 1_200, most: 868),
                                              .tooLong(count: 200, most: 137), .tooLong(count: 200, most: 0), .badLink("It’s empty."), .sectorTooLong(sector: 3, count: 60, most: 48), .badSector(40),
                                              .sectorsOverlap(3), .messagesAndSectors, .wrongKey(sector: 3), .missingKey("Doors"), .missingKey(" "), .isLocked, .notKept, .refused(0x6A81), .refused(0)]

    /// Each says what to do, in plain words.
    @Test(arguments: errors) func errorsSayWhatToDo(_ error: ChipError) {
        let words = error.localizedDescription
        #expect(words.hasSuffix(".") && words.count < 200 && !words.contains("  ") && !words.contains("Optional") && !words.contains("ChipError"))
        #expect(!["NDEF", "APDU", "UID", "ATR", "TLV", "byte 0", "'"].contains(where: words.contains))
    }

    @Test func errorsReadWell() {
        #expect(ChipError.refused(0x6A81).localizedDescription == "The reader couldn’t do that with this card (6A81). Lay the card flat in the middle of the reader, and try again.")
        #expect(ChipError.tooLong(count: 1_200, most: 868).localizedDescription.hasSuffix("Make them shorter: no card has more."))
        #expect(ChipKind.writable.map(\.title) == ["NTAG 213", "NTAG 215", "NTAG 216", "MIFARE Ultralight", "MIFARE Classic 1K", "MIFARE Classic 4K", "MIFARE DESFire"])
        #expect(ChipKind.other("FeliCa").title == "FeliCa" && ChipKind.other(nil).title == "Another kind of card")
    }

    // MARK: The file

    private func read(_ design: BadgeDesign) throws -> BadgeDesign { try BadgeFile.read(try BadgeFile.write(design, assets: AssetStore(), includesPreview: false)).design }

    @Test func recipesAreKeptInTheFile() throws {
        var recipe = everyUse()
        recipe.sectors.append(ChipSector(sector: 33, block: 14, words: "7", key: .kept(UUID(), name: "Front Door"), isKeyB: true))
        let design = design(recipe)
        #expect(try read(design) == design)
        for chip in [nil, ChipRecipe(), ChipRecipe(numberField: ids[3])] {
            var other = design
            other.chip = chip
            #expect(try read(other) == other)
        }
    }

    /// The badge has a key's name, and never the key, even in a file that somebody put one in.
    @Test func keysAreNeverInTheFile() throws {
        let json = #"{"sectors":[{"sector":3,"words":"7","key":"\#(UUID().uuidString)","keyName":"Doors","keyBytes":"A0A1A2A3A4A5"}]}"#
        let recipe = try JSONDecoder().decode(ChipRecipe.self, from: Data(json.utf8)), written = String(decoding: try JSONEncoder().encode(recipe), as: UTF8.self)
        #expect(written.contains("Doors") && !written.contains("A0A1A2"))
    }

    /// Badges from before there were smart cards open with none.
    @Test func olderFilesHaveNone() throws {
        let old = Data(#"{"formatVersion":4,"orientation":"portrait","stripe":{"track2":"7"}}"#.utf8)
        let contents = try BadgeFile.read(try FormatTestFile.archive([("badge.json", old)]))
        #expect(contents.design.chip == nil && contents.design.stripe?.track2 == "7" && !contents.isFromNewerVersion)
    }

    /// What can be read of a damaged recipe is kept, and words whose place can't be read aren't put anywhere else.
    @Test func damagedRecipesAreReadSafely() throws {
        func recipe(_ json: String) throws -> ChipRecipe? { try JSONDecoder().decode(BadgeDesign.self, from: Data(#"{"formatVersion":5,"chip":\#(json)}"#.utf8)).chip }
        for json in ["7", "[]", "\"x\"", "null", "true"] { #expect(try recipe(json) == nil) }
        #expect(try recipe("{}") == ChipRecipe())
        #expect(try recipe(#"{"numberField":"x","numberFormat":"octal","messages":{},"sectors":7}"#) == ChipRecipe())
        let messages = try #require(try recipe(#"{"messages":[7,{"kind":"song","words":"a"},{"words":7},null,{"kind":"link","words":"b.cd"}]}"#)).messages
        #expect(messages.map(\.words) == ["a", "", "b.cd"] && messages.map(\.kind) == [.text, .text, .link])
        let json = #"{"sectors":[{"sector":"4","words":"a"},{"sector":4,"block":1e300,"words":"b"},{"sector":4.5,"words":"c"},{"sector":9223372036854775807,"block":-9223372036854775808,"words":"d"},{"words":"e"}]}"#
        let damaged = try #require(try recipe(json))
        #expect(damaged.sectors.map(\.words) == ["d", "e"] && damaged.problems == [.badSector(.max)] && damaged.kinds.isEmpty)
        // One whose key can't be read isn't opened with the key everybody knows.
        let keyless = try #require(try recipe(#"{"sectors":[{"words":"a","key":"?","keyName":"Doors"},{"words":"b","key":7}]}"#))
        #expect(keyless.sectors.count == 2 && keyless.sectors.allSatisfy { $0.key != .factory })
        #expect(throws: ChipError.missingKey("Doors")) { try ChipPlan(ChipRecipe(sectors: [keyless.sectors[0]])) { _ in nil } }
        // Two with one id each get their own.
        let id = UUID().uuidString, twins = try #require(try recipe(#"{"messages":[{"id":"\#(id)"},{"id":"\#(id)"}],"sectors":[{"id":"\#(id)"},{"id":"\#(id)"}]}"#))
        #expect(Set(twins.messages.map(\.id) + twins.sectors.map(\.id)).count == 4 && twins.messages[0].id.uuidString == id)
        let many = try #require(try recipe(#"{"sectors":[\#(Array(repeating: #"{"words":"7"}"#, count: 3_000).joined(separator: ","))]}"#))
        #expect(many.sectors.count == ChipRecipe.mostEntries && many.problems.count == ChipRecipe.mostEntries - 1)
    }
}
