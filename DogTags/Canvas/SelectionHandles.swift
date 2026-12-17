import AppKit
import DogTagsKit

/// A grab point on the selection: one of the eight resize handles, or the knob above them that turns it.
enum SelectionHandle: Equatable {
    /// `u` and `v` are 0, 1 or 2: the left, middle or right, and the top, middle or bottom of the frame.
    case resize(u: Int, v: Int)
    case rotate
}

/// The handles around the selection: the frame they sit on, and the layers they change.
struct SelectionHandles {
    enum Kind {
        /// One layer, its handles turned with it.
        case layer
        /// One group, by the upright box around what it holds.
        case group
        /// Several layers, by the upright box around them all.
        case several
    }

    var frame: SelectionFrame
    var ids: [LayerID]
    var kind: Kind
}

/// A rectangle on the card turned clockwise about its center, in millimeters: a layer's frame, or the upright box
/// around a group or several layers.
struct SelectionFrame: Equatable {
    /// The rectangle before it's turned.
    var rect: CGRect
    /// Degrees, clockwise.
    var rotation: Double

    init(rect: CGRect, rotation: Double = 0) {
        self.rect = rect
        self.rotation = rotation
    }

    /// A layer's frame, turned as it is (flips don't move it).
    init(_ placement: Placement) {
        self.init(rect: placement.frame, rotation: placement.rotation)
    }

    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// Whether it's turned by a whole number of quarter turns, so its edges run along the card's.
    var isAxisAligned: Bool { abs(remainder(rotation, 90)) < 0.001 }

    /// A point on the frame, turned with it: `u` and `v` from 0 to 2 go across and down.
    func point(u: Int, v: Int) -> CGPoint {
        turned(CGPoint(x: rect.minX + rect.width * CGFloat(u) / 2, y: rect.minY + rect.height * CGFloat(v) / 2))
    }

    /// A point given before the frame is turned, turned about its center.
    func turned(_ point: CGPoint) -> CGPoint {
        guard rotation != 0 else { return point }
        let radians = rotation * .pi / 180, center = center
        let cosine = cos(radians), sine = sin(radians)
        let dx = point.x - center.x, dy = point.y - center.y
        return CGPoint(x: center.x + dx * cosine - dy * sine, y: center.y + dx * sine + dy * cosine)
    }

    /// The smallest upright rectangle around the turned frame.
    var boundingBox: CGRect {
        guard rotation != 0 else { return rect }
        let a = point(u: 0, v: 0), b = point(u: 2, v: 0), c = point(u: 2, v: 2), d = point(u: 0, v: 2)
        let minX = min(a.x, b.x, c.x, d.x), maxX = max(a.x, b.x, c.x, d.x)
        let minY = min(a.y, b.y, c.y, d.y), maxY = max(a.y, b.y, c.y, d.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Whether the turned frame and an upright rectangle overlap, touching edges included.
    func touches(_ other: CGRect) -> Bool {
        let box = boundingBox
        guard box.minX <= other.maxX, box.maxX >= other.minX, box.minY <= other.maxY, box.maxY >= other.minY else { return false }
        guard !isAxisAligned else { return true }
        // Separated along one of the frame's own axes? (The card's axes were checked with the boxes.)
        let radians = rotation * .pi / 180, center = center
        func separated(axisX: Double, axisY: Double, halfLength: Double) -> Bool {
            let middle = center.x * axisX + center.y * axisY
            let a = other.minX * axisX + other.minY * axisY, b = other.maxX * axisX + other.minY * axisY
            let c = other.maxX * axisX + other.maxY * axisY, d = other.minX * axisX + other.maxY * axisY
            return max(a, b, c, d) < middle - halfLength || min(a, b, c, d) > middle + halfLength
        }
        return !separated(axisX: cos(radians), axisY: sin(radians), halfLength: rect.width / 2)
            && !separated(axisX: -sin(radians), axisY: cos(radians), halfLength: rect.height / 2)
    }

    /// The frame (before it's turned) with handle `u`, `v` dragged to `point` on the card: the side opposite the
    /// handle stays where it is (or with `fromCenter`, the center does), measured along the frame's own turned axes.
    /// Sides being dragged don't go below `minimum` millimeters; with `keepsProportions` the frame scales evenly, an
    /// edge handle growing the other side about its middle.
    func resized(u: Int, v: Int, to point: CGPoint, keepsProportions: Bool, fromCenter: Bool, minimum: Double) -> CGRect {
        let width = rect.width, height = rect.height, center = center
        let radians = rotation * .pi / 180, cosine = cos(radians), sine = sin(radians)
        // The pointer from the center, along the frame's own axes.
        let px = point.x - center.x, py = point.y - center.y
        let across = px * cosine + py * sine, down = -px * sine + py * cosine
        let signU: Double = u == 2 ? 1 : -1, signV: Double = v == 2 ? 1 : -1
        var newWidth = width, newHeight = height
        if u != 1 { newWidth = fromCenter ? 2 * across * signU : across * signU + width / 2 }
        if v != 1 { newHeight = fromCenter ? 2 * down * signV : down * signV + height / 2 }
        if keepsProportions, width > 1e-6, height > 1e-6 {
            var factor: Double
            if u != 1, v != 1 {
                factor = max(newWidth / width, newHeight / height)
            } else if u != 1 {
                factor = newWidth / width
            } else {
                factor = newHeight / height
            }
            factor = max(factor, minimum / max(width, height))
            newWidth = width * factor
            newHeight = height * factor
        } else {
            if u != 1 { newWidth = max(newWidth, minimum) }
            if v != 1 { newHeight = max(newHeight, minimum) }
        }
        // The center moves along the frame's axes by half of what the dragged sides grew.
        let shiftX = fromCenter || u == 1 ? 0 : signU * (newWidth - width) / 2
        let shiftY = fromCenter || v == 1 ? 0 : signV * (newHeight - height) / 2
        let x = center.x + shiftX * cosine - shiftY * sine, y = center.y + shiftX * sine + shiftY * cosine
        return CGRect(x: x - newWidth / 2, y: y - newHeight / 2, width: newWidth, height: newHeight)
    }
}

// MARK: Where the handles are on screen

extension CardCanvasView {
    /// The handles' sizes and distances, in screen points.
    enum SelectionMetrics {
        static let handleSize: CGFloat = 8
        static let handleReach: CGFloat = 6
        static let knobSize: CGFloat = 10
        static let knobReach: CGFloat = 8
        /// From the middle of the frame's top edge to the knob.
        static let knobDistance: CGFloat = 22
        static let lockBadgeSize: CGFloat = 16
        /// How near the pointer must come for a layer's edge or center to snap to something.
        static let snapDistance: CGFloat = 5
        /// How far the pointer moves before a press becomes a drag.
        static let dragThreshold: CGFloat = 3
        /// The smallest a side gets by dragging a handle, in millimeters.
        static let minimumSide: Double = 0.5
    }

    /// The handles around the selection as it is: none while nothing selected can be changed. Kept for each
    /// revision of the design, since the pointer asks for them as it moves.
    var currentSelectionHandles: SelectionHandles? {
        let revision = controller.state.revision, editing = editingTextLayerID
        if let cached = interaction.cachedHandles, cached.revision == revision, cached.editing == editing { return cached.handles }
        let handles = makeSelectionHandles()
        interaction.cachedHandles = (revision, editing, handles)
        return handles
    }

    private func makeSelectionHandles() -> SelectionHandles? {
        let ids = changeableSelectionIDs()
        let side = controller.side
        let layers = ids.compactMap(side.layer(id:))
        guard !layers.isEmpty else { return nil }
        if layers.count == 1, let layer = layers.first {
            if layer.id == editingTextLayerID { return nil }
            if layer.kind == .group { return SelectionHandles(frame: SelectionFrame(rect: layer.placement.frame), ids: ids, kind: .group) }
            return SelectionHandles(frame: SelectionFrame(layer.placement), ids: ids, kind: .layer)
        }
        let box = layers.reduce(CGRect.null) { $0.union($1.placement.boundingBox) }
        return SelectionHandles(frame: SelectionFrame(rect: box), ids: ids, kind: .several)
    }

    /// The frame the handles are drawn on: the drag's own while a resize or turn is under way.
    var displayedHandleFrame: SelectionFrame? {
        if let drag = interaction.drag, drag.isMoving { return nil }
        return interaction.liveFrame ?? currentSelectionHandles?.frame
    }

    /// The rotation knob's center in the view: above the middle of the frame's top edge, turned with it.
    func knobLocation(of frame: SelectionFrame, transform: CGAffineTransform) -> CGPoint {
        let top = frame.point(u: 1, v: 0).applying(transform)
        let radians = frame.rotation * .pi / 180, distance = interactionPoints(SelectionMetrics.knobDistance)
        return CGPoint(x: top.x + distance * sin(radians), y: top.y - distance * cos(radians))
    }

    /// Calls `body` with each handle of a frame and its center in the view.
    func forEachHandle(of frame: SelectionFrame, transform: CGAffineTransform, _ body: (SelectionHandle, CGPoint) -> Void) {
        for v in 0...2 {
            for u in 0...2 where u != 1 || v != 1 {
                body(.resize(u: u, v: v), frame.point(u: u, v: v).applying(transform))
            }
        }
        body(.rotate, knobLocation(of: frame, transform: transform))
    }

    /// The handle at a point in the view: the nearest one within reach.
    func selectionHandle(at location: CGPoint) -> SelectionHandle? {
        guard let frame = displayedHandleFrame else { return nil }
        let handleReach = interactionPoints(SelectionMetrics.handleReach), knobReach = interactionPoints(SelectionMetrics.knobReach)
        var best: SelectionHandle?
        var bestDistance = CGFloat.infinity
        forEachHandle(of: frame, transform: cardTransform) { handle, point in
            let distance = hypot(point.x - location.x, point.y - location.y)
            if distance <= (handle == .rotate ? knobReach : handleReach), distance < bestDistance {
                best = handle
                bestDistance = distance
            }
        }
        return best
    }

    // MARK: Cursors

    /// The cursor over a handle: a resize cursor pointing the way the handle pulls on screen, or the turning cursor.
    func handleCursor(for handle: SelectionHandle, of frame: SelectionFrame) -> NSCursor {
        guard case let .resize(u, v) = handle else { return Self.rotationCursor }
        // The handle's direction from the frame's center, turned with it, in eighths of a turn clockwise from the right.
        // (A damaged file can give any angle at all; it's brought within a turn before it's counted in eighths.)
        let turn = frame.rotation.isFinite ? frame.rotation.truncatingRemainder(dividingBy: 360) : 0
        let degrees = atan2(Double(v - 1), Double(u - 1)) * 180 / .pi + turn
        let octant = ((Int((degrees / 45).rounded()) % 8) + 8) % 8
        if #available(macOS 15.0, *) {
            let positions: [NSCursor.FrameResizePosition] = [.right, .bottomRight, .bottom, .bottomLeft, .left, .topLeft, .top, .topRight]
            return NSCursor.frameResize(position: positions[octant], directions: .all)
        }
        return Self.legacyResizeCursor(octant: octant)
    }

    /// The resize cursor for a direction in eighths of a turn clockwise from the right, where macOS 14 has no cursors
    /// for each handle.
    static func legacyResizeCursor(octant: Int) -> NSCursor {
        switch octant {
        case 0, 4: return .resizeLeftRight
        case 2, 6: return .resizeUpDown
        case 1, 5: return fallingDiagonalCursor
        default: return risingDiagonalCursor
        }
    }

    /// Two-headed arrows along the diagonals, drawn like the system's resize cursors: from the top left to the bottom
    /// right, and from the bottom left to the top right.
    static let fallingDiagonalCursor = diagonalResizeCursor(degrees: -45)
    static let risingDiagonalCursor = diagonalResizeCursor(degrees: 45)

    private static func diagonalResizeCursor(degrees: CGFloat) -> NSCursor {
        let points = 20, pixels = points * 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            return .crosshair
        }
        rep.size = NSSize(width: points, height: points)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // A two-headed arrow along x, turned onto the diagonal: black with a white edge.
        let corners: [(CGFloat, CGFloat)] = [(-7.5, 0), (-3.5, 4), (-3.5, 1.5), (3.5, 1.5), (3.5, 4), (7.5, 0), (3.5, -4), (3.5, -1.5),
                                             (-3.5, -1.5), (-3.5, -4)]
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: corners[0].0, y: corners[0].1))
        for corner in corners.dropFirst() { arrow.line(to: NSPoint(x: corner.0, y: corner.1)) }
        arrow.close()
        var transform = AffineTransform(translationByX: CGFloat(points) / 2, byY: CGFloat(points) / 2)
        transform.rotate(byDegrees: degrees)
        arrow.transform(using: transform)
        arrow.lineJoinStyle = .round
        arrow.lineWidth = 2.5
        NSColor.white.setStroke()
        arrow.stroke()
        NSColor.black.setFill()
        arrow.fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return NSCursor(image: image, hotSpot: NSPoint(x: points / 2, y: points / 2))
    }

    /// A curved arrow with a light outline, for the rotation knob.
    static let rotationCursor: NSCursor = {
        let points = 22, pixels = points * 2
        guard let symbol = NSImage(systemSymbolName: "arrow.trianglehead.clockwise", accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            return .crosshair
        }
        rep.size = NSSize(width: points, height: points)
        let shape = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        let white = symbol.withSymbolConfiguration(shape.applying(.init(paletteColors: [.white]))) ?? symbol
        let black = symbol.withSymbolConfiguration(shape.applying(.init(paletteColors: [.black]))) ?? symbol
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let size = black.size
        let origin = NSPoint(x: (CGFloat(points) - size.width) / 2, y: (CGFloat(points) - size.height) / 2)
        for dx in -1...1 {
            for dy in -1...1 where dx != 0 || dy != 0 {
                white.draw(in: NSRect(origin: NSPoint(x: origin.x + CGFloat(dx) * 1.2, y: origin.y + CGFloat(dy) * 1.2), size: size))
            }
        }
        black.draw(in: NSRect(origin: origin, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return NSCursor(image: image, hotSpot: NSPoint(x: points / 2, y: points / 2))
    }()
}
