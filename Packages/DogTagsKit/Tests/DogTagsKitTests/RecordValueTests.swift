import Foundation
import Testing
@testable import DogTagsKit

/// Values worked out from records: computed fields, merged text and titles.
@Suite struct RecordValueTests {
    private let context = RecordSamples.context()

    // MARK: Computed fields

    @Test func datesAreCountedFromOthers() {
        let issued = DataField(name: "Issued", kind: .date)
        let expires = DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: issued.id, years: 1, months: 1, days: 1))
        let visitor = DataField(name: "Visit Ends", kind: .computed, formula: .dateAfter(field: nil, years: 0, months: 0, days: 7))
        let renewal = DataField(name: "Renewal", kind: .computed, formula: .dateAfter(field: expires.id, years: 0, months: -1, days: 0))
        let data = RecordSamples.data([issued, expires, visitor, renewal], [["2026-01-31"], [""], ["soon"], ["1/31/2026"]])
        func values(_ record: Int) -> [String] { data.fields.map { data.value(of: $0, in: data.records[record], context: context) } }
        #expect(values(0) == ["2026-01-31", "2027-03-01", "2026-12-31", "2027-02-01"])
        #expect(values(1) == ["", "", "2026-12-31", ""] && values(2) == ["soon", "", "2026-12-31", ""])
        // A date typed before the field was one still counts.
        #expect(values(3) == ["1/31/2026", "2027-03-01", "2026-12-31", "2027-02-01"])
        #expect(data.displayValue(of: expires, in: data.records[0], context: context) == "Mar 1, 2027")
        #expect(data.displayValue(of: issued, in: data.records[2], context: context) == "soon")
    }

    @Test func aDateCountedFromAFieldThatsGoneIsEmpty() {
        let expires = DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: UUID(), years: 1, months: 0, days: 0))
        let data = RecordSamples.data([expires], [[]])
        #expect(data.value(of: expires, in: data.records[0], context: context).isEmpty)
    }

    @Test func combinedTextUsesOtherFields() {
        let first = DataField(name: "First"), last = DataField(name: "Last"), born = DataField(name: "Born", kind: .date)
        let sorted = DataField(name: "Sorted", kind: .computed, formula: .combined("{LAST|upper}, {first} ({Born|yyyy}) {Nobody}"))
        let label = DataField(name: "Label", kind: .computed, formula: .combined("<{Sorted}> {Born}"))
        let data = RecordSamples.data([label, sorted, first, last, born], [["", "", "Ana", "Silva", "1990-05-01"]])
        #expect(data.value(of: label, in: data.records[0], context: context) == "<SILVA, Ana (1990) {Nobody}> May 1, 1990")
    }

    @Test func fieldsThatUseThemselvesAreEmpty() {
        let ids = (0..<5).map { _ in UUID() }
        let fields = [
            DataField(id: ids[0], name: "A", kind: .computed, formula: .combined("a{B}")),
            DataField(id: ids[1], name: "B", kind: .computed, formula: .combined("b{C}")),
            DataField(id: ids[2], name: "C", kind: .computed, formula: .combined("c{A}{A}")),
            DataField(id: ids[3], name: "D", kind: .computed, formula: .combined("d{D}")),
            DataField(id: ids[4], name: "E", kind: .computed, formula: .combined("e{A}{D}!")),
            DataField(name: "F", kind: .computed, formula: .combined("f{E}")),
        ]
        let data = RecordSamples.data(fields, [[]])
        #expect(fields.map { data.value(of: $0, in: data.records[0], context: context) } == ["", "", "", "", "e!", "fe!"])
        let own = UUID(), day = DataField(id: own, name: "Day", kind: .computed, formula: .dateAfter(field: own, years: 1, months: 0, days: 0))
        let days = RecordSamples.data([day], [[]])
        #expect(days.value(of: day, in: days.records[0], context: context).isEmpty)
    }

    /// A damaged file can chain or double fields any number of times.
    @Test func longChainsAndDoublingFieldsAreSafe() {
        var chain = [DataField(name: "F0", kind: .computed, formula: .combined("x"))]
        for index in 1..<5_000 { chain.append(DataField(name: "F\(index)", kind: .computed, formula: .combined("{F\(index - 1)}"))) }
        let chained = RecordSamples.data(chain, [[]])
        #expect(chained.value(of: chain[4_999], in: chained.records[0], context: context) == "x")

        var doubling = [DataField(name: "F0")]
        for index in 1..<80 { doubling.append(DataField(name: "F\(index)", kind: .computed, formula: .combined("{F\(index - 1)}{F\(index - 1)}"))) }
        let doubled = RecordSamples.data(doubling, [["é1"]])
        #expect(doubled.value(of: doubling[3], in: doubled.records[0], context: context) == String(repeating: "é1", count: 8))
        #expect(doubled.value(of: doubling[79], in: doubled.records[0], context: context).utf8.count <= RecordReader.longestMerge)
        let empty = RecordSamples.data(doubling, [[""]])
        #expect(empty.value(of: doubling[79], in: empty.records[0], context: context).isEmpty)

        var ring = (0..<5_000).map { DataField(name: "F\($0)", kind: .computed, formula: .combined("{F\(($0 + 1) % 5_000)}")) }
        ring.append(DataField(name: "Out", kind: .computed, formula: .combined("out {F7}")))
        let ringed = RecordSamples.data(ring, [[]])
        #expect(ringed.value(of: ring[5_000], in: ringed.records[0], context: context) == "out ")
    }

    /// A formula being edited is worked out as it is, before the badge has it.
    @Test func aFieldStillBeingSetUpIsWorkedOut() {
        let name = DataField(name: "Name"), data = RecordSamples.data([name], [["Ana"]])
        var greeting = DataField(name: "Greeting", kind: .computed, formula: .combined("Hi {Name}"))
        #expect(data.value(of: greeting, in: data.records[0], context: context) == "Hi Ana")
        var with = data
        with.fields.append(greeting)
        greeting.formula = .combined("Bye {Name}")
        #expect(with.value(of: greeting, in: data.records[0], context: context) == "Bye Ana")
        #expect(with.value(of: with.fields[1], in: data.records[0], context: context) == "Hi Ana")
    }

    // MARK: Merged text

    @Test func tokensBecomeValues() {
        let photo = DataField(name: "Photo", kind: .picture)
        var data = RecordSamples.data([DataField(name: "Name"), DataField(name: "ID", kind: .serial), DataField(name: "Expires", kind: .date), photo],
                                      [["Ana Silva", "000124", "2026-12-24"]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        let text = data.merging("{name|upper} #{ID} until {Expires|MMM yyyy}; {Expires}{Photo}{Nothing}{", for: data.records[0], context: context)
        #expect(text == "ANA SILVA #000124 until Dec 2026; Dec 24, 2026{Nothing}{")
        #expect(data.merging("No tokens", for: data.records[0], context: context) == "No tokens")
    }

    @Test func valuesArentLookedAtForTokens() {
        let data = RecordSamples.data(["Name", "ID"], [["{ID}", "7"], ["{", "}"], ["{Name", "}"]])
        #expect(data.merging("{Name}/{ID}", for: data.records[0], context: context) == "{ID}/7")
        #expect(data.merging("{Name}ID{ID}", for: data.records[1], context: context) == "{ID}")
        #expect(data.merging("{Name}{ID}", for: data.records[2], context: context) == "{Name}")
    }

    @Test func enormousValuesAreCutShort() {
        let data = RecordSamples.data(["Name"], [[String(repeating: "é", count: 500_000)]])
        let text = data.merging("a{Name}b{Name}c", for: data.records[0], context: context)
        #expect(text.hasPrefix("aé") && text.hasSuffix("bc") && text.utf8.count <= RecordReader.longestMerge + 3)
    }

    // MARK: Titles

    private func title(_ names: [String], _ values: [String]) -> String {
        let data = RecordSamples.data(names, [values])
        let title = data.title(of: data.records[0], context: context)
        #expect(data.titles(context: context) == [title])
        return title
    }

    @Test func recordsAreCalledByTheirNames() {
        #expect(title(["ID", "Name"], ["7", "Ana Silva"]) == "Ana Silva")
        #expect(title(["Department", "FULL NAME"], ["Security", "Ana Silva"]) == "Ana Silva")
        #expect(title(["Display-Name", "First Name"], ["Ana S.", "Ana"]) == "Ana S.")
        #expect(title(["ID", "Last Name", "First Name"], ["7", "Silva", "Ana"]) == "Ana Silva")
        #expect(title(["Surname", "Given Name"], ["Silva", "Ana"]) == "Ana Silva")
        #expect(title(["Full Name", "First", "Last"], ["", "Ana", "Silva"]) == "Ana Silva")
        #expect(title(["First", "Last"], ["", "Silva"]) == "Silva")
        #expect(title(["Name", "Department"], [" ", "Security"]) == "Security")
        #expect(title(["A", "B"], ["", ""]) == "Record 1" && title([], []) == "Record 1")
        #expect(title(["Name"], [" Ana\n Silva "]) == "Ana Silva")
        #expect(title(["Name"], [String(repeating: "Ana ", count: 100_000)]).count <= 200)
    }

    @Test func aComputedNameIsATitle() {
        let fields = [DataField(name: "First"), DataField(name: "Last"), DataField(name: "Name", kind: .computed, formula: .combined("{Last}, {First}"))]
        let data = RecordSamples.data(fields, [["Ana", "Silva"]])
        #expect(data.title(of: data.records[0], context: context) == "Silva, Ana")
    }

    @Test func recordsWithNothingAreNumbered() {
        let photo = DataField(name: "Name", kind: .picture), number = DataField(name: "Age", kind: .number)
        let data = RecordSamples.data([photo, number], [["", "1"], ["", "2"], ["", "3"]])
        #expect(data.title(of: data.records[2], context: context) == "Record 3")
        #expect(data.titles(context: context) == ["Record 1", "Record 2", "Record 3"])
        #expect(data.title(of: BadgeRecord(), context: context) == "Record 4")
    }
}
