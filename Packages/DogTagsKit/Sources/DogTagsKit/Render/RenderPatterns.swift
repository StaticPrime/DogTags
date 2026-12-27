import CoreGraphics
import Foundation

/// Drawing pattern layers, in a layer's own space: millimeters from its frame's top-left corner, y running down.
///
/// What a pattern is made of is worked out in `PatternShape` and kept in `PatternCache`. On a screen or in a bitmap it's painted through a
/// mask of how much of each pixel it covers, which is kept too. In a PDF, and on its way to a printer, it's lines.
enum RenderPatterns {
    /// Draws a pattern as it looks, clipped to its frame.
    static func draw(_ pattern: PatternContent, size: CGSize, pass: RenderPass, in context: CGContext) {
        guard RenderPaint.isVisible(pattern.ink), let shape = PatternShape(pattern, size: size) else { return }
        let options = pass.options, frame = CGRect(x: 0, y: 0, width: shape.width, height: shape.height)
        context.saveGState()
        defer { context.restoreGState() }
        if options.screenSizedPictures || context.data != nil {
            // Zoomed in on another part of the card, there's nothing to do.
            guard context.boundingBoxOfClipPath.intersects(frame) else { return }
            if let raster = PatternRaster(frame, isScreen: options.screenSizedPictures, in: context) {
                draw(pattern, shape: shape, frame: frame, on: raster, options: options, in: context)
                return
            }
        }
        let dots = options.dotsPerInch.flatMap { RenderDots(perMillimeter: $0 / Units.millimetersPerInch, transform: context.ctm, size: size) }
        let figure = PatternCache.shared.figure(PatternFigure.Source(pattern, shape: shape, dots: dots), pattern: pattern)
        if isShared(pass) {
            // All its lines are one thing to fade or blend. A kept layer is one by itself, but in a group that's faded a PDF only shares one
            // whose lines are together in it.
            func whole(in context: CGContext) {
                context.beginTransparencyLayer(in: frame, auxiliaryInfo: RenderPaint.layerInfo)
                paint(pattern.ink, by: figure, frame: frame, light: options.light, isScreen: false, in: context)
                context.endTransparencyLayer()
            }
            let key = PatternCache.LayerKey(source: figure.source, ink: pattern.ink, light: options.light)
            if let layer = PatternCache.shared.layer(key, cost: figure.cost, size: frame.size, for: options.document, make: whole) {
                context.draw(layer, at: CGPoint(x: -PatternCache.layerMargin, y: -PatternCache.layerMargin))
            } else {
                whole(in: context)
            }
            return
        }
        paint(pattern.ink, by: figure, frame: frame, light: options.light, isScreen: options.screenSizedPictures, in: context)
    }

    /// Whether a pattern is drawn as a layer that's kept. Anything but a screen that has no pixels to read is a PDF, or on its way to a
    /// printer: there the pages of everyone's badges share one copy of the lines, which are far more than all the rest of a card. A layer
    /// that's faded or blended has it done to that copy.
    static func isShared(_ pass: RenderPass) -> Bool { !pass.options.screenSizedPictures && pass.context.data == nil }

    /// Paints a pattern's lines themselves.
    private static func paint(_ ink: Fill, by figure: PatternFigure, frame: CGRect, light: RenderLight, isScreen: Bool, in context: CGContext) {
        context.clip(to: frame)
        guard case let .solid(color) = ink else {
            RenderPaint.throughAlpha(of: ink, frame: frame, isScreen: isScreen, in: context) { ink in
                for index in 0..<figure.lots {
                    context.saveGState()
                    figure.clip(context, toLot: index)
                    // A hologram is several paints, one blended with the next: finished first, or each would have the lines' soft edges.
                    let isBlended = if case .iridescent = ink { true } else { false }
                    if isBlended { context.beginTransparencyLayer(in: frame, auxiliaryInfo: RenderPaint.layerInfo) }
                    RenderPaint.fill(ink, path: CGPath(rect: frame.insetBy(dx: -1, dy: -1), transform: nil), frame: frame, light: light, isScreen: isScreen, in: context)
                    if isBlended { context.endTransparencyLayer() }
                    context.restoreGState()
                }
            }
            return
        }
        // Lines are no darker where they cross, so see-through ones are drawn whole first.
        let isClear = !RenderInk.isOpaque(color.alpha)
        if isClear {
            context.setAlpha(RenderPaint.unitValue(color.alpha, or: 1))
            context.beginTransparencyLayer(in: frame, auxiliaryInfo: RenderPaint.layerInfo)
        }
        setColor(isClear ? RGBAColor(red: color.red, green: color.green, blue: color.blue) : color, in: context)
        figure.paint(in: context)
        if isClear { context.endTransparencyLayer() }
    }

    private static func setColor(_ color: RGBAColor, in context: CGContext) {
        context.setStrokeColor(RenderPaint.color(color))
        context.setFillColor(RenderPaint.color(color))
    }

    private static func draw(_ pattern: PatternContent, shape: PatternShape, frame: CGRect, on raster: PatternRaster, options: RenderOptions, in context: CGContext) {
        // On a screen a copy mark's dots are made of whole pixels, so none look larger than others. In a small picture they'd be too large by far.
        let isPrinted = options.dotsPerInch.map { $0 >= 200 } ?? false, isSmall = !isPrinted && shape.spacing * raster.scale < 3.8
        let perMillimeter = isSmall ? nil : options.dotsPerInch.map { $0 / Units.millimetersPerInch } ?? (raster.isScreen ? raster.scale : nil)
        let dots = perMillimeter.flatMap { RenderDots(perMillimeter: $0, transform: raster.transform, size: frame.size) }
        let source = PatternFigure.Source(pattern, shape: shape, dots: dots)
        let figure = PatternCache.shared.figure(source, pattern: pattern), whole = CGPath(rect: frame, transform: nil)
        // Dots finer than the pixels would come out as stripes. From that far off they're a tint.
        if let mark = figure.dots, mark.finePitch * raster.scale < 1.9 {
            context.setAlpha(mark.tint)
            context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil)
            RenderPaint.fill(pattern.ink, path: whole, frame: frame, light: options.light, isScreen: options.screenSizedPictures, in: context)
            context.endTransparencyLayer()
            return
        }
        guard let mask = PatternCache.shared.picture(raster.key(for: source), make: { raster.mask(of: figure, frame: frame) }) else { return }
        // From here on in the device's own pixels.
        context.concatenate(raster.inverse)
        context.interpolationQuality = .none
        if case let .solid(color) = pattern.ink {
            context.setFillColor(RenderPaint.color(color))
            context.draw(mask, in: raster.pixels)
            return
        }
        func fill(_ pixels: CGRect, _ device: CGAffineTransform, in context: CGContext) {
            context.clip(to: pixels, mask: mask)
            context.concatenate(device)
            RenderPaint.fill(pattern.ink, path: whole, frame: frame, light: options.light, isScreen: options.screenSizedPictures, in: context)
        }
        var key = raster.key(for: source)
        key.ink = pattern.ink
        var isMoving = false
        if case .iridescent = pattern.ink {
            key.light = options.light
            if case .tilted = options.light { isMoving = true }
        }
        // A gradient takes far longer to paint than a picture of it. A hologram that's being tilted is another every time.
        if raster.isScreen, !isMoving, let picture = PatternCache.shared.picture(key, make: {
            let size = raster.pixels.size, space = CGRect(origin: .zero, size: size)
            guard let bitmap = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                         bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
            fill(space, raster.transform, in: bitmap)
            return bitmap.makeImage()
        }) {
            context.draw(picture, in: raster.pixels)
        } else {
            fill(raster.pixels, raster.device, in: context)
        }
    }

    // MARK: One shade of ink

    /// Draws what one shade of ink makes of it (see `RenderInk`): lines, words and dots are solid whatever their color, as letters are, at least
    /// a dot wide and with hard edges. Where a gradient fades to white or to nothing they end.
    static func drawInk(_ pattern: PatternContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        guard RenderPaint.isVisible(pattern.ink), let shape = PatternShape(pattern, size: size) else { return }
        let context = pass.context, frame = CGRect(x: 0, y: 0, width: shape.width, height: shape.height)
        let colors = pattern.ink.gradient?.stops.map(\.color) ?? [pattern.ink.representativeColor ?? .black]
        // What stands for them all is the darkest there is.
        guard let color = colors.max(by: { RenderInk.darkness($0) * $0.alpha < RenderInk.darkness($1) * $1.alpha }), color.alpha > 0 else { return }
        let isPaper = RenderInk.isPaper(color), alpha = color.alpha >= RenderInk.half ? 1 : color.alpha
        var soft = pattern
        switch part {
        case .asItLooks:
            draw(pattern, size: size, pass: pass, in: context)
        case .under:
            guard isPaper else { return }
            soft.ink = .solid(RGBAColor(white: 1, alpha: alpha))
            draw(soft, size: size, pass: pass, in: context)
        case .ink(isHard: false):
            soft.ink = pattern.ink.gradient == nil ? .solid(RGBAColor(white: isPaper ? 1 : 0, alpha: alpha)) : RenderInk.fill(pattern.ink, as: part)
            draw(soft, size: size, pass: pass, in: context)
        case .cover, .ink(isHard: true):
            if part == .cover, !colors.allSatisfy({ RenderInk.isOpaque($0.alpha) }) { return }
            let dots = pass.options.dotsPerInch.flatMap { RenderDots(perMillimeter: $0 / Units.millimetersPerInch, transform: context.ctm, size: size) }
            let figure = PatternCache.shared.figure(PatternFigure.Source(pattern, shape: shape, dots: dots), pattern: pattern)
            let width = max(shape.lineWidth, RenderInk.dot(in: context)), end = part == .cover ? nil : ends(of: pattern.ink)
            context.clip(to: frame)
            // Half a dot is enough for a line, and for letters a little less.
            RenderInk.paintHard(frame, coverage: figure.words == nil ? RenderInk.half : RenderInk.letterCoverage, shade: { mask in
                RGBAColor(white: part != .cover && RenderInk.isInk(color, over: mask, pass: pass) ? 0 : 1, alpha: part == .cover ? 1 : alpha)
            }, in: context) { mask in
                mask.setShouldAntialias(figure.words != nil)
                setColor(.black, in: mask)
                figure.paint(lineWidth: width, in: mask)
                if let end {
                    mask.setBlendMode(.destinationIn)
                    RenderPaint.fill(end, path: CGPath(rect: frame.insetBy(dx: -1, dy: -1), transform: nil), frame: frame, in: mask)
                }
            }
        }
    }

    /// Where a gradient has ink and where it has none, opaque and clear; nil when it has some all the way across.
    private static func ends(of ink: Fill) -> Fill? {
        guard var gradient = ink.gradient else { return nil }
        let steps = 128, stops = gradient.stops.sorted { $0.location < $1.location }
        guard let first = stops.first, let last = stops.last else { return nil }
        func color(at place: Double) -> RGBAColor {
            guard let next = stops.firstIndex(where: { $0.location >= place }), next > 0 else { return place <= first.location ? first.color : last.color }
            let (one, two) = (stops[next - 1], stops[next]), length = two.location - one.location, part = length > 0 ? (place - one.location) / length : 1
            func mix(_ value: KeyPath<RGBAColor, Double>) -> Double { one.color[keyPath: value] + (two.color[keyPath: value] - one.color[keyPath: value]) * part }
            return RGBAColor(red: mix(\.red), green: mix(\.green), blue: mix(\.blue), alpha: mix(\.alpha))
        }
        let isInk = (0...steps).map { step in
            let color = color(at: Double(step) / Double(steps))
            return color.alpha >= RenderInk.half && !RenderInk.isPaper(color)
        }
        guard isInk.contains(false), isInk.contains(true) else { return nil }
        gradient.stops = isInk.enumerated().map { GradientStop(color: $1 ? .black : .clear, location: Double($0) / Double(steps)) }
        if case .radialGradient = ink { return .radialGradient(gradient) }
        return .linearGradient(gradient)
    }
}

/// The pixels a pattern's frame is on.
struct PatternRaster {
    /// From millimeters to the device's pixels. On a screen they're moved to the nearest whole one, so a pattern that's dragged is the same
    /// at every step and doesn't shimmer.
    let device: CGAffineTransform
    /// The pixels it's on, whole ones.
    let pixels: CGRect
    /// From millimeters to those, counted from the lower left one.
    let transform: CGAffineTransform
    /// Pixels to a millimeter.
    let scale: Double
    let isScreen: Bool
    /// From the pixels to the context's own millimeters.
    let inverse: CGAffineTransform

    /// The most there can be: more than any screen has. A frame of up to so many on a screen is kept whole.
    static let most = 40_000_000.0, mostWhole = 12_000_000.0
    /// Of a larger one, zoomed in on, what's seen is kept in squares of so many a side, so scrolling a little doesn't start over.
    static let step = 512.0

    /// Nil when there are none, or too many for a mask of them.
    init?(_ frame: CGRect, isScreen: Bool, in context: CGContext) {
        // The device's own space runs down. A picture is drawn quickest in one that runs up.
        let whole = context.userSpaceToDeviceSpaceTransform.concatenating(CGAffineTransform(scaleX: 1, y: -1))
        var device = whole
        let scale = abs(device.a * device.d - device.b * device.c).squareRoot()
        guard scale.isFinite, scale > 0, device.tx.isFinite, device.ty.isFinite else { return nil }
        let start = CGPoint(x: device.tx.rounded(), y: device.ty.rounded())
        if isScreen { (device.tx, device.ty) = (start.x, start.y) }
        // Around the frame's corner, so the numbers are the same wherever that is.
        var near = device
        (near.tx, near.ty) = (device.tx - start.x, device.ty - start.y)
        var pixels = frame.applying(near).integral
        if !isScreen || pixels.width * pixels.height > Self.mostWhole {
            var seen = context.boundingBoxOfClipPath.applying(whole).integral.offsetBy(dx: -start.x, dy: -start.y)
            if isScreen, !seen.isNull {
                let left = (seen.minX / Self.step).rounded(.down), low = (seen.minY / Self.step).rounded(.down)
                seen = CGRect(x: left, y: low, width: (seen.maxX / Self.step).rounded(.up) - left, height: (seen.maxY / Self.step).rounded(.up) - low)
                    .applying(CGAffineTransform(scaleX: Self.step, y: Self.step))
            }
            pixels = pixels.intersection(seen)
        }
        guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1, pixels.width * pixels.height <= Self.most else { return nil }
        (self.device, self.scale, self.isScreen, inverse) = (device, scale, isScreen, whole.inverted())
        self.pixels = pixels.offsetBy(dx: start.x, dy: start.y)
        transform = near.concatenating(CGAffineTransform(translationX: -pixels.minX, y: -pixels.minY))
    }

    func key(for source: PatternFigure.Source) -> PatternCache.PictureKey {
        PatternCache.PictureKey(source: source, a: transform.a, b: transform.b, c: transform.c, d: transform.d, x: transform.tx, y: transform.ty,
                             width: Int(pixels.width), height: Int(pixels.height))
    }

    /// How much of each pixel a pattern covers, as a mask.
    ///
    /// A line thinner than a pixel is drawn as wide as one and as much paler, so it doesn't come and go along its way and is no darker than it
    /// prints.
    func mask(of figure: PatternFigure, frame: CGRect) -> CGImage? {
        let width = Int(pixels.width), height = Int(pixels.height), transform = transform, band = 128
        guard let data = NSMutableData(length: width * height) else { return nil }
        nonisolated(unsafe) let bytes = data.mutableBytes.assumingMemoryBound(to: UInt8.self)
        let thin = figure.lineWidth * scale, isHard = figure.dots?.isOnDots == true, lineWidth = max(figure.lineWidth, 1 / scale)
        // In bands, several at once: lines all over a card take a while.
        DispatchQueue.concurrentPerform(iterations: (height + band - 1) / band) { index in
            let top = index * band, rows = min(band, height - top), row = bytes + top * width
            guard let context = CGContext(data: row, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            context.translateBy(x: 0, y: CGFloat(top + rows - height))
            context.concatenate(transform)
            context.clip(to: frame)
            context.setAllowsAntialiasing(!isHard)
            let color = CGColor(gray: 0, alpha: figure.lines.isEmpty ? 1 : min(thin, 1))
            context.setStrokeColor(color)
            context.setFillColor(color)
            figure.paint(lineWidth: lineWidth, part: context.boundingBoxOfClipPath, in: context)
        }
        guard let provider = CGDataProvider(data: data) else { return nil }
        // The other way round from how a mask is read.
        return CGImage(maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, provider: provider, decode: [1, 0],
                       shouldInterpolate: false)
    }
}
