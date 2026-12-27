import Foundation

/// Somewhere a field is used.
public enum FieldUse: Hashable, Sendable {
    /// Named in a text layer, or in a barcode's value.
    case text(layer: String, side: SideKind)
    case barcode(layer: String, side: SideKind)
    /// Shown by a picture placeholder.
    case placeholder(layer: String, side: SideKind)
    /// Looked at to decide whether a layer shows.
    case rule(layer: String, side: SideKind)
    /// Named in what these tracks of the magnetic stripe hold.
    case stripe([StripeTrack])
    /// Named in what's written to the smart card.
    case chip
    /// Given each smart card's own number.
    case chipNumber
    /// Named in what the Wallet pass says, or in its code.
    case pass
    /// The Wallet pass's photo.
    case passPhoto
    /// The day the Wallet pass, or its signed code, runs out.
    case passExpiry
    /// Used by a computed field, given by its name.
    case field(String)

    /// Where it is, for the middle of a sentence: "“Name” on the front".
    public var place: String {
        switch self {
        case let .text(layer, side), let .barcode(layer, side), let .placeholder(layer, side): "“\(layer)” on the \(side.title.lowercased())"
        case let .rule(layer, side): "when “\(layer)” shows on the \(side.title.lowercased())"
        case let .stripe(tracks):
            "track\(tracks.count == 1 ? "" : "s") \(Wording.list(tracks.map { "\($0.rawValue)" })) of the magnetic stripe"
        case .chip: "what’s written to the smart card"
        case .chipNumber: "the smart card’s number"
        case .pass: "what the Wallet pass says"
        case .passPhoto: "the Wallet pass’s photo"
        case .passExpiry: "the day the Wallet pass runs out"
        case let .field(name): "the field “\(name)”"
        }
    }

    /// Whether it's words that name the field, which stay behind when the field goes.
    var isNamed: Bool {
        switch self {
        case .text, .barcode, .stripe, .chip, .pass, .field: true
        case .placeholder, .rule, .chipNumber, .passPhoto, .passExpiry: false
        }
    }
}

extension BadgeDesign {
    /// Where the layers use a field, front before back, topmost last. A layer that uses it in two ways is there twice.
    public func layerUses(of id: FieldID) -> [FieldUse] {
        guard let name = data.field(id: id)?.name else { return [] }
        func names(_ text: String) -> Bool { FieldTokens.names(name, in: text) }
        var uses: [FieldUse] = []
        for side in sides {
            for layer in self[side].allLayers {
                switch layer.content {
                case let .text(text) where names(text.string): uses.append(.text(layer: layer.name, side: side))
                case .pattern where names(layer.content.words ?? ""), .microtext where names(layer.content.words ?? ""):
                    uses.append(.text(layer: layer.name, side: side))
                case let .barcode(barcode) where names(barcode.value) || barcode.signing?.expires == id: uses.append(.barcode(layer: layer.name, side: side))
                case let .placeholder(placeholder) where placeholder.field == id: uses.append(.placeholder(layer: layer.name, side: side))
                default: break
                }
                if layer.rule?.conditions.contains(where: { $0.field == id }) == true { uses.append(.rule(layer: layer.name, side: side)) }
            }
        }
        return uses
    }

    /// Where the magnetic stripe uses a field; nil when it doesn't.
    public func stripeUse(of id: FieldID) -> FieldUse? {
        guard let stripe, let name = data.field(id: id)?.name else { return nil }
        let tracks = StripeTrack.allCases.filter { FieldTokens.names(name, in: stripe[$0]) }
        return tracks.isEmpty ? nil : .stripe(tracks)
    }

    /// How the smart card uses a field: for its number, in what's written to it, or both.
    public func chipUses(of id: FieldID) -> [FieldUse] {
        guard let chip, let name = data.field(id: id)?.name else { return [] }
        return (chip.numberField == id ? [.chipNumber] : []) + (FieldTokens.names(name, in: chip.allWords) ? [.chip] : [])
    }
}

/// Lists for the middle of a sentence.
enum Wording {
    /// "Ana, Bo and Chidi", and past `limit`, "Ana, Bo and 3 more".
    static func list(_ items: [String], limit: Int = 4) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        // Naming the last one takes no more room than "1 more".
        if items.count <= limit + 1 { return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1] }
        return items.prefix(limit).joined(separator: ", ") + " and \((items.count - limit).formatted()) more"
    }

    static func count(_ count: Int, _ one: String, _ many: String) -> String { "\(count.formatted()) \(count == 1 ? one : many)" }
}
