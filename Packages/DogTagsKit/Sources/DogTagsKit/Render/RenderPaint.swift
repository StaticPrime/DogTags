import CoreGraphics
import Foundation

/// Painting for the renderer: colors, fills (solid and gradients) and strokes, in a context set up in millimeters with
/// y running down.
enum RenderPaint {
    /// The color space everything on a badge is drawn in.
    static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// What to begin a transparency layer with, or make a layer with, for its colors to be mixed in sRGB. In a PDF Core Graphics mixes them in
    /// an older space otherwise, which has no room for the strongest colors: pure blue comes out paler. Where it doesn't know this, they're
    /// mixed as they would be without.
    static var layerInfo: CFDictionary { ["kCGContextColorSpace": sRGB] as CFDictionary }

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
    /// A hologram's colors run across it too, and move with the light. `isScreen` says the context is a window's or a bitmap's.
    static func fill(_ fill: Fill, path: CGPath, frame: CGRect, light: RenderLight = .room, isScreen: Bool = false, in context: CGContext) {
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
            drawGradient(fill, gradient: gradient, frame: frame, isScreen: isScreen, in: context)
            context.restoreGState()
        case let .iridescent(iridescence):
            context.saveGState()
            context.addPath(path)
            context.clip()
            RenderIridescence.draw(iridescence, frame: frame, light: light, in: context)
            context.restoreGState()
        }
    }

    /// Paints `gradient` over the whole clip, laid out across `frame`. `isScreen` says the context is a window's or a bitmap's.
    static func drawGradient(_ fill: Fill, gradient: Gradient, frame: CGRect, isScreen: Bool = false, in context: CGContext) {
        // A PDF's gradients have no alpha of their own: Core Graphics leaves it out, and a color that fades to nothing would come out black. So
        // in anything that may be one, a see-through gradient is painted opaque through a small picture of its alpha.
        if !isScreen, context.data == nil, gradient.stops.contains(where: { !RenderInk.isOpaque($0.color.alpha) }) {
            context.saveGState()
            defer { context.restoreGState() }
            if clipToAlpha(of: fill, gradient: gradient, frame: frame, in: context) {
                drawStops(fill, gradient: gradient.recolored { RGBAColor(red: $0.red, green: $0.green, blue: $0.blue) }, frame: frame, in: context)
                return
            }
        }
        drawStops(fill, gradient: gradient, frame: frame, in: context)
    }

    /// Has `paint` paint with `fill` in parts that may overlap, with no more of a see-through gradient where they do.
    static func throughAlpha(of fill: Fill, frame: CGRect, isScreen: Bool, in context: CGContext, _ paint: (Fill) -> Void) {
        guard let gradient = fill.gradient, gradient.stops.contains(where: { !RenderInk.isOpaque($0.color.alpha) }) else { return paint(fill) }
        context.saveGState()
        defer { context.restoreGState() }
        guard clipToAlpha(of: fill, gradient: gradient, frame: frame, in: context) else { return paint(fill) }
        context.beginTransparencyLayer(in: frame, auxiliaryInfo: layerInfo)
        let opaque = gradient.recolored { RGBAColor(red: $0.red, green: $0.green, blue: $0.blue) }
        if case .radialGradient = fill { paint(.radialGradient(opaque)) } else { paint(.linearGradient(opaque)) }
        context.endTransparencyLayer()
    }

    /// What a picture of a gradient's alpha is made from.
    private struct AlphaMask: Hashable {
        var isRadial: Bool
        /// Each stop's place and alpha, in the gradient's order.
        var stops: [[Double]]
        var angle: Double
        var center: [Double]
        var frame: CGRect
        var area: CGRect
        var width: Int
        var height: Int
    }

    /// The pictures of alpha drawn lately. The pages of a PDF that are drawn through the same picture share one copy of it.
    private static let alphaMasks = RecentCache<AlphaMask, CGImage>(costLimit: 32 * 1024 * 1024, countLimit: 128)

    static func forgetAlphaMasks() { alphaMasks.removeAll() }

    /// Clips to how solid `gradient` is from place to place.
    ///
    /// - Returns: Whether it could.
    private static func clipToAlpha(of fill: Fill, gradient: Gradient, frame: CGRect, in context: CGContext) -> Bool {
        let clip = context.boundingBoxOfClipPath, isRadial = if case .radialGradient = fill { true } else { false }
        guard !clip.isInfinite, clip.width > 0, clip.height > 0 else { return false }
        // A linear gradient only changes along its direction, so its picture is a thin strip laid that way, and can be fine enough for a
        // sharp stop. It reaches past the clip: if they ended together, soft edges would be covered twice and come out paler.
        let turn = CGAffineTransform(rotationAngle: isRadial ? 0 : radians(gradient.angle))
        let area = clip.insetBy(dx: -0.5 - clip.width / 32, dy: -0.5 - clip.height / 32).applying(turn.inverted())
        let isEven = Set(gradient.stops.map(\.color.alpha)).count == 1, across = isRadial ? (hasSharpAlpha(gradient) ? 2048 : 256) : 4096
        let key = AlphaMask(isRadial: isRadial, stops: gradient.stops.map { [$0.location, $0.color.alpha] }, angle: gradient.angle,
                            center: [gradient.centerX, gradient.centerY], frame: frame, area: area, width: isEven ? 1 : across, height: isEven || !isRadial ? 1 : across)
        guard let image = alphaMasks[key] ?? alphaMask(key, of: fill, gradient: gradient, turn: turn) else { return false }
        context.concatenate(turn)
        context.clip(to: area, mask: image)
        context.concatenate(turn.inverted())
        return true
    }

    private static func alphaMask(_ key: AlphaMask, of fill: Fill, gradient: Gradient, turn: CGAffineTransform) -> CGImage? {
        guard let mask = CGContext(data: nil, width: key.width, height: key.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        mask.scaleBy(x: CGFloat(key.width) / key.area.width, y: CGFloat(key.height) / key.area.height)
        mask.translateBy(x: -key.area.minX, y: -key.area.minY)
        mask.concatenate(turn.inverted())
        drawStops(fill, gradient: gradient.recolored { RGBAColor(white: 1, alpha: $0.alpha) }, frame: key.frame, in: mask)
        guard let image = mask.makeImage() else { return nil }
        alphaMasks.keep(image, for: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Whether the gradient's alpha changes within a small part of its length.
    private static func hasSharpAlpha(_ gradient: Gradient) -> Bool {
        let stops = gradient.stops.sorted { $0.location < $1.location }
        return zip(stops, stops.dropFirst()).contains { $1.location - $0.location < 0.1 && $0.color.alpha != $1.color.alpha }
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
        let radians = radians(angle)
        let dx = cos(radians), dy = sin(radians)
        let half = (abs(dx) * frame.width + abs(dy) * frame.height) / 2
        return (CGPoint(x: frame.midX - dx * half, y: frame.midY - dy * half), CGPoint(x: frame.midX + dx * half, y: frame.midY + dy * half))
    }

    private static func radians(_ angle: Double) -> Double { (angle.isFinite ? angle : 90) * .pi / 180 }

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
