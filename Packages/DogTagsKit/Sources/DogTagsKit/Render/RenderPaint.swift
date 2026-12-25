import CoreGraphics
import Foundation

/// Painting for the renderer: colors, fills (solid and gradients) and strokes, in a context set up in millimeters with
/// y running down.
enum RenderPaint {
    /// The color space everything on a badge is drawn in.
    static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func color(_ color: RGBAColor) -> CGColor {
        let components = [color.red, color.green, color.blue, color.alpha].map { CGFloat(unitValue($0, or: 1)) }
        return CGColor(colorSpace: sRGB, components: components) ?? CGColor(srgbRed: components[0], green: components[1],
                                                                          blue: components[2], alpha: components[3])
    }

    /// `value` kept to 0…1, with `fallback` for a value that isn't a number.
    static func unitValue(_ value: Double, or fallback: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : fallback
    }

    /// Millimeters for a length in points, 0 for anything that isn't a positive number.
    static func millimeters(fromPoints points: Double) -> Double {
        points.isFinite && points > 0 ? Units.millimeters(fromPoints: points) : 0
    }

    // MARK: Fills

    /// Whether the fill paints anything.
    static func isVisible(_ fill: Fill) -> Bool {
        switch fill {
        case .none: false
        case let .solid(color): color.alpha > 0
        case let .linearGradient(gradient), let .radialGradient(gradient): !gradient.stops.isEmpty
        case .iridescent: true
        }
    }

    /// Fills `path` with `fill`. Gradients run across `frame`: a linear one in its direction from edge to edge, a
    /// radial one from its center out to the frame's farthest corner, stretched to the frame's proportions. Both carry
    /// their end colors on past the frame, into the bleed say.
    /// A hologram's colors run across it too, and move with the light.
    static func fill(_ fill: Fill, path: CGPath, frame: CGRect, light: RenderLight = .room, in context: CGContext) {
        switch fill {
        case .none:
            return
        case let .solid(color):
            context.setFillColor(self.color(color))
            context.addPath(path)
            context.fillPath()
        case let .linearGradient(gradient), let .radialGradient(gradient):
            context.saveGState()
            context.addPath(path)
            context.clip()
            drawGradient(fill, gradient: gradient, frame: frame, in: context)
            context.restoreGState()
        case let .iridescent(iridescence):
            context.saveGState()
            context.addPath(path)
            context.clip()
            RenderIridescence.draw(iridescence, frame: frame, light: light, in: context)
            context.restoreGState()
        }
    }

    /// Paints `gradient` over the whole clip, laid out across `frame`.
    static func drawGradient(_ fill: Fill, gradient: Gradient, frame: CGRect, in context: CGContext) {
        // A PDF's gradients have no alpha of their own: Core Graphics leaves it out, and a color that fades to nothing would come out black. So
        // anywhere but in a bitmap, a see-through one is painted opaque through a small picture of its alpha.
        if context.data == nil, gradient.stops.contains(where: { !RenderInk.isOpaque($0.color.alpha) }) {
            context.saveGState()
            defer { context.restoreGState() }
            if clipToAlpha(of: fill, gradient: gradient, frame: frame, in: context) {
                drawStops(fill, gradient: gradient.recolored { RGBAColor(red: $0.red, green: $0.green, blue: $0.blue) }, frame: frame, in: context)
                return
            }
        }
        drawStops(fill, gradient: gradient, frame: frame, in: context)
    }

    /// Clips to how solid `gradient` is from place to place.
    ///
    /// - Returns: Whether it could.
    private static func clipToAlpha(of fill: Fill, gradient: Gradient, frame: CGRect, in context: CGContext) -> Bool {
        let area = context.boundingBoxOfClipPath, isEven = Set(gradient.stops.map(\.color.alpha)).count == 1, size = isEven ? 1 : 256
        guard !area.isInfinite, area.width > 0, area.height > 0,
              let mask = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        mask.scaleBy(x: CGFloat(size) / area.width, y: CGFloat(size) / area.height)
        mask.translateBy(x: -area.minX, y: -area.minY)
        drawStops(fill, gradient: gradient.recolored { RGBAColor(white: 1, alpha: $0.alpha) }, frame: frame, in: mask)
        guard let image = mask.makeImage() else { return false }
        context.clip(to: area, mask: image)
        return true
    }

    private static func drawStops(_ fill: Fill, gradient: Gradient, frame: CGRect, in context: CGContext) {
        guard let cgGradient = cgGradient(gradient) else {
            // A single stop is a solid color.
            if let only = gradient.stops.first {
                context.setFillColor(color(only.color))
                context.fill(context.boundingBoxOfClipPath)
            }
            return
        }
        let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        if case .radialGradient = fill {
            let width = max(frame.width, 1e-6), height = max(frame.height, 1e-6)
            let centerX = gradient.centerX.isFinite ? gradient.centerX : 0.5
            let centerY = gradient.centerY.isFinite ? gradient.centerY : 0.5
            // In a space where the frame is a unit square, the circle reaching the farthest corner.
            let radius = hypot(max(centerX, 1 - centerX), max(centerY, 1 - centerY))
            context.saveGState()
            context.translateBy(x: frame.minX, y: frame.minY)
            context.scaleBy(x: width, y: height)
            context.drawRadialGradient(cgGradient, startCenter: CGPoint(x: centerX, y: centerY), startRadius: 0,
                                       endCenter: CGPoint(x: centerX, y: centerY), endRadius: max(radius, 1e-6), options: extend)
            context.restoreGState()
        } else {
            let (start, end) = linearEnds(angle: gradient.angle, frame: frame)
            context.drawLinearGradient(cgGradient, start: start, end: end, options: extend)
        }
    }

    /// Where a linear gradient at `angle` degrees (0 left to right, 90 top to bottom, y running down) starts and ends,
    /// so its ends touch the frame's farthest corners.
    static func linearEnds(angle: Double, frame: CGRect) -> (start: CGPoint, end: CGPoint) {
        let radians = (angle.isFinite ? angle : 90) * .pi / 180
        let dx = cos(radians), dy = sin(radians)
        let half = (abs(dx) * frame.width + abs(dy) * frame.height) / 2
        return (CGPoint(x: frame.midX - dx * half, y: frame.midY - dy * half), CGPoint(x: frame.midX + dx * half, y: frame.midY + dy * half))
    }

    /// The gradient's stops in order, or nil when there are fewer than two.
    static func cgGradient(_ gradient: Gradient) -> CGGradient? {
        let stops = gradient.stops
            .map { GradientStop(color: $0.color, location: unitValue($0.location, or: 0)) }
            .enumerated()
            .sorted { $0.element.location == $1.element.location ? $0.offset < $1.offset : $0.element.location < $1.element.location }
            .map(\.element)
        guard stops.count >= 2 else { return nil }
        let colors = stops.map { color($0.color) } as CFArray
        var locations = stops.map { CGFloat($0.location) }
        return CGGradient(colorsSpace: sRGB, colors: colors, locations: &locations)
    }

    // MARK: Strokes

    /// Strokes `path` with `stroke`, its width in points. Dashes and dots scale with the width; dots are round.
    static func stroke(_ stroke: Stroke, path: CGPath, in context: CGContext, join: CGLineJoin = .miter) {
        let width = millimeters(fromPoints: stroke.width)
        guard width > 0, stroke.color.alpha > 0 else { return }
        context.saveGState()
        setStrokeStyle(stroke, width: width, in: context, join: join)
        context.setStrokeColor(color(stroke.color))
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    /// The line width, dashes, caps and joins of `stroke` at `width` (in the context's units).
    static func setStrokeStyle(_ stroke: Stroke, width: Double, in context: CGContext, join: CGLineJoin = .miter) {
        context.setLineWidth(width)
        context.setMiterLimit(10)
        // Short dashes on hairlines would vanish; they're spaced for at least a quarter millimeter.
        let unit = max(width, 0.25)
        switch stroke.dash {
        case .solid:
            context.setLineCap(.butt)
            context.setLineJoin(join)
        case .dashed:
            context.setLineCap(.butt)
            context.setLineJoin(join)
            context.setLineDash(phase: 0, lengths: [unit * 3, unit * 2])
        case .dotted:
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: [0, unit * 2])
        }
    }

    /// How far a stroke of `width` can reach past its path, miters on sharp corners included.
    static func strokeReach(width: Double) -> Double {
        width > 0 ? width * 5 : 0
    }
}

private extension Gradient {
    /// The gradient with other colors at the same places.
    func recolored(_ color: (RGBAColor) -> RGBAColor) -> Gradient {
        var gradient = self
        gradient.stops = stops.map { GradientStop(color: color($0.color), location: $0.location) }
        return gradient
    }
}
