import Foundation
import Testing
@testable import DogTagsKit

/// Tables brought in as records, and records written out as tables.
@Suite struct RecordImportTests {
    private let context = RecordSamples.context()
    private func table(_ rows: [[String]]) -> DataTable { RecordSamples.table(rows) }

    /// Options that put a table's columns into fields in order.
    private func options(_ data: BadgeData, _ mode: ImportMode = .add, hasHeader: Bool = true) -> ImportOptions {
        ImportOptions(hasHeader: hasHeader, columns: data.fields.enumerated().map { ColumnMapping(column: $0, header: $1.name, field: $1.id) }, mode: mode)
    }

    private func values(_ data: BadgeData) -> [[String]] { data.records.map { record in data.fields.map { record[$0.id] } } }

    // MARK: Headers

    @Test func headersAreToldFromRecords() {
        func isHeader(_ rows: [[String]]) -> Bool { RecordImport.looksLikeHeader(table(rows), context: context) }
        #expect(isHeader([["Name", "ID"], ["Ana Silva", "1"]]) && isHeader([["Name"]]) && isHeader([["Emp #", "Color"], ["1", "Red"]]))
        #expect(isHeader([["Shirt", "Locker"], ["Red", "12"], ["Blue", "14"]]) && isHeader([["", "Wing"], ["1", "North"]]))
        #expect(!isHeader([["Ana Silva", "1001"], ["Bo Chen", "1002"]]) && !isHeader([["Ana Silva", "12/24/2026"], ["Bo Chen", "1/2/2027"]]))
        #expect(!isHeader([["Ana Silva", "Security"], ["Bo Chen", "Security"]]) && !isHeader([["Ana Silva", "ana@example.com"], ["Bo Chen", "bo@example.com"]]))
        #expect(!isHeader([["Ana Silva", "E-1001"], ["Bo Chen", "E-1002"], ["Cy Diaz", "E-1003"]]))
        #expect(!isHeader([]) && !isHeader([[]]) && !isHeader([["", " "], ["a", "b"]]))
        #expect(!RecordImport.looksLikeHeader(DataTable(rows: [[TableCell("Name"), TableCell("2026-12-24", kind: .date)]]), context: context))
    }

    // MARK: Suggestions

    @Test func columnsFindTheirFields() {
        let fields = [DataField(name: "Full Name"), DataField(name: "Employee ID", kind: .serial), DataField(name: "Date of Birth", kind: .date),
                      DataField(name: "Email"), DataField(name: "Department"), DataField(name: "Shirt Size")]
        let rows = table([["Emp #", "DOB", "E-mail", "NAME", "dept.", "shirt_size"], ["1", "1/2/1990", "a@example.com", "Ana", "IT", "M"]])
        let suggested = RecordImport.suggestion(for: rows, hasHeader: true, data: BadgeData(fields: fields), context: context)
        #expect(suggested.newFields.isEmpty)
        #expect(suggested.columns.map(\.field) == [fields[1], fields[2], fields[3], fields[0], fields[4], fields[5]].map(\.id))
        #expect(suggested.columns.map(\.column) == Array(0..<6) && suggested.columns.map(\.header) == ["Emp #", "DOB", "E-mail", "NAME", "dept.", "shirt_size"])
    }

    @Test func aFieldsOwnNameComesFirst() {
        let id = DataField(name: "ID"), badge = DataField(name: "Badge Number")
        let suggested = RecordImport.suggestion(for: table([["Badge No", "Employee ID", "ID"], ["1", "2", "3"]]), hasHeader: true,
                                                data: BadgeData(fields: [id, badge]), context: context)
        // "Badge No" and "Badge Number" are alike, "ID" is the ID field's own name, and an employee's ID is something else.
        #expect(suggested.columns[0].field == badge.id && suggested.columns[2].field == id.id && suggested.newFields.map(\.name) == ["Employee ID"])
        let unlike = RecordImport.suggestion(for: table([["Student ID"], ["1"]]), hasHeader: true, data: BadgeData(fields: [badge]), context: context)
        #expect(unlike.newFields.map(\.name) == ["Student ID"])
    }

    @Test func newFieldsAreOfTheKindTheirValuesAre() {
        let rows = [["Name", "Badge", "Age", "Joined", "Phone", "Card", "Rate", "Notes"],
                    ["Ana", "007", "31", "12/24/2026", "555-0100", "4111111111111111", "1,250.50", ""],
                    ["Bo", "1200", "45", "Jan 2, 2027", "+15550100", "4222222222222222", "12", ""],
                    ["Cy", "31", "", "2027-01-03", "", "", "3.5", ""]]
        let suggested = RecordImport.suggestion(for: table(rows), hasHeader: true, data: BadgeData(), context: context)
        #expect(suggested.newFields.map(\.name) == rows[0])
        #expect(suggested.newFields.map(\.kind) == [.text, .text, .number, .date, .text, .text, .number, .text])
        #expect(suggested.columns.map(\.field) == suggested.newFields.map(\.id))
        let cells = DataTable(rows: [[TableCell("A"), TableCell("B")], [TableCell("2026-12-24", kind: .date), TableCell("7", kind: .number)]])
        #expect(RecordImport.suggestion(for: cells, hasHeader: true, data: BadgeData(), context: context).newFields.map(\.kind) == [.date, .number])
    }

    @Test func rareSlipsDontChangeAColumnsKind() {
        func kind(_ values: [String]) -> FieldKind? {
            RecordImport.suggestion(for: table([["When"]] + values.map { [$0] }), hasHeader: true, data: BadgeData(), context: context).newFields.first?.kind
        }
        #expect(kind((1...28).map { "2/\($0)/2027" } + ["soon"]) == .date && kind(["2/1/2027", "soon"]) == .text)
        #expect(kind((1...28).map(String.init) + ["n/a"]) == .number && kind(["1", "n/a"]) == .text)
        #expect(kind((1...28).map(String.init) + ["029"]) == .text)
    }

    @Test func newFieldsNamesCanBeUsed() {
        let rows = table([["Phone", "phone", "{Weird|Name}", "Two\nLines", "", " ", "ID"], ["1", "2", "3", "4", "5", "", "7"]])
        let suggested = RecordImport.suggestion(for: rows, hasHeader: true, data: RecordSamples.data(["Phone 2"]), context: context)
        #expect(suggested.newFields.map(\.name) == ["Phone", "phone 3", "(Weird/Name)", "Two Lines", "Column 5", "ID"])
        #expect(suggested.columns.map(\.column) == [0, 1, 2, 3, 4, 6] && suggested.columns[4].header == nil)
        #expect(suggested.newFields.allSatisfy { FieldTokens.isValidName($0.name) })
        let long = RecordImport.suggestion(for: table([[String(repeating: "Long ", count: 1_000)], ["1"]]), hasHeader: true, data: BadgeData(), context: context)
        #expect(long.newFields[0].name.count <= 80)
        let bare = RecordImport.suggestion(for: table([["Ana", "1"], ["Bo", "2"]]), hasHeader: false, data: BadgeData(), context: context)
        #expect(bare.newFields.map(\.name) == ["Column 1", "Column 2"] && bare.newFields.map(\.kind) == [.text, .number] && bare.columns[0].header == nil)
    }

    /// Columns that share a name, or have none, go into the fields they went into the last time.
    @Test func theSameFileAgainNeedsNoNewFields() {
        let rows = table([["Name", "Phone", "Phone", "", "Phone"], ["Ana", "555-0101", "555-0102", "x", "555-0103"]])
        var data = BadgeData()
        let first = RecordImport.suggestion(for: rows, hasHeader: true, data: data, context: context)
        #expect(first.newFields.map(\.name) == ["Name", "Phone", "Phone 2", "Column 4", "Phone 3"])
        data.fields = first.newFields
        let second = RecordImport.suggestion(for: rows, hasHeader: true, data: data, context: context)
        #expect(second.newFields.isEmpty && second.columns == first.columns)
    }

    @Test func computedAndPictureColumnsArentFilledIn() {
        let label = DataField(name: "Label", kind: .computed, formula: .combined("x")), photo = DataField(name: "Photo", kind: .picture)
        let data = BadgeData(fields: [DataField(name: "Name"), label, photo])
        let rows = table([["Name", "Label", "Photo"], ["Ana", "x", "ana.jpg"]])
        let suggested = RecordImport.suggestion(for: rows, hasHeader: true, data: data, context: context)
        #expect(suggested.columns.map(\.column) == [0, 2] && suggested.newFields.map(\.name) == ["Photo File"] && suggested.newFields[0].kind == .text)
        let without = RecordImport.suggestion(for: table([["Name", "Label", "Photo"], ["Ana", "x", ""]]), hasHeader: true, data: data, context: context)
        #expect(without.columns.map(\.column) == [0] && without.newFields.isEmpty)
    }

    // MARK: Adding and replacing

    @Test func rowsBecomeRecords() {
        let fields = [DataField(name: "Name"), DataField(name: "Expires", kind: .date), DataField(name: "Age", kind: .number)]
        var data = RecordSamples.data(fields, [["Old", "", ""]])
        let result = RecordImport.apply(table([["Name", "Expires", "Age"], [" Ana ", "12/24/2026", "31"], ["", " ", ""], ["Bo"], ["Cy", "soon", "old"]]),
                                        options: options(data), to: &data, context: context)
        #expect(values(data) == [["Old", "", ""], ["Ana", "2026-12-24", "31"], ["Bo", "", ""], ["Cy", "soon", "old"]])
        #expect(result == ImportResult(added: 3, skipped: 1, warnings: ["Row 5: “soon” isn’t a date.", "Row 5: “old” isn’t a number."]))
        #expect(data.records[2].values.count == 1)
    }

    @Test func replacingTakesEveryRecordAway() {
        var data = RecordSamples.data(["Name"], [["Old"], ["Older"]])
        let old = Set(data.records.map(\.id))
        let result = RecordImport.apply(table([["Ana"], ["Bo"], ["Cy"]]), options: options(data, .replace, hasHeader: false), to: &data, context: context)
        #expect(values(data) == [["Ana"], ["Bo"], ["Cy"]] && result == ImportResult(added: 3, removed: 2) && old.isDisjoint(with: data.records.map(\.id)))
    }

    @Test func withNoColumnToReadNothingChanges() {
        let photo = DataField(name: "Photo", kind: .picture), label = DataField(name: "Label", kind: .computed)
        let before = RecordSamples.data([DataField(name: "Name"), photo, label], [["Ana"]])
        for mode in [ImportMode.add, .replace, .update(matching: before.fields[0].id, removesMissing: true)] {
            let strays = [(0, photo.id), (1, label.id), (0, UUID()), (-1, before.fields[0].id)].map { ColumnMapping(column: $0, field: $1) }
            for options in [ImportOptions(mode: mode), ImportOptions(columns: strays, mode: mode)] {
                var data = before
                let result = RecordImport.apply(table([["A", "B"], ["x", "y"]]), options: options, to: &data, context: context)
                #expect(data == before && result.added == 0 && result.removed == 0)
            }
        }
    }

    @Test func warningsAreCapped() {
        var data = RecordSamples.data([DataField(name: "Day", kind: .date)])
        let result = RecordImport.apply(table([["Day"]] + (0..<237).map { ["never \($0)"] }), options: options(data), to: &data, context: context)
        #expect(result.warnings.count == 26 && result.warnings[0] == "Row 2: “never 0” isn’t a date." && result.warnings.last == "and 212 more")
        #expect(data.records.count == 237)
    }

    @Test func aColumnsDatesAreReadInOneOrder() {
        var data = RecordSamples.data([DataField(name: "Day", kind: .date)])
        RecordImport.apply(table([["Day"], ["5/6/2026"], ["24/12/2026"]]), options: options(data), to: &data, context: context)
        #expect(values(data) == [["2026-06-05"], ["2026-12-24"]])
        // With some in each order, the locale's is as good as any.
        data.records = []
        RecordImport.apply(table([["Day"], ["5/6/2026"], ["24/12/2026"], ["12/25/2026"]]), options: options(data), to: &data, context: context)
        #expect(values(data) == [["2026-05-06"], ["2026-12-24"], ["2026-12-25"]])
    }

    @Test func spreadsheetCellsKeepTheirValues() {
        var data = RecordSamples.data([DataField(name: "Day", kind: .date), DataField(name: "Rate", kind: .number), DataField(name: "Code")])
        let cells = [TableCell("2026-12-24", kind: .date), TableCell("1.234", kind: .number), TableCell("1.234", kind: .number)]
        RecordImport.apply(DataTable(rows: [cells]), options: options(data, hasHeader: false), to: &data, context: RecordSamples.context("de_DE"))
        #expect(values(data) == [["2026-12-24", "1.234", "1.234"]])
        #expect(data.displayValue(of: data.fields[1], in: data.records[0], format: "0.0", context: RecordSamples.context("de_DE")) == "1,2")
    }

    // MARK: Serial numbers

    private func serial(next: Int = 1, step: Int = 1) -> DataField {
        DataField(name: "ID", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 4, next: next, step: step))
    }

    @Test func newRecordsAreNumbered() {
        var data = RecordSamples.data([serial(next: 7), DataField(name: "Name")])
        let names = ImportOptions(hasHeader: false, columns: [ColumnMapping(column: 0, field: data.fields[1].id)])
        RecordImport.apply(table([["Ana"], ["Bo"]]), options: names, to: &data, context: context)
        #expect(values(data) == [["E-0007", "Ana"], ["E-0008", "Bo"]] && data.fields[0].serial?.next == 9)
    }

    @Test func numbersInTheFileAreNotGivenAgain() {
        var data = RecordSamples.data([serial(next: 7), DataField(name: "Name")])
        data.records = [BadgeRecord(values: [data.fields[0].id: "E-0013"])]
        let rows = table([["", "Ana"], ["E-0011", "Bo"], ["X-99", "Cy"], ["E-12", "Di"], ["", "Ed"]])
        RecordImport.apply(rows, options: options(data, hasHeader: false), to: &data, context: context)
        // Past 11 and 12 from the file, and around the 13 there was.
        #expect(values(data).map(\.[0]) == ["E-0013", "E-0014", "E-0011", "X-99", "E-12", "E-0015"] && data.fields[0].serial?.next == 16)
    }

    @Test func numbersAreReadBackFromTheirFormat() {
        let format = SerialFormat(prefix: "E-", suffix: "/X", digits: 4)
        #expect(format.number(in: "E-0012/X") == 12 && format.number(in: "E-12/X") == 12 && format.number(in: "E--12/X") == -12)
        for text in ["", "E-/X", "E-12", "12/X", "E-1a/X", "E-99999999999999999999/X", "e-12/X", "E--/X"] { #expect(format.number(in: text) == nil, "\(text)") }
        #expect(SerialFormat(prefix: "1", suffix: "1").number(in: "1") == nil)
    }

    @Test func countingOnIsSafeAtTheEnds() {
        func next(_ start: Int, _ step: Int, past text: String) -> Int {
            var format = SerialFormat(next: start, step: step)
            format.pass(text)
            return format.next
        }
        #expect(next(1, 1, past: "5") == 6 && next(1, 5, past: "7") == 11 && next(1, 5, past: "6") == 11 && next(9, 1, past: "5") == 9)
        #expect(next(10, -1, past: "4") == 3 && next(10, -3, past: "5") == 4 && next(10, -1, past: "12") == 10 && next(3, 0, past: "5") == 3)
        #expect(next(1, 1, past: "\(Int.max)") == 1 && next(-5, 1, past: "\(Int.max)") == -5 && next(0, -1, past: "\(Int.min)") == 0)
        #expect(next(.min, 1, past: "0") == .min && next(1, .max, past: "2") == 1 && next(1, .min, past: "0") == .min + 1)
        var stuck = RecordSamples.data([serial(next: 5, step: 0), DataField(name: "Name")])
        let names = ImportOptions(hasHeader: false, columns: [ColumnMapping(column: 0, field: stuck.fields[1].id)])
        RecordImport.apply(table([["Ana"], ["Bo"]]), options: names, to: &stuck, context: context)
        #expect(values(stuck).map(\.[0]) == ["E-0005", "E-0005"])
    }

    // MARK: Updating

    private func staff() -> BadgeData {
        let photo = DataField(name: "Photo", kind: .picture)
        var data = RecordSamples.data([DataField(name: "ID"), DataField(name: "Name"), DataField(name: "Notes"), photo],
                                      [["E-1", "Ana Silva", "Left-handed"], ["E-2", "Bo Chen", ""], ["", "No Number", ""], ["E-3", "Cy Diaz", ""]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        return data
    }

    private func updating(_ data: BadgeData, removesMissing: Bool = false) -> ImportOptions {
        ImportOptions(columns: [ColumnMapping(column: 0, field: data.fields[0].id), ColumnMapping(column: 1, field: data.fields[1].id)],
                      mode: .update(matching: data.fields[0].id, removesMissing: removesMissing))
    }

    @Test func rowsFindTheirRecords() {
        let before = staff()
        var data = before
        let rows = table([["ID", "Name"], [" E-1 ", "Ana Costa"], ["e-9", "New Person"], ["E-2", "Bo Chen"]])
        let result = RecordImport.apply(rows, options: updating(data), to: &data, context: context)
        #expect(result == ImportResult(added: 1, updated: 1, unchanged: 1))
        #expect(data.records.count == 5 && data.records.prefix(4).map(\.id) == before.records.map(\.id))
        #expect(data.records[0][data.fields[1].id] == "Ana Costa" && data.records[0][data.fields[2].id] == "Left-handed")
        #expect(data.records[0].pictures == before.records[0].pictures && data.records[1...3] == before.records[1...3])
        #expect(data.records[4][data.fields[0].id] == "e-9")
    }

    @Test func keysMatchWhateverTheirCase() {
        var data = staff()
        let result = RecordImport.apply(table([["ID", "Name"], ["e-2", "Robert Chen"]]), options: updating(data), to: &data, context: context)
        #expect(result == ImportResult(updated: 1) && data.records.count == 4 && data.records[1][data.fields[1].id] == "Robert Chen")
    }

    @Test func missingRecordsAreRemovedWhenAsked() {
        let before = staff()
        var data = before
        let rows = table([["ID", "Name"], ["E-2", "Bo Chen"], ["E-4", "Di Eze"], ["", ""]])
        let result = RecordImport.apply(rows, options: updating(data, removesMissing: true), to: &data, context: context)
        #expect(result == ImportResult(added: 1, unchanged: 1, removed: 3, skipped: 1))
        #expect(data.records[0] == before.records[1] && data.records.count == 2)
    }

    @Test func aRepeatedKeyUsesItsLastRow() {
        var data = staff()
        let rows = table([["ID", "Name"], ["E-2", "First"], ["E-5", "One"], ["e-2", "Last"], ["E-5", "Two"]])
        let result = RecordImport.apply(rows, options: updating(data), to: &data, context: context)
        #expect(result.added == 1 && result.updated == 1 && data.records.count == 5)
        #expect(data.records[1][data.fields[1].id] == "Last" && data.records[4][data.fields[1].id] == "Two")
        #expect(result.warnings == ["Row 2: “e-2” comes up again in row 4, which was used instead.",
                                    "Row 3: “E-5” comes up again in row 5, which was used instead."])
        let after = data
        let again = RecordImport.apply(rows, options: updating(data), to: &data, context: context)
        #expect(data == after && again.added == 0 && again.updated == 0 && again.unchanged == 2)
    }

    @Test func aRefreshThatChangesNothingChangesNothing() {
        for removesMissing in [false, true] {
            // Rows with no key, two of them alike, and a serial number for a key.
            let fields = [serial(), DataField(name: "Name"), DataField(name: "Expires", kind: .date)]
            var data = BadgeData(fields: fields)
            let rows = table([["ID", "Name", "Expires"], ["E-1", "Ana", "12/24/2026"], ["", "Bo", "soon"], ["", "Bo", "soon"], ["", "Cy", ""],
                              ["X", "", "1/2/2027"]])
            let mode = ImportMode.update(matching: fields[0].id, removesMissing: removesMissing)
            let first = RecordImport.apply(rows, options: options(data, mode), to: &data, context: context)
            #expect(first.added == 5 && Set(data.records.map { $0[fields[0].id] }).count == 5)
            let before = data
            let second = RecordImport.apply(rows, options: options(data, mode), to: &data, context: context)
            #expect(data == before && second.added == 0 && second.updated == 0 && second.removed == 0 && second.unchanged == 5)
        }
    }

    @Test func recordsThatShareAKeyAreBothKept() {
        let before = RecordSamples.data(["ID", "Name"], [["7", "Ana"], ["7", "Bo"]])
        var data = before
        let result = RecordImport.apply(table([["ID", "Name"], ["7", "Cy"]]), options: updating(data, removesMissing: true), to: &data, context: context)
        #expect(values(data) == [["7", "Cy"], ["7", "Bo"]])
        #expect(result == ImportResult(updated: 1, warnings: ["Row 2: more than one record has “7”. Only the first was updated."]))
        // Said only when it makes a difference.
        data.records[1] = BadgeRecord(id: data.records[1].id, values: data.records[0].values)
        #expect(RecordImport.apply(table([["ID", "Name"], ["7", "Cy"]]), options: updating(data), to: &data, context: context) == ImportResult(unchanged: 1))
    }

    /// The same person, however a spreadsheet app has written their number or the spaces in their name.
    @Test func keysMatchHoweverTheyreWritten() {
        func isFound(_ field: DataField, _ stored: String, _ cell: TableCell, _ locale: String = "en_US") -> Bool {
            let fields = [field, DataField(name: "Name")], context = RecordSamples.context(locale)
            var data = RecordSamples.data(fields, [[stored, "Ana"]])
            let before = data
            let rows = DataTable(rows: [[TableCell("ID"), TableCell("Name")], [cell, TableCell("Ana Costa")]])
            let result = RecordImport.apply(rows, options: updating(data, removesMissing: true), to: &data, context: context)
            // Whoever is found keeps their number the way it was written.
            return result == ImportResult(updated: 1) && data.records[0].id == before.records[0].id && data.records[0][field.id] == stored
        }
        let number = DataField(name: "ID", kind: .number), plain = DataField(name: "ID", kind: .serial), prefixed = serial()
        #expect(isFound(number, "1250", TableCell("1,250")) && isFound(number, "1250", TableCell("1.250"), "de_DE") && isFound(number, "1250.50", .number("1250.5")))
        #expect(isFound(number, "1.25", .number("1.25"), "de_DE") && isFound(number, "1.25", TableCell("1,25"), "de_DE") && !isFound(number, "1.234", TableCell("1.234"), "de_DE"))
        #expect(isFound(plain, "000124", TableCell("124")) && isFound(plain, "000124", .number("124")) && isFound(prefixed, "E-0124", TableCell("E-124")))
        #expect(!isFound(number, "0124", .number("124")) && !isFound(prefixed, "E-0124", TableCell("124")) && !isFound(DataField(name: "ID"), "00124", TableCell("124")))

        var names = RecordSamples.data(["Name", "Title"], [["Ana  Silva", ""], ["Bo\u{A0}Chen", ""]])
        let result = RecordImport.apply(table([["Name", "Title"], ["Ana Silva", "Lead"], ["bo chen", "Guard"]]), options: updating(names, removesMissing: true), to: &names,
                                        context: context)
        #expect(result == ImportResult(updated: 2) && names.records.count == 2)
    }

    /// 1250.5 is no news to somebody with "1,250.50", but another way of writing it is.
    @Test func numbersStayAsTheyreWritten() {
        func updated(_ stored: String, _ cell: TableCell) -> String {
            let fields = [DataField(name: "ID"), DataField(name: "Rate", kind: .number)]
            var data = RecordSamples.data(fields, [["1", stored]])
            RecordImport.apply(DataTable(rows: [[TableCell("ID"), TableCell("Rate")], [TableCell("1"), cell]]), options: updating(data), to: &data, context: context)
            return data.records[0][fields[1].id]
        }
        #expect(updated("1250.50", .number("1250.5")) == "1250.50" && updated("1250.50", TableCell("1,250.5")) == "1250.50")
        #expect(updated("5", TableCell("5.00")) == "5.00" && updated("1250.50", .number("1250.75")) == "1250.75" && updated("007", .number("7")) == "7")
        // Numbers from before they were kept in one form are put right.
        #expect(updated("1,250.50", .number("1250.5")) == "1250.5")
        #expect(updated("", .number("7")) == "7" && updated("7", .empty) == "")
    }

    @Test func emptyCellsEmptyTheirFieldsButNotSerialNumbers() {
        let fields = [DataField(name: "Name"), serial(), DataField(name: "Notes")]
        var data = RecordSamples.data(fields, [["Ana", "E-0004", "Old"]])
        let options = options(data, .update(matching: fields[0].id, removesMissing: false))
        let result = RecordImport.apply(table([["Name", "ID", "Notes"], ["Ana", "", ""]]), options: options, to: &data, context: context)
        #expect(values(data) == [["Ana", "E-0004", ""]] && result.updated == 1)
    }

    @Test func updatingNeedsTheKeysColumn() {
        let before = staff()
        var data = before
        let mapping = [ColumnMapping(column: 1, field: data.fields[1].id)]
        for key in [data.fields[0].id, UUID()] {
            let options = ImportOptions(columns: mapping, mode: .update(matching: key, removesMissing: true))
            let result = RecordImport.apply(table([["ID", "Name"], ["E-1", "X"]]), options: options, to: &data, context: context)
            #expect(data == before && result.warnings.count == 1 && result.skipped == 1 && result.removed == 0)
        }
    }

    // MARK: Columns that move

    @Test func movedColumnsAreFoundByTheirHeaders() throws {
        let ids = (0..<4).map { _ in UUID() }
        let options = ImportOptions(columns: ["Name", "Phone", "Phone", "E-mail"].enumerated().map { ColumnMapping(column: $0, header: $1, field: ids[$0]) })
        func columns(_ headers: [String]) -> [Int]? { RecordImport.realigned(options, to: table([headers]))?.columns.map(\.column) }
        #expect(columns(["Name", "Phone", "Phone", "E-mail"]) == [0, 1, 2, 3])
        #expect(columns(["email", "phone ", "New", "NAME", "Phone"]) == [3, 1, 4, 0])
        #expect(columns(["Name", "Phone", "E-mail"]) == nil && columns(["Phone", "Phone", "E-mail", "Full Name"]) == nil && columns([]) == nil)
        #expect(try #require(RecordImport.realigned(options, to: table([["Name", "Phone", "Phone", "E-mail"]]))) == options)
    }

    /// With "E-mail" gone, "Email" isn't it: it's a column of its own, and would go into both fields.
    @Test func aColumnIsntFoundTwice() {
        let options = ImportOptions(columns: ["Email", "E-mail"].enumerated().map { ColumnMapping(column: $0, header: $1, field: UUID()) })
        func columns(_ headers: [String]) -> [Int]? { RecordImport.realigned(options, to: table([headers]))?.columns.map(\.column) }
        #expect(columns(["Email", "Phone"]) == nil && columns(["E-mail", "Phone"]) == nil && columns(["E-mail", "Email"]) == [1, 0])
    }

    @Test func columnsWithoutHeadersStayWhereTheyAre() {
        let bare = ImportOptions(hasHeader: false, columns: [ColumnMapping(column: 2, field: UUID())])
        #expect(RecordImport.realigned(bare, to: table([["a", "b", "c"]])) == bare && RecordImport.realigned(bare, to: table([["a", "b"]])) == nil)
        let blank = ImportOptions(columns: [ColumnMapping(column: 1, header: nil, field: UUID())])
        #expect(RecordImport.realigned(blank, to: table([["a", ""], ["1", "2"]])) == blank)
        #expect(RecordImport.realigned(blank, to: table([["a", "b"], ["1", "2"]])) == nil)
        #expect(RecordImport.realigned(ImportOptions(columns: [ColumnMapping(column: .max, header: nil, field: UUID())]), to: table([["a"]])) == nil)
        #expect(RecordImport.realigned(ImportOptions(), to: DataTable()) == ImportOptions())
    }

    // MARK: Writing out

    @Test func recordsBecomeATable() {
        let photo = DataField(name: "Photo", kind: .picture)
        let fields = [serial(), DataField(name: "Name"), DataField(name: "Issued", kind: .date), DataField(name: "Rate", kind: .number),
                      DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: nil, years: 1, months: 0, days: 0)), photo]
        var data = RecordSamples.data(fields, [["E-0001", "Ana", "2026-12-24", "1250.50"], ["7", "Bo", "soon", "007"], ["", "", "", "12345678901234567890"]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        data.records[1].pictures[photo.id] = RecordPicture(asset: AssetID(rawValue: "ab12.png"), pixelWidth: 1, pixelHeight: 1)
        let table = RecordImport.table(of: data.records, in: data, context: context), expires = TableCell("2027-12-24", kind: .date)
        #expect(table.rows == [
            ["ID", "Name", "Issued", "Rate", "Expires", "Photo"].map { TableCell($0) },
            [TableCell("E-0001"), TableCell("Ana"), TableCell("2026-12-24", kind: .date), TableCell("1250.50", kind: .number), expires,
             TableCell("ana-original.jpg")],
            [TableCell("7"), TableCell("Bo"), TableCell("soon"), TableCell("007"), expires, TableCell("ab12.png")],
            [.empty, .empty, .empty, TableCell("12345678901234567890"), expires, .empty],
        ])
        #expect(RecordImport.table(of: [], in: data).rows.count == 1)
    }

    /// Numbers are real ones in spreadsheets. In a text file, "1.234" is over a thousand in Germany: a little over one is "1,234".
    @Test func numbersAreWrittenAsTheyllBeRead() throws {
        let context = RecordSamples.context("de_DE"), rate = DataField(name: "Rate", kind: .number), name = DataField(name: "Name")
        let data = RecordSamples.data([rate, name], [["1.234", "1.234"], ["1234", ""], ["1.250", ""], ["n/a", ""]])
        let table = RecordImport.table(of: data.records, in: data, context: context)
        #expect(table.rows.dropFirst().map { $0[0] } == [.number("1.234"), .number("1234"), .number("1.250"), TableCell("n/a")])
        func written(_ format: TableFormat, _ locale: String) throws -> String {
            String(decoding: try TableFile.write(table, format: format, locale: Locale(identifier: locale)).drop { $0 >= 0x80 }, as: UTF8.self)
        }
        #expect(try written(.csv, "de_DE") == "Rate,Name\r\n\"1,234\",1.234\r\n1234,\r\n\"1,250\",\r\nn/a,\r\n")
        #expect(try written(.csv, "en_US") == "Rate,Name\r\n1.234,1.234\r\n1234,\r\n1.250,\r\nn/a,\r\n")
        #expect(try TableFile.read(TableFile.write(table, format: .xlsx, locale: context.locale), format: .xlsx)[0].rows[1][0] == .number("1.234"))
    }

    /// Numbers are kept in one form whatever the file says them in.
    @Test func numbersAreKeptInOneForm() {
        func kept(_ cell: TableCell, _ locale: String) -> (String, [String]) {
            var data = RecordSamples.data([DataField(name: "Rate", kind: .number)])
            let result = RecordImport.apply(DataTable(rows: [[cell]]), options: options(data, hasHeader: false), to: &data, context: RecordSamples.context(locale))
            return (values(data)[0][0], result.warnings)
        }
        #expect(kept(TableCell("1.250,50"), "de_DE") == ("1250.50", []) && kept(TableCell("1,250.50"), "en_US") == ("1250.50", []) && kept(TableCell("007"), "de_DE") == ("007", []))
        #expect(kept(.number("1.234"), "de_DE") == ("1.234", []) && kept(.number("1.5E+22"), "de_DE") == ("15000000000000000000000", []))
        #expect(kept(.number("-1.25E-9"), "en_US") == ("-0.00000000125", []) && kept(.number("0"), "en_US") == ("0", []))
        #expect(kept(TableCell("n/a"), "de_DE") == ("n/a", ["Row 1: “n/a” isn’t a number."]) && kept(.number("1E+300"), "en_US") == ("1E+300", ["Row 1: “1E+300” isn’t a number."]))
    }

    /// What's written out comes back the same.
    @Test(arguments: ["en_US", "de_DE", "ja_JP", "ar_EG", "th_TH"]) func aTableWrittenOutReadsBackTheSame(_ locale: String) {
        let context = RecordSamples.context(locale)
        let fields = [serial(), DataField(name: "Name"), DataField(name: "Issued", kind: .date), DataField(name: "Rate", kind: .number),
                      DataField(name: "Label", kind: .computed, formula: .combined("{Name}!"))]
        let before = RecordSamples.data(fields, [["E-0001", "Ana", "2026-12-24", "1250.5"], ["E-0002", "Bo {ID}", "", "-3"], ["", "", "2027-01-02", ""]])
        let table = RecordImport.table(of: before.records, in: before, context: context)
        #expect(RecordImport.looksLikeHeader(table, context: context))
        let suggested = RecordImport.suggestion(for: table, hasHeader: true, data: before, context: context)
        #expect(suggested.newFields.isEmpty && suggested.columns.map(\.field) == fields.dropLast().map(\.id))
        var data = before
        let options = ImportOptions(columns: suggested.columns, mode: .update(matching: fields[0].id, removesMissing: true))
        let result = RecordImport.apply(table, options: options, to: &data, context: context)
        #expect(data.records == before.records && result.unchanged == 3 && result.warnings.isEmpty)
    }
}
