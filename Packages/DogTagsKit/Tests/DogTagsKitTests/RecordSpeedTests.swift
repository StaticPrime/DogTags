import Foundation
import Testing
@testable import DogTagsKit

/// How long a badge with 5,000 people takes. Debug builds are many times slower, so only release builds are timed.
@Suite(.serialized) struct RecordSpeedTests {
    #if DEBUG
    private static let isTimed = false
    #else
    private static let isTimed = true
    #endif

    private let context = RecordSamples.context()
    private var rows: Int { Self.isTimed ? 5_000 : 200 }

    /// Runs `body` a few times and checks the quickest.
    private func time<Result>(_ name: String, under limit: Double, _ body: () -> Result) -> Result {
        var best = Double.infinity, result: Result
        var runs = 0
        repeat {
            var made: Result?
            best = min(best, WorkTimer.seconds { made = body() })
            result = made!
            runs += 1
        } while Self.isTimed && runs < 5 && (runs < 2 || best > limit)
        if Self.isTimed {
            print("RecordSpeed: \(name) \((best * 10_000).rounded() / 10) ms")
            #expect(best < limit, "\(name) took \(best) seconds")
        }
        return result
    }

    private func imported() -> (data: BadgeData, options: ImportOptions) {
        let table = RecordSamples.largeTable(rows: rows, columns: 20)
        let suggested = RecordImport.suggestion(for: table, hasHeader: true, data: BadgeData(), context: context)
        var data = BadgeData(fields: suggested.newFields)
        let options = ImportOptions(columns: suggested.columns, mode: .update(matching: suggested.newFields[0].id, removesMissing: true))
        RecordImport.apply(table, options: options, to: &data, context: context)
        return (data, options)
    }

    @Test func importing() {
        let table = RecordSamples.largeTable(rows: rows, columns: 20)
        #expect(time("header", under: 0.05) { RecordImport.looksLikeHeader(table, context: context) })
        let suggested = time("suggestion", under: 0.2) { RecordImport.suggestion(for: table, hasHeader: true, data: BadgeData(), context: context) }
        #expect(suggested.newFields.count == 20 && suggested.newFields[3].kind == .date)
        let empty = BadgeData(fields: suggested.newFields)
        var options = ImportOptions(columns: suggested.columns)
        let filled = time("adding", under: 0.5) {
            var data = empty
            RecordImport.apply(table, options: options, to: &data, context: context)
            return data
        }
        #expect(filled.records.count == rows)
        options.mode = .update(matching: suggested.newFields[0].id, removesMissing: true)
        let same = time("updating, none changed", under: 0.5) {
            var data = filled
            return (RecordImport.apply(table, options: options, to: &data, context: context), data == filled)
        }
        #expect(same.0.unchanged == rows && same.1)
        let changed = RecordSamples.largeTable(rows: rows, columns: 20, changing: Set(0..<rows))
        let updated = time("updating, all changed", under: 0.5) {
            var data = filled
            return RecordImport.apply(changed, options: options, to: &data, context: context)
        }
        #expect(updated.updated == rows)
        #expect(time("table of records", under: 0.5) { RecordImport.table(of: filled.records, in: filled, context: context) }.rows.count == rows + 1)
    }

    @Test func badDatesAreNoSlower() {
        let field = DataField(name: "Day", kind: .date)
        let table = RecordSamples.table((0..<rows).map { ["never, \($0) times"] })
        let options = ImportOptions(hasHeader: false, columns: [ColumnMapping(column: 0, field: field.id)])
        let result = time("5,000 unreadable dates", under: 0.5) {
            var data = BadgeData(fields: [field])
            return RecordImport.apply(table, options: options, to: &data, context: context)
        }
        #expect(result.added == rows)
    }

    @Test func titles() {
        let (data, _) = imported()
        #expect(time("titles", under: 0.15) { data.titles(context: context) }.count == rows)
        #expect(time("titles, one by one", under: 0.15) { data.records.map { data.title(of: $0, context: context) } }.last?.isEmpty == false)
    }

    @Test func merging() {
        let (data, _) = imported()
        let rule = VisibilityRule(conditions: [RuleCondition(field: data.fields[2].id, test: .equals, value: "Department 3")])
        let layers = [RecordSamples.text("{Full Name|upper}"), RecordSamples.text("{Department}\n{Extra 5}", rule: rule),
                      RecordSamples.text("Until {Expires|MMM yyyy}"), RecordSamples.code("{ID}")]
        let stripe = MagneticStripe(track1: "{ID}^{Department}", track2: "{Expires|yyyyMMdd}")
        let design = BadgeDesign(front: CardSide(layers: layers), data: data, stripe: stripe)
        #expect(time("merging every record", under: 0.5) { data.records.map { design.merged(with: $0, context: context) } }.count == rows)
        // Laying out thousands of texts is slower; it's done once, off the main thread, before printing.
        let few = data.records.prefix(1_000)
        #expect(time("problems of 1,000 records", under: 1.5) { few.map { design.problems(for: $0, context: context) } }.allSatisfy { $0.count == 0 })
    }

    @Test func matchingPictures() {
        let (data, _) = imported()
        let files = data.records.indices.map { $0 % 2 == 0 ? "e_\(100_000 + $0) copy.jpg" : "\(data.records[$0][data.fields[1].id])_E-\(100_000 + $0).jpg" }
        let matches = time("5,000 pictures", under: 1.5) { PictureMatching.match(files, to: data, context: context) }
        #expect(matches.enumerated().allSatisfy { $1.record == data.records[$0].id })
    }

    @Test func searching() {
        let (data, _) = imported()
        var search = time("ready to search", under: 0.5) {
            var search = RecordSearch()
            search.update(to: data, context: context)
            return search
        }
        #expect(time("searching", under: 0.01) { search.matches("silva department 3") }?.isEmpty == false)
        var changed = data
        changed.records[rows / 2][data.fields[1].id] = "Someone Else"
        // Copied inside, so each run has the one change to take in.
        let updated = time("ready again after a change", under: 0.05) {
            var search = search
            search.update(to: changed, context: context)
            return search
        }
        #expect(updated.matches("someone else")?.count == 1)
        search.update(to: BadgeData())
        #expect(search.matches("silva") == [])
    }

    @Test func planningAnImport() {
        let table = RecordSamples.largeTable(rows: rows, columns: 20)
        let plan = time("a plan", under: 0.3) { ImportPlan(table, data: BadgeData(), context: context) }
        let data = time("what it does", under: 0.5) { plan.apply(context: context) }.data
        #expect(data.records.count == rows)
        let again = time("a plan to update", under: 0.4) { ImportPlan(table, data: data, context: context) }
        #expect(again.updates && again.apply(context: context).result.unchanged == rows)
        var copied = data
        #expect(time("copies of every record", under: 0.1) { copied = data; return copied.duplicateRecords(Set(data.records.map(\.id))) }.count == rows)
    }

    @Test func editingTheFields() {
        let (data, _) = imported()
        let design = BadgeDesign(front: CardSide(layers: [RecordSamples.text("{Full Name}")]), data: data)
        #expect(time("renaming a field", under: 0.05) { design.renamingField(data.fields[1].id, to: "Who") }.usedFields.map(\.name) == ["Who"])
        #expect(time("removing a field", under: 0.1) { design.removingField(data.fields[1].id) }.data.fields.count == 19)
    }
}
