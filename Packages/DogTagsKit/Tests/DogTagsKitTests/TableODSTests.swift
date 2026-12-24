import Foundation
import Testing
@testable import DogTagsKit

/// OpenDocument spreadsheets.
struct TableODSTests {
    private func cell(_ attributes: String, _ shown: String? = nil) throws -> TableCell {
        let content = shown.map { "<text:p>\($0)</text:p>" } ?? ""
        let rows = try TableTestFile.odsRows("<table:table-row><table:table-cell \(attributes)>\(content)</table:table-cell></table:table-row>")
        return rows.first?.first ?? .empty
    }

    @Test func everyTypeOfValue() throws {
        #expect(try cell("office:value-type=\"string\"", "Ana") == TableCell("Ana"))
        #expect(try cell("office:value-type=\"string\" office:string-value=\"Ana\"", "shown") == TableCell("Ana"))
        #expect(try cell("office:value-type=\"float\" office:value=\"1250.50\"", "1,250.50") == .number("1250.5"))
        #expect(try cell("office:value-type=\"float\" office:value=\"0.30000000000000004\"", "0.3") == .number("0.3"))
        #expect(try cell("office:value-type=\"percentage\" office:value=\"0.5\"", "50%") == .number("0.5"))
        #expect(try cell("office:value-type=\"currency\" office:currency=\"EUR\" office:value=\"12\"", "12,00 €") == .number("12"))
        #expect(try cell("office:value-type=\"boolean\" office:boolean-value=\"true\"", "WAHR") == TableCell("TRUE"))
        #expect(try cell("office:value-type=\"boolean\" office:boolean-value=\"false\"", "x") == TableCell("FALSE"))
        #expect(try cell("office:value-type=\"date\" office:date-value=\"2026-12-24\"", "24/12/26") == .date("2026-12-24"))
        #expect(try cell("office:value-type=\"date\" office:date-value=\"2026-12-24T14:30:00.000000001\"", "x") == .date("2026-12-24"))
        #expect(try cell("office:value-type=\"date\" office:date-value=\"1899-12-30T14:30:00\"", "x") == TableCell("14:30"))
        #expect(try cell("office:value-type=\"time\" office:time-value=\"PT14H30M00S\"", "x") == TableCell("14:30"))
        #expect(try cell("office:value-type=\"time\" office:time-value=\"PT26H05M09.6S\"", "x") == TableCell("26:05:10"))
        #expect(try cell("table:formula=\"of:=1/0\" office:value-type=\"string\" office:string-value=\"\" calcext:value-type=\"error\"", "#DIV/0!") == .empty)
        #expect(try cell("table:formula=\"of:=1+1\" office:value-type=\"float\" office:value=\"2\"", "2") == .number("2"))
    }

    @Test func whatCantBeReadComesAsShown() throws {
        #expect(try cell("office:value-type=\"date\" office:date-value=\"-0044-03-15\"", "March 15, 44 BC") == TableCell("March 15, 44 BC"))
        #expect(try cell("office:value-type=\"date\" office:date-value=\"2026-02-30\"", "x") == TableCell("x"))
        #expect(try cell("office:value-type=\"float\" office:value=\"many\"", "many") == TableCell("many"))
        #expect(try cell("office:value-type=\"time\" office:time-value=\"noon\"", "noon") == TableCell("noon"))
        #expect(try cell("office:value-type=\"mystery\"", "x") == TableCell("x"))
        #expect(try cell("", "x") == TableCell("x"))
    }

    @Test(arguments: [("123", "00123", true), ("123", "EMP-00123", true), ("0", "0000", true), ("1234567", "001-23-4567", true), ("12345", "12345", false),
                      ("0", "0", false), ("0.5", "0.50", false), ("0", "0.00", false), ("5", "05.00", false), ("123", "00124", false)])
    func zeroPaddedNumbersComeAsShown(_ value: String, shown: String, isPadded: Bool) throws {
        #expect(try cell("office:value-type=\"float\" office:value=\"\(value)\"", shown) == (isPadded ? TableCell(shown) : .number(value)))
    }

    @Test func aNumberStyleTellsIDsFromAmounts() throws {
        let styles = """
        <number:number-style style:name="N1"><number:number number:decimal-places="0" number:min-integer-digits="9">\
        <number:embedded-text number:position="4">-</number:embedded-text></number:number></number:number-style>\
        <number:number-style style:name="N2"><number:number number:decimal-places="2" number:min-integer-digits="2"/></number:number-style>\
        <number:number-style style:name="N3"><number:number number:min-integer-digits="4" number:grouping="true"/></number:number-style>\
        <number:percentage-style style:name="N4"><number:number number:decimal-places="0" number:min-integer-digits="2"/></number:percentage-style>\
        <style:style style:name="id" style:family="table-cell" style:data-style-name="N1"/>\
        <style:style style:name="amount" style:family="table-cell" style:data-style-name="N2"/>\
        <style:style style:name="grouped" style:family="table-cell" style:data-style-name="N3"/>
        """
        func number(_ value: String, _ shown: String, style: String? = nil) -> String {
            "<table:table-cell\(style.map { " table:style-name=\"\($0)\"" } ?? "") office:value-type=\"float\" office:value=\"\(value)\"><text:p>\(shown)</text:p></table:table-cell>"
        }
        // By the cell's own style, its row's or its column's, the closest one first.
        let body = "<table:table table:name=\"A\"><table:table-column table:default-cell-style-name=\"id\"/><table:table-column table:number-columns-repeated=\"16383\"/>"
            + "<table:table-row>\(number("123456789", "123-45-6789"))\(number("123456789", "123-45-6789", style: "id"))\(number("5", "05.00", style: "amount"))</table:table-row>"
            + "<table:table-row table:default-cell-style-name=\"grouped\">\(number("1234", "1,234"))\(number("1234567", "001-23-4567", style: "id"))</table:table-row>"
            + "<table:table-row>\(number("12.5", "000-00-0013"))\(number("50", "50", style: "none"))</table:table-row></table:table>"
        let table = try TableFile.read(TableTestFile.ods(body, styles: styles), format: .ods)[0]
        #expect(table.rows == [[TableCell("123-45-6789"), TableCell("123-45-6789"), .number("5")], [.number("1234"), TableCell("001-23-4567")],
                               [.number("12.5"), .number("50")]])
    }

    @Test func repeatsAreWrittenOutOnlyWhereThereIsSomething() throws {
        let text = "office:value-type=\"string\""
        let rows = try TableTestFile.odsRows("""
        <table:table-column table:number-columns-repeated="16384"/>\
        <table:table-header-rows><table:table-row><table:table-cell \(text) table:number-columns-repeated="3"><text:p>x</text:p></table:table-cell>\
        <table:table-cell table:number-columns-repeated="16381"/></table:table-row></table:table-header-rows>\
        <table:table-row table:number-rows-repeated="2"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>\
        <table:table-row-group><table:table-row table:number-rows-repeated="2"><table:table-cell/><table:table-cell \(text)><text:p>y</text:p></table:table-cell>\
        </table:table-row></table:table-row-group>\
        <table:table-row><table:table-cell \(text) table:number-columns-spanned="2"><text:p>wide</text:p></table:table-cell><table:covered-table-cell/>\
        <table:table-cell \(text)><text:p>z</text:p></table:table-cell></table:table-row>\
        <table:table-row table:number-rows-repeated="1048570"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>
        """)
        #expect(rows.map { $0.map(\.text) } == [["x", "x", "x"], [], [], ["", "y"], ["", "y"], ["wide", "", "z"]])
    }

    @Test func paragraphsAndSpaces() throws {
        #expect(try cell("office:value-type=\"string\"", "Ana</text:p><text:p>Silva</text:p><text:p>").text == "Ana\nSilva\n")
        #expect(try cell("office:value-type=\"string\"", "  a \n  b<text:s text:c=\"3\"/>c<text:tab/>d<text:line-break/>e<text:s/>").text == "a b   c\td\ne ")
        #expect(try cell("office:value-type=\"string\"", "<text:span>Bo</text:span> <text:a>Chen</text:a>").text == "Bo Chen")
        #expect(try cell("office:value-type=\"string\"", "<text:ruby><text:ruby-base>山</text:ruby-base><text:ruby-text>やま</text:ruby-text></text:ruby>").text == "山")
    }

    @Test func commentsAndPicturesAreLeftOut() throws {
        let rows = try TableTestFile.odsRows("""
        <table:shapes><draw:frame><draw:text-box><text:p>shape</text:p></draw:text-box></draw:frame></table:shapes>\
        <table:table-row><table:table-cell office:value-type="string"><office:annotation><dc:date>2026</dc:date><text:p>a note</text:p></office:annotation>\
        <text:p>Ana</text:p><draw:frame><draw:text-box><text:p>box</text:p></draw:text-box></draw:frame></table:table-cell>\
        <table:table-cell><table:table><table:table-row><table:table-cell><text:p>inner</text:p></table:table-cell></table:table-row></table:table></table:table-cell>\
        <table:table-cell><text:p>Bo</text:p></table:table-cell></table:table-row>
        """)
        #expect(rows.map { $0.map(\.text) } == [["Ana", "", "Bo"]])
    }

    @Test func visibleSheetsComeInOrder() throws {
        func sheet(_ name: String, style: String) -> String {
            "<table:table table:name=\"\(name)\" table:style-name=\"\(style)\"><table:table-row><table:table-cell><text:p>\(name)</text:p></table:table-cell></table:table-row></table:table>"
        }
        let styles = "<style:style style:name=\"ta1\" style:family=\"table\"><style:table-properties table:display=\"true\"/></style:style>"
            + "<style:style style:name=\"ta2\" style:family=\"table\"><style:table-properties table:display=\"false\"/></style:style>"
        let deleted = "<table:tracked-changes><table:deletion><table:cell-content-deletion><table:change-track-table-cell><text:p>gone</text:p>"
            + "</table:change-track-table-cell></table:cell-content-deletion></table:deletion></table:tracked-changes>"
        let data = try TableTestFile.ods(deleted + sheet("Zed", style: "ta1") + sheet("Secret", style: "ta2") + sheet("Able", style: "ta1"), styles: styles)
        #expect(try TableFile.read(data, format: .ods).map(\.name) == ["Zed", "Able"])
        #expect(try TableFile.read(data, format: .ods).map(\.texts) == [[["Zed"]], [["Able"]]])
        let hidden = try TableTestFile.ods(sheet("Secret", style: "ta2"), styles: styles)
        #expect(throws: TableFileError.unreadable(.ods)) { try TableFile.read(hidden, format: .ods) }
    }

    @Test func protectedAndOtherFilesAreRefused() throws {
        let encrypted = try TableTestFile.ods("", manifest: "<manifest:encryption-data manifest:checksum=\"x\"/>")
        #expect(throws: TableFileError.encrypted) { try TableFile.read(encrypted, format: .ods) }
        // Spreadsheets protected the newer way hold a single encrypted part.
        let wrapped = try TableTestFile.zip([("META-INF/manifest.xml", "<manifest:manifest xmlns:manifest=\"m\"><manifest:file-entry manifest:full-path=\"encrypted-package\">"
            + "<manifest:encryption-data/></manifest:file-entry></manifest:manifest>"), ("encrypted-package", "x")])
        #expect(throws: TableFileError.encrypted) { try TableFile.read(wrapped, format: .ods) }
        let document = try TableTestFile.zip([("content.xml", "<office:document-content xmlns:office=\"o\"><office:body><office:text/></office:body></office:document-content>")])
        let workbook = try TableFile.write(DataTable(rows: [[TableCell("Ana")]]), format: .xlsx)
        for data in [document, workbook, Data("Ana".utf8), Data()] {
            #expect(throws: TableFileError.unreadable(.ods)) { try TableFile.read(data, format: .ods) }
        }
        let spreadsheet = try TableFile.write(DataTable(rows: [[TableCell("Ana")]]), format: .ods)
        #expect(throws: TableFileError.unreadable(.xlsx)) { try TableFile.read(spreadsheet, format: .xlsx) }
    }

    @Test func spreadsheetsHoldRealDatesAndNumbers() throws {
        let table = DataTable(name: "People", rows: [
            [TableCell("Name"), TableCell("ID"), TableCell("Since"), TableCell("Pay")],
            [TableCell("Ana  B"), .number("007"), .date("2026-12-24"), .number("1250.5")],
        ])
        let data = try TableFile.write(table, format: .ods)
        // Its kind is readable at a fixed place in the file.
        #expect(data.dropFirst(30).starts(with: Data("mimetypeapplication/vnd.oasis.opendocument.spreadsheet".utf8)))
        let content = try TableTestFile.part("content.xml", of: data)
        #expect(content.contains("<table:table-cell table:style-name=\"bold\" office:value-type=\"string\"><text:p>Name</text:p></table:table-cell>"))
        #expect(content.contains("office:value-type=\"string\"><text:p>Ana <text:s text:c=\"1\"/>B</text:p>"))
        #expect(content.contains("office:value-type=\"string\"><text:p>007</text:p>"))
        #expect(content.contains("office:value-type=\"date\" office:date-value=\"2026-12-24\"><text:p>2026-12-24</text:p>"))
        #expect(content.contains("office:value-type=\"float\" office:value=\"1250.5\"><text:p>1250.5</text:p>"))
    }
}
