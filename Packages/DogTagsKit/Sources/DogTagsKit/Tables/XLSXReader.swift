import Foundation

/// Reads the values of Excel workbooks (.xlsx and .xlsm, Transitional or Strict).
enum XLSXReader {
    /// The visible worksheets, in the workbook's order. Charts and macros on sheets of their own are left out.
    static func read(_ data: Data) throws -> [DataTable] {
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            // An OLE compound file: a workbook encrypted with a password, or one in the format before .xlsx.
            throw isOlderWorkbook(data) ? TableFileError.unreadable(.xlsx) : .encrypted
        }
        let zip = try ZipReader(data: data, limits: .tables)
        if zip.entries.contains(where: \.isEncrypted) { throw TableFileError.encrypted }
        let path = try workbookPath(in: zip)
        guard let part = try zip.read(path) else { throw MalformedTablePart() }
        let workbook = XLSXWorkbookPart()
        try workbook.read(part)
        guard workbook.isWorkbook else { throw MalformedTablePart() }

        let relationships = try XLSXRelationships(of: path, in: zip)
        var context = XLSXSheetPart.Context(uses1904Dates: workbook.uses1904Dates)
        if let target = relationships.target(ofType: "styles") {
            // Without its formats a workbook's dates would come out as numbers.
            guard let part = try zip.read(target) else { throw MalformedTablePart() }
            let styles = XLSXStylesPart()
            try styles.read(part)
            context.formats = styles.formats
        }
        if let target = relationships.target(ofType: "sharedStrings"), let part = try zip.read(target) {
            let strings = XLSXStringsPart()
            try strings.read(part)
            context.strings = strings.strings
        }

        var tables: [DataTable] = []
        var budget = TableBudget()
        for sheet in workbook.sheets where !sheet.isHidden {
            guard let relationship = relationships.all[sheet.relationship] else { throw MalformedTablePart() }
            guard relationship.hasType("worksheet") else { continue }
            guard let target = relationship.target, let part = try zip.read(target) else { throw MalformedTablePart() }
            let reader = XLSXSheetPart(context: context, budget: budget)
            try reader.read(part)
            budget = reader.budget
            tables.append(DataTable(name: sheet.name, rows: reader.builder.rows))
        }
        return tables
    }

    /// Whether an OLE file holds a workbook as it is, rather than an encrypted package. Its parts' names are in UTF-16.
    private static func isOlderWorkbook(_ data: Data) -> Bool {
        func holds(_ name: String) -> Bool {
            data.range(of: Data((name + "\0").utf8.flatMap { [$0, 0] })) != nil
        }
        return !holds("EncryptedPackage") && (holds("Workbook") || holds("Book"))
    }

    private static func workbookPath(in zip: ZipReader) throws -> String {
        if let path = try XLSXRelationships(of: "", in: zip).target(ofType: "officeDocument"), zip.contains(path) { return path }
        return "xl/workbook.xml"
    }
}

/// What a part of a workbook points at.
struct XLSXRelationships {
    struct Relationship {
        var type: String
        /// A path in the workbook; nil for something outside it, which is never opened.
        var target: String?

        /// Goes by the last piece of the type, which Transitional and Strict workbooks share.
        func hasType(_ name: String) -> Bool { type.hasSuffix("/" + name) }
    }

    /// By their ids.
    private(set) var all: [String: Relationship] = [:]
    private var order: [String] = []

    /// The relationships of the part at `path` ("" for the workbook file as a whole); none when the part has none.
    init(of path: String, in zip: ZipReader) throws {
        let slash = path.lastIndex(of: "/")
        let folder = slash.map { String(path[...$0]) } ?? ""
        let name = slash.map { String(path[path.index(after: $0)...]) } ?? path
        guard let part = try zip.read(folder + "_rels/" + name + ".rels") else { return }
        let reader = Reader()
        try reader.read(part)
        for item in reader.items where all[item.id] == nil {
            all[item.id] = Relationship(type: item.type, target: item.isExternal ? nil : Self.resolve(item.target, in: folder))
            order.append(item.id)
        }
    }

    /// Where the first relationship of a type points.
    func target(ofType type: String) -> String? {
        for id in order { if let relationship = all[id], relationship.hasType(type), let target = relationship.target { return target } }
        return nil
    }

    /// A target as a path in the workbook: "sheets/a.xml" is beside the part it's in, "/xl/a.xml" is counted from the top,
    /// and ".." goes up, but never out.
    static func resolve(_ target: String, in folder: String) -> String {
        let target = (target.removingPercentEncoding ?? target).replacingOccurrences(of: "\\", with: "/")
        var path: [Substring] = target.hasPrefix("/") ? [] : folder.split(separator: "/")
        for piece in target.split(separator: "/") {
            switch piece {
            case ".": continue
            case "..": _ = path.popLast()
            default: path.append(piece)
            }
        }
        return path.joined(separator: "/")
    }

    private final class Reader: TablePartReader {
        var items: [(id: String, type: String, target: String, isExternal: Bool)] = []

        override func start(_ name: String, _ attributes: [String: String]) throws {
            guard name == "Relationship", let id = attributes["Id"], let type = attributes["Type"], let target = attributes["Target"] else { return }
            guard items.count < 20_000 else { throw TableFileError.tooLarge }
            items.append((id, type, target, attributes["TargetMode"]?.lowercased() == "external"))
        }
    }
}

/// xl/workbook.xml: which sheets there are, and how dates are counted.
final class XLSXWorkbookPart: TablePartReader {
    private(set) var isWorkbook = false
    private(set) var uses1904Dates = false
    private(set) var sheets: [(name: String, relationship: String, isHidden: Bool)] = []

    override func start(_ name: String, _ attributes: [String: String]) throws {
        switch name {
        case "workbook": isWorkbook = true
        case "workbookPr": uses1904Dates = attributes.isTrue("date1904")
        case "sheet":
            guard sheets.count < TableLimits.sheets else { throw TableFileError.tooLarge }
            sheets.append((attributes["name"] ?? "", attributes.value(withoutPrefix: "id") ?? "",
                           ["hidden", "veryHidden"].contains(attributes["state"])))
        default: break
        }
    }
}

/// xl/styles.xml: the formats cells refer to by number.
final class XLSXStylesPart: TablePartReader {
    private(set) var formats: [XLSXCellFormat] = []
    private var codes: [Int: String] = [:]
    private var known: [Int: XLSXCellFormat] = [:]
    private var section = ""

    override func start(_ name: String, _ attributes: [String: String]) throws {
        switch name {
        case "numFmts", "cellXfs", "cellStyleXfs", "dxfs": section = name
        case "numFmt" where section == "numFmts":
            if let id = attributes["numFmtId"].flatMap({ Int($0) }) { codes[id] = attributes["formatCode"] }
        case "xf" where section == "cellXfs":
            guard formats.count < 200_000 else { throw TableFileError.tooLarge }
            formats.append(format(id: attributes["numFmtId"].flatMap { Int($0) } ?? 0))
        default: break
        }
    }

    override func end(_ name: String) throws {
        if name == section { section = "" }
    }

    private func format(id: Int) -> XLSXCellFormat {
        if let format = known[id] { return format }
        let format = XLSXCellFormat(id: id, codes: codes)
        known[id] = format
        return format
    }
}

/// xl/sharedStrings.xml: text that cells refer to by number.
final class XLSXStringsPart: TablePartReader {
    private(set) var strings: [String] = []
    private var item: XLSXRichText?

    init() { super.init(elementLimit: TableLimits.sheetElements) }

    override func start(_ name: String, _ attributes: [String: String]) throws {
        if name == "si" { item = XLSXRichText() } else { item?.start(name, attributes) }
    }

    override func end(_ name: String) throws {
        guard name == "si", let item else {
            self.item?.end(name)
            return
        }
        guard strings.count < TableLimits.cells else { throw TableFileError.tooLarge }
        strings.append(XLSXText.decode(item.text))
        self.item = nil
    }

    override func characters(_ text: String) throws { try item?.characters(text) }
}

/// xl/worksheets/sheet1.xml and so on: a sheet's cells.
final class XLSXSheetPart: TablePartReader {
    struct Context {
        var strings: [String] = []
        var formats: [XLSXCellFormat] = []
        var uses1904Dates = false
    }

    private(set) var builder = TableBuilder()
    private(set) var budget: TableBudget
    private let context: Context
    private var isInCells = false
    private var row = -1
    private var cell: Cell?
    private var nextColumn = 0
    private var isInValue = false

    private struct Cell {
        var row: Int
        var column: Int
        var type: String?
        var format: XLSXCellFormat
        var value = ""
        var inline: XLSXRichText?
    }

    init(context: Context, budget: TableBudget) {
        self.context = context
        self.budget = budget
        super.init(elementLimit: TableLimits.sheetElements)
    }

    override func start(_ name: String, _ attributes: [String: String]) throws {
        guard isInCells else {
            isInCells = name == "sheetData"
            return
        }
        switch name {
        case "row":
            // Rows and cells usually say where they are; one that doesn't comes after the one before it.
            row = try attributes["r"].map { try number($0) - 1 } ?? row + 1
            nextColumn = 0
        case "c":
            var position = (row: max(row, 0), column: nextColumn)
            if let reference = attributes["r"] { position = try Self.position(reference) }
            nextColumn = position.column + 1
            let format = attributes["s"].flatMap { Int($0) } ?? 0
            cell = Cell(row: position.row, column: position.column, type: attributes["t"],
                        format: context.formats.indices.contains(format) ? context.formats[format] : .number)
        case "v": isInValue = cell != nil
        case "is": cell?.inline = XLSXRichText()
        default: cell?.inline?.start(name, attributes)
        }
    }

    override func end(_ name: String) throws {
        switch name {
        case "sheetData": isInCells = false
        case "v": isInValue = false
        case "c":
            if let cell, let value = try value(of: cell) { try builder.set(value, row: cell.row, column: cell.column, budget: &budget) }
            cell = nil
        default: cell?.inline?.end(name)
        }
    }

    override func characters(_ text: String) throws {
        guard isInValue else {
            try cell?.inline?.characters(text)
            return
        }
        cell?.value += text
        if let size = cell?.value.utf8.count, size > TableLimits.cellText { throw TableFileError.tooLarge }
    }

    /// What a cell holds; nil when it's empty or an error. A formula's cell holds its last result.
    private func value(of cell: Cell) throws -> TableCell? {
        if let inline = cell.inline { return TableCell(XLSXText.decode(inline.text)) }
        guard !cell.value.isEmpty else { return nil }
        switch cell.type {
        case "s":
            guard let index = Int(cell.value.trimmingCharacters(in: .whitespacesAndNewlines)), context.strings.indices.contains(index) else {
                throw MalformedTablePart()
            }
            return TableCell(context.strings[index])
        case "str", "inlineStr": return TableCell(XLSXText.decode(cell.value))
        case "b": return TableCell(cell.value == "1" || cell.value == "true" ? "TRUE" : "FALSE")
        case "e": return nil
        case "d":
            guard let date = TableDate.parse(cell.value) else { return TableCell(cell.value) }
            if let days = date.days { return TableCell(TableDate.text(days: days), kind: .date) }
            return TableCell(TableDate.clock(seconds: date.seconds ?? 0))
        default: return number(cell.value, format: cell.format)
        }
    }

    private func number(_ stored: String, format: XLSXCellFormat) -> TableCell {
        guard let text = TableNumber.text(stored: stored) else { return TableCell(stored) }
        if format != .number, let number = Double(text) {
            let shown: TableCell? = switch format {
            case .number: nil
            case .date: XLSXDates.dateCell(number, uses1904: context.uses1904Dates)
            case .time: XLSXDates.timeCell(number, isElapsed: false)
            case .elapsed: XLSXDates.timeCell(number, isElapsed: true)
            case let .padded(padding): padding.text(for: number).map { TableCell($0) }
            }
            if let shown { return shown }
        }
        return TableCell(text, kind: .number)
    }

    /// A row's number, counting from 1.
    private func number(_ text: String) throws -> Int {
        guard let number = Int(text), (1...99_999_999).contains(number) else { throw MalformedTablePart() }
        return number
    }

    /// The place "B12" names, counting from 0.
    static func position(_ reference: String) throws -> (row: Int, column: Int) {
        var row = 0, column = 0
        for byte in reference.utf8 {
            switch byte {
            case 0x41...0x5A where row == 0, 0x61...0x7A where row == 0: column = column * 26 + Int(byte & 0x1F)
            case 0x30...0x39 where column > 0: row = row * 10 + Int(byte - 0x30)
            default: throw MalformedTablePart()
            }
            guard column < 100_000, row < 100_000_000 else { throw MalformedTablePart() }
        }
        guard row > 0, column > 0 else { throw MalformedTablePart() }
        return (row - 1, column - 1)
    }
}
