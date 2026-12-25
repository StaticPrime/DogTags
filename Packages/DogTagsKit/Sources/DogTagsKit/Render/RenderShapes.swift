import CoreGraphics
import Foundation

/// The outlines of shapes, in a layer's own space: millimeters from its frame's top-left corner, y running down.
enum RenderShapes {
    /// How far a star's inner corners sit from its center, as a fraction of its points' reach.
    static let starInnerRadius = 0.45

    /// The outline of `shape` in a frame of `size`. A line runs across the middle of the frame, left to right.
    static func path(for shape: ShapeContent, size: CGSize) -> CGPath {
        let rect = CGRect(origin: .zero, size: size)
        switch shape.kind {
        case .rectangle:
            return CGPath(rect: rect, transform: nil)
        case .roundedRectangle:
            return roundedRect(rect, radius: shape.cornerRadius)
        case .ellipse:
            return CGPath(ellipseIn: rect, transform: nil)
        case .line:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        case .triangle:
            return polygon([CGPoint(x: rect.midX, y: 0), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: 0, y: rect.maxY)])
        case .star:
            let points = min(max(shape.sides, 3), 64)
            let corners = (0..<points * 2).map { index -> CGPoint in
                let angle = -Double.pi / 2 + Double(index) * .pi / Double(points)
                let reach = index.isMultiple(of: 2) ? 1 : starInnerRadius
                return CGPoint(x: cos(angle) * reach, y: sin(angle) * reach)
            }
            return polygon(fitted(corners, to: rect))
        case .polygon:
            let sides = min(max(shape.sides, 3), 64)
            let corners = (0..<sides).map { index -> CGPoint in
                let angle = -Double.pi / 2 + Double(index) * 2 * .pi / Double(sides)
                return CGPoint(x: cos(angle), y: sin(angle))
            }
            return polygon(fitted(corners, to: rect))
        }
    }

    /// A rounded rectangle, its radius kept to what the rectangle has room for.
    static func roundedRect(_ rect: CGRect, radius: Double) -> CGPath {
        let limit = min(rect.width, rect.height) / 2
        let radius = radius.isFinite ? min(max(radius, 0), limit) : 0
        guard radius > 0 else { return CGPath(rect: rect, transform: nil) }
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// The card's outline: its trim rectangle with the stock's rounded corners, grown by `bleed` all round (the
    /// corners' curves grow with it; square corners stay square).
    static func cardOutline(_ trim: CGRect, cornerRadius: Double, bleed: Double) -> CGPath {
        let outer = trim.insetBy(dx: -bleed, dy: -bleed)
        let radius = cornerRadius.isFinite && cornerRadius > 0 ? cornerRadius + bleed : 0
        return roundedRect(outer, radius: radius)
    }

    private static func polygon(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    /// Points scaled and moved so the box around them fills `rect`, as a star or polygon fills its frame.
    private static func fitted(_ points: [CGPoint], to rect: CGRect) -> [CGPoint] {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX > minX, maxY > minY else {
            return points
        }
        let scaleX = rect.width / (maxX - minX), scaleY = rect.height / (maxY - minY)
        return points.map { CGPoint(x: rect.minX + ($0.x - minX) * scaleX, y: rect.minY + ($0.y - minY) * scaleY) }
    }

    // MARK: Drawing

    /// Draws a shape layer's content in its own space: the fill, then the stroke over it. A line is only stroked;
    /// without a stroke it's drawn 1 point wide in its fill. `isScreen` says the context is a window's or a bitmap's.
    static func draw(_ shape: ShapeContent, size: CGSize, light: RenderLight = .room, isScreen: Bool = false, in context: CGContext) {
        let path = path(for: shape, size: size)
        if shape.kind == .line {
            drawLine(shape, path: path, size: size, light: light, isScreen: isScreen, in: context)
            return
        }
        guard size.width > 0, size.height > 0 else { return }
        let frame = CGRect(origin: .zero, size: size)
        RenderPaint.fill(shape.fill, path: path, frame: frame, light: light, isScreen: isScreen, in: context)
        if let stroke = shape.stroke {
            RenderPaint.stroke(stroke, path: path, in: context, join: shape.kind == .ellipse ? .round : .miter)
        }
    }

    private static func drawLine(_ shape: ShapeContent, path: CGPath, size: CGSize, light: RenderLight, isScreen: Bool, in context: CGContext) {
        guard size.width > 0 else { return }
        if let stroke = shape.stroke {
            RenderPaint.stroke(stroke, path: path, in: context)
            return
        }
        switch shape.fill {
        case .none:
            return
        case let .solid(color):
            RenderPaint.stroke(Stroke(color: color, width: 1), path: path, in: context)
        case .linearGradient, .radialGradient, .iridescent:
            context.saveGState()
            context.addPath(path)
            context.setLineWidth(Units.millimeters(fromPoints: 1))
            context.setLineCap(.butt)
            context.replacePathWithStrokedPath()
            let outline = context.boundingBoxOfPath
            context.clip()
            let frame = size.height > 0 ? CGRect(origin: .zero, size: size) : outline
            // Well past the line, which is clipped to already: clipped twice, its soft edges would come out paler.
            let around = outline.insetBy(dx: -1, dy: -1)
            RenderPaint.fill(shape.fill, path: CGPath(rect: around, transform: nil), frame: frame, light: light, isScreen: isScreen, in: context)
            context.restoreGState()
        }
    }

    /// Whether drawing the shape paints just once (a fill or a stroke, not both, and no hologram), so opacity and blending can be set on
    /// the paint itself rather than on a layer around it.
    static func paintsOnce(_ shape: ShapeContent) -> Bool {
        if case .iridescent = shape.fill { return false }
        if shape.kind == .line { return true }
        let strokes = shape.stroke.map { $0.width > 0 && $0.color.alpha > 0 } ?? false
        return !(strokes && RenderPaint.isVisible(shape.fill))
    }

    /// How far the shape's paint can reach past its frame.
    static func reach(of shape: ShapeContent) -> Double {
        if let stroke = shape.stroke { return RenderPaint.strokeReach(width: RenderPaint.millimeters(fromPoints: stroke.width)) }
        return shape.kind == .line ? Units.millimeters(fromPoints: 1) : 0
    }
}
