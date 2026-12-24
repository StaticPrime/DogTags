import Foundation
import Testing
@testable import DogTagsKit

/// Spreadsheets put together by hand from XML, laid out like the files spreadsheet apps write.
enum TableTestFile {
    static let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func zip(_ parts: [(path: String, text: String)]) throws -> Data {
        var writer = ZipWriter(limits: .testUnlimited)
        for part in parts { try writer.add(part.path, Data(part.text.utf8)) }
        return try writer.finish()
    }

    // MARK: Excel workbooks

    struct Sheet {
        var name: String
        /// What's inside `<sheetData>`.
        var rows: String
        var state: String?
        var type = "worksheet"
        /// Where the workbook says the sheet is, when it isn't "worksheets/sheet1.xml" and so on.
        var target: String?
    }

    static func xlsx(_ sheets: [Sheet], strings: String? = nil, styles: String? = nil, properties: String = "",
                     changing parts: [String: String?] = [:]) throws -> Data {
        var files: [(path: String, text: String)] = []
        var entries = "", relationships = ""
        for (index, sheet) in sheets.enumerated() {
            let number = index + 1
            let state = sheet.state.map { " state=\"\($0)\"" } ?? ""
            entries += "<sheet name=\"\(sheet.name)\" sheetId=\"\(number)\"\(state) r:id=\"rId\(number)\"/>"
            relationships += relationship("rId\(number)", sheet.type, sheet.target ?? "worksheets/sheet\(number).xml")
            files.append(("xl/worksheets/sheet\(number).xml", worksheet(sheet.rows)))
        }
        if let strings {
            relationships += relationship("rId101", "sharedStrings", "sharedStrings.xml")
            files.append(("xl/sharedStrings.xml", declaration + "<sst xmlns=\"\(main)\">\(strings)</sst>"))
        }
        if let styles {
            relationships += relationship("rId102", "styles", "styles.xml")
            files.append(("xl/styles.xml", declaration + "<styleSheet xmlns=\"\(main)\">\(styles)</styleSheet>"))
        }
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        files += [
            ("_rels/.rels", declaration + "<Relationships xmlns=\"\(package)\">\(relationship("rId1", "officeDocument", "xl/workbook.xml"))</Relationships>"),
            ("xl/_rels/workbook.xml.rels", declaration + "<Relationships xmlns=\"\(package)\">\(relationships)</Relationships>"),
            ("xl/workbook.xml", declaration + "<workbook xmlns=\"\(main)\" xmlns:r=\"\(office)\">\(properties)<sheets>\(entries)</sheets></workbook>"),
        ]
        for (path, text) in parts {
            files.removeAll { $0.path == path }
            if let text { files.append((path, text)) }
        }
        return try zip(files)
    }

    static func relationship(_ id: String, _ type: String, _ target: String, mode: String? = nil) -> String {
        "<Relationship Id=\"\(id)\" Type=\"\(office)/\(type)\" Target=\"\(target)\"\(mode.map { " TargetMode=\"\($0)\"" } ?? "")/>"
    }

    static func worksheet(_ rows: String) -> String {
        declaration + "<worksheet xmlns=\"\(main)\"><sheetViews><sheetView workbookViewId=\"0\"/></sheetViews><sheetData>\(rows)</sheetData>"
            + "<pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></worksheet>"
    }

    /// A workbook of one sheet.
    static func xlsx(rows: String, strings: String? = nil, styles: String? = nil, properties: String = "") throws -> Data {
        try xlsx([Sheet(name: "People", rows: rows)], strings: strings, styles: styles, properties: properties)
    }

    /// Styles with a cell format for each number format: a built-in one's id, or a code of its own.
    static func styles(_ formats: [String]) -> String {
        var codes = "", cells = ""
        for (index, format) in formats.enumerated() {
            // "14" is an id, and "00000" a code.
            let builtIn = Int(format).flatMap { String($0) == format ? $0 : nil }
            if builtIn == nil { codes += "<numFmt numFmtId=\"\(164 + index)\" formatCode=\"\(escaped(format))\"/>" }
            cells += "<xf numFmtId=\"\(builtIn ?? 164 + index)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
        }
        return "<numFmts>\(codes)</numFmts><cellStyleXfs><xf numFmtId=\"14\"/></cellStyleXfs><cellXfs>\(cells)</cellXfs>"
            + "<dxfs><dxf><numFmt numFmtId=\"164\" formatCode=\"yyyy\"/></dxf></dxfs>"
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// What a workbook's cell comes in as, when it holds `number` in a number format.
    static func cell(_ number: String, format: String, uses1904: Bool = false) throws -> TableCell {
        let data = try xlsx(rows: "<row r=\"1\"><c r=\"A1\" s=\"0\"><v>\(number)</v></c></row>", styles: styles([format]),
                            properties: uses1904 ? "<workbookPr date1904=\"1\"/>" : "<workbookPr/>")
        return try #require(try TableFile.read(data, format: .xlsx).first)[0, 0]
    }

    // MARK: OpenDocument spreadsheets

    static func ods(_ body: String, styles: String = "", manifest: String = "", mimetype: String = "application/vnd.oasis.opendocument.spreadsheet") throws -> Data {
        let namespaces = [("office", "office"), ("table", "table"), ("text", "text"), ("style", "style"), ("draw", "drawing"), ("number", "datastyle")]
            .map { " xmlns:\($0.0)=\"urn:oasis:names:tc:opendocument:xmlns:\($0.1):1.0\"" }.joined()
            + " xmlns:calcext=\"urn:org:documentfoundation:names:experimental:calc:xmlns:calcext:1.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\""
        return try zip([
            ("mimetype", mimetype),
            ("META-INF/manifest.xml", declaration + "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\">"
                + "<manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\">\(manifest)</manifest:file-entry></manifest:manifest>"),
            ("content.xml", declaration + "<office:document-content\(namespaces)><office:automatic-styles>\(styles)</office:automatic-styles>"
                + "<office:body><office:spreadsheet>\(body)</office:spreadsheet></office:body></office:document-content>"),
        ])
    }

    /// The rows of a spreadsheet of one sheet.
    static func odsRows(_ rows: String) throws -> [[TableCell]] {
        try #require(try TableFile.read(ods("<table:table table:name=\"People\">\(rows)</table:table>"), format: .ods).first).rows
    }

    // MARK: Either

    static func part(_ path: String, of file: Data) throws -> String {
        String(decoding: try #require(try ZipReader(data: file).read(path)), as: UTF8.self)
    }
}

extension DataTable {
    /// The cells' text alone.
    var texts: [[String]] { rows.map { $0.map(\.text) } }
}

extension TableCell {
    static func number(_ text: String) -> TableCell { TableCell(text, kind: .number) }
    static func date(_ text: String) -> TableCell { TableCell(text, kind: .date) }
}
