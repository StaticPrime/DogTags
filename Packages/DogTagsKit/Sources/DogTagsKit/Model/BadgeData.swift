import Foundation

public typealias RecordID = UUID

/// The people (or things) a badge is made for: the fields it keeps, a record for each person, and the file the records
/// are refreshed from, if they're linked to one.
///
/// It's part of the design, so every change to it is an undo step like any other. In a file, the fields and the link are in
/// `badge.json` and the records in `records/records.json` (see `BadgeFile`).
public struct BadgeData: Hashable, Sendable {
    /// In the order their columns show.
    public var fields: [DataField]
    /// In the order they're listed and printed.
    public var records: [BadgeRecord]
    public var source: LinkedSource?

    public init(fields: [DataField] = [], records: [BadgeRecord] = [], source: LinkedSource? = nil) {
        self.fields = fields
        self.records = records
        self.source = source
    }

    /// Whether there's nothing here: no fields, records or link.
    public var isEmpty: Bool { fields.isEmpty && records.isEmpty && source == nil }

    public func field(id: FieldID) -> DataField? { fields.first { $0.id == id } }

    /// The field with this name, whatever its case and the spaces around it.
    public func field(named name: String) -> DataField? {
        let wanted = Self.key(for: name)
        return fields.first { Self.key(for: $0.name) == wanted }
    }

    /// What names are compared by: no case, and no spaces around them.
    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: nil)
    }

    public func record(id: RecordID) -> BadgeRecord? { records.first { $0.id == id } }

    public func index(ofRecord id: RecordID) -> Int? { records.firstIndex { $0.id == id } }

    /// Every picture the records use.
    public var assetIDs: Set<AssetID> {
        records.reduce(into: Set<AssetID>()) { $0.formUnion($1.assetIDs) }
    }

    /// An empty record, with the next serial numbers that no record has (one can be typed as well as given). It isn't added;
    /// the serial numbers are taken.
    public mutating func makeRecord() -> BadgeRecord {
        var record = BadgeRecord()
        for index in fields.indices where fields[index].kind == .serial {
            guard var serial = fields[index].serial else { continue }
            let id = fields[index].id, before = serial
            var number = serial.take()
            if records.contains(where: { $0.values[id] == number }) {
                var taken = Set(records.compactMap { $0.values[id] })
                serial = before
                number = serial.takeUnused(&taken)
            }
            record.values[id] = number
            fields[index].serial = serial
        }
        return record
    }
}

/// One person's values.
public struct BadgeRecord: Identifiable, Hashable, Sendable {
    public var id: RecordID
    /// What was typed or imported, by field: dates as "2026-12-24", numbers as "1250.5" whatever the locale (see
    /// `BadgeData.storedValue(from:kind:)`), everything else as it was typed. A date or number that couldn't be read is as it
    /// was typed too. Empty values aren't kept.
    public var values: [FieldID: String]
    /// Photos and signatures, by field.
    public var pictures: [FieldID: RecordPicture]

    public init(id: RecordID = UUID(), values: [FieldID: String] = [:], pictures: [FieldID: RecordPicture] = [:]) {
        self.id = id
        self.values = values
        self.pictures = pictures
    }

    /// The value typed for a field, or "" when there's none. Setting "" takes the value away.
    public subscript(field: FieldID) -> String {
        get { values[field] ?? "" }
        set { values[field] = newValue.isEmpty ? nil : newValue }
    }

    public var assetIDs: Set<AssetID> {
        pictures.values.reduce(into: Set<AssetID>()) { ids, picture in
            ids.insert(picture.asset)
            if let original = picture.original { ids.insert(original) }
        }
    }
}

/// A person's photo or signature, kept in the badge.
public struct RecordPicture: Hashable, Sendable {
    public var asset: AssetID
    /// The picture's own size in pixels, upright.
    public var pixelWidth: Double
    public var pixelHeight: Double
    /// The part shown, as fractions of its width and height: the face, for a photo cropped to it.
    public var crop: Rect
    /// The picture as it came in, when `asset` is a copy with its background taken away, so it can be put back.
    public var original: AssetID?
    /// The name of the file it came from, if it came from one.
    public var originalName: String?

    public init(asset: AssetID, pixelWidth: Double, pixelHeight: Double, crop: Rect = .unit, original: AssetID? = nil,
                originalName: String? = nil) {
        self.asset = asset
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.crop = crop
        self.original = original
        self.originalName = originalName
    }
}

/// A spreadsheet, text file or database the records are refreshed from. The badge keeps only its name; how to reach it (where the file is, or
/// the database's address, who signs in and what's read) is kept on this Mac, under `id`, so a badge sent to someone else says nothing about it.
public struct LinkedSource: Hashable, Sendable {
    public var id: UUID
    /// "Staff.xlsx", or for a database what's read and where: "staff in hr".
    public var fileName: String
    /// The kind of database it is; nil for a file.
    public var database: DatabaseKind?
    /// The sheet the records come from, in a file with more than one.
    public var sheetName: String?
    /// How a text file's characters are stored, when someone chose it; nil to work it out each time.
    public var encoding: TableEncoding?
    /// How its columns go into the fields, and how rows find their records.
    public var options: ImportOptions
    public var refreshed: Date?

    public init(id: UUID = UUID(), fileName: String, database: DatabaseKind? = nil, sheetName: String? = nil, encoding: TableEncoding? = nil,
                options: ImportOptions, refreshed: Date? = nil) {
        self.id = id
        self.fileName = fileName
        self.database = database
        self.sheetName = sheetName
        self.encoding = encoding
        self.options = options
        self.refreshed = refreshed
    }
}

// MARK: Reading and writing

extension BadgeData: Codable {
    private enum CodingKeys: String, CodingKey { case fields, source }

    /// Reads the fields and the link. The records are read from their own entry (see `BadgeFile`).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var seenIDs = Set<FieldID>(), seenNames = Set<String>()
        // Fields are found by their ids and names, so of fields that share one (in a damaged file) the first is kept.
        let fields: [DataField] = container.decodeLossyArray(.fields)
        self.init(fields: fields.filter { seenIDs.insert($0.id).inserted && seenNames.insert(Self.key(for: $0.name)).inserted },
                  source: container.decode(.source, or: nil))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fields, forKey: .fields)
        try container.encodeIfPresent(source, forKey: .source)
    }
}

/// A dictionary kept by field, written as a JSON object with the fields' ids for keys.
private func byField<Value>(_ values: [String: Value]) -> [FieldID: Value] {
    values.reduce(into: [:]) { result, entry in
        if let id = UUID(uuidString: entry.key) { result[id] = entry.value }
    }
}

private func byName<Value>(_ values: [FieldID: Value]) -> [String: Value] {
    values.reduce(into: [:]) { $0[$1.key.uuidString] = $1.value }
}

extension BadgeRecord: Codable {
    private enum CodingKeys: String, CodingKey { case id, values, pictures }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let values: [String: Lossy<String>] = container.decode(.values, or: [:])
        let pictures: [String: Lossy<RecordPicture>] = container.decode(.pictures, or: [:])
        self.init(id: container.decode(.id, or: UUID()), values: byField(values.compactMapValues(\.value)),
                  pictures: byField(pictures.compactMapValues(\.value)))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(byName(values), forKey: .values)
        if !pictures.isEmpty { try container.encode(byName(pictures), forKey: .pictures) }
    }
}

extension RecordPicture: Codable {
    private enum CodingKeys: String, CodingKey { case asset, pixelWidth, pixelHeight, crop, original, originalName }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(asset: try container.decode(AssetID.self, forKey: .asset),
                  pixelWidth: container.decode(.pixelWidth, in: DecodingLimits.pixels, or: 1),
                  pixelHeight: container.decode(.pixelHeight, in: DecodingLimits.pixels, or: 1),
                  crop: DecodingLimits.clamp(container.decode(.crop, or: .unit), position: DecodingLimits.fraction,
                                             size: DecodingLimits.fraction),
                  original: container.decode(.original, or: nil), originalName: container.decode(.originalName, or: nil))
    }
}

extension LinkedSource: Codable {
    private enum CodingKeys: String, CodingKey { case id, fileName, database, sheetName, encoding, options, refreshed }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), fileName: try container.decode(String.self, forKey: .fileName),
                  database: container.decode(.database, or: nil), sheetName: container.decode(.sheetName, or: nil), encoding: container.decode(.encoding, or: nil),
                  options: try container.decode(ImportOptions.self, forKey: .options), refreshed: container.decode(.refreshed, or: nil))
    }
}
