import Foundation
import Testing
@testable import DogTagsKit

/// What's written comes back the same, in each format.
struct TableRoundTripTests {
    /// Text that's easy to lose or to take for something else.
    static let awkward = [
        "Ana Silva", "Zoë Núñez-O’Brien", "👩🏽‍🚀 Bo 🎈", "山田 太郎", "عائشة", "e\u{301} and é", "\"quoted\"", "\"", "\"\"", "it's",
        "a,b;c\td", "two\nlines", "\n", "a\n\nb\n", "007", "0", "1E5", "3/4", "1,5", "12345678901234567890", " leading", "trailing ", "a  b   c", "   ", "\t",
        "tab\t in", "=1+1", "+351 912 345 678", "-5", "@ana", "'x", "TRUE", "2026-12-24", "14:30", "<b>&amp;</b>", "]]>", "_x0041_", "snake_case",
        "sep=;", "#N/A", "\u{A0}nbsp\u{A0}", "zero\u{200B}width", "Ana, \"the\nBoss\"; Silva",
    ]

    @Test(arguments: TableFormat.allCases) func awkwardTextComesBack(_ format: TableFormat) throws {
        // Down a column on its own, across a row, and in the middle of others.
        let column = DataTable(name: "One", rows: Self.awkward.map { [TableCell($0)] })
        let row = DataTable(name: "One", rows: [Self.awkward.map { TableCell($0) }])
        let mixed = DataTable(name: "One", rows: Self.awkward.map { [TableCell("Ana"), TableCell($0), TableCell("Bo")] })
        for table in [column, row, mixed] {
            let back = try #require(try TableFile.read(TableFile.write(table, format: format), format: format).first)
            #expect(back.rows.count == table.rows.count)
            for (one, other) in zip(back.rows, table.rows) {
                // As stored, since "é" has two ways of being the same.
                #expect(one.map { Array($0.text.utf8) } == other.map { Array($0.text.utf8) })
                #expect(one.allSatisfy { $0.kind == .text })
            }
        }
    }

    @Test(arguments: TableFormat.allCases) func shapesComeBack(_ format: TableFormat) throws {
        let x = TableCell("x")
        let rows: [[TableCell]] = [[x, .empty, x], [], [.empty, x], [x]]
        let padded = DataTable(rows: rows.map { $0 + [.empty, .empty] } + [[], [.empty]])
        #expect(try TableFile.read(TableFile.write(padded, format: format), format: format)[0].rows == rows)
        // Nothing at all.
        for table in [DataTable(), DataTable(rows: [[], [.empty]])] {
            #expect(try TableFile.read(TableFile.write(table, format: format), format: format)[0].rows == [])
        }
    }

    @Test(arguments: [TableFormat.xlsx, .ods]) func kindsAndNamesComeBack(_ format: TableFormat) throws {
        let table = DataTable(name: "Équipe & Co", rows: [
            [.date("2026-12-24"), .number("2026"), TableCell("Name")],
            [.date("1900-01-01"), .number("-0.05"), TableCell("2026-12-24")],
            [.date("2000-02-29"), .number("123456789012345"), TableCell("5")],
            [.date("9999-12-31"), .number("1.5E+22"), TableCell("TRUE")],
        ])
        #expect(try TableFile.read(TableFile.write(table, format: format), format: format) == [table])
        // Kinds that don't fit their text give way to the text.
        let odd = DataTable(name: "Odd", rows: [[.date("soon"), .number("007"), .number("1,250"), .number("+5"), .number("12345678901234567890"),
                                                 .date("2026-12-24T10:00"), .date("2026-13-01")]])
        let back = try TableFile.read(TableFile.write(odd, format: format), format: format)[0]
        #expect(back.texts == odd.texts)
        #expect(back.rows[0].allSatisfy { $0.kind == .text })
        // Zeros at the end of a number are how it's shown, not part of it.
        #expect(try TableFile.read(TableFile.write(DataTable(rows: [[.number("12.50")]]), format: format), format: format)[0].rows == [[.number("12.5")]])
    }

    @Test func controlCharactersComeBackWhereTheyCan() throws {
        let text = "a\u{1}b\u{B}c\u{1F}\u{7F}\u{85}d\u{FFFE}\u{FFFF}"
        let table = DataTable(rows: [[TableCell(text)]])
        for format in [TableFormat.csv, .tsv, .xlsx] {
            #expect(try TableFile.read(TableFile.write(table, format: format), format: format)[0][0, 0].text == text, "\(format)")
        }
        #expect(try TableFile.read(TableFile.write(table, format: .ods), format: .ods)[0][0, 0].text == "abc\u{7F}\u{85}d")
        // A byte order mark in the text isn't taken for the file's own.
        for format in [TableFormat.csv, .tsv] {
            let marked = DataTable(rows: [[TableCell("\u{FEFF}a"), TableCell("b")]])
            let back = try TableFile.read(TableFile.write(marked, format: format), format: format)[0][0, 0].text
            #expect(back.unicodeScalars.elementsEqual("\u{FEFF}a".unicodeScalars))
        }
        // NUL, and the two other ways of ending a line.
        for format in TableFormat.allCases {
            let odd = DataTable(rows: [[TableCell("a\u{0}b\r\nc\rd")]])
            let back = try TableFile.read(TableFile.write(odd, format: format), format: format)[0][0, 0].text
            #expect(back == (format == .xlsx ? "a_x0000_b\nc\nd" : "ab\nc\nd"), "\(format)")
        }
    }

    @Test(arguments: [TableFormat.xlsx, .ods]) func everyPartIsWellFormed(_ format: TableFormat) throws {
        let tables = [DataTable(), DataTable(name: "<&\"'>", rows: Self.awkward.map { [TableCell($0), .number("5"), .date("2026-12-24")] })]
        for table in tables {
            let zip = try ZipReader(data: TableFile.write(table, format: format))
            #expect(!zip.isRecovered)
            for entry in zip.entries where entry.path != "mimetype" {
                #expect(XMLParser(data: try zip.read(entry)).parse(), "\(entry.path)")
            }
        }
    }

    @Test func randomTablesComeBack() throws {
        var random = ZipTestRandom(seed: 24)
        let pieces = Self.awkward + ["", "", "", "x", "Name", "é"]
        for _ in 0..<60 {
            let table = DataTable(name: "Any", rows: (0..<random.below(12)).map { _ in
                (0..<random.below(7)).map { _ in TableCell(pieces[random.below(pieces.count)] + pieces[random.below(pieces.count)]) }
            })
            for format in TableFormat.allCases {
                let back = try TableFile.read(TableFile.write(table, format: format), format: format)[0]
                #expect(back.rows.count <= table.rows.count)
                for row in table.rows.indices {
                    for column in 0..<table.columnCount { #expect(Array(back[row, column].text.utf8) == Array(table[row, column].text.utf8), "\(format)") }
                }
            }
        }
    }
}
