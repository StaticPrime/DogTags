import Foundation

/// Writes a table as an OpenDocument spreadsheet.
enum ODSWriter {
    private static let mediaType = "application/vnd.oasis.opendocument.spreadsheet"
    private static let namespaces = ["office": "office", "style": "style", "text": "text", "table": "table", "fo": "xsl-fo-compatible",
                                     "number": "datastyle", "meta": "meta"]
        .sorted { $0.key < $1.key }
        .map { " xmlns:\($0.key)=\"urn:oasis:names:tc:opendocument:xmlns:\($0.value):1.0\"" }.joined()

    static func write(_ table: DataTable) throws -> Data {
        var zip = ZipWriter(limits: .tables)
        // Its kind comes first and as it is, so the file is known by its first bytes.
        try zip.add("mimetype", Data(mediaType.utf8), compress: false)
        try zip.add("META-INF/manifest.xml", manifest())
        try zip.add("content.xml", content(table))
        try zip.add("styles.xml", styles())
        try zip.add("meta.xml", document("meta", "<office:meta><meta:generator>DogTags</meta:generator></office:meta>"))
        return try zip.finish()
    }

    // MARK: Cells

    private static func content(_ table: DataTable) -> Data {
        var xml = TableXMLWriter(capacity: 4096 + table.cellCount * 100)
        xml.raw("<office:document-content\(namespaces) office:version=\"1.3\"><office:automatic-styles>")
        let widths = table.columnWidths
        for width in Set(widths).sorted() {
            // A digit of the standard font is about two millimeters wide.
            xml.raw("<style:style style:name=\"co\(width)\" style:family=\"table-column\">"
                + "<style:table-column-properties style:column-width=\"\(width * 2)mm\"/></style:style>")
        }
        xml.raw("<number:date-style style:name=\"N1\"><number:year number:style=\"long\"/><number:text>-</number:text>"
            + "<number:month number:style=\"long\"/><number:text>-</number:text><number:day number:style=\"long\"/></number:date-style>")
        let bold = "<style:text-properties fo:font-weight=\"bold\"/>"
        xml.raw("<style:style style:name=\"date\" style:family=\"table-cell\" style:parent-style-name=\"Default\" style:data-style-name=\"N1\"/>")
        xml.raw("<style:style style:name=\"bold\" style:family=\"table-cell\" style:parent-style-name=\"Default\">\(bold)</style:style>")
        xml.raw("<style:style style:name=\"boldDate\" style:family=\"table-cell\" style:parent-style-name=\"Default\" "
            + "style:data-style-name=\"N1\">\(bold)</style:style>")
        xml.raw("</office:automatic-styles><office:body><office:spreadsheet><table:table")
        xml.attribute("table:name", TableSheetName.valid(table.name, longest: 255))
        xml.raw(">")
        for width in widths { xml.raw("<table:table-column table:style-name=\"co\(width)\"/>") }
        // A sheet has a column and a row at least.
        if widths.isEmpty { xml.raw("<table:table-column/><table:table-row><table:table-cell/></table:table-row>") }
        for (index, row) in table.rows.enumerated() where !widths.isEmpty {
            xml.raw("<table:table-row>")
            for cell in row { write(cell, isBold: index == 0, to: &xml) }
            if row.isEmpty { xml.raw("<table:table-cell/>") }
            xml.raw("</table:table-row>")
        }
        xml.raw("</table:table></office:spreadsheet></office:body></office:document-content>")
        return xml.data
    }

    private static func write(_ cell: TableCell, isBold: Bool, to xml: inout TableXMLWriter) {
        guard !cell.isEmpty else {
            xml.raw("<table:table-cell/>")
            return
        }
        xml.raw("<table:table-cell")
        if cell.kind == .date, cell.isWholeDate {
            xml.raw(" table:style-name=\"\(isBold ? "boldDate" : "date")\" office:value-type=\"date\" office:date-value=\"\(cell.text)\">")
        } else {
            if isBold { xml.raw(" table:style-name=\"bold\"") }
            if cell.kind == .number, TableNumber.isStorable(cell.text) {
                xml.raw(" office:value-type=\"float\" office:value=\"\(cell.text)\">")
            } else {
                xml.raw(" office:value-type=\"string\">")
            }
        }
        for line in XLSXText.withPlainLineBreaks(cell.text).split(separator: "\n", omittingEmptySubsequences: false) {
            xml.raw("<text:p>")
            writeLine(Array(line.utf8), to: &xml)
            xml.raw("</text:p>")
        }
        xml.raw("</table:table-cell>")
    }

    /// A line of text. Only one space between words is kept as it is in a paragraph; any others, and tabs, have elements
    /// of their own.
    private static func writeLine(_ line: [UInt8], to xml: inout TableXMLWriter) {
        var index = 0
        while index < line.count {
            let start = index
            switch line[index] {
            case 0x20:
                while index < line.count, line[index] == 0x20 { index += 1 }
                let isBetweenWords = start > 0 && index < line.count && line[start - 1] != 0x09 && line[index] != 0x09
                let extra = index - start - (isBetweenWords ? 1 : 0)
                if isBetweenWords { xml.raw(" ") }
                if extra > 0 { xml.raw("<text:s text:c=\"\(extra)\"/>") }
            case 0x09:
                index += 1
                xml.raw("<text:tab/>")
            default:
                while index < line.count, line[index] != 0x20, line[index] != 0x09 { index += 1 }
                xml.text(String(decoding: line[start..<index], as: UTF8.self))
            }
        }
    }

    // MARK: Other parts

    private static func manifest() -> Data {
        var xml = TableXMLWriter()
        xml.raw("<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\" manifest:version=\"1.3\">")
        xml.raw("<manifest:file-entry manifest:full-path=\"/\" manifest:version=\"1.3\" manifest:media-type=\"\(mediaType)\"/>")
        for part in ["content.xml", "styles.xml", "meta.xml"] {
            xml.raw("<manifest:file-entry manifest:full-path=\"\(part)\" manifest:media-type=\"text/xml\"/>")
        }
        xml.raw("</manifest:manifest>")
        return xml.data
    }

    private static func styles() -> Data {
        document("styles", "<office:styles><style:default-style style:family=\"table-cell\">"
            + "<style:text-properties style:font-name=\"Arial\" fo:font-family=\"Arial\" fo:font-size=\"10pt\"/></style:default-style>"
            + "<style:style style:name=\"Default\" style:family=\"table-cell\"/></office:styles>")
    }

    private static func document(_ kind: String, _ body: String) -> Data {
        var xml = TableXMLWriter()
        xml.raw("<office:document-\(kind)\(namespaces) office:version=\"1.3\">\(body)</office:document-\(kind)>")
        return xml.data
    }
}
