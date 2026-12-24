import Foundation

/// Writes a table as an Excel workbook: the smallest one that spreadsheet apps open without complaint.
enum XLSXWriter {
    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let package = "http://schemas.openxmlformats.org/package/2006"
    private static let contentType = "application/vnd.openxmlformats-officedocument.spreadsheetml"
    /// The most a cell holds, in UTF-16 units. Longer text would make the workbook open as damaged.
    private static let longestText = 32_767

    static func write(_ table: DataTable) throws -> Data {
        var strings = Strings()
        let sheet = try sheetPart(table, strings: &strings)
        var zip = ZipWriter(limits: .tables)
        try zip.add("[Content_Types].xml", contentTypes())
        try zip.add("_rels/.rels", packageRelationships())
        try zip.add("xl/workbook.xml", workbookPart(sheetName: TableSheetName.valid(table.name, longest: 31)))
        try zip.add("xl/_rels/workbook.xml.rels", workbookRelationships())
        try zip.add("xl/styles.xml", stylesPart())
        try zip.add("xl/sharedStrings.xml", strings.part())
        try zip.add("xl/worksheets/sheet1.xml", sheet)
        return try zip.finish()
    }

    // MARK: The sheet

    /// The formats of `stylesPart`, by their places in it. Bold ones follow.
    private enum Style: Int {
        case plain, date, bold, boldDate
    }

    private static func sheetPart(_ table: DataTable, strings: inout Strings) throws -> Data {
        let names = (0..<table.columnCount).map(columnName)
        var xml = TableXMLWriter(capacity: 1024 + table.cellCount * 40)
        xml.raw("<worksheet xmlns=\"\(main)\">")
        if let last = names.last { xml.raw("<dimension ref=\"A1:\(last)\(table.rows.count)\"/>") }
        xml.raw("<sheetViews><sheetView tabSelected=\"1\" workbookViewId=\"0\"/></sheetViews><sheetFormatPr defaultRowHeight=\"15\"/>")
        if !names.isEmpty {
            xml.raw("<cols>")
            for (column, width) in table.columnWidths.enumerated() {
                xml.raw("<col min=\"\(column + 1)\" max=\"\(column + 1)\" width=\"\(width)\" customWidth=\"1\"/>")
            }
            xml.raw("</cols>")
        }
        xml.raw("<sheetData>")
        for (index, row) in table.rows.enumerated() where !row.isEmpty {
            xml.raw("<row r=\"\(index + 1)\">")
            for (column, cell) in row.enumerated() where !cell.isEmpty {
                xml.raw("<c r=\"\(names[column])\(index + 1)\"")
                let isBold = index == 0
                if cell.kind == .date, let number = TableDate.parse(cell.text)?.days.flatMap(XLSXDates.number), cell.isWholeDate {
                    xml.raw(" s=\"\((isBold ? Style.boldDate : .date).rawValue)\"><v>\(number)</v></c>")
                    continue
                }
                if isBold { xml.raw(" s=\"\(Style.bold.rawValue)\"") }
                if cell.kind == .number, TableNumber.isStorable(cell.text) {
                    xml.raw("><v>\(cell.text)</v></c>")
                } else {
                    guard cell.text.utf16.count <= longestText else { throw TableFileError.tooLarge }
                    xml.raw(" t=\"s\"><v>\(strings.index(of: cell.text))</v></c>")
                }
            }
            xml.raw("</row>")
        }
        xml.raw("</sheetData><pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></worksheet>")
        return xml.data
    }

    /// "A" for 0, "AA" for 26.
    static func columnName(_ column: Int) -> String {
        var name = "", rest = column + 1
        while rest > 0 {
            name = String(UnicodeScalar(UInt8(0x41 + (rest - 1) % 26))) + name
            rest = (rest - 1) / 26
        }
        return name
    }

    /// Each different text once; cells refer to it by its place.
    private struct Strings {
        /// Text compared character code by character code: two ways of storing "é" are equal as strings, but each is kept.
        private struct Key: Hashable {
            var text: String

            static func == (one: Key, other: Key) -> Bool { one.text.utf8.elementsEqual(other.text.utf8) }
            func hash(into hasher: inout Hasher) { for byte in text.utf8 { hasher.combine(byte) } }
        }

        private var places: [Key: Int] = [:]
        private var texts: [String] = []
        private var uses = 0

        mutating func index(of text: String) -> Int {
            uses += 1
            if let place = places[Key(text: text)] { return place }
            places[Key(text: text)] = texts.count
            texts.append(text)
            return texts.count - 1
        }

        func part() -> Data {
            var xml = TableXMLWriter(capacity: 256 + texts.count * 32)
            xml.raw("<sst xmlns=\"\(main)\" count=\"\(uses)\" uniqueCount=\"\(texts.count)\">")
            for text in texts {
                xml.raw(XLSXText.hasSpaceAround(text) ? "<si><t xml:space=\"preserve\">" : "<si><t>")
                xml.text(XLSXText.encode(text))
                xml.raw("</t></si>")
            }
            xml.raw("</sst>")
            return xml.data
        }
    }

    // MARK: Other parts

    private static func stylesPart() -> Data {
        var xml = TableXMLWriter()
        func font(_ bold: String) -> String { "<font>\(bold)<sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font>" }
        xml.raw("<styleSheet xmlns=\"\(main)\"><fonts count=\"2\">\(font(""))\(font("<b/>"))</fonts>")
        xml.raw("<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>")
        xml.raw("<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>")
        xml.raw("<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>")
        // Format 14 is the short date of whoever opens the file.
        xml.raw("<cellXfs count=\"4\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>")
        xml.raw("<xf numFmtId=\"14\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>")
        xml.raw("<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>")
        xml.raw("<xf numFmtId=\"14\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\"/></cellXfs>")
        xml.raw("<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles><dxfs count=\"0\"/></styleSheet>")
        return xml.data
    }

    private static func workbookPart(sheetName: String) -> Data {
        var xml = TableXMLWriter()
        xml.raw("<workbook xmlns=\"\(main)\" xmlns:r=\"\(office)\"><workbookPr/><bookViews><workbookView/></bookViews><sheets><sheet")
        xml.attribute("name", sheetName)
        xml.raw(" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>")
        return xml.data
    }

    private static func contentTypes() -> Data {
        var xml = TableXMLWriter()
        xml.raw("<Types xmlns=\"\(package)/content-types\">")
        xml.raw("<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>")
        xml.raw("<Default Extension=\"xml\" ContentType=\"application/xml\"/>")
        for (part, type) in [("workbook", "sheet.main"), ("worksheets/sheet1", "worksheet"), ("styles", "styles"), ("sharedStrings", "sharedStrings")] {
            xml.raw("<Override PartName=\"/xl/\(part).xml\" ContentType=\"\(contentType).\(type)+xml\"/>")
        }
        xml.raw("</Types>")
        return xml.data
    }

    private static func packageRelationships() -> Data {
        relationships([("officeDocument", "xl/workbook.xml")])
    }

    private static func workbookRelationships() -> Data {
        relationships([("worksheet", "worksheets/sheet1.xml"), ("styles", "styles.xml"), ("sharedStrings", "sharedStrings.xml")])
    }

    /// Relationships numbered from rId1.
    private static func relationships(_ items: [(type: String, target: String)]) -> Data {
        var xml = TableXMLWriter()
        xml.raw("<Relationships xmlns=\"\(package)/relationships\">")
        for (index, item) in items.enumerated() {
            xml.raw("<Relationship Id=\"rId\(index + 1)\" Type=\"\(office)/\(item.type)\" Target=\"\(item.target)\"/>")
        }
        xml.raw("</Relationships>")
        return xml.data
    }
}
