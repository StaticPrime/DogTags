import Foundation
import Testing
@testable import DogTagsKit

/// Records' whole trip: saved in a badge, opened again, written out as a table in each format, and brought back in.
@Suite struct RecordTripTests {
    private static let texts = [
        "Ana Silva", "Zoë Núñez-O’Brien", "Jose\u{301} Garci\u{301}a", "José García", "山田 太郎", "김민준", "สมชาย ใจดี", "Ngọc Trâm", "عائشة الحداد",
        "אנה כהן", "अनन्या शर्मा", "Дмитрий", "Ελένη", "Յանա", "👩🏽‍🚀 Bo", "\u{200F}עדי\u{200F}", "می\u{200C}خواهم", "İpek Yılmaz", "Straße",
        "two\nlines", "a\n\nb", "\"Zed\"", "\"", "'x", "a,b;c\td", "007", "0", "00123", "1E5", "1,5", "1.234", "12345678901234567890", "+351 912 345 678",
        "-5", "@ana", "=1+1", "3/4", "TRUE", "2026-12-24", "12/24/26", "14:30", "sep=;", "_x0041_", "#N/A", "{Name}", "{", "}", "|", "ana@example.com", "",
        "Silva, Ana", "a  b", "½", "\u{A0}x",
    ]
    private static let locales = ["en_US", "en_GB", "de_DE", "de_CH", "fr_FR", "pt_BR", "ja_JP", "ar_EG", "fa_IR", "th_TH", "he_IL", "hi_IN", "tr_TR"]

    /// Numbers the way a locale's people type them, as they're kept.
    private func number(_ context: ValueContext, _ random: inout SeededRandom) -> String {
        let formats = LocaleFormats.formats(for: context.locale)
        let typed = ["0", "7", "-3", "1234", "1.234", "12.345", "1250.5", "0.125", "123456789012345", "1234567.891"].randomElement(using: &random)!
        let exact = ExactNumber(stored: typed)!
        let number = [formats.text(for: exact, pattern: "#,##0.######")!, formats.text(for: exact, pattern: "0.######")!, formats.text(for: exact, pattern: "0.000000")!,
                "00\(random.next() % 1_000)", "n/a", ""].randomElement(using: &random)!
        return BadgeData.storedValue(from: number, kind: .number, context: context)
    }

    @Test(arguments: locales) func everyValueComesBack(_ locale: String) throws {
        let context = RecordSamples.context(locale)
        var random = SeededRandom(UInt64(locale.utf8.reduce(7) { $0 * 31 + Int($1) }))
        let id = DataField(name: "ID", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 5)), name = DataField(name: "Name"), notes = DataField(name: "Notes")
        let day = DataField(name: "Issued", kind: .date), rate = DataField(name: "Rate", kind: .number)
        let label = DataField(name: "Label", kind: .computed, formula: .combined("{Name} {ID}")), photo = DataField(name: "Photo", kind: .picture)
        var data = BadgeData(fields: [id, name, notes, day, rate, label, photo])
        for index in 0..<40 {
            var record = data.makeRecord()
            record[name.id] = Self.texts.randomElement(using: &random)!
            record[notes.id] = Self.texts[index % Self.texts.count]
            record[day.id] = ["2026-12-24", "2027-02-03", "1987-06-05", "1904-02-29", "soon", ""].randomElement(using: &random)!
            record[rate.id] = number(context, &random)
            if index % 3 == 0 { record.pictures[photo.id] = RecordSamples.picture() }
            data.records.append(record)
        }
        func bytes(_ data: BadgeData) -> [[UUID: [UInt8]]] { data.records.map { $0.values.mapValues { Array($0.utf8) } } }

        let opened = try BadgeFile.read(BadgeFile.write(BadgeDesign(data: data), assets: AssetStore(), includesPreview: false)).design.data
        #expect(opened == data && bytes(opened) == bytes(data))

        for format in TableFormat.allCases {
            let table = try TableFile.read(TableFile.write(RecordImport.table(of: opened.records, in: opened, context: context), format: format, locale: context.locale),
                                           format: format)[0]
            #expect(RecordImport.looksLikeHeader(table, context: context))
            let suggested = RecordImport.suggestion(for: table, hasHeader: true, data: opened, context: context)
            #expect(suggested.columns.map(\.field) == [id, name, notes, day, rate].map(\.id) + suggested.newFields.map(\.id))
            #expect(suggested.newFields.map(\.name) == ["Photo File"])

            // Into a badge with nobody in it, each value is what it was.
            var empty = BadgeData(fields: opened.fields)
            RecordImport.apply(table, options: ImportOptions(columns: suggested.columns), to: &empty, context: context)
            #expect(empty.records.count == opened.records.count)
            for (back, record) in zip(empty.records, opened.records) {
                for field in [id, name, notes, day] {
                    #expect(Array(back[field.id].utf8) == Array(record[field.id].trimmed.utf8), "\(format), \(locale), \(record[field.id])")
                }
                let typed = record[rate.id], returned = back[rate.id]
                // Spreadsheets have no zeros at the end of a number.
                let isSpreadsheet = format == .xlsx || format == .ods
                #expect(returned == typed || isSpreadsheet && ExactNumber(stored: typed) != nil && ExactNumber(stored: returned) == ExactNumber(stored: typed),
                        "\(format), \(locale), \(typed) as \(returned)")
            }

            // Into the badge they came from, nothing changes at all, whichever field people are found by.
            for key in [id, name] where key == id || Set(opened.records.map { $0[name.id] }).count == opened.records.count {
                var same = opened
                let columns = suggested.columns.filter { opened.field(id: $0.field) != nil }
                let result = RecordImport.apply(table, options: ImportOptions(columns: columns, mode: .update(matching: key.id, removesMissing: true)), to: &same, context: context)
                #expect(result.unchanged == 40 && result.added + result.updated + result.removed == 0, "\(format), \(locale)")
                #expect(bytes(same) == bytes(opened) && same.records == opened.records)
            }
        }
    }
}
