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
    /// a rosette goes where there's room. One that a panel of color would hide most of goes over the panel.
    public func pattern(_ kind: PatternKind) -> Addition {
        let id = UUID(), frame: CGRect
        var pattern = PatternContent(kind: kind, seed: Self.seed(id))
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
        let parts = kind == .frame ? Self.border(of: frame, width: Self.braid(in: frame)) : [frame], index = place(for: parts)
        // Words are solid letters, and a braid is close to solid: under words to be read they're fainter.
        let weight: InkWeight = kind == .words ? .faint : ![.fineLines, .rays, .copyMark].contains(kind) && isUnderWords(parts) ? .light : .usual
        pattern.ink = .solid(ink(over: parts, below: index, weight))
        return Addition(layer: Layer(id: id, name: kind.title, content: .pattern(pattern), placement: Placement(frame: frame)), index: index)
    }

    // MARK: Microtext

    /// Microtext: each person's name, when the badge has a field for it. It runs around the card, inside its safe area. When that would cross something to be read,
    /// a zone or a stretch where its color can't be seen, it runs around the photo instead, or else in a line across the card where there's room for one.
    public func microtext() -> Addition {
        let radius = max(design.stock.cornerRadius - design.margins.safe, 1.5), count = design[side].layers.count
        var microtext = MicrotextContent(string: design.data.nameWords ?? Self.plainWords, cornerRadius: radius)
        let route = route(for: microtext)
        microtext.path = route.path
        microtext.cornerRadius = route.cornerRadius ?? radius
        // On the black panel, card printers print letters sharp. White ones can only be left out of what's round them.
        if route.isDark { microtext.color = .white }
        return Addition(layer: Layer(name: "Microtext", content: .microtext(microtext), placement: Placement(frame: route.frame), channel: route.isDark ? .color : .resinBlack),
                        index: count)
    }

    static let plainWords = "AUTHENTIC BADGE"

    // MARK: Holograms

    /// A small rounded shape with a hologram's look.
    public func hologram() -> Addition {
        let id = UUID(), edge = shortEdge * 0.28
        let frame = spot(CGSize(width: edge, height: edge), smallest: 0.6).frame
        let shape = ShapeContent(kind: .roundedRectangle, fill: .iridescent(Iridescence(palette: .pastel, texture: .facets, seed: Self.seed(id))),
                                 cornerRadius: (frame.height * 0.16 * 10).rounded() / 10)
        return Addition(layer: Layer(id: id, name: "Hologram Look", content: .shape(shape), placement: Placement(frame: frame)), index: design[side].layers.count)
    }

    // MARK: Ghost images

    /// The picture a ghost image is made of: the badge's photo placeholder (one that's selected, or else the first on this side, or on the other), or with none,
    /// a picture that's selected. A photo that's hidden is used only when no other isn't, and one with a look of its own, such as gray, when none is plain.
    ///
    /// It's hidden if a group around it is, and has the rule of the nearest one that has any, when it has none itself.
    public func ghostSource(selected: [LayerID]) -> Layer? {
        let here = pictures(on: side), photos = (here + design.sides.filter { $0 != side }.flatMap(pictures(on:))).filter(Self.isPhoto)
        let chosen = selected.compactMap { id in here.first { $0.id == id } }, shown = photos.filter { !$0.isHidden }
        return chosen.first(where: Self.isPhoto) ?? shown.first { $0.look?.isPlain == true } ?? shown.first ?? photos.first ?? chosen.first { $0.kind == .image }
    }

    /// The pictures and the places for them on a side, those in groups too, back to front.
    private func pictures(on side: SideKind) -> [Layer] {
        func look(through layers: [Layer], isHidden: Bool, rule: VisibilityRule?) -> [Layer] {
            layers.flatMap { layer -> [Layer] in
                var layer = layer
                layer.isHidden = layer.isHidden || isHidden
                layer.rule = layer.rule ?? rule
                return layer.look == nil ? look(through: layer.children, isHidden: layer.isHidden, rule: layer.rule) : [layer]
            }
        }
        return look(through: design[side].layers, isHidden: false, rule: nil)
    }

    /// Whether a layer is the place for each person's photo, and not a ghost image of it.
    private static func isPhoto(_ layer: Layer) -> Bool {
        guard let placeholder = layer.placeholder, placeholder.kind == .photo else { return false }
        return placeholder.look.tone != .tinted || (placeholder.look.edgeFade == 0 && layer.opacity == 1)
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

    /// Where a pattern in these parts of the card goes among the side's layers: over the background, and over panels that would hide most of it. Never over anything
    /// to be read there.
    private func place(for parts: [CGRect]) -> Int {
        let layers = design[side].layers, first = behind
        var last = first
        while last < layers.count, !obstacles(of: layers[last]).contains(where: { one in one.isSeen && parts.contains { one.box.intersects($0) } }) { last += 1 }
        guard last > first else { return first }
        let bare = Tones(design, side, assets: assets), most = seen(parts, at: last, on: bare)
        guard most > 0 else { return first }
        // The further up it goes, the more of it shows: the lowest place where enough does.
        let enough = min(0.35, most * 0.9)
        var low = first, high = last
        while low < high {
            let middle = (low + high) / 2
            if seen(parts, at: middle, on: bare) >= enough { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// How much of something in these parts of the card shows, from 0 to 1, when it's put in a place among the side's layers.
    private func seen(_ parts: [CGRect], at index: Int, on bare: Tones?) -> Double {
        guard let bare else { return 0 }
        var marked = design
        let mark = RGBAColor(red: 1, green: 0, blue: 1)
        marked[side].layers.insert(contentsOf: parts.map { Layer(name: "", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(mark))), placement: Placement(frame: $0)) }, at: index)
        guard let tones = Tones(marked, side, assets: assets) else { return 0 }
        var shown = 0.0, count = 0.0
        for part in parts {
            tones.forEach(in: part.intersection(design.bounds)) { place in
                let most = bare.distance(at: place, from: mark)
                guard most > 0.05 else { return }
                shown += min(tones.distance(at: place, from: bare) / most, 1)
                count += 1
            }
        }
        return count > 0 ? shown / count : 0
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
        /// A panel of color, which something can be on as long as it isn't over its edge.
        var isPanel = false
        var isPattern = false

        /// Something to be read, or seen whole: words, a barcode, a picture, a zone.
        static let seen = 4.0
        /// Where a longer name would reach. Going half over a panel's edge is worse.
        static let room = 0.7

        /// Whether a line of small letters across it would spoil it.
        var isSeen: Bool { weight != 1 }

        /// How much of a frame it's a pity to put there.
        func shared(with frame: CGRect, gap: Double = 0) -> Double {
            if isPanel, box.contains(frame) { return 0 }
            let shared = box.insetBy(dx: -gap, dy: -gap).intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height * weight
        }
    }

    /// What's on the side, less its background, and the zones.
    private var taken: [Obstacle] {
        let behind = Set(design[side].layers.prefix(behind).map(\.id))
        let zones = design[side].zones.compactMap { ZoneGeometry.rect(for: $0, in: design, side: side) }.map { Obstacle(box: $0, weight: Obstacle.seen) }
        return (zones + shown.lazy.filter { !behind.contains($0.id) }.prefix(300).flatMap(obstacles)).filter(isOnCard)
    }

    private func isOnCard(_ obstacle: Obstacle) -> Bool { obstacle.box.width.isFinite && obstacle.box.height.isFinite && obstacle.box.intersects(design.bounds) }

    private func obstacles(of layer: Layer) -> [Obstacle] {
        let placement = layer.placement, box = placement.boundingBox
        guard !layer.isHidden, layer.opacity > 0 else { return [] }
        // Lines round the card, or round a photo, leave the middle free.
        func around(_ marks: [CGRect], weight: Double, isPattern: Bool = false) -> [Obstacle] {
            guard [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite) else { return [] }
            return marks.map { Obstacle(box: $0.applying(placement.transform), weight: weight, isPattern: isPattern) }
        }
        let own = CGRect(origin: .zero, size: placement.frame.size)
        switch layer.content {
        case .shape:
            let shared = box.intersection(design.bounds)
            return [Obstacle(box: box, isPanel: !shared.isNull && shared.width * shared.height >= 0.45 * design.size.width * design.size.height)]
        case let .pattern(pattern): return pattern.kind == .frame ? around(Self.border(of: own, width: Self.braid(in: own)), weight: 1, isPattern: true) : [Obstacle(box: box, isPattern: true)]
        case .barcode, .placeholder, .image: return [Obstacle(box: box, weight: Obstacle.seen)]
        case let .microtext(microtext):
            switch microtext.path {
            case .lines, .wave: return [Obstacle(box: box, weight: Obstacle.seen)]
            case .frame: return around(Self.border(of: own, width: Self.line(of: microtext)), weight: Obstacle.seen)
            case .oval: return around(Self.marks(around: own, isOval: true, width: Self.line(of: microtext)), weight: Obstacle.seen)
            }
        case let .group(group): return group.layers.prefix(300).flatMap(obstacles)
        case let .text(text):
            guard [placement.x, placement.y, placement.width, placement.height, placement.rotation].allSatisfy(\.isFinite) else { return [] }
            // Its lines, and not all of its frame, which can be mostly empty.
            let lines = CardRenderer.textLayout(of: text, width: placement.width, height: placement.height).bounds
            guard !lines.isNull, !lines.isEmpty else { return [] }
            guard !FieldTokens.tokens(in: text.string).isEmpty else { return [Obstacle(box: lines.applying(placement.transform), weight: Obstacle.seen)] }
            // Somebody's name is half as long again, and somebody else's is as long as there's room for.
            let frame = CGRect(x: 0, y: lines.minY, width: placement.width, height: lines.height), more = lines.width * 0.5
            let box = CGRect(x: lines.minX - more, y: lines.minY, width: lines.width + more * 2, height: lines.height).intersection(frame).union(lines)
            return [Obstacle(box: box.applying(placement.transform), weight: Obstacle.seen), Obstacle(box: frame.applying(placement.transform), weight: Obstacle.room)]
        }
    }

    /// How wide the braid is that a pattern draws around the inside of a frame.
    private static func braid(in frame: CGRect) -> Double { min(min(frame.width, frame.height) * 0.124, 14) }

    /// The four sides of a frame, so wide, inside it.
    private static func border(of frame: CGRect, width: Double) -> [CGRect] {
        let width = min(max(width, 0), frame.width / 2, frame.height / 2)
        return [CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: width), CGRect(x: frame.minX, y: frame.maxY - width, width: frame.width, height: width),
                CGRect(x: frame.minX, y: frame.minY + width, width: width, height: frame.height - width * 2),
                CGRect(x: frame.maxX - width, y: frame.minY + width, width: width, height: frame.height - width * 2)]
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
        func covered(_ frame: CGRect) -> Double { taken.reduce(0) { $0 + $1.shared(with: frame, gap: gap) } }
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
                let covered = taken.reduce(0) { $0 + $1.shared(with: frame) } / (frame.width * frame.height)
                if covered == 0 { return frame }
                if least.map({ covered < $0.covered - 0.001 }) ?? true { least = (frame, covered) }
            }
        }
        return least?.frame ?? CGRect(x: area.minX, y: whole.midY, width: area.width, height: shortEdge * 0.15)
    }

    private static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Routes for microtext

    /// A way for microtext to run, and how it does there.
    private struct Route {
        var path: MicrotextPath
        var frame: CGRect
        var cornerRadius: Double?
        /// What its letters are on.
        var marks: [CGRect]
        /// The box of the picture it runs around, whose corners an oval goes through.
        var inside: CGRect?
        /// Whether black letters can't be seen on more of it than white ones.
        var isDark = false
        /// How much of it is over something else, and how much can't be seen, in parts of its length.
        var crossed = 0.0
        var unseen = 0.0
    }

    /// How much room a line of microtext takes, up and down.
    private static func line(of microtext: MicrotextContent) -> Double { max(Units.millimeters(fromPoints: microtext.font.size) * 1.25, 1) }

    private func route(for microtext: MicrotextContent) -> Route {
        let taken = taken, tones = Tones(design, side, assets: assets), line = Self.line(of: microtext)
        let area = writable.area, safe = area.insetBy(dx: min(design.margins.safe, area.width * 0.3), dy: min(design.margins.safe, area.height * 0.3))
        func judged(_ route: Route, keepsOffPatterns: Bool = false) -> Route {
            var route = route, dark = 0.0, light = 0.0, crossed = 0
            for mark in route.marks {
                // A line of its own also keeps off the edges of shapes, and off patterns if it can.
                if taken.contains(where: {
                    $0.box.intersects(mark) && ($0.isSeen ? $0.box != route.inside : route.path == .lines && (!$0.box.contains(mark) || keepsOffPatterns && $0.isPattern))
                }) { crossed += 1 }
                let parts = tones?.parts(of: mark, darkerThan: 0.45, lighterThan: 0.55) ?? (dark: 0, light: 1)
                dark += parts.dark
                light += parts.light
            }
            route.isDark = dark > light
            let count = Double(max(route.marks.count, 1))
            (route.crossed, route.unseen) = (Double(crossed) / count, min(dark, light) / count)
            return route
        }
        func isGood(_ route: Route) -> Bool {
            guard route.crossed == 0, route.unseen <= 0.05 else { return false }
            var own = microtext
            own.path = route.path
            let fit = CardRenderer.microtextFit(of: own, width: route.frame.width, height: route.frame.height)
            return fit.letters > 0 && !fit.isCut
        }
        var best = judged(Route(path: .frame, frame: safe, marks: Self.marks(around: safe, isOval: false, width: line)))
        if isGood(best) { return best }
        func isChosen(_ route: Route, keepsOffPatterns: Bool = false) -> Bool {
            let route = judged(route, keepsOffPatterns: keepsOffPatterns)
            if isGood(route) { best = route; return true }
            if route.crossed + route.unseen < best.crossed + best.unseen - 0.01 { best = route }
            return false
        }
        // Around the card under a slot in its top edge.
        for zone in design[side].zones where zone.kind == .slotPunch {
            guard let slot = ZoneGeometry.rect(for: zone, in: design, side: side), slot.maxY + 0.6 > safe.minY, slot.maxY < safe.midY else { continue }
            let under = CGRect(x: safe.minX, y: slot.maxY + 0.6, width: safe.width, height: safe.maxY - slot.maxY - 0.6)
            if isChosen(Route(path: .frame, frame: under, marks: Self.marks(around: under, isOval: false, width: line))) { return best }
        }
        // Around the photo.
        let photos = design[side].allLayers.lazy.filter { !$0.isHidden && Self.isPhoto($0) && $0.placement.rotation == 0 }
        for photo in photos.prefix(4) {
            let gap = line + 0.6, frame = photo.placement.frame.insetBy(dx: -gap, dy: -gap), isOval = photo.placeholder?.mask == .ellipse
            guard area.insetBy(dx: 1, dy: 1).contains(frame) else { continue }
            let radius = photo.placeholder?.mask == .roundedRectangle ? (photo.placeholder?.maskCornerRadius ?? 0) + gap : 1.5
            if isChosen(Route(path: isOval ? .oval : .frame, frame: frame, cornerRadius: radius, marks: Self.marks(around: frame, isOval: isOval, width: line),
                              inside: photo.placement.boundingBox)) { return best }
        }
        // In a line across, as low as it can go and as long as it can be.
        let room = max(safe.height - line, 0), rows = 160
        for (part, places, keepsOffPatterns) in [(1.0, [0.0], true), (1, [0], false), (0.6, [0, 1, 0.5], true), (0.4, [0, 1, 0.5], true), (0.4, [0, 1, 0.5], false)] {
            let width = safe.width * part
            for row in 0...rows {
                for place in places {
                    let frame = CGRect(x: safe.minX + (safe.width - width) * place, y: safe.maxY - line - room * Double(row) / Double(rows), width: width, height: line)
                    if isChosen(Route(path: .lines, frame: frame, marks: Self.marks(along: frame.insetBy(dx: 0, dy: -0.35))), keepsOffPatterns: keepsOffPatterns) { return best }
                }
            }
        }
        return best
    }

    /// A line cut into pieces about as long as they're high, and not very many.
    private static func marks(along line: CGRect) -> [CGRect] {
        let isDown = line.height > line.width, length = max(line.width, line.height), across = min(line.width, line.height)
        guard length > 0, across > 0, length.isFinite else { return [] }
        let count = Int(min(max((length / across).rounded(.up), 1), 60)), step = length / Double(count)
        return (0..<count).map { place in
            isDown ? CGRect(x: line.minX, y: line.minY + step * Double(place), width: across, height: step)
                : CGRect(x: line.minX + step * Double(place), y: line.minY, width: step, height: across)
        }
    }

    /// What a line inside the edge of a frame, or of the oval that fills it, is on.
    private static func marks(around frame: CGRect, isOval: Bool, width: Double) -> [CGRect] {
        guard isOval else { return border(of: frame, width: width).flatMap(marks) }
        let across = frame.width / 2 - width / 2, down = frame.height / 2 - width / 2, count = 72
        guard across > 0, down > 0 else { return [frame] }
        return (0..<count).map { place in
            let turn = Double(place) / Double(count) * 2 * Double.pi
            return CGRect(x: frame.midX + cos(turn) * across - width / 2, y: frame.midY + sin(turn) * down - width / 2, width: width, height: width)
        }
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

    /// How much a pattern stands out.
    private enum InkWeight { case usual, light, faint }

    /// The badge's color made light or dark enough to see and still read words over.
    private func ink(over parts: [CGRect], below index: Int, _ weight: InkWeight) -> RGBAColor {
        let areas = parts.map { $0.width * $0.height }, whole = areas.reduce(0, +)
        let paper = whole > 0 ? zip(lightness(of: parts, below: index), areas).reduce(0) { $0 + $1.0 * $1.1 } / whole : 1
        let usual = PatternContent(kind: .fineLines).ink.representativeColor ?? .black
        let darker: Double, lighter: Double
        switch weight {
        case .usual: (darker, lighter) = (0.46, 0.34)
        case .light: (darker, lighter) = (0.3, 0.24)
        case .faint: (darker, lighter) = (0.15, 0.12)
        }
        return Self.color(accent ?? usual, lightness: paper > 0.6 ? paper - darker : min(paper + lighter, 0.95))
    }

    /// Whether there are words to be read over some of these parts of the card.
    private func isUnderWords(_ parts: [CGRect]) -> Bool {
        let whole = parts.reduce(0) { $0 + $1.width * $1.height }
        let words = shown.lazy.filter { $0.text != nil }.prefix(300).flatMap(obstacles).filter(isOnCard)
        return words.contains { word in parts.reduce(0) { $0 + word.shared(with: $1) / word.weight } > whole * 0.005 }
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

    /// Shows its picture as it is again: what `makeGhost` did, undone. One that isn't a ghost keeps its opacity, whatever that is.
    public mutating func removeLook() {
        guard look != nil else { return }
        if look?.tone == PictureLook.ghost.tone, opacity == Self.ghostOpacity { opacity = 1 }
        look = .plain
    }
}
