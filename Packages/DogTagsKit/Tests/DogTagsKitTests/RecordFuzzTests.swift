import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Random badges, records, tables and file names, as damaged files might hold: nothing may crash or hang, and what must
/// hold for any of them does.
@Suite struct RecordFuzzTests {
    private static let scraps = ["", " ", "{", "}", "|", "{A}", "{B|upper}", "{C|0000}", "{D|MMM yyyy}", "{E|#,##0.00}", "{Z}", "Ana Silva", "Silva, Ana", "2026-12-24",
                                 "2026-02-30", "12/24/26", "24.12.2026", "E-0007", "007", "9223372036854775807", "-9223372036854775808", "1,250.50", "1.250,50", "١٢٣",
                                 "é", "e\u{301}", "\u{301}", "👩‍👩‍👧", "\u{0}", "\n", "\r\n", "\u{2028}", "ß", "İ", "a@b.c", "ana.jpg", "..", "/", "\\", "'", "1e999", "nan", "50%",
                                 "山田 太郎", "\u{202E}abc", "Dec", "Sept 5, 2026", "24 de diciembre de 2026", "0", "-", "--", "24:00", "T12:00"]
    private static let locales = ["en_US", "en_GB", "de_DE", "ar", "ar_EG", "ja_JP", "th_TH", "ar_SA@calendar=islamic-umalqura", "fa_IR", "tr_TR", ""]

    private func scrap(_ random: inout SeededRandom) -> String {
        (0..<Int.random(in: 0...3, using: &random)).map { _ in Self.scraps.randomElement(using: &random)! }.joined()
    }

    private func number(_ random: inout SeededRandom) -> Int {
        [0, 1, -1, 12, -400, 100_000, .max, .min, Int.random(in: -50...50, using: &random)].randomElement(using: &random)!
    }

    private func context(_ random: inout SeededRandom) -> ValueContext {
        let seconds = [1_798_113_600, 0, -1e11, 1e11, .nan, .infinity, 1e300, Double.random(in: -1e10...1e10, using: &random)].randomElement(using: &random)!
        let locale = Self.locales.randomElement(using: &random)!, zone = Bool.random(using: &random) ? "GMT" : "Pacific/Kiritimati"
        return RecordSamples.context(locale, date: Date(timeIntervalSince1970: seconds), zone: zone)
    }

    private func data(_ random: inout SeededRandom) -> BadgeData {
        let ids = (0..<8).map { _ in UUID() }
        let fields = ["A", "B", "C", "D", "E", "Name", "ID", "Photo"].enumerated().map { place, name in
            let kind = FieldKind.allCases.randomElement(using: &random)!
            // As many digits as a file can ask for.
            let digits = Int.random(in: 1...30, using: &random)
            let serial = SerialFormat(prefix: scrap(&random), suffix: scrap(&random), digits: digits, next: number(&random), step: number(&random))
            let formula: FieldFormula = switch Int.random(in: 0...2, using: &random) {
            case 0: .today
            case 1: .dateAfter(field: Bool.random(using: &random) ? ids.randomElement(using: &random) : UUID(), years: number(&random),
                               months: number(&random), days: number(&random))
            default: .combined(scrap(&random))
            }
            let name = Int.random(in: 0...9, using: &random) == 0 ? scrap(&random) : name
            return DataField(id: ids[place], name: name, kind: kind, serial: serial, formula: formula)
        }
        let records = (0..<Int.random(in: 0...5, using: &random)).map { _ in
            var record = BadgeRecord()
            for id in ids where Bool.random(using: &random) { record.values[id] = scrap(&random) }
            for id in ids where Int.random(in: 0...4, using: &random) == 0 { record.pictures[id] = RecordSamples.picture() }
            return record
        }
        return BadgeData(fields: fields, records: records)
    }

    @Test(arguments: 0..<8) func randomBadgesAreSafe(_ seed: Int) throws {
        var random = SeededRandom(UInt64(seed) + 100)
        for _ in 0..<150 {
            let data = data(&random), context = context(&random), ids = data.fields.map(\.id) + [UUID()]
            func rule() -> VisibilityRule? {
                guard Bool.random(using: &random) else { return nil }
                let conditions = (0..<Int.random(in: 0...2, using: &random)).map { _ in
                    RuleCondition(field: ids.randomElement(using: &random)!, test: RuleTest.allCases.randomElement(using: &random)!, value: scrap(&random))
                }
                return VisibilityRule(match: Bool.random(using: &random) ? .all : .any, conditions: conditions)
            }
            let symbology = Symbology.allCases.randomElement(using: &random)!
            let layers = [RecordSamples.layer(.text(TextContent(string: scrap(&random))), rule: rule()),
                          RecordSamples.layer(.barcode(BarcodeContent(symbology: symbology, value: scrap(&random))), rule: rule()),
                          RecordSamples.layer(.placeholder(PlaceholderContent(field: ids.randomElement(using: &random))), rule: rule())]
            let group = RecordSamples.layer(.group(GroupContent(layers: layers.map { $0.withNewIDs() })), rule: rule())
            let stripe = MagneticStripe(track1: scrap(&random), track2: scrap(&random), track3: scrap(&random))
            let chip = ChipRecipe(numberField: ids.randomElement(using: &random), numberFormat: ChipNumberFormat.allCases.randomElement(using: &random)!,
                                  messages: ChipMessage.Kind.allCases.map { ChipMessage(kind: $0, words: scrap(&random)) },
                                  sectors: [ChipSector(sector: number(&random), block: number(&random), words: scrap(&random)), ChipSector(words: scrap(&random))])
            let design = BadgeDesign(front: CardSide(layers: layers), back: CardSide(layers: [group]), data: data, stripe: stripe, chip: chip)
            _ = design.usedFields
            for record in data.records + [BadgeRecord()] {
                let merged = design.merged(with: record, context: context)
                #expect(merged.front.allLayers.map(\.id) == design.front.allLayers.map(\.id) && merged.data.records.isEmpty)
                let failed = design.problems(for: record, context: context).compactMap { if case let .stripe(error) = $0.kind { error } else { nil } }
                let written = StripeTrack.allCases.filter { (try? $0.marked(merged.stripe?[$0] ?? "")) != nil }
                #expect(failed.count + written.count == StripeTrack.allCases.count)
                #expect(merged.chip?.messages.map(\.id) == chip.messages.map(\.id) && merged.chip?.sectors.map(\.id) == chip.sectors.map(\.id))
                #expect(!data.title(of: record, context: context).isEmpty)
                for field in data.fields {
                    let value = data.value(of: field, in: record, context: context)
                    #expect(field.kind.isTyped ? value == record[field.id] : value.utf8.count <= RecordReader.longestMerge + 100)
                    _ = data.displayValue(of: field, in: record, format: scrap(&random), context: context)
                }
            }
            let id = ids.randomElement(using: &random)!
            let removed = design.removingField(id)
            #expect(removed.data.field(id: id) == nil && !removed.usedFields.contains { $0.id == id })
            let renamed = design.renamingField(id, to: scrap(&random))
            #expect(renamed.data.fields.map(\.id) == data.fields.map(\.id) && renamed.data.records == data.records)
            _ = RecordImport.table(of: data.records, in: data, context: context)
        }
    }

    @Test(arguments: 0..<8) func randomTablesAreSafe(_ seed: Int) {
        var random = SeededRandom(UInt64(seed) + 500)
        for _ in 0..<150 {
            var data = data(&random)
            let context = context(&random)
            let table = DataTable(rows: (0..<Int.random(in: 0...6, using: &random)).map { _ in
                (0..<Int.random(in: 0...10, using: &random)).map { _ in
                    TableCell(scrap(&random), kind: [.text, .text, .number, .date].randomElement(using: &random)!)
                }
            })
            let hasHeader = RecordImport.looksLikeHeader(table, context: context)
            let suggested = RecordImport.suggestion(for: table, hasHeader: Bool.random(using: &random), data: data, context: context)
            #expect(Set(suggested.columns.map(\.column)).count == suggested.columns.count)
            #expect(Set(suggested.columns.map(\.field)).count == suggested.columns.count)
            #expect(suggested.newFields.allSatisfy { FieldTokens.isValidName($0.name) })
            data.fields += suggested.newFields
            #expect(suggested.columns.allSatisfy { data.field(id: $0.field)?.kind.isTyped == true })
            let key = data.fields.randomElement(using: &random)!.id, other = data.fields.randomElement(using: &random)!.id
            let strays = [ColumnMapping(column: number(&random), header: scrap(&random), field: other), ColumnMapping(column: 1, field: UUID())]
            let mode: ImportMode = [.add, .replace, .update(matching: key, removesMissing: Bool.random(using: &random))].randomElement(using: &random)!
            let options = ImportOptions(hasHeader: hasHeader, columns: suggested.columns + strays, mode: mode)
            _ = RecordImport.realigned(options, to: table)
            let before = data
            let result = RecordImport.apply(table, options: options, to: &data, context: context)
            #expect(data.records.count == before.records.count + result.added - result.removed)
            #expect(Set(data.records.map(\.id)).count == data.records.count && result.warnings.count <= ImportRun.warningLimit + 1)
            #expect(data.records.allSatisfy { !$0.values.values.contains("") } || before.records.contains { $0.values.values.contains("") })
            // The same rows again change nothing when they update.
            if case .update = mode {
                let once = data
                let again = RecordImport.apply(table, options: options, to: &data, context: context)
                #expect(again.updated == 0 && again.removed == 0 && data.records.count == once.records.count + again.added)
            }
        }
    }

    @Test(arguments: 0..<4) func randomFileNamesAreSafe(_ seed: Int) {
        var random = SeededRandom(UInt64(seed) + 900)
        for _ in 0..<150 {
            let data = data(&random), files = (0..<20).map { _ in scrap(&random) + [".jpg", "", ".png", " 2.heic"].randomElement(using: &random)! }
            let matches = PictureMatching.match(files, to: data, context: context(&random))
            #expect(matches.map(\.file) == Array(files.indices) && matches.allSatisfy { $0.record.map { data.record(id: $0) != nil } ?? true })
        }
    }

    @Test func randomTextIsReadSafely() {
        var random = SeededRandom(7)
        for _ in 0..<4_000 {
            let text = scrap(&random), context = context(&random)
            if let stored = BadgeData.storedDate(from: text, context: context) {
                #expect(CivilDate(stored: stored) != nil && BadgeData.storedDate(from: stored, context: context) == stored)
            }
            if let number = LocaleFormats.formats(for: context.locale).number(from: text) {
                #expect(ExactNumber(number.text, decimalSeparator: ".", groupingSeparator: ",") == number)
            }
        }
    }
}
