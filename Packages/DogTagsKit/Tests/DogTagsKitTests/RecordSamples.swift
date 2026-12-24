import Foundation
@testable import DogTagsKit

/// Data the record tests share. Everyone in it is invented.
enum RecordSamples {
    /// December 24, 2026, at noon in Greenwich.
    static let date = Date(timeIntervalSince1970: 1_798_113_600)

    static func context(_ locale: String = "en_US", date: Date = date, zone: String = "GMT") -> ValueContext {
        ValueContext(date: date, locale: Locale(identifier: locale), timeZone: TimeZone(identifier: zone)!)
    }

    static func day(_ text: String) -> CivilDate { CivilDate(stored: text)! }

    /// Data with a text field for each name, and a record for each row of values.
    static func data(_ names: [String], _ rows: [[String]] = []) -> BadgeData {
        data(names.map { DataField(name: $0) }, rows)
    }

    static func data(_ fields: [DataField], _ rows: [[String]] = []) -> BadgeData {
        BadgeData(fields: fields, records: rows.map { row in
            var record = BadgeRecord()
            for (field, value) in zip(fields, row) { record[field.id] = value }
            return record
        })
    }

    static func table(_ rows: [[String]]) -> DataTable { DataTable(rows: rows.map { $0.map { TableCell($0) } }) }

    static func layer(_ content: LayerContent, name: String = "Layer", rule: VisibilityRule? = nil, width: Double = 40, height: Double = 10) -> Layer {
        Layer(name: name, content: content, placement: Placement(x: 5, y: 5, width: width, height: height), rule: rule)
    }

    static func text(_ string: String, rule: VisibilityRule? = nil) -> Layer { layer(.text(TextContent(string: string)), rule: rule) }
    static func code(_ value: String, _ symbology: Symbology = .code128) -> Layer { layer(.barcode(BarcodeContent(symbology: symbology, value: value))) }

    static func picture(_ name: String = "ana") -> RecordPicture {
        RecordPicture(asset: AssetID(rawValue: "\(name).jpg"), pixelWidth: 600, pixelHeight: 800, crop: Rect(x: 0.1, y: 0.2, width: 0.5, height: 0.6),
                      originalName: "\(name)-original.jpg")
    }

    static let firstNames = ["Ana", "Bo", "Carla", "Dmitri", "Elif", "Farah", "Göran", "Hana", "Ivo", "Jóhanna", "Kwame", "Lucía", "Mateo", "Nour",
                             "Oskar", "Priya", "Quentin", "Rosa", "Søren", "Tomás"]
    static let lastNames = ["Silva", "Chen", "Moreau", "Ivanov", "Yılmaz", "Haddad", "Lindqvist", "Sato", "Novak", "Jónsdóttir", "Mensah", "Ortega",
                            "Rossi", "Khalil", "Berg", "Nair", "Dubois", "Costa", "Nielsen", "Herrera"]

    /// A large list as a table: `columns` columns, the first four an ID, a name, a department and a date.
    static func largeTable(rows: Int, columns: Int, changing: Set<Int> = []) -> DataTable {
        var table = DataTable(rows: [["ID", "Full Name", "Department", "Expires"].map { TableCell($0) } + (4..<columns).map { TableCell("Extra \($0)") }])
        for row in 0..<rows {
            let name = "\(firstNames[row % 20]) \(lastNames[row / 20 % 20])"
            let cells = [TableCell("E-\(100_000 + row)"), TableCell(name), TableCell(changing.contains(row) ? "Moved" : "Department \(row % 12)"),
                         TableCell("\(row % 12 + 1)/\(row % 28 + 1)/2027")]
            table.rows.append(cells + (4..<columns).map { TableCell("Value \(row)-\($0)") })
        }
        return table
    }
}

/// Repeatable random numbers.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
