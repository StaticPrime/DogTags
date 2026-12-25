import CoreGraphics
import Foundation

public typealias LayerID = UUID

/// One thing on a side of the card: text, a picture, a shape, a barcode, the place for a person's picture, or a group of layers. A side's layers are listed back to
/// front, so later layers are drawn over earlier ones.
public struct Layer: Identifiable, Hashable, Sendable {
    public var id: LayerID
    /// Shown in the layers list.
    public var name: String
    public var content: LayerContent
    public var placement: Placement
    /// From 0 (invisible) to 1.
    public var opacity: Double
    public var blendMode: BlendMode
    /// A locked layer can't be selected on the card or moved; it can still be picked in the layers list.
    public var isLocked: Bool
    /// A hidden layer isn't drawn or printed.
    public var isHidden: Bool
    /// Which of a card printer's panels prints the layer.
    public var channel: PrintChannel
    /// What becomes of the layer on a printer that hasn't got its panel, or can't be told to use it.
    public var fallback: ChannelFallback
    public var shadow: Shadow?
    /// When the layer shows, by what's in each person's record; nil always shows it.
    public var rule: VisibilityRule?

    public init(id: LayerID = UUID(), name: String, content: LayerContent, placement: Placement, opacity: Double = 1,
                blendMode: BlendMode = .normal, isLocked: Bool = false, isHidden: Bool = false,
                channel: PrintChannel = .color, fallback: ChannelFallback = .leaveOut, shadow: Shadow? = nil, rule: VisibilityRule? = nil) {
        self.id = id
        self.name = name
        self.content = content
        self.placement = placement
        self.opacity = opacity
        self.blendMode = blendMode
        self.isLocked = isLocked
        self.isHidden = isHidden
        self.channel = channel
        self.fallback = fallback
        self.shadow = shadow
        self.rule = rule
    }

    public var kind: LayerKind { content.kind }

    // MARK: The content, by kind

    /// The text, for a text layer; setting it on another kind of layer does nothing.
    public var text: TextContent? {
        get { if case let .text(text) = content { text } else { nil } }
        set { if let newValue, case .text = content { content = .text(newValue) } }
    }

    public var image: ImageContent? {
        get { if case let .image(image) = content { image } else { nil } }
        set { if let newValue, case .image = content { content = .image(newValue) } }
    }

    public var shape: ShapeContent? {
        get { if case let .shape(shape) = content { shape } else { nil } }
        set { if let newValue, case .shape = content { content = .shape(newValue) } }
    }

    public var barcode: BarcodeContent? {
        get { if case let .barcode(barcode) = content { barcode } else { nil } }
        set { if let newValue, case .barcode = content { content = .barcode(newValue) } }
    }

    public var placeholder: PlaceholderContent? {
        get { if case let .placeholder(placeholder) = content { placeholder } else { nil } }
        set { if let newValue, case .placeholder = content { content = .placeholder(newValue) } }
    }

    public var pattern: PatternContent? {
        get { if case let .pattern(pattern) = content { pattern } else { nil } }
        set { if let newValue, case .pattern = content { content = .pattern(newValue) } }
    }

    public var microtext: MicrotextContent? {
        get { if case let .microtext(microtext) = content { microtext } else { nil } }
        set { if let newValue, case .microtext = content { content = .microtext(newValue) } }
    }

    public var group: GroupContent? {
        get { if case let .group(group) = content { group } else { nil } }
        set { if let newValue, case .group = content { content = .group(newValue) } }
    }

    /// The layers in a group (empty for any other kind).
    public var children: [Layer] { group?.layers ?? [] }
}

public enum LayerKind: String, Codable, CaseIterable, Sendable {
    case text, image, shape, barcode, placeholder, pattern, microtext, group

    public var title: String {
        switch self {
        case .text: "Text"
        case .image: "Image"
        case .shape: "Shape"
        case .barcode: "Barcode"
        case .placeholder: "Picture Placeholder"
        case .pattern: "Pattern"
        case .microtext: "Microtext"
        case .group: "Group"
        }
    }

    /// An SF Symbol for the layers list.
    public var symbolName: String {
        switch self {
        case .text: "textformat"
        case .image: "photo"
        case .shape: "square.on.circle"
        case .barcode: "barcode"
        case .placeholder: "person.crop.rectangle"
        case .pattern: "water.waves"
        case .microtext: "text.magnifyingglass"
        case .group: "square.stack.3d.up"
        }
    }
}

public enum LayerContent: Hashable, Sendable {
    case text(TextContent)
    case image(ImageContent)
    case shape(ShapeContent)
    case barcode(BarcodeContent)
    case placeholder(PlaceholderContent)
    case pattern(PatternContent)
    case microtext(MicrotextContent)
    case group(GroupContent)

    public var kind: LayerKind {
        switch self {
        case .text: .text
        case .image: .image
        case .shape: .shape
        case .barcode: .barcode
        case .placeholder: .placeholder
        case .pattern: .pattern
        case .microtext: .microtext
        case .group: .group
        }
    }
}

/// Grouped layers. They keep their own places on the card (in card millimeters, not relative to the group); the
/// group's placement is the box around them, kept up to date by `Layer.refreshGroupBounds()`. Groups aren't rotated
/// as a whole: turning a group turns each layer in it about the group's center.
public struct GroupContent: Hashable, Sendable {
    /// Back to front.
    public var layers: [Layer]

    public init(layers: [Layer]) {
        self.layers = layers
    }

    /// The box around the grouped layers, on the card.
    public var bounds: CGRect {
        layers.map(\.placement.boundingBox).reduce(CGRect.null) { $0.union($1) }
    }
}

/// How a layer's colors combine with what's under it.
public enum BlendMode: String, Codable, CaseIterable, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight
    case difference, exclusion, hue, saturation, color, luminosity, plusLighter

    public var title: String {
        switch self {
        case .normal: "Normal"
        case .multiply: "Multiply"
        case .screen: "Screen"
        case .overlay: "Overlay"
        case .darken: "Darken"
        case .lighten: "Lighten"
        case .colorDodge: "Color Dodge"
        case .colorBurn: "Color Burn"
        case .softLight: "Soft Light"
        case .hardLight: "Hard Light"
        case .difference: "Difference"
        case .exclusion: "Exclusion"
        case .hue: "Hue"
        case .saturation: "Saturation"
        case .color: "Color"
        case .luminosity: "Luminosity"
        case .plusLighter: "Add (Glow)"
        }
    }

    public var cgBlendMode: CGBlendMode {
        switch self {
        case .normal: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .darken: .darken
        case .lighten: .lighten
        case .colorDodge: .colorDodge
        case .colorBurn: .colorBurn
        case .softLight: .softLight
        case .hardLight: .hardLight
        case .difference: .difference
        case .exclusion: .exclusion
        case .hue: .hue
        case .saturation: .saturation
        case .color: .color
        case .luminosity: .luminosity
        case .plusLighter: .plusLighter
        }
    }
}

/// Which of a card printer's panels prints a layer. Screens show every channel but `previewOnly` as color, unless a
/// preview asks otherwise; printers without a panel fall back as their profile says.
public enum PrintChannel: String, Codable, CaseIterable, Sendable {
    /// The color panels (YMC, dye sublimation), or the inkjet's inks.
    case color
    /// The resin black panel: sharp black text and barcodes. Drawn as pure black.
    case resinBlack
    /// The ultraviolet panel: shows only under black light.
    case uv
    /// Where the clear overlay (varnish) goes.
    case overlayMask
    /// A metallic or pearl panel.
    case metallic
    /// On screen only, never printed: notes and mock-ups.
    case previewOnly

    public var title: String {
        switch self {
        case .color: "Color"
        case .resinBlack: "Resin Black"
        case .uv: "UV"
        case .overlayMask: "Clear Coat"
        case .metallic: "Metallic"
        case .previewOnly: "Not Printed"
        }
    }

    /// Whether only some card printers have the panel, so the layer's `fallback` matters.
    public var isSpecial: Bool { self == .uv || self == .overlayMask || self == .metallic }
}

/// What becomes of a layer whose panel a printer can't print.
public enum ChannelFallback: String, Codable, CaseIterable, Sendable {
    /// The layer isn't printed.
    case leaveOut
    /// The layer prints with the color panels, as it looks on screen.
    case printInColor

    public var title: String {
        switch self {
        case .leaveOut: "Leave Out"
        case .printInColor: "Print in Color"
        }
    }
}

// MARK: Moving and resizing, groups included

extension Layer {
    /// The layer moved by `dx`, `dy` millimeters, along with everything in it.
    public func translated(dx: Double, dy: Double) -> Layer {
        var layer = self
        layer.placement.x += dx
        layer.placement.y += dy
        if var group = layer.group {
            group.layers = group.layers.map { $0.translated(dx: dx, dy: dy) }
            layer.group = group
        }
        return layer
    }

    /// The layer with its frame mapped from `old` to `new` (both on the card), as when the box around a selection is
    /// resized: its center moves proportionally and its size scales; rotation is kept. Grouped layers map the same way.
    public func mapped(from old: CGRect, to new: CGRect) -> Layer {
        guard old.width > 0, old.height > 0 else { return translated(dx: new.minX - old.minX, dy: new.minY - old.minY) }
        let scaleX = new.width / old.width, scaleY = new.height / old.height
        var layer = self
        let center = placement.center
        // A turned layer scales along its own axes; a quarter turn swaps which of them the box's width scales. (Counted
        // without making a whole number of it, which an angle from a damaged file can be too large to be.)
        let quarter = (placement.rotation / 90).rounded().truncatingRemainder(dividingBy: 2) != 0
        let width = placement.width * (quarter ? scaleY : scaleX), height = placement.height * (quarter ? scaleX : scaleY)
        layer.placement.width = width
        layer.placement.height = height
        layer.placement.center = CGPoint(x: new.minX + (center.x - old.minX) * scaleX, y: new.minY + (center.y - old.minY) * scaleY)
        if var group = layer.group {
            group.layers = group.layers.map { $0.mapped(from: old, to: new) }
            layer.group = group
            layer.refreshGroupBounds()
        }
        return layer
    }

    /// The layer turned by `degrees` clockwise about `pivot` on the card: its center goes round the pivot and its own
    /// rotation grows. A group turns each layer in it.
    public func rotated(by degrees: Double, about pivot: CGPoint) -> Layer {
        var layer = self
        let radians = degrees * .pi / 180
        let center = placement.center
        let turn = CGAffineTransform(translationX: pivot.x, y: pivot.y).rotated(by: radians).translatedBy(x: -pivot.x, y: -pivot.y)
        if var group = layer.group {
            group.layers = group.layers.map { $0.rotated(by: degrees, about: pivot) }
            layer.group = group
            layer.refreshGroupBounds()
            return layer
        }
        layer.placement.center = center.applying(turn)
        layer.placement.rotation = Self.normalized(placement.rotation + degrees)
        return layer
    }

    /// For a group, sets its placement to the box around its layers (with no rotation). Does nothing to other layers.
    public mutating func refreshGroupBounds() {
        guard let group, !group.layers.isEmpty else { return }
        placement = Placement(frame: group.bounds)
    }

    /// Degrees in -180 ..< 180, so a layer turned all the way round reads as unturned.
    public static func normalized(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value >= 180 { value -= 360 }
        if value < -180 { value += 360 }
        return abs(value) < 1e-9 ? 0 : value
    }

    /// A copy with new identities throughout, as pasting or duplicating makes.
    public func withNewIDs() -> Layer {
        var layer = self
        layer.id = UUID()
        if var group = layer.group {
            group.layers = group.layers.map { $0.withNewIDs() }
            layer.group = group
        }
        return layer
    }

    /// Every asset this layer (or any layer in it) uses.
    public var assetIDs: Set<AssetID> {
        switch content {
        case let .image(image): [image.asset]
        case let .group(group): group.layers.reduce(into: Set<AssetID>()) { $0.formUnion($1.assetIDs) }
        case .text, .shape, .barcode, .placeholder, .pattern, .microtext: []
        }
    }
}

// MARK: Reading and writing

extension LayerContent: Codable {
    private enum CodingKeys: String, CodingKey { case type, text, image, shape, barcode, placeholder, pattern, microtext, group }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "text": self = .text(try container.decode(TextContent.self, forKey: .text))
        case "image": self = .image(try container.decode(ImageContent.self, forKey: .image))
        case "shape": self = .shape(try container.decode(ShapeContent.self, forKey: .shape))
        case "barcode": self = .barcode(try container.decode(BarcodeContent.self, forKey: .barcode))
        case "placeholder": self = .placeholder(try container.decode(PlaceholderContent.self, forKey: .placeholder))
        case "pattern": self = .pattern(try container.decode(PatternContent.self, forKey: .pattern))
        case "microtext": self = .microtext(try container.decode(MicrotextContent.self, forKey: .microtext))
        case "group": self = .group(try container.decode(GroupContent.self, forKey: .group))
        case let type: throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown layer \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .type)
        switch self {
        case let .text(text): try container.encode(text, forKey: .text)
        case let .image(image): try container.encode(image, forKey: .image)
        case let .shape(shape): try container.encode(shape, forKey: .shape)
        case let .barcode(barcode): try container.encode(barcode, forKey: .barcode)
        case let .placeholder(placeholder): try container.encode(placeholder, forKey: .placeholder)
        case let .pattern(pattern): try container.encode(pattern, forKey: .pattern)
        case let .microtext(microtext): try container.encode(microtext, forKey: .microtext)
        case let .group(group): try container.encode(group, forKey: .group)
        }
    }
}

extension LayerContent {
    /// The words in it that can name fields, for a kind that has some: text, a barcode's value, a pattern's words, microtext. Setting
    /// them on a kind without any does nothing.
    public var words: String? {
        get {
            switch self {
            case let .text(text): text.string
            case let .barcode(barcode): barcode.value
            case let .pattern(pattern): pattern.kind.hasWords ? pattern.string : nil
            case let .microtext(microtext): microtext.string
            case .image, .shape, .placeholder, .group: nil
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case var .text(text):
                text.string = newValue
                self = .text(text)
            case var .barcode(barcode):
                barcode.value = newValue
                self = .barcode(barcode)
            case var .pattern(pattern):
                pattern.string = newValue
                self = .pattern(pattern)
            case var .microtext(microtext):
                microtext.string = newValue
                self = .microtext(microtext)
            case .image, .shape, .placeholder, .group:
                break
            }
        }
    }
}

extension GroupContent: Codable {
    private enum CodingKeys: String, CodingKey { case layers }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layers = container.decodeLossyArray(.layers)
    }
}

extension Layer: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, content, placement, opacity, blendMode, isLocked, isHidden, channel, fallback, shadow, rule
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A layer whose content can't be read is left out (see `decodeLossyArray`).
        content = try container.decode(LayerContent.self, forKey: .content)
        id = container.decode(.id, or: UUID())
        name = container.decode(.name, or: content.kind.title)
        placement = container.decode(.placement, or: Placement(x: 0, y: 0, width: 10, height: 10))
        opacity = min(max(container.decode(.opacity, or: 1), 0), 1)
        blendMode = container.decode(.blendMode, or: .normal)
        isLocked = container.decode(.isLocked, or: false)
        isHidden = container.decode(.isHidden, or: false)
        fallback = container.decode(.fallback, or: .leaveOut)
        // Artwork for a panel that only a newer version knows is no more to be printed in color, unasked, than any other special layer.
        let isForAnother = (try? container.decode(String.self, forKey: .channel)).map { PrintChannel(rawValue: $0) == nil && !$0.isEmpty } ?? false
        channel = container.decode(.channel, or: isForAnother && fallback == .leaveOut ? .previewOnly : .color)
        shadow = container.decode(.shadow, or: nil)
        rule = container.decode(.rule, or: nil)
        if case .group = content { refreshGroupBounds() }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(content, forKey: .content)
        try container.encode(placement, forKey: .placement)
        if opacity != 1 { try container.encode(opacity, forKey: .opacity) }
        if blendMode != .normal { try container.encode(blendMode, forKey: .blendMode) }
        if isLocked { try container.encode(true, forKey: .isLocked) }
        if isHidden { try container.encode(true, forKey: .isHidden) }
        if channel != .color { try container.encode(channel, forKey: .channel) }
        if fallback != .leaveOut { try container.encode(fallback, forKey: .fallback) }
        try container.encodeIfPresent(shadow, forKey: .shadow)
        try container.encodeIfPresent(rule, forKey: .rule)
    }
}
