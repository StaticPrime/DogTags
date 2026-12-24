import Foundation

/// Finds records by anything in them, as someone types. It's made ready once and then brought up to date with only the records
/// that changed, so searching thousands of them keeps up with the keyboard.
public struct RecordSearch: Sendable {
    private var fields: [DataField] = []
    private var records: [BadgeRecord] = []
    /// Each record's values as they're compared: lowercase, without accents, one to a line.
    private var texts: [[UInt8]] = []

    public init() {}

    /// Makes ready for `data`'s records, reworking the ones that are new or have changed.
    public mutating func update(to data: BadgeData, context: ValueContext = ValueContext()) {
        guard fields != data.fields || records != data.records else { return }
        let index = FieldIndex.index(for: data.fields), canKeep = fields == data.fields
        let places = canKeep ? Dictionary(records.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        texts = data.records.map { record in
            if let place = places[record.id], records[place] == record { return texts[place] }
            return Self.text(of: record, index: index, context: context)
        }
        fields = data.fields
        records = data.records
    }

    private static func text(of record: BadgeRecord, index: FieldIndex, context: ValueContext) -> [UInt8] {
        let reader = RecordReader(index, record: record, context: context)
        var lines: [String] = []
        for field in index.fields.indices where index.fields[field].kind != .picture {
            let value = reader.value(field)
            guard !value.isEmpty else { continue }
            lines.append(value)
            // A date or a number is found as it's shown, too.
            if reader.isDate(field) || index.fields[field].kind == .number { lines.append(reader.display(field)) }
        }
        return Array(lines.joined(separator: "\n").withoutAccents.utf8)
    }

    /// The records with every word of `typed` somewhere in their values, whatever its case and accents; nil when nothing is
    /// typed.
    public func matches(_ typed: String) -> [RecordID]? {
        let words = typed.prefix(1_000).split(whereSeparator: \.isWhitespace).map { Array(String($0).withoutAccents.utf8) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return records.indices.filter { record in words.allSatisfy { Self.contains($0, in: texts[record]) } }.map { records[$0].id }
    }

    private static func contains(_ word: [UInt8], in text: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in
            word.withUnsafeBytes { word in
                guard let base = text.baseAddress, let wanted = word.baseAddress else { return false }
                return memmem(base, text.count, wanted, word.count) != nil
            }
        }
    }
}

extension String {
    /// Lowercase and without accents, letters such as "ø" and "ß" written "o" and "ss". Other scripts are kept as they are.
    var withoutAccents: String {
        if utf8.allSatisfy({ $0 < 0x80 }) { return lowercased() }
        let whole = precomposedStringWithCanonicalMapping
        let latin = whole.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? whole
        return latin.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
