import Foundation

/// Reads the values of OpenDocument spreadsheets (.ods).
enum ODSReader {
    /// The visible sheets, in order.
    static func read(_ data: Data) throws -> [DataTable] {
        let zip = try ZipReader(data: data, limits: .tables)
        if zip.entries.contains(where: \.isEncrypted) { throw TableFileError.encrypted }
        if let part = try zip.read("META-INF/manifest.xml") {
            let manifest = ODSManifestPart()
            try manifest.read(part)
            if manifest.isEncrypted { throw TableFileError.encrypted }
        }
        guard let part = try zip.read("content.xml") else { throw MalformedTablePart() }
        let content = ODSContentPart()
        try content.read(part)
        guard content.isSpreadsheet else { throw MalformedTablePart() }
        return content.tables
    }
}

/// META-INF/manifest.xml: whether the file's parts are encrypted.
final class ODSManifestPart: TablePartReader {
    private(set) var isEncrypted = false

    override func start(_ name: String, _ attributes: [String: String]) throws {
        if name == "encryption-data" { isEncrypted = true }
    }
}

/// content.xml: every sheet's cells. Spreadsheets always write its elements with the same prefixes.
///
/// A row or cell may stand for many alike, and files end their sheets with about a million empty ones, so only repeats
/// with something in them are written out.
final class ODSContentPart: TablePartReader {
    private(set) var tables: [DataTable] = []
    private(set) var isSpreadsheet = false
    private var budget = TableBudget()
    /// What repeated spaces may come to together: a few bytes can ask for a million, in a cell whose text isn't used.
    private var spaces = TableBudget()
    /// How many elements deep in something that's passed over, such as a comment, a picture or a hidden sheet.
    private var skippedDepth = 0

    private var tableStyle = ""
    private var hiddenStyles: Set<String> = []
    private var numberStyle = ""
    /// The number styles that fill whole numbers up with zeros, as ID numbers are, and the number styles of cells' styles.
    private var paddingStyles: Set<String> = []
    private var numberStyles: [String: String] = [:]

    private var table: DataTable?
    private var builder = TableBuilder()
    private var row = 0
    private var rowRepeat = 1
    private var rowStyle: String?
    /// The styles of the cells in a column that don't name their own.
    private var columnStyles: [String?] = []
    private var rowCells: [(columns: Range<Int>, cell: TableCell)] = []

    private var column = 0
    private var cell: Cell?
    private var isInParagraph = false
    /// White space in the file is one space however much there is, and none where a paragraph starts.
    private var lastIsSpace = true

    private struct Cell {
        var columns: Range<Int>
        var attributes: [String: String]
        /// The text it shows, its paragraphs on lines of their own.
        var shown = ""
        var paragraphs = 0
    }

    /// Larger repeats are kept to this, which is past what any sheet holds.
    private static let longestRepeat = 100_000_000

    init() { super.init(elementLimit: TableLimits.sheetElements, dropsPrefixes: false) }

    override func start(_ name: String, _ attributes: [String: String]) throws {
        if skippedDepth > 0 {
            skippedDepth += 1
            return
        }
        switch name {
        case "office:spreadsheet": isSpreadsheet = true
        case "number:percentage-style", "number:currency-style", "number:date-style", "number:time-style": numberStyle = ""
        case "style:style":
            let style = attributes["style:name"] ?? ""
            tableStyle = attributes["style:family"] == "table" ? style : ""
            if attributes["style:family"] == "table-cell" { numberStyles[style] = attributes["style:data-style-name"] }
        case "number:number-style": numberStyle = attributes["style:name"] ?? ""
        case "number:number":
            if !numberStyle.isEmpty, Self.count(attributes["number:min-integer-digits"]) >= 2, Int(attributes["number:decimal-places"] ?? "0") == 0,
               attributes["number:grouping"] != "true" {
                paddingStyles.insert(numberStyle)
            }
        case "style:table-properties":
            if attributes["table:display"] == "false" { hiddenStyles.insert(tableStyle) }
        case "table:table":
            // A table inside a cell or a hidden one.
            if table != nil || attributes["table:style-name"].map(hiddenStyles.contains) == true {
                skippedDepth = 1
            } else {
                guard tables.count < TableLimits.sheets else { throw TableFileError.tooLarge }
                table = DataTable(name: attributes["table:name"] ?? "")
                builder = TableBuilder()
                row = 0
                columnStyles = []
            }
        case "table:table-column" where table != nil:
            let count = min(Self.count(attributes["table:number-columns-repeated"]), TableLimits.columns - columnStyles.count)
            columnStyles.append(contentsOf: repeatElement(attributes["table:default-cell-style-name"], count: count))
        case "table:table-row" where table != nil:
            rowRepeat = Self.count(attributes["table:number-rows-repeated"])
            rowStyle = attributes["table:default-cell-style-name"]
            rowCells.removeAll(keepingCapacity: true)
            column = 0
        case "table:table-cell" where table != nil, "table:covered-table-cell" where table != nil:
            let end = min(column + Self.count(attributes["table:number-columns-repeated"]), Self.longestRepeat)
            cell = Cell(columns: min(column, end)..<end, attributes: attributes)
            column = end
        case "text:p" where cell != nil, "text:h" where cell != nil:
            if let paragraphs = cell?.paragraphs, paragraphs > 0 { try show("\n") }
            cell?.paragraphs += 1
            isInParagraph = true
            lastIsSpace = true
        case "text:s" where isInParagraph:
            let count = min(Self.count(attributes["text:c"]), TableLimits.cellText)
            try spaces.spend(text: count)
            try show(String(repeating: " ", count: count))
            lastIsSpace = true
        case "text:tab" where isInParagraph:
            try show("\t")
            lastIsSpace = false
        case "text:line-break" where isInParagraph:
            try show("\n")
            lastIsSpace = false
        // Comments, pictures and shapes, the pronunciation guides of East Asian text, and the cells of deleted rows and
        // of other files.
        case "office:annotation", "text:ruby-text", "text:note", "table:shapes", "table:tracked-changes", "table:dde-links", "office:forms":
            skippedDepth = 1
        default:
            if name.hasPrefix("draw:") { skippedDepth = 1 }
        }
    }

    override func end(_ name: String) throws {
        if skippedDepth > 0 {
            skippedDepth -= 1
            return
        }
        switch name {
        case "text:p", "text:h": isInParagraph = false
        case "table:table-cell", "table:covered-table-cell":
            guard let cell else { return }
            self.cell = nil
            isInParagraph = false
            guard let value = value(of: cell), !value.isEmpty else { return }
            guard cell.columns.upperBound <= TableLimits.columns else { throw TableFileError.tooLarge }
            rowCells.append((cell.columns, value))
        case "table:table-row":
            let end = min(row + rowRepeat, Self.longestRepeat)
            if !rowCells.isEmpty {
                for row in row..<end {
                    for (columns, cell) in rowCells {
                        for column in columns { try builder.set(cell, row: row, column: column, budget: &budget) }
                    }
                }
            }
            rowCells.removeAll(keepingCapacity: true)
            row = end
        case "table:table":
            guard var table else { return }
            table.rows = builder.rows
            tables.append(table)
            builder = TableBuilder()
            self.table = nil
        default: break
        }
    }

    override func characters(_ text: String) throws {
        guard skippedDepth == 0, isInParagraph else { return }
        guard text.utf8.contains(where: \.isXMLSpace) else {
            lastIsSpace = false
            return try show(text)
        }
        var bytes: [UInt8] = []
        for byte in text.utf8 {
            if byte.isXMLSpace {
                if !lastIsSpace { bytes.append(0x20) }
                lastIsSpace = true
            } else {
                bytes.append(byte)
                lastIsSpace = false
            }
        }
        try show(String(decoding: bytes, as: UTF8.self))
    }

    private func show(_ text: String) throws {
        cell?.shown += text
        if let size = cell?.shown.utf8.count, size > TableLimits.cellText { throw TableFileError.tooLarge }
    }

    // MARK: Values

    /// What a cell holds; nil when it's empty or an error.
    private func value(of cell: Cell) -> TableCell? {
        if cell.attributes["calcext:value-type"] == "error" { return nil }
        func attribute(_ name: String) -> String { cell.attributes["office:" + name] ?? "" }
        // What can't be read as the value it says it is comes in as it's shown.
        let shown = TableCell(cell.shown)
        switch attribute("value-type") {
        case "float", "currency", "percentage":
            guard let text = TableNumber.text(stored: attribute("value")) else { return shown }
            return isZeroPadded(cell, number: text) ? shown : TableCell(text, kind: .number)
        case "date":
            guard let date = TableDate.parse(attribute("date-value")), let days = date.days else { return shown }
            // Day 0, where a time with no date of its own is kept.
            if days == TableDate.days(year: 1899, month: 12, day: 30), let seconds = date.seconds { return TableCell(TableDate.clock(seconds: seconds)) }
            return TableCell(TableDate.text(days: days), kind: .date)
        case "time": return Self.seconds(inDuration: attribute("time-value")).map { TableCell(TableDate.clock(seconds: $0)) } ?? shown
        case "boolean":
            switch attribute("boolean-value") {
            case "true": return TableCell("TRUE")
            case "false": return TableCell("FALSE")
            default: return shown
            }
        case "string": return cell.attributes["office:string-value"].map { TableCell(XLSXText.withPlainLineBreaks($0)) } ?? shown
        default: return shown
        }
    }

    /// Whether a number is shown as an ID filled up with zeros, "00123" or "001-23-4567", rather than as an amount. Its style
    /// says so; and for a style kept somewhere else, so does a zero in front.
    private func isZeroPadded(_ cell: Cell, number: String) -> Bool {
        let digits = cell.shown.utf8.filter { (0x30...0x39).contains($0) }
        guard digits.count >= 2, number.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return false }
        let column = cell.columns.lowerBound
        let columnStyle = columnStyles.indices.contains(column) ? columnStyles[column] : nil
        if let style = cell.attributes["table:style-name"] ?? rowStyle ?? columnStyle, let numberStyle = numberStyles[style],
           paddingStyles.contains(numberStyle) { return true }
        guard digits.first == 0x30, !cell.shown.contains(where: { ".,:%/".contains($0) }) else { return false }
        let significant = digits.drop { $0 == 0x30 }
        return significant.isEmpty ? number == "0" : significant.elementsEqual(number.utf8)
    }

    /// The seconds in "PT14H30M15S", to the nearest one.
    private static func seconds(inDuration text: String) -> Int? {
        guard text.hasPrefix("P") else { return nil }
        var total = 0.0
        var number = ""
        var isTime = false
        for character in text.dropFirst() {
            if character.isASCII, character.isNumber || character == "." || character == "," {
                number.append(character == "," ? "." : character)
                continue
            }
            if character == "T" {
                isTime = true
                continue
            }
            guard let value = Double(number) else { return nil }
            number = ""
            switch character {
            case "D": total += value * 86_400
            case "H": total += value * 3_600
            case "M" where isTime: total += value * 60
            case "S": total += value
            default: return nil
            }
        }
        guard number.isEmpty, total < 1e12 else { return nil }
        return Int(total.rounded())
    }

    /// How many a repeat stands for; 1 when it doesn't say.
    private static func count(_ text: String?) -> Int {
        guard let text, let count = Int(text) else { return 1 }
        return min(max(count, 1), longestRepeat)
    }
}
