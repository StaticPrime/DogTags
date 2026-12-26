import Foundation

// What's different about a printer DogTags drives by itself. Its profile comes from `PrinterProfile.direct`, and its settings, ribbon and
// plan work as they do for a maker's driver.

extension DirectLanguage {
    /// The special panels whose layers are sent as they're drawn: a printer spoken to in it takes a picture for them. The clear coat goes
    /// over the whole card, or leaves out the stripe or the chip, in a language that isn't here.
    public var shapes: Set<Panel> {
        switch self {
        case .magicard: []
        case .evolis: [.overlay]
        }
    }
}

extension PrinterProfile {
    /// Whether DogTags prints to it with a driver of its own.
    public var isDirect: Bool { match?.driver?.language != nil }

    /// Whether a track of a magnetic stripe can be written as a card prints, if the printer has an encoder in it.
    public func writes(_ track: StripeTrack) -> Bool {
        isDirect ? match?.model?.direct?.writesStripe == true : setting(track.role) != nil
    }

    /// What to choose for a print of some sides, for a driver that's given sides and not options: a back printed by itself is what the
    /// printer takes for a front, and gets the back's own clear coat there.
    public func choices(_ choices: PrinterChoices, for sides: [SideKind]) -> PrinterChoices {
        guard !sides.contains(.front), sides.contains(.back), setting(.frontCoat) != nil, setting(.backCoat) != nil else { return choices }
        var choices = choices
        choices[.frontCoat] = coatOfBackAlone(in: choices)?.id
        return choices
    }

    /// That nobody has seen a card printed this way, for a driver of DogTags' own; nil once somebody has.
    public var untried: String? { isDirect ? match?.model?.untried : nil }
}

extension PrinterModel {
    /// That nobody has seen a card DogTags' own driver printed on one; nil once somebody has, and for a printer it has no driver for.
    public var untried: String? {
        guard let direct, direct.evidence != .printed else { return nil }
        return "DogTags’ own driver for the \(name) hasn’t been tried on a real one yet. Print one card and look at it before a batch."
    }
}

extension StripeTrack {
    /// The setting a maker's driver has for the track, when it can write it.
    public var role: SettingRole {
        switch self {
        case .one: .track1
        case .two: .track2
        case .three: .track3
        }
    }
}

// MARK: - What DogTags drives itself

extension PrinterCatalog {
    /// A maker's printers that DogTags prints to by itself.
    public struct DirectModels: Hashable, Identifiable, Sendable {
        public var maker: PrinterMaker
        public var models: [PrinterModel]

        public var id: String { maker.id }

        /// "Magicard Pronto, Enduro and Rio Pro".
        public var words: String {
            let names = models.map(\.name)
            return maker.name + " " + (names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1])
        }
    }

    /// The printers DogTags prints to by itself, maker by maker.
    public var direct: [DirectModels] {
        makers.compactMap { maker in
            let models = maker.models.filter { PrinterProfile.direct($0, of: maker) != nil }
            return models.isEmpty ? nil : DirectModels(maker: maker, models: models)
        }
    }
}
