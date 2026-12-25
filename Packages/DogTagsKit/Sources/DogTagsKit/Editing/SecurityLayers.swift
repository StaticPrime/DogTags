import CoreGraphics
import Foundation

/// New patterns, microtext, ghost images and hologram shapes for a side of a badge: each in a place and size, and in colors, that suit
/// what's on the card already.
///
/// Nothing is changed here: what comes back is a layer, and where it goes among the side's own.
public struct SecurityLayers {
    /// A layer to add, and its place among the side's layers, back to front.
    public struct Addition: Hashable, Sendable {
        public var layer: Layer
        public var index: Int
    }

    private let design: BadgeDesign
    private let side: SideKind
    private let assets: AssetStore
    /// The side's layers that show.
    private let shown: [Layer]

    public init(design: BadgeDesign, side: SideKind, assets: AssetStore) {
        self.design = design
        self.side = side
        self.assets = assets
        shown = design[side].layers.filter { !$0.isHidden && $0.opacity > 0 }
    }

    // MARK: Patterns

    /// A pattern. Fine lines, rays, words, a copy mark and a frame fill the card, over its background and under everything else. A ribbon runs across it, and
    /// a rosette goes where there's room.
    public func pattern(_ kind: PatternKind) -> Addition {
        let id = UUID(), behind = behind
        var pattern = PatternContent(kind: kind, seed: Self.seed(id)), frame: CGRect
        switch kind {
        case .fineLines, .rays, .words, .copyMark: frame = writable.bleeding
        case .frame: frame = writable.area.insetBy(dx: edge, dy: edge)
        case .ribbon:
            let area = writable.bleeding, spot = band(across: area, heights: isBare ? [0.24] : [0.22, 0.18, 0.14, 0.11])
            frame = CGRect(x: area.minX, y: spot.minY, width: area.width, height: spot.height)
            // Loops half again as long as they're high.
            pattern.repeats = min(max(Int((frame.width / (frame.height * 1.5)).rounded()), 2), 24)
        case .rosette:
            let short = shortEdge
            frame = isBare ? Self.centered(CGSize(width: short * 0.74, height: short * 0.74), in: writable.area)
                : spot(CGSize(width: short * 0.5, height: short * 0.5), smallest: 0.4).frame
        }
        pattern.ink = .solid(ink(over: frame, below: behind, isHeavy: kind == .words))
        return Addition(layer: Layer(id: id, name: kind.title, content: .pattern(pattern), placement: Placement(frame: frame)), index: behind)
    }

    // MARK: Microtext

    /// Microtext around the card, inside its safe area: each person's name, when the badge has a field for it.
    public func microtext() -> Addition {
        let inset = design.margins.safe, area = writable.area
        let frame = area.insetBy(dx: min(inset, area.width * 0.3), dy: min(inset, area.height * 0.3))
        var microtext = MicrotextContent(string: design.data.nameWords ?? Self.plainWords, cornerRadius: max(design.stock.cornerRadius - inset, 1.5))
        // On the black panel, card printers print letters sharp. White ones can only be left out of what's round them.
        // Where its letters go counts, and not what's inside.
        let line = max(Units.millimeters(fromPoints: microtext.font.size) * 1.5, 1), strips = [
            CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: line), CGRect(x: frame.minX, y: frame.maxY - line, width: frame.width, height: line),
            CGRect(x: frame.minX, y: frame.minY, width: line, height: frame.height), CGRect(x: frame.maxX - line, y: frame.minY, width: line, height: frame.height)
        ]
        let light = zip(lightness(of: strips, below: design[side].layers.count), strips).reduce(0) { $0 + $1.0 * max($1.1.width, $1.1.height) }
        let isDark = light < 0.45 * strips.reduce(0) { $0 + max($1.width, $1.height) }
        if isDark { microtext.color = .white }
        return Addition(layer: Layer(name: "Microtext", content: .microtext(microtext), placement: Placement(frame: frame), channel: isDark ? .color : .resinBlack),
                        index: design[side].layers.count)
    }

    static let plainWords = "AUTHENTIC BADGE"

    // MARK: Holograms

    /// A small rounded shape with a hologram's look.
    public func hologram() -> Addition {
        let id = UUID(), edge = shortEdge * 0.28
        let frame = spot(CGSize(width: edge, height: edge), smallest: 0.6).frame
        let shape = ShapeContent(kind: .roundedRectangle, fill: .iridescent(Iridescence(palette: .silver, texture: .facets, seed: Self.seed(id))),
                                 cornerRadius: (frame.height * 0.16 * 10).rounded() / 10)
        return Addition(layer: Layer(id: id, name: "Hologram Look", content: .shape(shape), placement: Placement(frame: frame)), index: design[side].layers.count)
    }

    // MARK: Ghost images

    /// The picture a ghost image is made of: the badge's photo placeholder (one that's selected, or else the first on this side, or on the other), or with none,
    /// a picture that's selected.
    public func ghostSource(selected: [LayerID]) -> Layer? {
        func isPhoto(_ layer: Layer) -> Bool { layer.placeholder.map { $0.kind == .photo && $0.look.isPlain } ?? false }
        let chosen = selected.compactMap(design[side].layer(id:))
        let sides = [side] + design.sides.filter { $0 != side }
        return chosen.first(where: isPhoto) ?? sides.lazy.compactMap { design[$0].allLayers.first(where: isPhoto) }.first ?? chosen.first { $0.kind == .image }
    }

    /// A ghost image: a second copy of the badge's photo, smaller, faded and in one color, where there's room for it. Nil when there's no picture to make it of.
    public func ghost(selected: [LayerID]) -> Addition? {
        guard let source = ghostSource(selected: selected) else { return nil }
        let card = design.size, own = source.placement
        // Half as large, and at least large enough to know someone by.
        let height = max(min(own.height * 0.55, card.height * 0.4), min(own.height, shortEdge * 0.26)), scale = own.height > 0 ? height / own.height : 1
        let box = Placement(x: 0, y: 0, width: own.width * scale, height: own.height * scale, rotation: own.rotation).boundingBox.size
        let place = spot(box, smallest: 0.7)
        var layer = Layer(name: "Ghost Image", content: source.content, placement: own, rule: source.rule)
        let size = CGSize(width: own.width * scale * place.scale, height: own.height * scale * place.scale)
        layer.placement.width = size.width
        layer.placement.height = size.height
        layer.placement.center = CGPoint(x: place.frame.midX, y: place.frame.midY)
        // Its corners are as round for its size.
        layer.placeholder?.maskCornerRadius *= scale * place.scale
        layer.image?.maskCornerRadius *= scale * place.scale
        layer.makeGhost()
        layer.look?.tint = tint
        // Its lights are the card's own color, unless it's so dark that there'd be nothing to see.
        if lightness(of: place.frame, below: design[side].layers.count) > 0.6 { layer.blendMode = .multiply }
        return Addition(layer: layer, index: design[side].layers.count)
    }

    // MARK: What's there

    private var shortEdge: Double { min(design.size.width, design.size.height) }

    /// How far in from the card's edge a border goes: a card printed a little to one side still has all of it.
    private var edge: Double { min(design.margins.safe * 0.4, shortEdge * 0.05) }

    /// The card less a magnetic stripe along one of its edges, which has to stay clean, and the same with the bleed at the edges that are the card's own.
    private var writable: (area: CGRect, bleeding: CGRect) {
        let card = design.bounds, bleed = design.margins.bleed
        var area = card, bleeding = card.insetBy(dx: -bleed, dy: -bleed)
        for zone in design[side].zones where zone.kind == .magneticStripe || zone.kind == .magneticStripeTwoTrack {
            guard let stripe = ZoneGeometry.rect(for: zone, in: design, side: side) else { continue }
            // Half a millimeter clear of it.
            for part in [CGRect(x: card.minX, y: stripe.maxY + 0.5, width: card.width, height: card.maxY - stripe.maxY - 0.5),
                         CGRect(x: card.minX, y: card.minY, width: stripe.minX - 0.5, height: card.height),
                         CGRect(x: stripe.maxX + 0.5, y: card.minY, width: card.maxX - stripe.maxX - 0.5, height: card.height)]
            where part.width > card.width * 0.4 && part.height > card.height * 0.4 && !part.intersects(stripe) {
                area = part
                bleeding = CGRect(x: part.minX - (part.minX <= card.minX ? bleed : 0), y: part.minY - (part.minY <= card.minY ? bleed : 0), width: 0, height: 0)
                    .union(CGRect(x: part.maxX + (part.maxX >= card.maxX ? bleed : 0), y: part.maxY + (part.maxY >= card.maxY ? bleed : 0), width: 0, height: 0))
                break
            }
        }
        return (area, bleeding)
    }

    /// Where something goes that's to be over the side's background and under the rest: the background can be a picture or a shape that fills the card.
    private var behind: Int {
        var index = 0
        for (place, layer) in design[side].layers.enumerated() where !layer.isHidden {
            // What's for another panel, and what isn't printed, hides nothing.
            if layer.channel.isSpecial || layer.channel == .previewOnly { continue }
            guard isBackground(layer) else { break }
            index = place + 1
        }
        return index
    }

    private func isBackground(_ layer: Layer) -> Bool {
        let least: Double
        switch layer.content {
        case .shape, .pattern: least = 0.7
        case .image: least = 0.85
        case let .group(group):
            // A background made of several.
            guard !group.layers.isEmpty, group.layers.allSatisfy({ [.shape, .pattern, .image].contains($0.kind) }) else { return false }
            least = 0.85
        case .text, .barcode, .placeholder, .microtext: return false
        }
        let shared = layer.placement.boundingBox.intersection(design.bounds)
        return !shared.isNull && shared.width * shared.height >= least * design.size.width * design.size.height
    }

    /// A box that something new had better not cover, and how much worse it is to cover than a plain shape.
    private struct Obstacle {
        var box: CGRect
        var weight = 1.0
    }

    /// What's on the side, less its background, and the zones.
    private var taken: [Obstacle] {
        let behind = Set(design[side].layers.prefix(behind).map(\.id))
        let layers = shown.filter { layer in
            // Lines round the card leave its middle free.
            !behind.contains(layer.id) && layer.pattern?.kind != .frame && layer.microtext.map { $0.path == .lines } ?? true
        }
        let zones = design[side].zones.compactMap { ZoneGeometry.rect(for: $0, in: design, side: side) }.map { Obstacle(box: $0, weight: 4) }
        return (zones + layers.prefix(300).compactMap(obstacle)).filter { $0.box.width.isFinite && $0.box.height.isFinite && $0.box.intersects(design.bounds) }
    }

    private func obstacle(_ layer: Layer) -> Obstacle? {
        let placement = layer.placement
        switch layer.content {
        case .shape, .pattern, .image: return Obstacle(box: placement.boundingBox)
        case .barcode, .placeholder, .microtext, .group: return Obstacle(box: placement.boundingBox, weight: 4)
        case let .text(text):
            guard [placement.x, placement.y, placement.width, placement.height, placement.rotation].allSatisfy(\.isFinite) else { return nil }
            // Its lines, and not all of its frame, which can be mostly empty.
            let lines = CardRenderer.textLayout(of: text, width: placement.width, height: placement.height).bounds
            guard !lines.isNull, !lines.isEmpty else { return nil }
            var box = lines
            if !FieldTokens.tokens(in: text.string).isEmpty {
                // Somebody's name is half as long again.
                let frame = CGRect(x: 0, y: lines.minY, width: placement.width, height: lines.height), more = lines.width * 0.5
                box = CGRect(x: lines.minX - more, y: lines.minY, width: lines.width + more * 2, height: lines.height).intersection(frame).union(lines)
            }
            return Obstacle(box: box.applying(placement.transform), weight: 4)
        }
    }

    private var isBare: Bool { taken.isEmpty }

    // MARK: Finding room

    /// Where something of a size fits inside the safe area without covering anything, as near the lower right corner as it can be, made smaller if it has to be
    /// (to no less than a part of the size). With no such place, it goes where it covers the least.
    private func spot(_ size: CGSize, smallest: Double) -> (frame: CGRect, scale: Double) {
        let whole = writable.area, inset = min(design.margins.safe + 1, shortEdge * 0.12), area = whole.insetBy(dx: inset, dy: inset), taken = taken
        guard area.width > 0, area.height > 0, size.width > 0, size.height > 0 else { return (Self.centered(size, in: whole), 1) }
        let fitting = min(area.width / size.width, area.height / size.height, 1)
        // Room between it and what's there.
        let gap = shortEdge * 0.02
        func covered(_ frame: CGRect) -> Double {
            taken.reduce(0) { total, obstacle in
                let shared = obstacle.box.insetBy(dx: -gap, dy: -gap).intersection(frame)
                return shared.isNull ? total : total + shared.width * shared.height * obstacle.weight
            }
        }
        var least: (frame: CGRect, scale: Double, covered: Double)?
        for step in 0...4 {
            let scale = fitting * (1 - (1 - smallest) * Double(step) / 4), own = CGSize(width: size.width * scale, height: size.height * scale)
            let across = max(area.width - own.width, 0), down = max(area.height - own.height, 0), steps = 40
            var best: (frame: CGRect, away: Double)?
            for row in 0...steps {
                for column in 0...steps {
                    let left = across * Double(column) / Double(steps), up = down * Double(row) / Double(steps)
                    let frame = CGRect(x: area.maxX - own.width - left, y: area.maxY - own.height - up, width: own.width, height: own.height)
                    let cover = covered(frame), away = left + up
                    if cover == 0 {
                        if best.map({ away < $0.away }) ?? true { best = (frame, away) }
                    } else if best == nil, least.map({ cover / (own.width * own.height) < $0.covered - 0.001 }) ?? true {
                        least = (frame, scale, cover / (own.width * own.height))
                    }
                }
            }
            if let best { return (best.frame, scale) }
        }
        return least.map { ($0.frame, $0.scale) } ?? (Self.centered(size, in: area), 1)
    }

    /// A band all the way across an area, clear of what's there if there's room: the highest that is, as low as it can be. The heights are parts of the card's
    /// short edge.
    private func band(across area: CGRect, heights: [Double]) -> CGRect {
        let taken = taken, whole = writable.area, inset = min(design.margins.safe, shortEdge * 0.1)
        var least: (frame: CGRect, covered: Double)?
        for part in heights {
            let height = shortEdge * part, room = max(whole.height - inset * 2 - height, 0), steps = 60
            for step in 0...steps {
                let frame = CGRect(x: area.minX, y: whole.maxY - inset - height - room * Double(step) / Double(steps), width: area.width, height: height)
                let covered = taken.reduce(0.0) { total, obstacle in
                    let shared = obstacle.box.intersection(frame)
                    return shared.isNull ? total : total + shared.width * shared.height * obstacle.weight
                } / (frame.width * frame.height)
                if covered == 0 { return frame }
                if least.map({ covered < $0.covered - 0.001 }) ?? true { least = (frame, covered) }
            }
        }
        return least?.frame ?? CGRect(x: area.minX, y: whole.midY, width: area.width, height: shortEdge * 0.15)
    }

    private static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Colors

    /// A pattern's own variation, from its layer's identity: no two badges have the same rosette.
    private static func seed(_ id: UUID) -> Int { Int(id.uuid.0) << 8 + Int(id.uuid.1) + 1 }

    /// How light the card is in a place, from 0 to 1, with the first so many of its layers on it.
    private func lightness(of frame: CGRect, below index: Int) -> Double { lightness(of: [frame], below: index)[0] }

    private func lightness(of frames: [CGRect], below index: Int) -> [Double] {
        var under = design
        under[side].layers = Array(design[side].layers.prefix(index))
        let bounds = design.bounds, dpi = 64 / (max(bounds.width, bounds.height) / Units.millimetersPerInch)
        let options = RenderOptions(clipsToCard: false, includesPreviewOnly: false, screenSizedPictures: true)
        guard let image = CardRenderer.image(of: side, in: under, assets: assets, dpi: dpi, options: options),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo)
        else { return frames.map { _ in 1 } }
        let across = Double(image.width) / bounds.width, down = Double(image.height) / bounds.height
        return frames.map { frame in
            let part = CGRect(x: frame.minX * across, y: frame.minY * down, width: frame.width * across, height: frame.height * down).integral
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let shown = part.isNull || part.isEmpty ? image : image.cropping(to: part) ?? image
            // On a white card, all of it in one pixel.
            context.interpolationQuality = .medium
            context.setFillColor(RenderPaint.color(.white))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.draw(shown, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let pixel = context.data?.load(as: UInt32.self) else { return 1 }
            func value(_ shift: UInt32) -> Double { Double(pixel >> shift & 0xFF) / 255 }
            return 1 - RenderInk.darkness(RGBAColor(red: value(16), green: value(8), blue: value(0)))
        }
    }

    /// The badge's own color: the strongest of its larger shapes'. Nil for a badge in black and white.
    private var accent: RGBAColor? {
        var best: (color: RGBAColor, weight: Double)?
        for kind in [side] + design.sides.filter({ $0 != side }) {
            var painted = [(design[kind].background, 1.0)]
            for layer in design[kind].allLayers.prefix(300) where !layer.isHidden {
                guard let shape = layer.shape else { continue }
                let box = layer.placement.boundingBox.intersection(design.bounds)
                if !box.isNull { painted.append((shape.fill, box.width * box.height / (design.size.width * design.size.height))) }
            }
            for (fill, area) in painted {
                let colors: [RGBAColor] = if case let .solid(color) = fill { [color] } else { fill.gradient?.stops.map(\.color) ?? [] }
                for color in colors where color.alpha > 0.5 {
                    let strength = max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue), weight = strength * area.squareRoot()
                    if strength > 0.2, best.map({ weight > $0.weight }) ?? true { best = (color.withAlpha(1), weight) }
                }
            }
            // The side it's for, if that has any.
            if let best { return best.color }
        }
        return best?.color
    }

    /// The badge's color made light or dark enough to see and still read words over.
    private func ink(over frame: CGRect, below index: Int, isHeavy: Bool) -> RGBAColor {
        let paper = lightness(of: frame, below: index), usual = PatternContent(kind: .fineLines).ink.representativeColor ?? .black
        let wanted = paper > 0.6 ? paper - (isHeavy ? 0.28 : 0.46) : min(paper + (isHeavy ? 0.2 : 0.34), 0.95)
        return Self.color(accent ?? usual, lightness: wanted)
    }

    /// What a ghost image's darks are: the badge's color, dark.
    private var tint: RGBAColor { accent.map { Self.color($0, lightness: 0.34) } ?? PictureLook.ghost.tint }

    /// A color as light as this, blended into white or black.
    static func color(_ color: RGBAColor, lightness: Double) -> RGBAColor {
        let own = 1 - RenderInk.darkness(color), wanted = min(max(lightness, 0), 1)
        func blended(_ end: Double, _ amount: Double) -> RGBAColor {
            func mix(_ value: Double) -> Double { value + (end - value) * amount }
            return RGBAColor(red: mix(color.red), green: mix(color.green), blue: mix(color.blue))
        }
        if wanted >= own { return blended(1, own < 1 ? (wanted - own) / (1 - own) : 0) }
        return blended(0, own > 0 ? (own - wanted) / own : 0)
    }
}

extension BadgeData {
    /// Words that name each person, from the fields for it: "{Full Name}", or "{First Name} {Last Name}". Nil when the badge has none.
    var nameWords: String? {
        let index = FieldIndex.index(for: fields)
        func token(_ place: Int) -> String? { FieldTokens.isValidName(fields[place].name) ? FieldTokens.token(for: fields[place]) : nil }
        if let whole = index.fullNames.lazy.compactMap(token).first { return whole }
        let parts = [index.firstName, index.lastName].compactMap(\.self).compactMap(token)
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

// MARK: Looks

extension Layer {
    /// How its picture is toned, for an image or a place for one; nil for any other kind. Setting it on another kind does nothing.
    public var look: PictureLook? {
        get { image?.look ?? placeholder?.look }
        set {
            guard let newValue else { return }
            image?.look = newValue
            placeholder?.look = newValue
        }
    }

    /// How much of a new ghost image shows.
    public static let ghostOpacity = 0.6

    /// Tones its picture as a ghost image: faint, in one color, and faded at its edges. One that's see-through already stays as it is.
    public mutating func makeGhost() {
        guard look != nil else { return }
        look = .ghost
        if opacity == 1 { opacity = Self.ghostOpacity }
    }

    /// Shows its picture as it is again: what `makeGhost` did, undone.
    public mutating func removeLook() {
        guard look != nil else { return }
        if look?.isPlain == false, opacity == Self.ghostOpacity { opacity = 1 }
        look = .plain
    }
}
