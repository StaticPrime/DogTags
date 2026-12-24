import Foundation
import Testing
@testable import DogTagsKit

/// Comma- and tab-separated text.
struct TableTextTests {
    private func read(_ text: String, format: TableFormat = .csv) throws -> [[String]] {
        try read(Data(text.utf8), format: format)
    }

    private func read(_ data: Data, format: TableFormat = .csv) throws -> [[String]] {
        let tables = try TableFile.read(data, format: format)
        #expect(tables.count == 1)
        #expect(tables[0].name == "")
        #expect(tables[0].rows.joined().allSatisfy { $0.kind == .text })
        return tables[0].texts
    }

    // MARK: Rows and fields

    @Test func quotedFieldsHoldAnything() throws {
        #expect(try read("Name,Title\r\n\"Silva, Ana\",\"The \"\"Boss\"\"\"\r\n\"Bo\r\nChen\",\"a\rb\nc\"\r\n")
            == [["Name", "Title"], ["Silva, Ana", "The \"Boss\""], ["Bo\nChen", "a\nb\nc"]])
        #expect(try read("a,\"\",c\n\"\"\"\",\"x\"y,z") == [["a", "", "c"], ["\"", "xy", "z"]])
    }

    @Test(arguments: ["\n", "\r", "\r\n"]) func everyLineBreakEndsARow(_ lineBreak: String) throws {
        let rows = ["Name,ID", "Ana,1", "", "Bo,2"].joined(separator: lineBreak)
        let expected = [["Name", "ID"], ["Ana", "1"], [], ["Bo", "2"]]
        #expect(try read(rows) == expected)
        #expect(try read(rows + lineBreak) == expected)
        #expect(try read(rows + lineBreak + lineBreak + ",,," + lineBreak) == expected)
    }

    @Test func raggedRowsKeepTheirPlaces() throws {
        let table = try #require(try TableFile.read(Data("a,b,c\n1\n1,2,3,4,,\n,,x\n".utf8), format: .csv).first)
        #expect(table.texts == [["a", "b", "c"], ["1"], ["1", "2", "3", "4"], ["", "", "x"]])
        #expect(table.columnCount == 4)
        #expect(table[1, 2] == .empty)
    }

    @Test func textIsNeverTurnedIntoSomethingElse() throws {
        let values = ["007", "1E5", "3/4", "1,5", " Ana ", "=1+1", "+351 912", "-", "TRUE", "2026-12-24", "'x", "0.10"]
        #expect(try read(values.joined(separator: "\t") + "\nx", format: .tsv) == [values, ["x"]])
    }

    @Test func aQuoteThatIsNeverClosedIsJustAQuote() throws {
        #expect(try read("Name,Size\n\"Ana,5\nBo,6\n") == [["Name", "Size"], ["\"Ana", "5"], ["Bo", "6"]])
        #expect(try read("Name,Size\n5\" pipe,\"6\"\nBo,6\"") == [["Name", "Size"], ["5\" pipe", "6"], ["Bo", "6\""]])
    }

    @Test func emptyFilesAreEmptyTables() throws {
        for text in ["", "\n", "\r\n\r\n", ",,,\n,,,\n", "\u{FEFF}"] {
            #expect(try read(text) == [])
        }
    }

    // MARK: Separators

    @Test(arguments: [
        ("Name;Height;Weight\nAna;1,62;55,5\nBo;1,80;80,2\n", ["Name", "Height", "Weight"]),
        ("Ana;1,62;55,5\nBo;1,80;80,2\n", ["Ana", "1,62", "55,5"]),
        ("Name\tCity\nAna\tLisbon, Portugal\nBo\tOslo, Norway\n", ["Name", "City"]),
        ("Silva, Ana\tDirector\nChen, Bo\tGuide\n", ["Silva, Ana", "Director"]),
        ("Name,Roles,Floor\nAna,Guide; Driver,2\nBo,Cook; Guide,3\n", ["Name", "Roles", "Floor"]),
        ("Name,Note\nAna,\"a;b;c;d\"\nBo,\"e;f;g;h\"\n", ["Name", "Note"]),
        ("Name;Languages\nAna;\"pt, en, fr\"\nBo;zh, en, no\n", ["Name", "Languages"]),
        ("Staff list\n\nName;ID\nAna;1\nBo;2\n", ["Staff list"]),
        ("Just one column\nAna\nBo\n", ["Just one column"]),
        ("a,b\n1\n1\n1\n", ["a", "b"]),
    ]) func theSeparatorIsWorkedOut(_ text: String, firstRow: [String]) throws {
        // Whatever the file's name says.
        for format in [TableFormat.csv, .tsv] { #expect(try read(text, format: format).first == firstRow) }
    }

    @Test func aFileCanNameItsSeparator() throws {
        #expect(try read("sep=;\r\na,b;c\r\n") == [["a,b", "c"]])
        #expect(try read("SEP=|\na|b,c\n") == [["a", "b,c"]])
        #expect(try read("sep=,") == [])
        #expect(try read("sep=ab,c\n") == [["sep=ab", "c"]])
    }

    // MARK: Encodings

    private static let accents = "Name,City\nZoë Núñez,São Paulo\nJürgen Größe,Malmö\nÉmile O’Brien,“Aix”\n"

    @Test(arguments: [String.Encoding.utf8, .windowsCP1252, .macOSRoman]) func accentsSurviveEveryEncoding(_ encoding: String.Encoding) throws {
        let data = try #require(Self.accents.data(using: encoding))
        #expect(try read(data) == [["Name", "City"], ["Zoë Núñez", "São Paulo"], ["Jürgen Größe", "Malmö"], ["Émile O’Brien", "“Aix”"]])
    }

    @Test func byteOrderMarksAreRead() throws {
        let text = "Name,ID\nZoë 🎈,é\n"
        let expected = [["Name", "ID"], ["Zoë 🎈", "é"]]
        let little = text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        let big = text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] }
        #expect(try read(Data([0xEF, 0xBB, 0xBF] + Array(text.utf8))) == expected)
        #expect(try read(Data([0xFF, 0xFE] + little)) == expected)
        #expect(try read(Data([0xFE, 0xFF] + big)) == expected)
        // UTF-16 without its mark, and with half a character at the end.
        #expect(try read(Data(little)) == expected)
        #expect(try read(Data(big)) == expected)
        #expect(try read(Data([0xFF, 0xFE] + little + [0x41])) == expected)
    }

    @Test(arguments: ["José", "Muñoz", "Müller", "Köhler", "Bjørn", "François", "Åse", "Øyvind", "João", "Citroën", "GARÇÃO", "MÜLLER", "Ægir", "Zoë"])
    func oneNameIsEnoughToTellOlderEncodings(_ name: String) throws {
        for encoding in [String.Encoding.windowsCP1252, .macOSRoman] {
            #expect(try read(try #require("Name,ID\n\(name),1\n".data(using: encoding))) == [["Name", "ID"], [name, "1"]], "\(encoding)")
        }
    }

    @Test func damagedUTF8IsStillUTF8() throws {
        var data = Data("Zoë,Núñez,São".utf8)
        data.append(contentsOf: [0xC3])
        #expect(try read(data) == [["Zoë", "Núñez", "São\u{FFFD}"]])
    }

    @Test func otherKindsOfFileAreRefused() throws {
        let workbook = try TableFile.write(DataTable(rows: [[TableCell("Ana")]]), format: .xlsx)
        for format in [TableFormat.csv, .tsv] {
            #expect(throws: TableFileError.unreadable(format)) { try TableFile.read(workbook, format: format) }
            #expect(throws: TableFileError.unreadable(format)) { try TableFile.read(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13]), format: format) }
        }
    }

    // MARK: Writing

    @Test func onlyWhatNeedsQuotesGetsThem() throws {
        let table = DataTable(rows: [
            [TableCell("Name"), TableCell("ID"), TableCell("Since")],
            [TableCell("Silva, Ana"), TableCell("007"), .date("2026-12-24")],
            [TableCell("The \"Boss\""), .number("1250.5")],
            [TableCell(" x"), TableCell("a\nb"), TableCell("=1+1")],
        ])
        let english = Locale(identifier: "en_US"), csv = try TableFile.write(table, format: .csv, locale: english)
        #expect(csv.starts(with: [0xEF, 0xBB, 0xBF]))
        #expect(String(decoding: csv.dropFirst(3), as: UTF8.self)
            == "Name,ID,Since\r\n\"Silva, Ana\",007,2026-12-24\r\n\"The \"\"Boss\"\"\",1250.5,\r\n\" x\",\"a\nb\",=1+1\r\n")
        let tsv = try TableFile.write(table, format: .tsv, locale: english)
        #expect(String(decoding: tsv, as: UTF8.self)
            == "Name\tID\tSince\r\n\"Silva, Ana\"\t007\t2026-12-24\r\n\"The \"\"Boss\"\"\"\t1250.5\t\r\n\" x\"\t\"a\nb\"\t=1+1\r\n")
    }

    @Test func otherSeparatorsInWhatIsWrittenDontMislead() throws {
        // Every row has more semicolons than commas, and the first could be taken for a line naming the separator.
        let rows = [["sep=;", "b"], ["a;b;c;d", "x\ty\tz"], ["e;f;g;h", "1,5"]]
        for format in [TableFormat.csv, .tsv] {
            let data = try TableFile.write(DataTable(rows: rows.map { $0.map { TableCell($0) } }), format: format)
            #expect(try read(data) == rows)
        }
        let column = [["Silva; Ana"], ["Chen; Bo"], ["a\tb"], ["1,5"]]
        #expect(try read(TableFile.write(DataTable(rows: column.map { $0.map { TableCell($0) } }), format: .csv)) == column)
    }
}
