import Foundation

/// Something to start a magnetic stripe from, made of a badge's own fields.
public struct StripeSample: Hashable, Identifiable, Sendable {
    /// What it writes, and where: "ID Number on Track 2".
    public var title: String
    public var stripe: MagneticStripe

    public var id: String { title }

    public init(title: String, stripe: MagneticStripe) {
        self.title = title
        self.stripe = stripe
    }
}

/// Starting points for staff, member and visitor cards: a number, a name, or both, for the organization's own readers.
public enum StripeSamples {
    /// What a badge with these fields can start from, the likeliest first. A number goes on track 2, where most readers look for
    /// one, unless someone's has letters in it: then it goes on track 1. Empty when the badge has no field for a name or a number.
    public static func samples(for data: BadgeData, context: ValueContext = ValueContext()) -> [StripeSample] {
        let name = nameText(in: data), numbers = data.numberFields
        let digits = numbers.first { suits(.two, $0, in: data, context: context) }
        guard let number = (digits ?? numbers.first).map({ FieldTokens.token(for: $0) }) else {
            return name.map { [StripeSample(title: "Name on Track 1", stripe: MagneticStripe(track1: $0))] } ?? []
        }
        let alone = digits != nil ? StripeSample(title: "ID Number on Track 2", stripe: MagneticStripe(track2: number))
            : StripeSample(title: "ID Number on Track 1", stripe: MagneticStripe(track1: number))
        guard let name else { return [alone] }
        // "^" is the character track 1 has for coming between two things, and no name has one.
        let both = "\(name)^\(number)"
        var samples = [alone, StripeSample(title: "Name and ID Number on Track 1", stripe: MagneticStripe(track1: both))]
        if digits != nil {
            samples.append(StripeSample(title: "Name and ID Number on Track 1, ID Number on Track 2", stripe: MagneticStripe(track1: both, track2: number)))
        }
        return samples
    }

    /// The person's name in tokens: the field for all of it, or the ones for its parts.
    private static func nameText(in data: BadgeData) -> String? {
        let index = FieldIndex.index(for: data.fields)
        let places = index.fullNames.first.map { [$0] } ?? [index.firstName, index.lastName].compactMap(\.self)
        return places.isEmpty ? nil : places.map { FieldTokens.token(for: data.fields[$0]) }.joined(separator: " ")
    }

    /// Whether a track can hold a field's values, going by the first records. With none to go by, a serial number's next one says,
    /// and anything else is given the benefit of the doubt: `BadgeDesign.problems` finds who it doesn't work for.
    private static func suits(_ track: StripeTrack, _ field: DataField, in data: BadgeData, context: ValueContext) -> Bool {
        let token = FieldTokens.token(for: field)
        var values = Array(data.records.lazy.map { data.barcodeValue(token, for: $0, context: context) }.filter { !$0.isEmpty }.prefix(50))
        if values.isEmpty, let serial = field.serial { values = [serial.text(for: serial.next)] }
        return values.allSatisfy { (try? track.marked($0)) != nil }
    }
}
