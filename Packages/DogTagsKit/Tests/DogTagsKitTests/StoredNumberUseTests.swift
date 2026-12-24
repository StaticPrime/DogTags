import Foundation
import Testing
@testable import DogTagsKit

/// Numbers kept in one form, wherever the screens show, find or change them.
struct StoredNumberUseTests {
    private let german = ValueContext(date: Date(timeIntervalSince1970: 1_800_000_000), locale: Locale(identifier: "de_DE"), timeZone: .gmt)
    private let rate = DataField(name: "Rate", kind: .number), name = DataField(name: "Name")

    private func badge(_ field: DataField, _ values: [String]) -> BadgeDesign {
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [name, field], records: values.enumerated().map { BadgeRecord(values: [name.id: "Person \($0)", field.id: $1]) })
        return design
    }

    @Test func aNumberIsFoundAsItsShownAndAsItsKept() {
        let data = badge(rate, ["1250.5", "3"]).data
        var search = RecordSearch()
        search.update(to: data, context: german)
        #expect(search.matches("1250,5") == [data.records[0].id])
        #expect(search.matches("1250.5") == [data.records[0].id])
    }

    @Test func rowsFindTheirRecordsByNumbersWrittenTheLocalesWay() {
        let data = badge(rate, ["1250.5", "3.25"]).data
        let table = DataTable(rows: [["Rate", "Name"], ["1.250,5", "Ana Silva"], ["9,75", "Bo Chen"]].map { $0.map { TableCell($0) } })
        var plan = ImportPlan(table, data: data, context: german)
        plan.send(column: 0, to: rate.id)
        plan.key = rate.id
        plan.updates = true
        let (after, result) = plan.apply(context: german)
        #expect(result.updated == 1 && result.added == 1)
        #expect(after.records.map { $0[rate.id] } == ["1250.5", "3.25", "9.75"])
    }

    @Test func aFieldMadeANumberKeepsNumbersAndOneMadeTextShowsThem() {
        let text = DataField(id: rate.id, name: "Rate")
        var draft = FieldDraft(badge(text, ["1.250,50", "3,25", "soon"]))
        draft.setKind(.number, of: rate.id)
        #expect(draft.unreadCount(of: rate.id, context: german) == 1)
        let design = draft.applied(to: draft.design, context: german)
        #expect(design.data.records.map { $0[rate.id] } == ["1250.50", "3.25", "soon"])

        var back = FieldDraft(design)
        back.setKind(.text, of: rate.id)
        #expect(back.applied(to: design, context: german).data.records.map { $0[rate.id] } == ["1250,50", "3,25", "soon"])
    }

    @Test func aFormulaFromANewerVersionIsExplainedAndKept() throws {
        let json = #"{"id":"\#(rate.id.uuidString)","name":"Badge Age","kind":"computed","formula":{"type":"moonPhase"}}"#
        let field = try JSONDecoder().decode(DataField.self, from: Data(json.utf8))
        var draft = FieldDraft(badge(field, []))
        #expect(draft.settingsProblem(of: field.id)?.contains("newer version") == true)
        // Changed to another kind and back, it has the file's own formula again.
        draft.setKind(.text, of: field.id)
        draft.setKind(.computed, of: field.id)
        draft.rename(field.id, to: "Age")
        #expect(draft.field(field.id)?.hasUnknownFormula == true)
        draft.setFormula(.today, of: field.id)
        #expect(draft.settingsProblem(of: field.id) == nil)
    }
}
