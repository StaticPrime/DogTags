import Foundation
import Testing
@testable import DogTagsKit

/// Deciding where a table's columns go.
@Suite struct ImportPlanTests {
    private let context = RecordSamples.context()
    private let staff = RecordSamples.table([["Emp #", "Full Name", "Department", "Issued", ""], ["1001", "Ana Silva", "Research", "12/24/2026", ""],
                                             ["1002", "Bo Chen", "Security", "soon", ""], ["1003", "Cy Diaz", "Research", "", ""]])

    private func plan(_ table: DataTable, _ data: BadgeData = BadgeData(), hasHeader: Bool? = nil) -> ImportPlan {
        ImportPlan(table, data: data, hasHeader: hasHeader, context: context)
    }

    private func values(_ data: BadgeData) -> [[String]] { data.records.map { record in data.fields.map { record[$0.id] } } }

    @Test func anEmptyBadgeGetsAFieldForEachColumn() {
        let plan = plan(staff)
        #expect(plan.hasHeader && plan.rowCount == 3 && plan.problem == nil && !plan.updates)
        #expect(plan.columns.map(\.title) == ["Emp #", "Full Name", "Department", "Issued"])
        #expect(plan.columns[2].samples == ["Research", "Security"] && plan.columns[3].samples == ["12/24/2026", "soon"])
        #expect(plan.fields.map(\.name) == ["Emp #", "Full Name", "Department", "Issued"] && plan.fields.map(\.kind) == [.number, .text, .text, .text])
        #expect(plan.key == plan.columns[0].field && plan.keyChoices.count == 4)
        let (data, result) = plan.apply(context: context)
        #expect(result.added == 3 && result.warnings.isEmpty && values(data)[0] == ["1001", "Ana Silva", "Research", "12/24/2026"])
    }

    @Test func theFileComingInAgainUpdates() {
        let first = plan(staff).apply(context: context).data
        var changed = staff
        changed.rows[2][2] = TableCell("Front Desk")
        changed.rows.append(["1004", "Di Eck", "Security", ""].map { TableCell($0) })
        var again = plan(changed, first)
        #expect(again.updates && again.key == first.fields[0].id && again.fields.count == 4 && again.columns.allSatisfy { $0.destination != .nowhere })
        let (data, result) = again.apply(context: context)
        #expect((result.added, result.updated, result.unchanged) == (1, 1, 2) && data.records.prefix(3).map(\.id) == first.records.map(\.id))
        again.updates = false
        #expect(again.apply(context: context).result.added == 4)
        // Other people's file, with no one in it who's here already.
        #expect(!plan(RecordSamples.table([["Emp #", "Full Name"], ["2001", "Flo Gil"]]), first).updates)
    }

    @Test func columnsGoWhereTheyreSent() {
        let name = DataField(name: "Full Name"), badge = DataField(name: "Badge", kind: .serial), photo = DataField(name: "Photo", kind: .picture)
        var plan = plan(staff, BadgeData(fields: [name, badge, photo]))
        #expect(plan.columns[1].destination == .field(name.id))
        plan.send(column: 0, to: badge.id)
        plan.send(column: 2, to: photo.id)
        #expect(plan.columns[0].destination == .field(badge.id) && plan.columns[2].field != photo.id)
        plan.leaveOut(column: 2)
        plan.send(column: 3, toNewFieldOf: .date)
        #expect(plan.fields.map(\.name) == ["Full Name", "Badge", "Photo", "Issued"] && plan.fields[3].kind == .date)
        plan.rename(column: 3, to: " Since ")
        let (data, result) = plan.apply(context: context)
        #expect(data.fields[3].name == "Since" && data.records.map { $0[data.fields[3].id] } == ["2026-12-24", "soon", ""])
        #expect(result.warnings == ["Row 3: “soon” isn’t a date."] && data.records[0][badge.id] == "1001")
        // Two columns for one field: the first with something in it.
        plan.send(column: 2, to: name.id)
        #expect(plan.sharedFields.map(\.id) == [name.id] && plan.apply(context: context).data.records[0][name.id] == "Ana Silva")
    }

    @Test func newFieldsKeepNamesOfTheirOwn() {
        var plan = plan(staff, RecordSamples.data(["Full Name", "Department"]))
        plan.send(column: 2, toNewFieldOf: .text)
        #expect(plan.fields.map(\.name) == ["Full Name", "Department", "Emp #", "Department 2", "Issued"] && plan.problem == nil)
        plan.rename(column: 2, to: "full name ")
        #expect(plan.problem == "There’s already a field named “full name”.")
        plan.rename(column: 2, to: "Emp #")
        #expect(plan.problem == "There’s already a field named “Emp #”.")
        plan.rename(column: 2, to: " ")
        #expect(plan.problem == "Name the new field for “Department”.")
        plan.rename(column: 2, to: "{Unit}")
        #expect(plan.problem?.contains("“{”") == true)
        plan.rename(column: 2, to: "Unit")
        plan.send(column: 2, toNewFieldOf: .number)
        #expect(plan.problem == nil && plan.fields[3].name == "Unit" && plan.fields[3].kind == .number)
        plan.leaveOut(column: 2)
        plan.rename(column: 2, to: "Nothing")
        plan.send(column: 2, toNewFieldOf: .computed)
        #expect(plan.columns[2].destination == .nowhere)
    }

    @Test func aNewSerialNumberCountsOnFromTheFile() {
        var plan = plan(RecordSamples.table([["Badge", "Name"], ["V-0101", "Ana"], ["V-0102", "Bo"], ["", "Cy"]]))
        plan.send(column: 0, toNewFieldOf: .serial)
        var data = plan.apply(context: context).data
        #expect(data.records.map { $0[data.fields[0].id] } == ["V-0101", "V-0102", "V-0103"])
        let next = data.makeRecord()
        #expect(next[data.fields[0].id] == "V-0104")
    }

    @Test func whatKeepsItFromBeingDoneIsSaid() {
        #expect(plan(DataTable()).problem == "There’s nothing in the table.")
        #expect(plan(RecordSamples.table([["Name", "Email"]])).problem == "There are only headings, and nothing under them.")
        var plan = plan(staff)
        for column in plan.columns { plan.leaveOut(column: column.id) }
        #expect(plan.problem == "Choose a field for at least one column." && plan.key == nil && plan.keyChoices.isEmpty)
        plan.send(column: 2, toNewFieldOf: .text)
        #expect(plan.problem == nil && plan.key == nil)
        plan.updates = true
        #expect(plan.problem == "Choose the field that says whose row is whose.")
        plan.key = plan.columns[2].field
        #expect(plan.problem == nil)
        // The field matched by goes with its column.
        plan.leaveOut(column: 2)
        #expect(plan.key == nil)
    }

    @Test func theKeyIsWhatTellsPeopleApart() {
        func key(_ rows: [[String]]) -> String? {
            let plan = plan(RecordSamples.table(rows), hasHeader: true)
            return plan.fields.first { $0.id == plan.key }?.name
        }
        #expect(key([["Name", "Email", "ID"], ["Ana", "a@example.com", "1"], ["Bo", "b@example.com", "2"]]) == "ID")
        #expect(key([["Name", "Email"], ["Ana", "a@example.com"], ["Ana", "b@example.com"]]) == "Email")
        #expect(key([["Full Name", "Department"], ["Ana", "IT"], ["Bo", "IT"]]) == "Full Name")
        #expect(key([["Full Name", "Department"], ["Ana", "IT"], ["Ana", "HR"]]) == nil)
        #expect(key([["ID", "Email"], ["", "a@example.com"], ["", "b@example.com"]]) == "Email")
        #expect(key([["Department"], ["IT"], ["HR"]]) == nil)
    }

    @Test func aLinkedFilesColumnsAreFoundAgain() {
        let name = DataField(name: "Full Name"), badge = DataField(name: "Badge Number"), unit = DataField(name: "Unit")
        let data = RecordSamples.data([name, badge, unit], [["Ana Silva", "1001", "Research"]])
        let options = ImportOptions(columns: [ColumnMapping(column: 0, header: "Emp #", field: badge.id), ColumnMapping(column: 1, header: "Full Name", field: name.id),
                                              ColumnMapping(column: 2, header: "Team", field: unit.id)], mode: .update(matching: badge.id, removesMissing: true))
        #expect(RecordImport.realigned(options, to: staff) == nil)
        let plan = ImportPlan(staff, data: data, keeping: options, context: context)
        #expect(plan.columns.map(\.destination) == [.field(badge.id), .field(name.id), .nowhere, .nowhere])
        #expect(plan.updates && plan.removesMissing && plan.key == badge.id && plan.problem == nil)
        let (after, result) = plan.apply(context: context)
        // Records changed since then keep their changes.
        var current = data
        current.records[0][unit.id] = "Security"
        #expect(plan.apply(to: current, context: context).data.records[0][unit.id] == "Security")
        #expect(after.records[0].id == data.records[0].id && after.records[0][unit.id] == "Research" && (result.unchanged, result.added) == (1, 2))
        // Without the column rows were matched by, it has to be chosen again.
        var without = ImportPlan(RecordSamples.table([["Full Name", "Team"], ["Ana Silva", "Research"]]), data: data, keeping: options, context: context)
        #expect(without.columns.map(\.destination) == [.field(name.id), .field(unit.id)] && without.key == nil && without.problem != nil)
        // Or it comes back with a column sent to it.
        without.send(column: 1, to: badge.id)
        #expect(without.key == badge.id && without.problem == nil)
        // Columns with no headings are known by their places.
        let bare = ImportOptions(hasHeader: false, columns: [ColumnMapping(column: 1, field: name.id)], mode: .update(matching: name.id, removesMissing: false))
        let places = ImportPlan(RecordSamples.table([["1", "Ana Silva"]]), data: data, keeping: bare, context: context)
        #expect(places.columns.map(\.destination) == [.nowhere, .field(name.id)])
    }

    @Test func oddTablesAreTakenCalmly() {
        var random = SeededRandom(7)
        let pieces = ["", " ", "Name", "ID", "{x}", "12", "E-001", "2026-12-24", "|", "\n", "a@b.c", "ø"]
        for _ in 0..<300 {
            let table = DataTable(rows: (0..<Int.random(in: 0...6, using: &random)).map { _ in
                (0..<Int.random(in: 0...5, using: &random)).map { _ in TableCell(pieces.randomElement(using: &random)!) }
            })
            var data = RecordSamples.data(["Name", "ID"], [["Ana", "12"]])
            data.fields.append(DataField(name: "E", kind: .serial))
            var plan = plan(table, data, hasHeader: [nil, true, false].randomElement(using: &random)!)
            for column in plan.columns {
                switch Int.random(in: 0...3, using: &random) {
                case 0: plan.leaveOut(column: column.id)
                case 1: plan.send(column: column.id, to: data.fields.randomElement(using: &random)!.id)
                case 2: plan.send(column: column.id, toNewFieldOf: ImportPlan.newKinds.randomElement(using: &random)!)
                default: break
                }
            }
            let (after, result) = plan.apply(context: context)
            #expect(plan.problem != nil || Set(after.fields.map { BadgeData.key(for: $0.name) }).count == after.fields.count)
            #expect(after.records.count == data.records.count + result.added - result.removed)
        }
    }
}
