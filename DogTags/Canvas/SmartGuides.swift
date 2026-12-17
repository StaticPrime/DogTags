import AppKit
import DogTagsKit

/// A line drawn while the selection lines up with something, in card millimeters.
struct SnapLine: Equatable {
    var from: CGPoint
    var to: CGPoint
}

/// What a dragged selection snaps to, gathered once as the drag starts: the card's edges and center lines, the safe
/// area's edges, the guides (when snapping to them is on), and the edges and centers of the other layers (smart
/// guides).
struct SnapTargets {
    /// A place to snap to along one axis, and how far its line reaches along the other.
    struct Target {
        var position: Double
        var lower: Double
        var upper: Double
    }

    /// Vertical lines, by their x.
    private(set) var xs: [Target] = []
    /// Horizontal lines, by their y.
    private(set) var ys: [Target] = []

    /// The targets on `side` of `design`. The layers in `moving` (and what's in them), the groups holding them, and
    /// hidden layers aren't targets.
    init(design: BadgeDesign, side: CardSide, moving: Set<LayerID>, includesGuides: Bool) {
        let size = design.size
        for x in [0, size.width / 2, size.width] { xs.append(Target(position: x, lower: 0, upper: size.height)) }
        for y in [0, size.height / 2, size.height] { ys.append(Target(position: y, lower: 0, upper: size.width)) }
        let safe = design.margins.safe
        if safe > 0, safe * 2 < size.width, safe * 2 < size.height {
            xs.append(Target(position: safe, lower: 0, upper: size.height))
            xs.append(Target(position: size.width - safe, lower: 0, upper: size.height))
            ys.append(Target(position: safe, lower: 0, upper: size.width))
            ys.append(Target(position: size.height - safe, lower: 0, upper: size.width))
        }
        if includesGuides {
            for guide in design.guides {
                switch guide.axis {
                case .vertical: xs.append(Target(position: guide.position, lower: 0, upper: size.height))
                case .horizontal: ys.append(Target(position: guide.position, lower: 0, upper: size.width))
                }
            }
        }
        // A group holding a moving layer changes shape as it moves, so its own edges aren't targets (the rest of
        // what it holds still is).
        var holders = Set<LayerID>()
        for id in moving {
            var current = id
            while let parent = side.parent(of: current) {
                holders.insert(parent.id)
                current = parent.id
            }
        }
        addLayers(side.layers, moving: moving, holders: holders)
    }

    private mutating func addLayers(_ layers: [Layer], moving: Set<LayerID>, holders: Set<LayerID>) {
        for layer in layers where !layer.isHidden && !moving.contains(layer.id) {
            if !holders.contains(layer.id) {
                let box = layer.placement.boundingBox
                xs.append(Target(position: box.minX, lower: box.minY, upper: box.maxY))
                xs.append(Target(position: box.midX, lower: box.minY, upper: box.maxY))
                xs.append(Target(position: box.maxX, lower: box.minY, upper: box.maxY))
                ys.append(Target(position: box.minY, lower: box.minX, upper: box.maxX))
                ys.append(Target(position: box.midY, lower: box.minX, upper: box.maxX))
                ys.append(Target(position: box.maxY, lower: box.minX, upper: box.maxX))
            }
            addLayers(layer.children, moving: moving, holders: holders)
        }
    }

    // MARK: Snapping

    /// The smallest change (within `threshold`) that puts one of `edges` on a target; nil when none is that close.
    private static func nearest(_ edges: SIMD3<Double>, in targets: [Target], within threshold: Double) -> Double? {
        var best: Double?
        for target in targets {
            for index in 0..<3 {
                let delta = target.position - edges[index]
                if abs(delta) <= threshold, abs(delta) < abs(best ?? .infinity) { best = delta }
            }
        }
        return best
    }

    /// Changes the offset a box is being moved by so its nearest edge or center lies on a target, on each axis asked.
    func snapMove(of box: CGRect, dx: inout Double, dy: inout Double, threshold: Double, alongX: Bool, alongY: Bool) {
        let moved = box.offsetBy(dx: dx, dy: dy)
        if alongX, let delta = Self.nearest(SIMD3(moved.minX, moved.midX, moved.maxX), in: xs, within: threshold) { dx += delta }
        if alongY, let delta = Self.nearest(SIMD3(moved.minY, moved.midY, moved.maxY), in: ys, within: threshold) { dy += delta }
    }

    /// The target nearest an x within `threshold`, if any.
    func target(nearX x: Double, within threshold: Double) -> Double? {
        Self.nearest(SIMD3(repeating: x), in: xs, within: threshold).map { x + $0 }
    }

    /// The target nearest a y within `threshold`, if any.
    func target(nearY y: Double, within threshold: Double) -> Double? {
        Self.nearest(SIMD3(repeating: y), in: ys, within: threshold).map { y + $0 }
    }

    // MARK: Lines to draw

    /// Adds a line for every target a box's edges or centers lie on.
    func appendLines(for box: CGRect, to lines: inout [SnapLine]) {
        let xs = SIMD3<Double>(box.minX, box.midX, box.maxX), ys = SIMD3<Double>(box.minY, box.midY, box.maxY)
        for index in 0..<3 {
            appendLine(x: xs[index], across: box, to: &lines)
            appendLine(y: ys[index], across: box, to: &lines)
        }
    }

    /// Adds the vertical line at `x`, if a target is there, reaching across the box and every target there.
    func appendLine(x: Double, across box: CGRect, to lines: inout [SnapLine]) {
        var lower = box.minY, upper = box.maxY, found = false
        for target in xs where abs(target.position - x) < 1e-6 {
            found = true
            lower = min(lower, target.lower)
            upper = max(upper, target.upper)
        }
        if found { lines.append(SnapLine(from: CGPoint(x: x, y: lower), to: CGPoint(x: x, y: upper))) }
    }

    /// Adds the horizontal line at `y`, if a target is there, reaching across the box and every target there.
    func appendLine(y: Double, across box: CGRect, to lines: inout [SnapLine]) {
        var lower = box.minX, upper = box.maxX, found = false
        for target in ys where abs(target.position - y) < 1e-6 {
            found = true
            lower = min(lower, target.lower)
            upper = max(upper, target.upper)
        }
        if found { lines.append(SnapLine(from: CGPoint(x: lower, y: y), to: CGPoint(x: upper, y: y))) }
    }
}
