import Foundation
import Testing
@testable import DogTagsKit

/// Damaged, enormous and malicious files, and speed.
struct TableHostileTests {
    #if DEBUG
    /// Debug builds are many times slower, so they try less.
    private static let effort = 1
    #else
    private static let effort = 5
    #endif

    // MARK: Limits

    @Test func tooManyRowsOrColumnsAreRefused() throws {
        func text(row: Int, column: Int) -> Data { Data((String(repeating: "\n", count: row) + String(repeating: ",", count: column) + "x").utf8) }
        #expect(try TableFile.read(text(row: 199_999, column: 999), format: .csv)[0].rows.count == 200_000)
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(text(row: 200_000, column: 0), format: .csv) }
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(text(row: 0, column: 1_000), format: .csv) }
        // However many are empty.
        #expect(try TableFile.read(Data(("a" + String(repeating: ",", count: 300_000) + String(repeating: "\n", count: 300_000)).utf8), format: .csv)[0].texts == [["a"]])

        for reference in ["A200001", "ALM1"] {
            let data = try TableTestFile.xlsx(rows: "<row><c r=\"\(reference)\"><v>1</v></c></row>")
            #expect(throws: TableFileError.tooLarge) { try TableFile.read(data, format: .xlsx) }
        }
        let cell = "<table:table-cell office:value-type=\"float\" office:value=\"1\""
        for rows in ["<table:table-row table:number-rows-repeated=\"200001\">\(cell)/></table:table-row>",
                     "<table:table-row table:number-rows-repeated=\"9223372036854775807\">\(cell)/></table:table-row>",
                     "<table:table-row>\(cell) table:number-columns-repeated=\"1001\"/></table:table-row>",
                     "<table:table-row table:number-rows-repeated=\"150000\">\(cell) table:number-columns-repeated=\"500\"/></table:table-row>"] {
            #expect(throws: TableFileError.tooLarge) { try TableTestFile.odsRows(rows) }
        }
        let table = DataTable(rows: Array(repeating: [], count: 200_000) + [[TableCell("x")]])
        for format in TableFormat.allCases {
            #expect(throws: TableFileError.tooLarge) { try TableFile.write(table, format: format) }
        }
    }

    @Test func aFewBytesCantStandForEndlessText() throws {
        // A long shared text in many cells, and spaces by the billion.
        let long = String(repeating: "a", count: 1_000_000)
        let cells = String(repeating: "<c t=\"s\"><v>0</v></c>", count: 200)
        let shared = try TableTestFile.xlsx(rows: "<row>\(cells)</row>", strings: "<si><t>\(long)</t></si>")
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(shared, format: .xlsx) }
        let spaces = String(repeating: "<text:s text:c=\"9223372036854775807\"/>", count: 1_000)
        #expect(throws: TableFileError.tooLarge) { try TableTestFile.odsRows("<table:table-row><table:table-cell><text:p>\(spaces)</text:p></table:table-cell></table:table-row>") }
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(Data((long + long).utf8), format: .csv) }
    }

    /// Files of a few kilobytes that would take minutes, or gigabytes.
    @Test func aFewBytesCantAskForEndlessWork() throws {
        // Spaces in cells that are numbers, whose text isn't used.
        let spaced = "<table:table-cell office:value-type=\"float\" office:value=\"1\"><text:p><text:s text:c=\"1048576\"/></text:p></table:table-cell>"
        #expect(throws: TableFileError.tooLarge) { try TableTestFile.odsRows("<table:table-row>\(String(repeating: spaced, count: 200))</table:table-row>") }
        // A number format a million characters long, for every cell.
        let format = XLSXCellFormat(code: String(repeating: "#", count: 1_000_000) + "00")
        #expect(format == .number)
        // A cell in the last row of each of a thousand sheets.
        let far = TableTestFile.worksheet("<row r=\"200000\"><c r=\"A200000\"><v>1</v></c></row>")
        let sheets = Array(repeating: TableTestFile.Sheet(name: "A", rows: "", target: "worksheets/far.xml"), count: 1_000)
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(TableTestFile.xlsx(sheets, changing: ["xl/worksheets/far.xml": far]), format: .xlsx) }
        // Text longer than a cell's, stopped where it's read.
        let long = String(repeating: "_", count: 3 << 20)
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(TableTestFile.xlsx(rows: "", strings: "<si><t>\(long)</t></si>"), format: .xlsx) }
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(TableTestFile.xlsx(rows: "<row><c t=\"str\"><v>\(long)</v></c></row>"), format: .xlsx) }
    }

    /// The parser compares each of an element's attributes with all the others.
    @Test func elementsWithEndlessAttributesAreRefused() throws {
        func part(_ count: Int, before: String = "") -> String { "<?xml version=\"1.0\"?><!-- it's \" --><a>\(before)<b\((0..<count).map { " a\($0)='>\"'" }.joined())/></a>" }
        for text in [part(1_001), part(1_001, before: "<![CDATA[<x y=\"]]><!-- <x y=' -->"), part(1_001, before: "isn't")] {
            #expect(TablePartReader.hasCrowdedElement(Data(text.utf8)))
            #expect(TablePartReader.hasCrowdedElement(Data(text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] })))
            #expect(TablePartReader.hasCrowdedElement(Data([0xFE, 0xFF] + text.utf16.flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] })))
        }
        let many = part(1_000, before: String(repeating: "<c d=\"1\">it's</c>", count: 2_000) + "<![CDATA[<x y=\"]]><!-- <x y=' -->")
        #expect(!TablePartReader.hasCrowdedElement(Data(many.utf8)))
        try TablePartReader().read(Data(many.utf8))
        for text in ["", "<", "<a", "<a b=\"", "<!", "<!--", "<?", "<![CDATA["] { #expect(!TablePartReader.hasCrowdedElement(Data(text.utf8))) }
    }

    /// In UTF-7 and EBCDIC, quotes and "<!DOCTYPE" can be written so that a look at the bytes doesn't find them.
    @Test func encodingsThatHideWhatsInAPartAreRefused() throws {
        func ebcdic(_ text: String) throws -> Data {
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding("IBM037" as CFString))
            return try #require(text.data(using: String.Encoding(rawValue: encoding)))
        }
        let crowded = (0..<1_001).map { " a\($0)=+ACI-1+ACI-" }.joined()
        let spaces = String(repeating: " ", count: 3_000)
        let hidden = try [Data("<?xml version=\"1.0\" encoding=\"UTF-7\"?><a\(crowded)/>".utf8), Data("<?xml version='1.0' encoding = 'utf-7' ?><a/>".utf8),
                          Data("<?xml version=\"1.0\"\(spaces)encoding=\"UTF-7\"?><a/>".utf8), Data("<?xml version=\"1.0\"\nencoding=\"UTF-7\"?><a/>".utf8),
                          Data("<?xml version=\"encoding=utf-8\" encoding=\"UTF-7\"?><a/>".utf8), Data("<?xml version=\"1.0\" encoding=\"UTF-16LE\"?><a/>".utf8),
                          ebcdic("<?xml version=\"1.0\" encoding=\"IBM037\"?><a/>")]
        for part in hidden { #expect(throws: MalformedTablePart.self) { try TablePartReader().read(part) } }
        for text in ["<a/>", "\n<a/>", "<?xml version=\"1.0\"?><a/>", "<?xml version='1.0' encoding='utf-8'?><a/>", "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a/>"] {
            try TablePartReader().read(Data(text.utf8))
            try TablePartReader().read(Data([0xEF, 0xBB, 0xBF] + text.utf8))
        }
        let wide = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a/>"
        try TablePartReader().read(Data([0xFF, 0xFE] + wide.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        try TablePartReader().read(Data([0xFE, 0xFF] + wide.utf16.flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] }))
    }

    @Test func zipBombsAreRefused() throws {
        // Parts that say they expand to 300 MB are refused before they do. (Ones that lie about it are the ZIP reader's to stop.)
        for (path, format) in [("xl/workbook.xml", TableFormat.xlsx), ("content.xml", .ods)] {
            var bomb = try TableTestFile.zip([(path, String(repeating: " ", count: 100_000))])
            let directory = try #require(ZipTestArchive.centralDirectoryOffset(in: bomb))
            bomb.replaceSubrange((directory + 24)..<(directory + 28), with: withUnsafeBytes(of: UInt32(300 << 20).littleEndian) { Data($0) })
            #expect(throws: TableFileError.tooLarge) { try TableFile.read(bomb, format: format) }
        }
    }

    @Test func documentTypesAndEntitiesAreRefused() throws {
        let attacks = [
            "<!DOCTYPE x [<!ENTITY a \"aaaaaaaaaa\"><!ENTITY b \"&a;&a;&a;&a;&a;&a;&a;&a;\">]>", "<!DOCTYPE x SYSTEM \"file:///etc/hosts\">",
            "<!DOCTYPE x [<!ENTITY a SYSTEM \"file:///etc/hosts\">]>", "<!-- fine --><?pi x?><!DOCTYPE x>",
        ]
        for attack in attacks {
            let sheet = "<?xml version=\"1.0\"?>\(attack)<worksheet><sheetData><row><c t=\"str\"><v>&a;</v></c></row></sheetData></worksheet>"
            let workbook = try TableTestFile.xlsx([.init(name: "A", rows: "")], changing: ["xl/worksheets/sheet1.xml": sheet])
            #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(workbook, format: .xlsx) }
            let content = "<?xml version=\"1.0\"?>\(attack)<office:document-content xmlns:office=\"o\"><office:spreadsheet>&a;</office:spreadsheet></office:document-content>"
            #expect(throws: TableFileError.unreadable(.ods)) { try TableFile.read(TableTestFile.zip([("content.xml", content)]), format: .ods) }
        }
        #expect(!TablePartReader.declaresDocumentType(Data("<?xml version=\"1.0\"?><!-- a -> b -- --><a><!DOCTYPE></a>".utf8)))
        #expect(TablePartReader.declaresDocumentType(Data("<!DOCTYPE a>".utf16.flatMap { [UInt8(truncatingIfNeeded: $0), 0] })))
        #expect(!TablePartReader.declaresDocumentType(Data()))
    }

    @Test func elementsWithoutEndAreRefused() throws {
        let part = Data("<a><b/><b/><b/></a>".utf8)
        try TablePartReader(elementLimit: 4).read(part)
        #expect(throws: TableFileError.tooLarge) { try TablePartReader(elementLimit: 3).read(part) }
        let sheets = Array(repeating: TableTestFile.Sheet(name: "A", rows: "", target: "worksheets/sheet1.xml"), count: 1_001)
        let workbook = try TableTestFile.xlsx(sheets)
        #expect(throws: TableFileError.tooLarge) { try TableFile.read(workbook, format: .xlsx) }
    }

    @Test func aFewCellsFarApartTakeLittleRoom() throws {
        // 10,000 rows and 1,000 columns, but hardly anything in them.
        var rows = Array(repeating: [TableCell("x")], count: 10_000)
        rows[7] = Array(repeating: .empty, count: 999) + [TableCell("y")]
        for format in [TableFormat.xlsx, .ods] {
            let back = try TableFile.read(TableFile.write(DataTable(rows: rows), format: format), format: format)[0]
            #expect(back.rows == rows)
        }
    }

    @Test func deepNestingIsHarmless() throws {
        let deep = String(repeating: "<c>", count: 50_000)
        for rows in [deep, deep + String(repeating: "</c>", count: 50_000)] {
            _ = try? TableFile.read(TableTestFile.xlsx(rows: rows), format: .xlsx)
            _ = try? TableTestFile.odsRows(rows.replacingOccurrences(of: "c>", with: "table:table-cell>"))
        }
    }

    // MARK: Random damage

    /// Whatever is done to a file, reading it gives tables or a `TableFileError`, and tables within the limits.
    private func survives(_ data: Data, _ format: TableFormat) {
        do {
            let tables = try TableFile.read(data, format: format)
            #expect(!tables.isEmpty)
            #expect(tables.allSatisfy { $0.rows.count <= TableLimits.rows && $0.columnCount <= TableLimits.columns })
        } catch {
            #expect(error is TableFileError)
        }
    }

    private func damaged(_ data: Data, _ random: inout ZipTestRandom) -> Data {
        var bytes = [UInt8](data)
        for _ in 0...random.below(6) where !bytes.isEmpty {
            let place = random.below(bytes.count)
            switch random.below(6) {
            case 0: bytes[place] ^= UInt8(1 << random.below(8))
            case 1: bytes[place] = UInt8(random.below(256))
            case 2: bytes.removeSubrange(place..<min(place + 1 + random.below(40), bytes.count))
            case 3: bytes.insert(contentsOf: bytes[place..<min(place + 1 + random.below(60), bytes.count)], at: random.below(bytes.count))
            case 4: bytes[place] = [0x22, 0x3C, 0x3E, 0x26, 0x2D, 0x39, 0x00, 0xFF][random.below(8)]
            default: bytes.removeLast(random.below(bytes.count) / 8)
            }
        }
        return Data(bytes)
    }

    private static let sample = DataTable(name: "People", rows: [
        [TableCell("Name"), TableCell("ID"), TableCell("Since"), TableCell("Pay")],
        [TableCell("Silva, Ana"), TableCell("007"), .date("2026-12-24"), .number("1250.5")],
        [TableCell("Zoë \"Zed\"\nNúñez "), .empty, .date("1900-01-05"), .number("-3")],
    ])

    @Test(arguments: TableFormat.allCases) func damagedFilesNeverCrash(_ format: TableFormat) throws {
        let file = try TableFile.write(Self.sample, format: format)
        var random = ZipTestRandom(seed: 5)
        for _ in 0..<(300 * Self.effort) { survives(damaged(file, &random), format) }
        for _ in 0..<(60 * Self.effort) { survives(random.bytes(random.below(400)), format) }
    }

    @Test(arguments: [TableFormat.xlsx, .ods]) func damagedPartsNeverCrash(_ format: TableFormat) throws {
        // Damage inside the archive gets past its checksums only when it's zipped again.
        let formats = TableTestFile.styles(["14", "00000", "[h]:mm", "\"EMP-\"000", "yyyy-mm-dd h:mm;@"])
        let cells = "<row r=\"1\"><c r=\"A1\" s=\"0\"><v>46380.5</v></c><c r=\"B1\" s=\"1\"><v>123</v></c><c r=\"C1\" s=\"2\"><v>1.5</v></c>"
            + "<c r=\"D1\" s=\"3\"><v>7</v></c><c r=\"E1\" t=\"s\"><v>0</v></c><c r=\"F1\" t=\"inlineStr\"><is><r><t>a_x0041_</t></r></is></c>"
            + "<c r=\"G1\" t=\"d\"><v>2026-12-24T10:00:00</v></c><c r=\"H1\" t=\"b\"><v>1</v></c></row>"
        let row = "<table:table-row table:number-rows-repeated=\"2\"><table:table-cell table:number-columns-repeated=\"3\" office:value-type=\"date\" "
            + "office:date-value=\"2026-12-24T10:00:00\"><text:p>a<text:s text:c=\"3\"/>b</text:p></table:table-cell>"
            + "<table:table-cell office:value-type=\"time\" office:time-value=\"PT10H30M00S\"/><table:table-cell office:value-type=\"float\" office:value=\"12\"><text:p>0012</text:p></table:table-cell></table:table-row>"
        let files = format == .xlsx
            ? [try TableFile.write(Self.sample, format: .xlsx), try TableTestFile.xlsx(rows: cells, strings: "<si><t>Ana</t></si>", styles: formats)]
            : [try TableFile.write(Self.sample, format: .ods), try TableTestFile.ods("<table:table table:name=\"A\">\(row)</table:table>")]
        var random = ZipTestRandom(seed: 11)
        for file in files {
            let zip = try ZipReader(data: file)
            let parts = try zip.entries.map { (path: $0.path, data: try zip.read($0)) }
            for _ in 0..<(240 * Self.effort) {
                let target = random.below(parts.count)
                var writer = ZipWriter(limits: .testUnlimited)
                for (index, part) in parts.enumerated() { try writer.add(part.path, index == target ? damaged(part.data, &random) : part.data, compress: false) }
                survives(try writer.finish(), format)
            }
        }
    }

    @Test func numbersAndFormatsNeverCrash() throws {
        var random = ZipTestRandom(seed: 3)
        let code = Array("00##ydmhs.,;:[]\"\\_*$-@AMP/ E+%é ")
        for _ in 0..<(4_000 * Self.effort) {
            let format = XLSXCellFormat(code: String((0..<random.below(14)).map { _ in code[random.below(code.count)] }))
            let number = Double(bitPattern: random.next() &* 0x9E37_79B9_7F4A_7C15)
            if case let .padded(padding) = format { _ = padding.text(for: number); #expect(padding.text(for: 1234)?.contains("4") == true) }
            _ = XLSXDates.dateCell(number, uses1904: random.below(2) == 0)
            _ = XLSXDates.timeCell(number, isElapsed: random.below(2) == 0)
            // Numbers' text says the same number, to 15 digits.
            guard number.isFinite else { continue }
            let back = try #require(TableNumber.value(TableNumber.text(number)))
            #expect(abs(back - number) <= abs(number) * 1e-14)
        }
        for _ in 0..<2_000 {
            let days = random.below(3_652_059) - 719_162
            #expect(TableDate.parse(TableDate.text(days: days))?.days == days)
        }
    }

    // MARK: Speed

    @Test(arguments: TableFormat.allCases) func fiveThousandRowsReadQuickly(_ format: TableFormat) throws {
        let table = DataTable(name: "People", rows: (0..<(1_000 * Self.effort)).map { row in
            (0..<20).map { column in
                switch column % 5 {
                case 0: TableCell("Ana Silva \(row)")
                case 1: .number("\(row * column).25")
                case 2: .date(TableDate.text(days: 20_000 + row))
                case 3: TableCell("Lisbon, Portugal")
                default: TableCell("00\(row)")
                }
            }
        })
        var data = Data(), tables: [DataTable] = []
        let writing = try WorkTimer.seconds { data = try TableFile.write(table, format: format) }
        let reading = try WorkTimer.seconds { tables = try TableFile.read(data, format: format) }
        print("\(table.cellCount) cells of \(format): \(data.count >> 10) KB, written in \(writing) seconds, read in \(reading) seconds")
        #expect(tables[0].texts == table.texts)
        // About a quarter of a second at most on a Mac at rest.
        #if !DEBUG
        #expect(reading < 1, "read in \(reading) seconds")
        #expect(writing < 1, "written in \(writing) seconds")
        #endif
    }
}
