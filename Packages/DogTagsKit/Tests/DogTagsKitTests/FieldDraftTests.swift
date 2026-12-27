import Foundation
import Testing
@testable import DogTagsKit

struct FieldDraftTests {
    private typealias S = RecordSamples

    /// A badge with a field of most kinds, used in every way a field can be, and three people.
    private struct Badge {
        let first = DataField(name: "First Name"), last = DataField(name: "Last Name"), role = DataField(name: "Type")
        let issued = DataField(name: "Issued", kind: .date), photo = DataField(name: "Photo", kind: .picture)
        let number = DataField(name: "ID Number", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 4, next: 3))
        let full: DataField, expires: DataField
        var design: BadgeDesign

        init() {
            full = DataField(name: "Full Name", kind: .computed, formula: .combined("{First Name} {Last Name}"))
            expires = DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: issued.id, years: 1, months: 0, days: 0))
            let fields = [first, last, role, issued, photo, number, full, expires]
            var data = BadgeData(fields: fields)
            let typed = [first.id, last.id, role.id, issued.id, number.id]
            let people = [["Ana", "Silva", "Visitor", "2026-05-01", "E-0001"], ["Bo", "Chen", "Staff", "2026-06-01", "E-0002"], ["Chidi", "Okafor", "Staff", "", ""]]
            for person in people {
                var record = BadgeRecord()
                for (id, value) in zip(typed, person) { record[id] = value }
                data.records.append(record)
            }
            data.records[0].pictures[photo.id] = S.picture()
            var name = S.text("{First Name} {last name|upper}")
            name.name = "Name"
            var code = S.code("{ID Number}")
            code.name = "Barcode"
            let stripe = S.layer(.shape(ShapeContent(kind: .rectangle)), name: "Stripe", rule: VisibilityRule(conditions: [RuleCondition(field: role.id, test: .equals, value: "Visitor")]))
            let picture = S.layer(.placeholder(PlaceholderContent(field: photo.id)), name: "Photo")
            var expiry = S.text("Until {Expires}")
            expiry.name = "Expiry"
            design = BadgeDesign(front: CardSide(layers: [name, S.layer(.group(GroupContent(layers: [stripe])), name: "Group"), picture]),
                                 back: CardSide(layers: [code, expiry]))
            design.data = data
        }

        func text(_ draft: FieldDraft, _ record: Int = 0) -> [String] {
            let design = draft.applied(to: design, context: S.context())
            let merged = design.merged(with: design.data.records[record], context: S.context())
            return merged.sides.flatMap { merged[$0].allLayers }.compactMap { $0.text?.string ?? $0.barcode?.value }
        }
    }

    // MARK: Names

    @Test func namesHaveToBeUsableAndTheirOwn() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        #expect(draft.canApply && !draft.isChanged)
        for (name, words) in [("", "Give the field a name."), ("  ", "Give the field a name."), ("A{b}", "{, } or |"), ("A|b", "{, } or |"), ("A\nb", "one line"),
                              ("Last Name", "Another field is called “Last Name”."), ("last name ", "Capitals don’t make a different name."),
                              (String(repeating: "x", count: 81), "80 characters")] {
            draft.rename(badge.first.id, to: name)
            #expect(draft.nameProblems[badge.first.id]?.contains(words) == true, "“\(name)”: \(draft.nameProblems[badge.first.id] ?? "no problem")")
            #expect(draft.firstProblem == badge.first.id && !draft.canApply)
            #expect(draft.applied(to: badge.design) == badge.design)
        }
        // Whichever took the name last is the one to change.
        #expect(draft.nameProblems.count == 1)
        draft.rename(badge.first.id, to: " Given Name ")
        #expect(draft.canApply)
        #expect(draft.applied(to: badge.design).data.fields[0].name == "Given Name")
    }

    @Test func renamingReachesEveryUse() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        // As it's typed, a letter at a time.
        for name in ["Last Nam", "Last", "", "S", "Sur", "First Name", "Surname"] { draft.rename(badge.last.id, to: name) }
        #expect(draft.field(badge.full.id)?.formula == .combined("{First Name} {Surname}"))
        let design = draft.applied(to: badge.design)
        #expect(design.front.layers[0].text?.string == "{First Name} {Surname|upper}")
        #expect(badge.text(draft) == ["Ana SILVA", "E-0001", "Until May 1, 2027"])
        #expect(design.data.records == badge.design.data.records)
    }

    @Test func namesTypedOnTheWayCatchNothingElse() {
        var badge = Badge()
        badge.design.data.fields[6].formula = .combined("{First Name} {L} {Last Name}")
        badge.design.front.layers[0].text?.string = "{L}{Last Name}"
        var draft = FieldDraft(badge.design)
        for name in ["L", "La", "Las"] { draft.rename(badge.last.id, to: name) }
        #expect(draft.field(badge.full.id)?.formula == .combined("{First Name} {L} {Las}"))
        #expect(draft.applied(to: badge.design).front.layers[0].text?.string == "{L}{Las}")
    }

    @Test func namesCanBeSwapped() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        draft.rename(badge.first.id, to: "Last Name")
        #expect(draft.nameProblems[badge.first.id] != nil && draft.nameProblems[badge.last.id] == nil)
        draft.rename(badge.last.id, to: "First Name")
        #expect(draft.canApply)
        #expect(draft.field(badge.full.id)?.formula == .combined("{Last Name} {First Name}"))
        let design = draft.applied(to: badge.design)
        #expect(design.front.layers[0].text?.string == "{Last Name} {First Name|upper}")
        #expect(badge.text(draft)[0] == "Ana SILVA")
        #expect(design.merged(with: design.data.records[0], context: S.context()).data.fields.map(\.name).prefix(2) == ["Last Name", "First Name"])
    }

    @Test func aNameFreedByAnotherFieldIsFollowed() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        draft.rename(badge.last.id, to: "Type")
        #expect(draft.field(badge.full.id)?.formula == .combined("{First Name} {Last Name}"))
        draft.remove(badge.role.id)
        #expect(draft.canApply && draft.field(badge.full.id)?.formula == .combined("{First Name} {Type}"))
        #expect(badge.text(draft)[0] == "Ana SILVA")
    }

    // MARK: Adding, deleting and moving

    @Test func fieldsAreAddedMovedAndDeleted() throws {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        let added = draft.add(), second = draft.add(.date)
        #expect(draft.fields.suffix(2).map(\.name) == ["New Field", "New Field 2"] && draft.canApply && draft.isChanged)
        draft.reorder([second, added] + badge.design.data.fields.map(\.id))
        draft.remove(badge.role.id)
        let design = draft.applied(to: badge.design)
        #expect(design.data.fields.prefix(3).map(\.id) == [second, added, badge.first.id])
        #expect(design.data.field(id: badge.role.id) == nil)
        #expect(design.data.records.allSatisfy { $0.values[badge.role.id] == nil })
        // The rule was only about the field that went.
        #expect(design.front.allLayers.first { $0.name == "Stripe" }?.rule == nil)
        // Deleted and nothing else: the engine's own way of doing it.
        var alone = FieldDraft(badge.design)
        alone.remove(badge.photo.id)
        #expect(alone.applied(to: badge.design) == badge.design.removingField(badge.photo.id))
    }

    @Test func fieldsThatCameInMeanwhileAreKept() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        draft.rename(badge.last.id, to: "Site")
        var current = badge.design
        let site = DataField(name: "Site")
        current.data.fields.append(site)
        current.front.layers.append(S.text("{Site}"))
        let design = draft.applied(to: current)
        #expect(design.data.fields.count == badge.design.data.fields.count + 1)
        #expect(design.data.field(id: site.id)?.name == "Site 2" && design.data.field(id: badge.last.id)?.name == "Site")
        #expect(design.front.layers.last?.text?.string == "{Site 2}" && design.front.layers[0].text?.string == "{First Name} {Site|upper}")
    }

    @Test func theMagneticStripeIsAUseToo() {
        var badge = Badge()
        badge.design.stripe = MagneticStripe(track1: "{Last Name}^{ID Number}", track2: "{id number}", track3: "{Issued|yyyyMMdd}")
        var draft = FieldDraft(badge.design)
        #expect(draft.uses(of: badge.number.id) == [.barcode(layer: "Barcode", side: .back), .stripe([.one, .two])])
        #expect(draft.uses(of: badge.issued.id) == [.stripe([.three]), .field("Expires")] && draft.uses(of: badge.role.id).count == 1)
        #expect(draft.deletionWarning(for: badge.number.id) == "It’s used by “Barcode” on the back and tracks 1 and 2 of the magnetic stripe. "
            + "2 records have a value for it, which will be deleted. Where it’s named, {ID Number} stays as typed.")
        #expect(draft.deletionWarning(for: badge.issued.id)?.contains("used by track 3 of the magnetic stripe and the field “Expires”.") == true)
        // Names swapped between fields, and a field that goes.
        draft.rename(badge.last.id, to: "ID Number")
        draft.rename(badge.number.id, to: "Last Name")
        draft.remove(badge.issued.id)
        let design = draft.applied(to: badge.design)
        #expect(design.stripe == MagneticStripe(track1: "{ID Number}^{Last Name}", track2: "{Last Name}", track3: "{Issued|yyyyMMdd}"))
        #expect(design.merged(with: design.data.records[0]).stripe == MagneticStripe(track1: "Silva^E-0001", track2: "E-0001", track3: "{Issued|yyyyMMdd}"))
    }

    @Test func usesSayWhere() {
        let badge = Badge(), draft = FieldDraft(badge.design)
        #expect(draft.uses(of: badge.last.id) == [.text(layer: "Name", side: .front), .field("Full Name")])
        #expect(draft.uses(of: badge.role.id) == [.rule(layer: "Stripe", side: .front)])
        #expect(draft.uses(of: badge.photo.id) == [.placeholder(layer: "Photo", side: .front)])
        #expect(draft.uses(of: badge.number.id) == [.barcode(layer: "Barcode", side: .back)])
        #expect(draft.uses(of: badge.issued.id) == [.field("Expires")])
        #expect(draft.uses(of: badge.full.id).isEmpty)
    }

    @Test func whatNamedADeletedFieldKeepsItsLastName() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        draft.rename(badge.first.id, to: "Given")
        // A name that can't be used isn't the one that stays.
        draft.rename(badge.first.id, to: "Given{")
        #expect(draft.uses(of: badge.first.id).count == 2)
        #expect(draft.deletionWarning(for: badge.first.id)?.hasSuffix("Where it’s named, {First Name} stays as typed.") == true)
        draft.rename(badge.first.id, to: "Given")
        #expect(draft.deletionWarning(for: badge.first.id)?.hasSuffix("Where it’s named, {Given} stays as typed.") == true)
        draft.remove(badge.first.id)
        // Another field can take the name it had to begin with, and isn't put where the deleted one was.
        draft.rename(badge.last.id, to: "First Name")
        let design = draft.applied(to: badge.design, context: S.context())
        #expect(design.front.layers.first?.text?.string == "{Given} {First Name|upper}")
        #expect(design.data.field(named: "Full Name")?.formula == .combined("{Given} {First Name}"))
        #expect(design.data.fields.count == badge.design.data.fields.count - 1 && design.data.field(id: badge.last.id)?.name == "First Name")
        #expect(badge.text(draft).first == "{Given} SILVA")
    }

    @Test func deletingSaysWhatGoesWithIt() throws {
        var badge = Badge()
        var draft = FieldDraft(badge.design)
        #expect(draft.deletionWarning(for: badge.last.id) == "It’s used by “Name” on the front and the field “Full Name”. "
            + "3 records have a value for it, which will be deleted. Where it’s named, {Last Name} stays as typed.")
        #expect(draft.deletionWarning(for: badge.photo.id) == "It’s used by “Photo” on the front. 1 record has a picture for it, which will be deleted.")
        #expect(draft.deletionWarning(for: badge.full.id) == nil)
        #expect(draft.deletionWarning(for: draft.add()) == nil)

        let columns = [ColumnMapping(column: 0, header: "ID", field: badge.number.id), ColumnMapping(column: 1, header: "Last", field: badge.last.id)]
        badge.design.data.source = LinkedSource(fileName: "staff.csv", options: ImportOptions(columns: columns, mode: .update(matching: badge.number.id, removesMissing: false)))
        draft = FieldDraft(badge.design)
        #expect(draft.deletionWarning(for: badge.number.id)?.contains("The link to “staff.csv” goes with it, because its rows are matched by this field.") == true)
        #expect(draft.deletionWarning(for: badge.last.id)?.contains("It’s no longer read from “staff.csv”.") == true)
        draft.remove(badge.number.id)
        #expect(draft.applied(to: badge.design).data.source == nil)
    }

    // MARK: Kinds

    @Test func changingKindsKeepsWhatItCan() {
        var badge = Badge()
        let first = badge.first.id, issued = badge.issued.id
        for (index, value) in ["5/1/2026", "soon", "June 3, 2026"].enumerated() { badge.design.data.records[index][first] = value }
        var draft = FieldDraft(badge.design)
        #expect(draft.kindWarning(for: first, to: .date) == nil)
        draft.setKind(.date, of: first)
        #expect(draft.unreadCount(of: first, context: S.context()) == 1)
        #expect(draft.applied(to: badge.design, context: S.context()).data.records.map { $0[first] } == ["2026-05-01", "soon", "2026-06-03"])
        // And back again, as if nothing had happened.
        draft.setKind(.text, of: first)
        #expect(!draft.isChanged && draft.applied(to: badge.design) == badge.design)
        draft.setKind(.text, of: issued)
        #expect(draft.applied(to: badge.design, context: S.context()).data.records.map { $0[issued] } == ["May 1, 2026", "Jun 1, 2026", ""])
    }

    @Test func aKindThatKeepsNothingSaysSoFirst() {
        var badge = Badge()
        badge.design.data.source = LinkedSource(fileName: "staff.csv", options: ImportOptions(columns: [ColumnMapping(column: 0, field: badge.first.id)]))
        var draft = FieldDraft(badge.design)
        #expect(draft.kindWarning(for: badge.first.id, to: .computed) == "3 records have a value for it, which will be deleted. "
            + "The link to “staff.csv” goes with it, because nothing else is read from the file.")
        var linked = badge.design
        linked.data.source?.fileName = "staff in hr"
        linked.data.source?.database = .mySQL
        #expect(FieldDraft(linked).kindWarning(for: badge.first.id, to: .computed)?.hasSuffix("The link to “staff in hr” goes with it, because nothing else is read from the database.") == true)
        #expect(draft.kindWarning(for: badge.photo.id, to: .text) == "1 record has a picture for it, which will be deleted.")
        draft.setKind(.computed, of: badge.first.id)
        // Said once.
        #expect(draft.kindWarning(for: badge.first.id, to: .picture) == nil)
        draft.setKind(.text, of: badge.photo.id)
        let design = draft.applied(to: badge.design)
        #expect(design.data.source == nil && design.data.records.allSatisfy { $0.values[badge.first.id] == nil && $0.pictures.isEmpty })
        #expect(design.front.layers[2].placeholder?.field == nil)
    }

    @Test func recordsWithoutANumberAreGivenOne() {
        var badge = Badge()
        // Someone was already given the next by hand.
        badge.design.data.records[1][badge.number.id] = "e-0003"
        var draft = FieldDraft(badge.design)
        draft.setNumbered(true, badge.number.id)
        var design = draft.applied(to: badge.design)
        #expect(design.data.records.map { $0[badge.number.id] } == ["E-0001", "e-0003", "E-0004"])
        #expect(design.data.field(id: badge.number.id)?.serial?.next == 5)
        // A new serial number starts with everyone.
        draft = FieldDraft(badge.design)
        let locker = draft.add(.serial, named: "Locker")
        draft.setSerial(SerialFormat(digits: 99, next: -4, step: 0), of: locker)
        #expect(draft.field(locker)?.serial == SerialFormat(digits: 30, next: 0, step: 1))
        draft.setSerial(SerialFormat(digits: 2, next: 10, step: 10), of: locker)
        design = draft.applied(to: badge.design)
        #expect(design.data.records.map { $0[locker] } == ["10", "20", "30"])
        draft.setNumbered(false, locker)
        #expect(draft.applied(to: badge.design).data.records.allSatisfy { $0[locker].isEmpty })
    }

    @Test func settingsProblemsAreExplained() {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        #expect(draft.fields.allSatisfy { draft.settingsProblem(of: $0.id) == nil })
        draft.setFormula(.combined("{Full Name}"), of: badge.full.id)
        #expect(draft.settingsProblem(of: badge.full.id)?.contains("worked out from itself") == true)
        draft.setFormula(.combined("{Photo}"), of: badge.full.id)
        #expect(draft.settingsProblem(of: badge.full.id)?.contains("holds pictures") == true)
        draft.setFormula(.combined("{Nick} {Pet}"), of: badge.full.id)
        #expect(draft.settingsProblem(of: badge.full.id) == "There’s no field called “Nick” or “Pet”.")
        draft.setFormula(.combined(" "), of: badge.full.id)
        #expect(draft.settingsProblem(of: badge.full.id) != nil && draft.canApply)
        draft.setFormula(.dateAfter(field: badge.first.id, years: 1, months: 0, days: 0), of: badge.expires.id)
        #expect(draft.settingsProblem(of: badge.expires.id)?.contains("isn’t a date field") == true)
        draft.remove(badge.issued.id)
        draft.setFormula(badge.expires.formula!, of: badge.expires.id)
        #expect(draft.settingsProblem(of: badge.expires.id)?.contains("is gone") == true)
    }

    // MARK: How values are written

    @Test func fieldsHaveAWayToBeWrittenOnTheCard() throws {
        let badge = Badge()
        var draft = FieldDraft(badge.design)
        draft.setFormat("MMM yyyy", of: badge.expires.id)
        #expect(badge.text(draft)[2] == "Until May 2027")
        #expect(draft.settingsProblem(of: badge.expires.id) == nil)
        // Only the card follows it: lists and barcodes keep the whole date, and a token's own format comes first.
        var design = draft.applied(to: badge.design)
        design.front.layers[0].text?.string = "{Expires|yyyy}"
        design.back?.layers[0].barcode?.value = "{Expires}"
        let merged = design.merged(with: design.data.records[0], context: S.context()), expires = try #require(design.data.field(id: badge.expires.id))
        #expect(merged.front.layers[0].text?.string == "2027" && merged.back?.layers[0].barcode?.value == "2027-05-01")
        #expect(design.data.displayValue(of: expires, in: design.data.records[0], context: S.context()) == "May 1, 2027")
        draft.setFormat("bogus!", of: badge.expires.id)
        #expect(draft.settingsProblem(of: badge.expires.id)?.contains("isn’t a way to write a date") == true && badge.text(draft)[2] == "Until May 1, 2027")
        draft.setFormat("  ", of: badge.expires.id)
        #expect(!draft.isChanged)
        draft.setFormat("yyyy", of: badge.first.id)
        #expect(!draft.isChanged)
        // It's kept in a file, and left out of one when there's none.
        let coded = try JSONEncoder().encode(DataField(name: "Day", kind: .date, format: "MM/yyyy"))
        #expect(try JSONDecoder().decode(DataField.self, from: coded).format == "MM/yyyy")
        #expect(!String(decoding: try JSONEncoder().encode(DataField(name: "Day", kind: .date)), as: UTF8.self).contains("format"))
    }

    @Test func formatChoicesShowThemselves() {
        let context = S.context()
        #expect(DataField(name: "Expires", kind: .date).formatChoices(context: context).map(\.example)
            == ["Dec 24, 2026", "12/24/26", "December 24, 2026", "Dec 2026", "12/2026", "2026-12-24", "2026"])
        #expect(DataField(name: "Today", kind: .computed).formatChoices(context: context).count == 7)
        #expect(DataField(name: "Floor", kind: .number).formatChoices(context: context).map(\.example) == ["1234", "001234", "1,234", "1,234.00"])
        #expect(DataField(name: "Name").formatChoices().isEmpty && DataField(name: "Full", kind: .computed, formula: .combined("x")).formatChoices().isEmpty)
        #expect(DataField(name: "Day", kind: .date).canUse("d MMM") && !DataField(name: "Day", kind: .date).canUse("0000") && !DataField(name: "Name").canUse("upper"))
    }

    @Test func anExampleStandsInForAPerson() {
        let badge = Badge()
        let example = badge.design.data.exampleRecord(context: S.context())
        let merged = badge.design.merged(with: example, context: S.context())
        #expect(merged.front.layers[0].text?.string == "First Name LAST NAME" && merged.back?.layers[0].barcode?.value == "E-0003")
        #expect(merged.front.layers[2].placeholder != nil)
    }
}
