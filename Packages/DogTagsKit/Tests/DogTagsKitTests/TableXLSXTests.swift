import Foundation
import Testing
@testable import DogTagsKit

/// Excel workbooks.
struct TableXLSXTests {
    private func row(_ cells: String, strings: String? = nil, styles: String? = nil) throws -> [TableCell] {
        let tables = try TableFile.read(TableTestFile.xlsx(rows: "<row r=\"1\">\(cells)</row>", strings: strings, styles: styles), format: .xlsx)
        return tables[0].rows.first ?? []
    }

    // MARK: Values

    @Test func everyTypeOfCell() throws {
        let cells = try row("""
        <c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>Bo</t></is></c><c r="C1"><v>12.50</v></c><c r="D1" t="b"><v>1</v></c>\
        <c r="E1" t="b"><v>0</v></c><c r="F1" t="e"><v>#N/A</v></c><c r="G1" t="str"><f>A1&amp;"!"</f><v>Ana!</v></c>\
        <c r="H1"><f>C1*2</f><v>25</v></c><c r="I1"><f>1+1</f></c><c r="J1" t="d"><v>2024-03-01T13:30:00Z</v></c>\
        <c r="K1" t="d"><v>T09:05</v></c><c r="L1" t="n"><v> 7 </v></c><c r="M1" s="99"><v>8</v></c><c r="N1" t="str"><v></v></c>
        """, strings: "<si><t>Ana</t></si>")
        #expect(cells == [TableCell("Ana"), TableCell("Bo"), .number("12.5"), TableCell("TRUE"), TableCell("FALSE"), .empty, TableCell("Ana!"),
                          .number("25"), .empty, .date("2024-03-01"), TableCell("09:05"), .number("7"), .number("8")])
    }

    @Test func richTextIsJoinedWithoutItsPronunciation() throws {
        let strings = """
        <si><r><rPr><b/></rPr><t xml:space="preserve">Ana </t></r><r><t>Silva</t></r></si>\
        <si><t>山田</t><rPh sb="0" eb="2"><t>ヤマダ</t></rPh><phoneticPr fontId="1"/></si>\
        <si><t xml:space="preserve"> Bo </t></si><si><t> Bo </t></si><si/><si><t><![CDATA[<b>&]]></t></si>
        """
        let cells = try row((0..<6).map { "<c t=\"s\"><v>\($0)</v></c>" }.joined()
            + "<c t=\"inlineStr\"><is><r><t>Bo</t></r><r><t xml:space=\"preserve\"> Chen</t></r><rPh sb=\"0\" eb=\"1\"><t>x</t></rPh></is></c>",
            strings: strings)
        #expect(cells.map(\.text) == ["Ana Silva", "山田", " Bo ", "Bo", "", "<b>&", "Bo Chen"])
    }

    @Test func escapedCharactersAreRead() {
        #expect(XLSXText.decode("a_x000D__x000A_b_x0009_c\r\nd") == "a\nb\tc\nd")
        #expect(XLSXText.decode("_x005F_x0041_ _x0041_ _x00_ _xZZZZ_ _x0000_") == "_x0041_ A _x00_ _xZZZZ_ _x0000_")
        #expect(XLSXText.decode("_xD83C__xDF88_") == "🎈")
        for text in ["_x0041_", "a\u{1}b", "snake_case_name", "_", "\u{FFFF}", "é_x000A_", "__x0041__", "\t \n"] {
            #expect(XLSXText.decode(XLSXText.encode(text)) == text)
        }
    }

    @Test func cellsGoWhereTheySay() throws {
        #expect(try XLSXSheetPart.position("xfd1048576") == (1_048_575, 16_383))
        let rows = "<row r=\"4\"><c r=\"C4\"><v>3</v></c><c r=\"A4\"><v>1</v></c><c><v>2</v></c></row><row><c><v>5</v></c></row>"
            + "<row r=\"2\"><c r=\"AB2\"><v>28</v></c></row><row r=\"900000\" s=\"1\"><c r=\"XFD900000\" s=\"1\"/></row>"
        let table = try TableFile.read(TableTestFile.xlsx(rows: rows), format: .xlsx)[0]
        #expect(table.rows.count == 5)
        #expect(table.columnCount == 28)
        #expect(table.rows[0].isEmpty && table.rows[2].isEmpty)
        #expect(table[1, 27].text == "28")
        #expect(table.rows[3].map(\.text) == ["1", "2", "3"])
        #expect(table.rows[4].map(\.text) == ["5"])
    }

    // MARK: Numbers

    @Test(arguments: [
        ("0.30000000000000004", "0.3"), ("1250.5", "1250.5"), ("100", "100"), ("0", "0"), ("-0", "0"), ("-12.75", "-12.75"),
        ("1.1000000000000001", "1.1"), ("0.1", "0.1"), ("123456789012345", "123456789012345"), ("1234567890123456", "1234567890123456"),
        ("12345678901234567890", "12345678901234567890"), ("1.23456789012345E+18", "1234567890123450000"), ("1E-3", "0.001"),
        ("5.0000000000000001E-2", "0.05"), ("1.5E+300", "1.5E+300"), ("2.5E-12", "2.5E-12"), ("99.989999999999995", "99.99"),
        ("0.33333333333333331", "0.333333333333333"), ("2.0000000000000004", "2"), ("1E5", "100000"), ("007", "7"),
    ]) func numbersReadAsAPersonWouldWriteThem(_ stored: String, expected: String) throws {
        #expect(try TableTestFile.cell(stored, format: "0") == .number(expected))
    }

    @Test(arguments: ["abc", "1,5", "0x10", "inf", "nan", "1E999"]) func whatIsNotANumberStaysText(_ stored: String) throws {
        #expect(try TableTestFile.cell(stored, format: "14") == TableCell(stored))
    }

    @Test(arguments: [
        ("123", "00000", "00123"), ("0", "00000", "00000"), ("1234567", "00000", "1234567"), ("123456789", "000-00-0000", "123-45-6789"),
        ("1234567", "000-00-0000", "001-23-4567"), ("123", "\"EMP-\"00000", "EMP-00123"), ("123", "\\E00000", "E00123"),
        ("5", "00", "05"), ("5", "[Color10]000", "005"), ("123", "[Blue]00000;[Red]-00000", "00123"), ("5551234", "(000) 000-0000", "(000) 555-1234"), ("7", "[$-409]000", "007"),
        ("12", "#000", "012"), ("987654", "00-0", "98765-4"),
    ]) func zeroPaddedNumbersComeAsShown(_ stored: String, format: String, expected: String) throws {
        #expect(try TableTestFile.cell(stored, format: format) == TableCell(expected))
    }

    @Test(arguments: ["0", "0.00", "#,##0", "00.00", "0%", "0.00E+00", "# ??/??", "@", "General", "[$€-407]00000", "[<100]000;0", "\"d\"0", "0\\y", "49", "37", "44"])
    func otherFormatsLeaveNumbersAlone(_ format: String) throws {
        #expect(try TableTestFile.cell("123", format: format) == .number("123"))
    }

    @Test func aFormatThatWouldChangeANumberDoesnt() throws {
        #expect(try TableTestFile.cell("12.5", format: "00000") == .number("12.5"))
        #expect(try TableTestFile.cell("-5", format: "00000") == .number("-5"))
    }

    // MARK: Dates

    @Test(arguments: [
        ("46380", "14"), ("46380", "22"), ("46380.75", "yyyy-mm-dd hh:mm"), ("46380", "[$-409]d-mmm-yy;@"), ("46380", "\"Day \"d"),
        ("46380", "[Red]mmm\\ yy"), ("46380", "dddd, mmmm d"), ("46380", "mmm"), ("46380.999", "[$-F800]dddd\\,\\ mmmm\\ dd\\,\\ yyyy"),
        ("46380", "yyyy\"年\"m\"月\"d\"日\";@"), ("46380", "31"), ("46380", "57"), ("46380", "m/d/yyyy h:mm AM/PM"),
    ]) func datesAreToldByTheirFormat(_ stored: String, format: String) throws {
        #expect(try TableTestFile.cell(stored, format: format) == .date("2026-12-24"))
    }

    @Test(arguments: [
        ("0.60416666666666663", "20", "14:30"), ("0.60416666666666663", "18", "14:30"), ("0.60434027777777777", "h:mm:ss", "14:30:15"),
        ("0.5", "22", "12:00"), ("46380.25", "hh:mm", "06:00"), ("1.1041666666666667", "[h]:mm", "26:30"), ("1.1041666666666667", "46", "26:30"),
        ("0.99999", "h:mm AM/PM", "23:59:59"), ("0.0010416666666667", "mm:ss", "00:01:30"), ("0", "h:mm", "00:00"), ("0.375", "[mm]:ss", "09:00"),
    ]) func aTimeAloneIsText(_ stored: String, format: String, expected: String) throws {
        #expect(try TableTestFile.cell(stored, format: format) == TableCell(expected))
    }

    @Test(arguments: [
        ("1", "1900-01-01"), ("59", "1900-02-28"), ("60", "1900-02-28"), ("61", "1900-03-01"), ("36526", "2000-01-01"), ("36585", "2000-02-29"),
        ("2958465", "9999-12-31"),
    ]) func daysCountFrom1900(_ stored: String, expected: String) throws {
        #expect(try TableTestFile.cell(stored, format: "14") == .date(expected))
    }

    @Test func daysCanCountFrom1904() throws {
        #expect(try TableTestFile.cell("0", format: "14", uses1904: true) == .date("1904-01-01"))
        #expect(try TableTestFile.cell("44918", format: "14", uses1904: true) == .date("2026-12-24"))
        #expect(try TableTestFile.cell("0.60416666666666663", format: "20", uses1904: true) == TableCell("14:30"))
    }

    @Test func numbersNoCalendarHoldsStayNumbers() throws {
        for stored in ["0", "-1", "2958466", "1E+15"] {
            #expect(try TableTestFile.cell(stored, format: "14").kind == .number, "\(stored)")
        }
    }

    // MARK: Sheets and parts

    @Test func visibleSheetsComeInOrder() throws {
        func sheet(_ name: String, state: String? = nil, type: String = "worksheet") -> TableTestFile.Sheet {
            .init(name: name, rows: "<row><c t=\"inlineStr\"><is><t>in \(name)</t></is></c></row>", state: state, type: type)
        }
        let data = try TableTestFile.xlsx([sheet("Zed"), sheet("Secret", state: "hidden"), sheet("Chart", type: "chartsheet"),
                                           sheet("Deep", state: "veryHidden"), sheet("R&amp;D", state: "visible")])
        let tables = try TableFile.read(data, format: .xlsx)
        #expect(tables.map(\.name) == ["Zed", "R&D"])
        #expect(tables.map { $0[0, 0].text } == ["in Zed", "in R&amp;D".replacingOccurrences(of: "&amp;", with: "&")])
        let hidden = try TableTestFile.xlsx([sheet("Secret", state: "hidden")])
        #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(hidden, format: .xlsx) }
    }

    @Test func targetsStayInsideTheWorkbook() {
        #expect(XLSXRelationships.resolve("worksheets/sheet1.xml", in: "xl/") == "xl/worksheets/sheet1.xml")
        #expect(XLSXRelationships.resolve("/xl/worksheets/a%20b.xml", in: "xl/") == "xl/worksheets/a b.xml")
        #expect(XLSXRelationships.resolve("../../../../etc/passwd", in: "xl/") == "etc/passwd")
        #expect(XLSXRelationships.resolve("./x\\..\\y.xml", in: "xl/") == "xl/y.xml")
        #expect(XLSXRelationships.resolve("", in: "") == "")
    }

    @Test func anythingOutsideIsNeverOpened() throws {
        let sheet = TableTestFile.Sheet(name: "A", rows: "<row><c><v>1</v></c></row>")
        for target in ["file:///etc/hosts", "https://example.invalid/sheet.xml"] {
            let data = try TableTestFile.xlsx([sheet], changing: ["xl/_rels/workbook.xml.rels": "<Relationships>"
                + TableTestFile.relationship("rId1", "worksheet", target, mode: "External") + "</Relationships>"])
            #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(data, format: .xlsx) }
        }
    }

    @Test func strictAndPrefixedWorkbooksAreRead() throws {
        let strict = "http://purl.oclc.org/ooxml"
        let data = try TableTestFile.zip([
            ("_rels/.rels", "<Relationships><Relationship Id=\"a\" Type=\"\(strict)/officeDocument/relationships/officeDocument\" Target=\"/book/main.xml\"/></Relationships>"),
            ("book/main.xml", "<x:workbook xmlns:x=\"\(strict)/spreadsheetml/main\" xmlns:q=\"\(strict)/officeDocument/relationships\"><x:sheets>"
                + "<x:sheet name=\"Strict\" sheetId=\"1\" q:id=\"b\"/></x:sheets></x:workbook>"),
            ("book/_rels/main.xml.rels", "<Relationships><Relationship Id=\"b\" Type=\"\(strict)/officeDocument/relationships/worksheet\" Target=\"s.xml\"/></Relationships>"),
            ("book/s.xml", "<x:worksheet xmlns:x=\"\(strict)/spreadsheetml/main\"><x:sheetData><x:row r=\"1\"><x:c r=\"A1\"><x:v>5</x:v></x:c>"
                + "<x:c r=\"B1\" t=\"inlineStr\"><x:is><x:t>Ana</x:t></x:is></x:c></x:row></x:sheetData></x:worksheet>"),
        ])
        let tables = try TableFile.read(data, format: .xlsx)
        #expect(tables == [DataTable(name: "Strict", rows: [[.number("5"), TableCell("Ana")]])])
    }

    @Test func brokenWorkbooksAreRefused() throws {
        let sheet = TableTestFile.Sheet(name: "A", rows: "<row><c><v>1</v></c></row>")
        let missingPart: [String: String?] = ["xl/worksheets/sheet1.xml": nil]
        let broken = [
            try TableTestFile.xlsx([sheet], changing: missingPart),
            try TableTestFile.xlsx([sheet], changing: ["xl/worksheets/sheet1.xml": "<worksheet><sheetData><row></sheetData></worksheet>"]),
            try TableTestFile.xlsx([sheet], changing: ["xl/workbook.xml": "<html/>"]),
            // Text that isn't there, and a cell nowhere.
            try TableTestFile.xlsx(rows: "<row><c t=\"s\"><v>3</v></c></row>", strings: "<si><t>Ana</t></si>"),
            try TableTestFile.xlsx(rows: "<row><c r=\"1A\"><v>3</v></c></row>"),
            Data("Name,ID\nAna,1\n".utf8), Data(),
        ]
        for data in broken { #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(data, format: .xlsx) } }
    }

    @Test func protectedWorkbooksSaySo() throws {
        let signature = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600)
        func name(_ text: String) -> Data { Data(text.utf8.flatMap { [$0, 0] } + [0, 0]) }
        #expect(throws: TableFileError.encrypted) { try TableFile.read(signature + name("EncryptedPackage"), format: .xlsx) }
        #expect(throws: TableFileError.encrypted) { try TableFile.read(signature, format: .xlsx) }
        // The format before .xlsx is kept the same way, but has no password to take off.
        #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(signature + name("Workbook"), format: .xlsx) }
    }

    // MARK: Writing

    @Test func columnsAreNamed() {
        #expect([0, 25, 26, 51, 701, 702, 999].map(XLSXWriter.columnName) == ["A", "Z", "AA", "AZ", "ZZ", "AAA", "ALL"])
    }

    @Test func workbooksHoldRealDatesAndNumbers() throws {
        let table = DataTable(name: "People", rows: [
            [TableCell("Name"), TableCell("ID"), TableCell("Since"), TableCell("Pay")],
            [TableCell("Ana"), TableCell("007"), .date("2026-12-24"), .number("1250.5")],
            [TableCell("Bo"), .number("007"), .date("1850-01-01"), .number("12345678901234567")],
        ])
        let sheet = try TableTestFile.part("xl/worksheets/sheet1.xml", of: TableFile.write(table, format: .xlsx))
        #expect(sheet.contains("<c r=\"A1\" s=\"2\" t=\"s\"><v>0</v></c>"))
        #expect(sheet.contains("<c r=\"C2\" s=\"1\"><v>46380</v></c>"))
        #expect(sheet.contains("<c r=\"D2\"><v>1250.5</v></c>"))
        #expect(sheet.contains("<c r=\"B2\" t=\"s\">") && sheet.contains("<c r=\"B3\" t=\"s\">"))
        #expect(sheet.contains("<c r=\"C3\" t=\"s\">") && sheet.contains("<c r=\"D3\" t=\"s\">"))
        for (date, serial) in [("1900-01-01", 1), ("1900-02-28", 59), ("1900-03-01", 61)] {
            #expect(TableDate.parse(date)?.days.flatMap(XLSXDates.number) == serial)
        }
    }

    @Test func sheetNamesAreMadeValid() {
        #expect(TableSheetName.valid("Staff [2026]: A/B?", longest: 31) == "Staff 2026 AB")
        #expect(TableSheetName.valid("'quoted' ", longest: 31) == "quoted")
        #expect(TableSheetName.valid("", longest: 31) == "Sheet1")
        #expect(TableSheetName.valid("***\u{1}", longest: 31) == "Sheet1")
        #expect(TableSheetName.valid("History", longest: 31) == "Sheet1")
        let long = TableSheetName.valid(String(repeating: "🎈", count: 40), longest: 31)
        #expect(long == String(repeating: "🎈", count: 15))
    }

    @Test func textPastWhatACellHoldsIsRefused() throws {
        let longest = String(repeating: "a", count: 32_767)
        #expect(try TableFile.read(TableFile.write(DataTable(rows: [[TableCell(longest)]]), format: .xlsx), format: .xlsx)[0][0, 0].text == longest)
        #expect(throws: TableFileError.tooLarge) { try TableFile.write(DataTable(rows: [[TableCell(longest + "a")]]), format: .xlsx) }
    }
}
