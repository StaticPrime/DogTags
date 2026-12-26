import Foundation

extension ChipNumberFormat {
    /// A chip's number written this way. Decimal ones have no zeros in front.
    public func text(for number: Data) -> String {
        let isReversed = self == .hexReversed || self == .decimalReversed
        let bytes = isReversed ? [UInt8](number.reversed()) : [UInt8](number)
        switch self {
        case .hex, .hexReversed:
            return bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined()
        case .decimal, .decimalReversed:
            guard !bytes.isEmpty else { return "" }
            // The number in pieces of nine digits, the last nine first, so it can have any length.
            var pieces: [UInt64] = [0]
            for byte in bytes {
                var carried = UInt64(byte)
                for index in pieces.indices {
                    let value = pieces[index] * 256 + carried
                    pieces[index] = value % 1_000_000_000
                    carried = value / 1_000_000_000
                }
                if carried > 0 { pieces.append(carried) }
            }
            let rest = pieces.dropLast().reversed().map { piece in
                let digits = String(piece)
                return String(repeating: "0", count: 9 - digits.count) + digits
            }
            return String(pieces[pieces.count - 1]) + rest.joined()
        }
    }
}

extension BadgeDesign {
    /// The field each chip's number goes in; nil when none is chosen, or it's one that isn't typed in.
    public var chipNumberField: DataField? {
        guard let id = chip?.numberField, let field = data.field(id: id), field.kind.isTyped else { return nil }
        return field
    }

    /// What was read from a card as a person's record keeps it, and the field it goes in; nil when the badge doesn't keep chips'
    /// numbers, or the card has none of its own. It's a value like any that's typed, so setting it is one undo step.
    public func chipNumber(from reading: ChipReading) -> (field: FieldID, value: String)? {
        guard let field = chipNumberField, let format = chip?.numberFormat, let number = reading.number, !number.isEmpty else { return nil }
        return (field.id, format.text(for: number))
    }

    /// The records that have this card's number already: the same card put down for somebody else, or again for the same person.
    public func records(withNumberFrom reading: ChipReading) -> [RecordID] {
        guard let (field, value) = chipNumber(from: reading) else { return [] }
        return data.records.filter { $0[field].caseInsensitiveCompare(value) == .orderedSame }.map(\.id)
    }
}
