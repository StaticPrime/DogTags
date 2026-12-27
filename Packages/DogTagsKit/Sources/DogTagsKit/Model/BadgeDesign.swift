import CoreGraphics
import Foundation

/// A badge: the card it prints on, its front and (if it has one) its back, the guides it's laid out with, and the people it's
/// made for.
/// Everything is in millimeters from the card's top-left corner, y running down.
public struct BadgeDesign: Hashable, Sendable {
    /// The version of the design format this DogTags writes. Files from newer versions open with what this one knows.
    public static let formatVersion = 6

    public var stock: CardStock
    public var orientation: Orientation
    public var front: CardSide
    /// Nil for a card printed on one side only.
    public var back: CardSide?
    public var guides: [Guide]
    public var margins: CardMargins
    /// The fields and records merged into the card.
    public var data: BadgeData
    /// What's written to the card's magnetic stripe; nil for nothing.
    public var stripe: MagneticStripe?
    /// What's read from the card's chip and written to it; nil for nothing.
    public var chip: ChipRecipe?
    /// The pass people can keep in Apple Wallet beside their card; nil for none.
    public var pass: WalletPass?

    public init(stock: CardStock = .cr80, orientation: Orientation = .landscape, front: CardSide = CardSide(),
                back: CardSide? = nil, guides: [Guide] = [], margins: CardMargins = CardMargins(),
                data: BadgeData = BadgeData(), stripe: MagneticStripe? = nil, chip: ChipRecipe? = nil, pass: WalletPass? = nil) {
        self.stock = stock
        self.orientation = orientation
        self.front = front
        self.back = back
        self.guides = guides
        self.margins = margins
        self.data = data
        self.stripe = stripe
        self.chip = chip
        self.pass = pass
    }

    /// A white card with nothing on it.
    public static func blank(stock: CardStock = .cr80, orientation: Orientation = .landscape) -> BadgeDesign {
        BadgeDesign(stock: stock, orientation: orientation)
    }

    /// The card as it's designed (after orientation), in millimeters.
    public var size: CGSize { stock.size(in: orientation) }
    /// The card's trim rectangle, in millimeters.
    public var bounds: CGRect { CGRect(origin: .zero, size: size) }

    public var isDoubleSided: Bool { back != nil }
    /// The sides the card has, front first.
    public var sides: [SideKind] { isDoubleSided ? [.front, .back] : [.front] }

    /// A side of the card. A card with no back reads an empty back; setting the back gives the card one.
    public subscript(side: SideKind) -> CardSide {
        get { side == .front ? front : back ?? CardSide() }
        set {
            if side == .front { front = newValue } else { back = newValue }
        }
    }

    /// Every file the design uses: its layers' pictures and its records'.
    public var assetIDs: Set<AssetID> { layerAssetIDs.union(data.assetIDs) }

    /// Every file the design's layers use, and its pass.
    var layerAssetIDs: Set<AssetID> {
        (front.layers + (back?.layers ?? [])).reduce(into: Set([pass?.logo].compactMap(\.self))) { $0.formUnion($1.assetIDs) }
    }

    /// Where the layer with this id is, and which side it's on.
    public func find(_ id: LayerID) -> (side: SideKind, layer: Layer)? {
        for side in sides {
            if let layer = self[side].layer(id: id) { return (side, layer) }
        }
        return nil
    }
}

/// A line to line things up against, across the whole card.
public struct Guide: Hashable, Identifiable, Sendable {
    public enum Axis: String, Codable, Sendable {
        /// A vertical line, at a distance from the left edge.
        case vertical
        /// A horizontal line, at a distance from the top edge.
        case horizontal
    }

    public var id: UUID
    public var axis: Axis
    /// In millimeters from the card's left (vertical) or top (horizontal) edge.
    public var position: Double

    public init(id: UUID = UUID(), axis: Axis, position: Double) {
        self.id = id
        self.axis = axis
        self.position = position
    }
}

/// The margins printing works to, in millimeters.
public struct CardMargins: Hashable, Sendable {
    /// How far artwork that runs off the edge should reach past it, so a slightly shifted card shows no white edge.
    public var bleed: Double
    /// How far inside the edge text and anything important should stay.
    public var safe: Double

    public init(bleed: Double = 1, safe: Double = 3) {
        self.bleed = bleed
        self.safe = safe
    }
}

// MARK: Reading and writing

/// The records aren't in the design's JSON: a badge file keeps them in an entry of their own (see `BadgeFile`).
extension BadgeDesign: Codable {
    private enum CodingKeys: String, CodingKey { case formatVersion, stock, orientation, front, back, guides, margins, data, stripe, chip, pass }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stock = container.decode(.stock, or: .cr80)
        orientation = container.decode(.orientation, or: .landscape)
        front = container.decode(.front, or: CardSide())
        back = container.decode(.back, or: nil)
        guides = container.decodeLossyArray(.guides)
        margins = container.decode(.margins, or: CardMargins())
        data = container.decode(.data, or: BadgeData())
        stripe = container.decode(.stripe, or: nil)
        chip = container.decode(.chip, or: nil)
        pass = container.decode(.pass, or: nil)
        // Layers are found by their ids, so layers that share one (in a damaged file) each get their own.
        var seen = Set<LayerID>()
        Self.giveEachLayerItsOwnID(&front.layers, seen: &seen)
        if var side = back {
            Self.giveEachLayerItsOwnID(&side.layers, seen: &seen)
            back = side
        }
    }

    /// Gives each layer (and each in a group) whose id is in `seen` a new one, and adds the ids to `seen`.
    private static func giveEachLayerItsOwnID(_ layers: inout [Layer], seen: inout Set<LayerID>) {
        for index in layers.indices {
            if !seen.insert(layers[index].id).inserted {
                layers[index].id = UUID()
                seen.insert(layers[index].id)
            }
            guard var group = layers[index].group else { continue }
            giveEachLayerItsOwnID(&group.layers, seen: &seen)
            layers[index].group = group
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .formatVersion)
        try container.encode(stock, forKey: .stock)
        try container.encode(orientation, forKey: .orientation)
        try container.encode(front, forKey: .front)
        try container.encodeIfPresent(back, forKey: .back)
        try container.encode(guides, forKey: .guides)
        try container.encode(margins, forKey: .margins)
        if !data.fields.isEmpty || data.source != nil { try container.encode(data, forKey: .data) }
        try container.encodeIfPresent(stripe, forKey: .stripe)
        try container.encodeIfPresent(chip, forKey: .chip)
        try container.encodeIfPresent(pass, forKey: .pass)
    }
}

extension Guide: Codable {
    private enum CodingKeys: String, CodingKey { case id, axis, position }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        axis = try container.decode(Axis.self, forKey: .axis)
        position = DecodingLimits.clamp(try container.decode(Double.self, forKey: .position), to: DecodingLimits.position)
        id = container.decode(.id, or: UUID())
    }
}

extension CardMargins: Codable {
    private enum CodingKeys: String, CodingKey { case bleed, safe }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bleed = container.decode(.bleed, in: DecodingLimits.length, or: 1)
        safe = container.decode(.safe, in: DecodingLimits.length, or: 3)
    }
}
