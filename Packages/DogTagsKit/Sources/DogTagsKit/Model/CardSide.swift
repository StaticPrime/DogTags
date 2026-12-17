import CoreGraphics
import Foundation

public enum SideKind: String, Codable, CaseIterable, Sendable {
    case front, back

    public var title: String { self == .front ? "Front" : "Back" }
}

/// One side of the card: its background, its layers (back to front) and the zones printing has to keep clear of.
public struct CardSide: Hashable, Sendable {
    public var background: Fill
    /// Back to front.
    public var layers: [Layer]
    public var zones: [Zone]

    public init(background: Fill = .solid(.white), layers: [Layer] = [], zones: [Zone] = []) {
        self.background = background
        self.layers = layers
        self.zones = zones
    }

    // MARK: Finding layers, in groups too

    /// The layer with this id, wherever it is.
    public func layer(id: LayerID) -> Layer? {
        Self.find(id, in: layers)
    }

    private static func find(_ id: LayerID, in layers: [Layer]) -> Layer? {
        for layer in layers {
            if layer.id == id { return layer }
            if let found = find(id, in: layer.children) { return found }
        }
        return nil
    }

    /// The group holding the layer with this id; nil when it's not in a group (or doesn't exist).
    public func parent(of id: LayerID) -> Layer? {
        Self.parent(of: id, in: layers, parent: nil)
    }

    private static func parent(of id: LayerID, in layers: [Layer], parent: Layer?) -> Layer? {
        for layer in layers {
            if layer.id == id { return parent }
            if let found = Self.parent(of: id, in: layer.children, parent: layer) { return found }
        }
        return nil
    }

    /// Every layer, groups and what's in them, back to front.
    public var allLayers: [Layer] {
        func flatten(_ layers: [Layer]) -> [Layer] { layers.flatMap { [$0] + flatten($0.children) } }
        return flatten(layers)
    }

    /// Changes the layer with this id, wherever it is; any group around it then fits its box to what it holds. Returns
    /// whether the layer was found.
    @discardableResult
    public mutating func updateLayer(id: LayerID, _ edit: (inout Layer) -> Void) -> Bool {
        Self.update(id, in: &layers, edit)
    }

    private static func update(_ id: LayerID, in layers: inout [Layer], _ edit: (inout Layer) -> Void) -> Bool {
        for index in layers.indices {
            if layers[index].id == id {
                edit(&layers[index])
                return true
            }
            if var group = layers[index].group, update(id, in: &group.layers, edit) {
                layers[index].group = group
                layers[index].refreshGroupBounds()
                return true
            }
        }
        return false
    }

    /// Takes away the layers with these ids, wherever they are. A group left empty goes too.
    public mutating func removeLayers(_ ids: Set<LayerID>) {
        Self.remove(ids, from: &layers)
    }

    private static func remove(_ ids: Set<LayerID>, from layers: inout [Layer]) {
        layers.removeAll { ids.contains($0.id) }
        for index in layers.indices.reversed() {
            guard var group = layers[index].group else { continue }
            remove(ids, from: &group.layers)
            if group.layers.isEmpty {
                layers.remove(at: index)
            } else {
                layers[index].group = group
                layers[index].refreshGroupBounds()
            }
        }
    }

    /// The topmost visible layer under a point on the card, looking inside groups only when `intoGroups` is set.
    /// Locked layers are passed over unless `includingLocked` is set.
    public func layer(at point: CGPoint, intoGroups: Bool = false, includingLocked: Bool = false) -> Layer? {
        Self.hit(point, in: layers, intoGroups: intoGroups, includingLocked: includingLocked)
    }

    private static func hit(_ point: CGPoint, in layers: [Layer], intoGroups: Bool, includingLocked: Bool) -> Layer? {
        for layer in layers.reversed() where !layer.isHidden && (includingLocked || !layer.isLocked) {
            if let group = layer.group {
                guard let inner = hit(point, in: group.layers, intoGroups: intoGroups, includingLocked: includingLocked) else { continue }
                return intoGroups ? inner : layer
            }
            if layer.placement.contains(point) { return layer }
        }
        return nil
    }
}

/// An area printing has to keep clear of, or that's set aside: the magnetic stripe, the chip's contacts, the slot for a
/// badge clip, a signature panel, a hologram patch. Where the standard zones go is worked out by `ZoneGeometry`.
public struct Zone: Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: ZoneKind
    /// For zones placed by hand (a signature panel, a hologram patch), where they are on the card, in millimeters.
    /// Standard zones leave it nil.
    public var frame: Rect?

    public init(id: UUID = UUID(), kind: ZoneKind, frame: Rect? = nil) {
        self.id = id
        self.kind = kind
        self.frame = frame
    }
}

public enum ZoneKind: String, Codable, CaseIterable, Sendable {
    /// A magnetic stripe with three tracks (ISO/IEC 7811), along a long edge.
    case magneticStripe
    /// A narrower stripe with two tracks.
    case magneticStripeTwoTrack
    /// The contacts of a chip card (ISO/IEC 7816-2).
    case contactChip
    /// The slot punched for a badge clip or lanyard, centered on the top edge as the badge is worn.
    case slotPunch
    /// A panel to sign on.
    case signaturePanel
    /// Where a hologram patch or a clear overlay patch goes.
    case holoPatch

    public var title: String {
        switch self {
        case .magneticStripe: "Magnetic Stripe (3 Tracks)"
        case .magneticStripeTwoTrack: "Magnetic Stripe (2 Tracks)"
        case .contactChip: "Contact Chip"
        case .slotPunch: "Slot Punch"
        case .signaturePanel: "Signature Panel"
        case .holoPatch: "Hologram Patch"
        }
    }

    /// Whether its place is set by a standard rather than by hand.
    public var isStandard: Bool {
        switch self {
        case .magneticStripe, .magneticStripeTwoTrack, .contactChip, .slotPunch: true
        case .signaturePanel, .holoPatch: false
        }
    }
}

// MARK: Reading and writing

extension CardSide: Codable {
    private enum CodingKeys: String, CodingKey { case background, layers, zones }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        background = container.decode(.background, or: .solid(.white))
        layers = container.decodeLossyArray(.layers)
        zones = container.decodeLossyArray(.zones)
    }
}

extension Zone: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, frame }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(ZoneKind.self, forKey: .kind)
        id = container.decode(.id, or: UUID())
        let frame: Rect? = container.decode(.frame, or: nil)
        self.frame = frame.map { DecodingLimits.clamp($0, position: DecodingLimits.position, size: DecodingLimits.length) }
    }
}
