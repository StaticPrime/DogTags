import Foundation

// Changes to the list of records itself, and what's checked as values are typed.

extension BadgeData {
    /// Whether what's typed for a number field reads as a number, written plainly or the way the locale writes them.
    public static func isNumber(_ typed: String, context: ValueContext = ValueContext()) -> Bool {
        LocaleFormats.formats(for: context.locale).number(from: typed) != nil
    }

    /// Adds a copy of each of these records right after it, with the same values and pictures but the next serial numbers nobody
    /// has. Returns the copies' ids, in the list's order.
    @discardableResult
    public mutating func duplicateRecords(_ ids: Set<RecordID>) -> [RecordID] {
        guard !ids.isEmpty, records.contains(where: { ids.contains($0.id) }) else { return [] }
        let serials = fields.indices.filter { fields[$0].kind == .serial }
        var taken = serials.map { field in Set(records.compactMap { $0.values[fields[field].id] }) }
        var copies: [RecordID] = [], result: [BadgeRecord] = []
        result.reserveCapacity(records.count + ids.count)
        for record in records {
            result.append(record)
            guard ids.contains(record.id) else { continue }
            var copy = record
            copy.id = RecordID()
            for (place, field) in serials.enumerated() {
                copy.values[fields[field].id] = fields[field].serial?.takeUnused(&taken[place])
            }
            copies.append(copy.id)
            result.append(copy)
        }
        records = result
        return copies
    }

    /// Moves records, kept in their order, to just before the one now at `place` (or to the end).
    public mutating func moveRecords(_ ids: Set<RecordID>, to place: Int) {
        let place = min(max(place, 0), records.count)
        let moved = records.filter { ids.contains($0.id) }
        guard !moved.isEmpty else { return }
        records = records[..<place].filter { !ids.contains($0.id) } + moved + records[place...].filter { !ids.contains($0.id) }
    }
}

extension SerialFormat {
    /// The format most of a list's numbers are written in, counting on from the largest: "E-00131" after "E-00101" to
    /// "E-00130". Nil when they have no number in them, or no format most of them share.
    public init?(continuing values: [String]) {
        struct Affixes: Hashable { var prefix, suffix: String }
        struct Numbers { var count = 0, largest = Int.min, shortest = Int.max, padded = 0 }
        var found: [Affixes: Numbers] = [:], total = 0
        for value in values {
            let value = value.trimmed
            guard !value.isEmpty else { continue }
            total += 1
            // The last digits in it are what counts up.
            let bytes = value.utf8
            func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
            guard bytes.count <= 100, let last = bytes.lastIndex(where: isDigit) else { continue }
            let end = bytes.index(after: last), start = bytes[..<end].lastIndex { !isDigit($0) }.map(bytes.index(after:)) ?? bytes.startIndex
            let digits = value[start..<end]
            guard let number = Int(digits) else { continue }
            var numbers = found[Affixes(prefix: String(value[..<start]), suffix: String(value[end...]))] ?? Numbers()
            numbers.count += 1
            numbers.largest = max(numbers.largest, number)
            numbers.shortest = min(numbers.shortest, digits.utf8.count)
            if digits.first == "0" { numbers.padded = max(numbers.padded, digits.utf8.count) }
            found[Affixes(prefix: String(value[..<start]), suffix: String(value[end...]))] = numbers
        }
        guard let (affixes, numbers) = found.max(by: { $0.value.count < $1.value.count }), numbers.count * 2 > total else { return nil }
        self.init(prefix: affixes.prefix, suffix: affixes.suffix, digits: min(max(numbers.padded > 0 ? numbers.padded : numbers.shortest, 1), 30),
                  next: numbers.largest == .max ? numbers.largest : numbers.largest + 1)
    }
}
