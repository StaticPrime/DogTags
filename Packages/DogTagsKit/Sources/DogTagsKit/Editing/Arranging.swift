import CoreGraphics
import Foundation

/// Where Arrange ▸ Bring to Front and its neighbors move layers in the stacking order.
public enum StackingChange: String, CaseIterable, Sendable {
    case bringToFront, bringForward, sendBackward, sendToBack

    public var title: String {
        switch self {
        case .bringToFront: "Bring to Front"
        case .bringForward: "Bring Forward"
        case .sendBackward: "Send Backward"
        case .sendToBack: "Send to Back"
        }
    }
}

/// The edge or center Arrange ▸ Align lines layers up on.
public enum LayerAlignment: String, CaseIterable, Sendable {
    case left, center, right, top, middle, bottom
}

/// The direction Arrange ▸ Distribute spaces layers out in.
public enum DistributionAxis: String, CaseIterable, Sendable {
    /// Across, left to right.
    case horizontal
    /// Down, top to bottom.
    case vertical
}

extension Layer {
    /// The upright rectangle the layer covers on the card: around its turned frame, or for a group, around what's in it.
    public var footprint: CGRect {
        if let group, !group.layers.isEmpty { return group.bounds }
        return placement.boundingBox
    }

    /// The layer mirrored across a line on the card: a vertical line `axis` millimeters from the left edge when
    /// `horizontally`, otherwise a horizontal line `axis` millimeters from the top. Its flip turns over and its rotation
    /// reverses. A group mirrors each layer in it across the same line.
    public func mirrored(horizontally: Bool, across axis: Double) -> Layer {
        var layer = self
        if var group = layer.group {
            group.layers = group.layers.map { $0.mirrored(horizontally: horizontally, across: axis) }
            layer.group = group
            layer.refreshGroupBounds()
            return layer
        }
        var center = placement.center
        if horizontally {
            center.x = 2 * axis - center.x
            layer.placement.flipsHorizontally.toggle()
        } else {
            center.y = 2 * axis - center.y
            layer.placement.flipsVertically.toggle()
        }
        layer.placement.center = center
        layer.placement.rotation = Self.normalized(-placement.rotation)
        return layer
    }
}

extension CardSide {
    // MARK: The layers an arrangement acts on

    /// The layers with these ids, back to front, each taken once: a layer inside a group that's also listed goes along
    /// with its group rather than on its own. Ids that aren't on this side are left out.
    public func outermostLayerIDs(_ ids: some Sequence<LayerID>) -> [LayerID] {
        Self.collect(Set(ids), in: layers, skippingLocked: false)
    }

    /// Like `outermostLayerIDs`, less the layers that can't move: locked ones, and those inside a locked group.
    public func movableLayerIDs(_ ids: some Sequence<LayerID>) -> [LayerID] {
        Self.collect(Set(ids), in: layers, skippingLocked: true)
    }

    private static func collect(_ ids: Set<LayerID>, in layers: [Layer], skippingLocked: Bool) -> [LayerID] {
        var found: [LayerID] = []
        for layer in layers where !(skippingLocked && layer.isLocked) {
            if ids.contains(layer.id) {
                found.append(layer.id)
            } else {
                found += collect(ids, in: layer.children, skippingLocked: skippingLocked)
            }
        }
        return found
    }

    // MARK: Stacking order

    /// Moves the layers with these ids in the stacking order, each among the layers beside it: on the side, or in its
    /// group. Layers moved together keep their order among themselves.
    public mutating func restackLayers(_ ids: some Sequence<LayerID>, _ change: StackingChange) {
        Self.restack(&layers, Set(ids), change)
    }

    /// Whether `restackLayers` would change anything: false when the layers are already where it would put them.
    public func canRestackLayers(_ ids: some Sequence<LayerID>, _ change: StackingChange) -> Bool {
        var side = self
        side.restackLayers(ids, change)
        return side != self
    }

    private static func restack(_ layers: inout [Layer], _ ids: Set<LayerID>, _ change: StackingChange) {
        if layers.contains(where: { ids.contains($0.id) }) {
            layers = restacked(layers, change) { ids.contains($0.id) }
        }
        for index in layers.indices {
            guard var group = layers[index].group else { continue }
            restack(&group.layers, ids, change)
            layers[index].group = group
        }
    }

    /// One list of layers with the `picked` ones moved: to the front or back as a block, or one step past the next
    /// layer that isn't picked.
    private static func restacked(_ layers: [Layer], _ change: StackingChange, picked: (Layer) -> Bool) -> [Layer] {
        var result = layers
        switch change {
        case .bringToFront:
            result = layers.filter { !picked($0) } + layers.filter(picked)
        case .sendToBack:
            result = layers.filter(picked) + layers.filter { !picked($0) }
        case .bringForward:
            for position in stride(from: result.count - 2, through: 0, by: -1)
            where picked(result[position]) && !picked(result[position + 1]) {
                result.swapAt(position, position + 1)
            }
        case .sendBackward:
            for position in result.indices.dropFirst() where picked(result[position]) && !picked(result[position - 1]) {
                result.swapAt(position, position - 1)
            }
        }
        return result
    }

    // MARK: Lining up and spacing out

    /// Lines the layers with these ids up on an edge or a center: two or more on the box around them all, a single
    /// layer on the card (`card`, the card's bounds). Locked layers stay where they are, though they count toward the
    /// box, so the others can be lined up against them.
    public mutating func alignLayers(_ ids: some Sequence<LayerID>, _ alignment: LayerAlignment, card: CGRect) {
        let outermost = outermostLayerIDs(ids)
        let boxes = outermost.compactMap { layer(id: $0)?.footprint }
        guard let first = boxes.first else { return }
        let target = boxes.count == 1 ? card : boxes.dropFirst().reduce(first) { $0.union($1) }
        for id in movableLayerIDs(outermost) {
            guard let box = layer(id: id)?.footprint else { continue }
            var dx = 0.0, dy = 0.0
            switch alignment {
            case .left: dx = target.minX - box.minX
            case .center: dx = target.midX - box.midX
            case .right: dx = target.maxX - box.maxX
            case .top: dy = target.minY - box.minY
            case .middle: dy = target.midY - box.midY
            case .bottom: dy = target.maxY - box.maxY
            }
            guard abs(dx) > 1e-9 || abs(dy) > 1e-9 else { continue }
            updateLayer(id: id) { $0 = $0.translated(dx: dx, dy: dy) }
        }
    }

    /// Whether `distributeLayers` has enough to space out: three or more layers that can move.
    public func canDistributeLayers(_ ids: some Sequence<LayerID>) -> Bool {
        movableLayerIDs(ids).count >= 3
    }

    /// Spaces three or more layers out with equal gaps between them. The first and last (by their centers) stay put and
    /// the others move in between. Locked layers are left out.
    public mutating func distributeLayers(_ ids: some Sequence<LayerID>, _ axis: DistributionAxis) {
        let across = axis == .horizontal
        func start(_ box: CGRect) -> Double { across ? box.minX : box.minY }
        func length(_ box: CGRect) -> Double { across ? box.width : box.height }
        let items = movableLayerIDs(ids).compactMap { id in layer(id: id).map { (id: id, box: $0.footprint) } }
        guard items.count >= 3 else { return }
        let sorted = items.enumerated().sorted { a, b in
            let first = across ? a.element.box.midX : a.element.box.midY
            let second = across ? b.element.box.midX : b.element.box.midY
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)
        let head = sorted[0].box, tail = sorted[sorted.count - 1].box
        let total = sorted.reduce(0) { $0 + length($1.box) }
        let gap = (start(tail) + length(tail) - start(head) - total) / Double(sorted.count - 1)
        var position = start(head)
        for item in sorted {
            let delta = position - start(item.box)
            if abs(delta) > 1e-9 {
                updateLayer(id: item.id) { $0 = $0.translated(dx: across ? delta : 0, dy: across ? 0 : delta) }
            }
            position += length(item.box) + gap
        }
    }

    // MARK: Flipping and turning

    /// Mirrors each of the layers with these ids in place, across its own center: left to right (`horizontally`) or top
    /// to bottom. A group mirrors as a whole. Locked layers stay as they are.
    public mutating func flipLayers(_ ids: some Sequence<LayerID>, horizontally: Bool) {
        for id in movableLayerIDs(ids) {
            updateLayer(id: id) { layer in
                let center = Self.pivot(of: layer)
                layer = layer.mirrored(horizontally: horizontally, across: horizontally ? center.x : center.y)
            }
        }
    }

    /// Turns each of the layers with these ids about its own center by `degrees`, clockwise (negative turns it the other
    /// way). A group turns as a whole. Locked layers stay as they are.
    public mutating func rotateLayers(_ ids: some Sequence<LayerID>, by degrees: Double) {
        for id in movableLayerIDs(ids) {
            updateLayer(id: id) { layer in
                if layer.group == nil {
                    // Turned about its own center, a layer stays exactly where it is.
                    layer.placement.rotation = Layer.normalized(layer.placement.rotation + degrees)
                } else {
                    layer = layer.rotated(by: degrees, about: Self.pivot(of: layer))
                }
            }
        }
    }

    /// What a layer flips and turns about: its frame's center, or the middle of a group's box.
    private static func pivot(of layer: Layer) -> CGPoint {
        guard layer.group != nil else { return layer.placement.center }
        let box = layer.footprint
        return CGPoint(x: box.midX, y: box.midY)
    }

    // MARK: Every layer

    /// Changes every layer on the side: groups, and the layers in them.
    public mutating func updateEveryLayer(_ edit: (inout Layer) -> Void) {
        Self.updateEvery(&layers, edit)
    }

    private static func updateEvery(_ layers: inout [Layer], _ edit: (inout Layer) -> Void) {
        for index in layers.indices {
            edit(&layers[index])
            guard var group = layers[index].group else { continue }
            updateEvery(&group.layers, edit)
            layers[index].group = group
            layers[index].refreshGroupBounds()
        }
    }
}
