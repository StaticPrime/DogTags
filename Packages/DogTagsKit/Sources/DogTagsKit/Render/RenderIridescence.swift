import CoreGraphics
import Foundation

/// Painting hologram fills: bands of a palette's colors, soft streaks of light over them at a slant, and a texture. It's ink that looks like foil
/// under a lamp, and as the card is tilted in the preview the colors and the streaks slide and other parts of the texture catch the light.
///
/// Where a pixel is a small part of a texture, on screen and on a card printer, each is worked out by itself in the destination's own pixels, so
/// nothing is scaled. A PDF, whose dots aren't known, gets gradients and a picture of the texture; so do small pictures, which are scaled down from it.
enum RenderIridescence {
    /// How many pixels to a millimeter there have to be for each to be worked out by itself.
    static let leastScale = 8.0
    /// How many there are in the picture of a texture: 305 to the inch.
    static let pictureScale = 12.0
    /// The most pixels worked out: more than any bitmap a badge is drawn in has.
    private static let mostPixels = Double(CardRenderer.largestImage * CardRenderer.largestImage)
    /// The most pixels made at a time. Larger areas are done in parts.
    private static let mostAtOnce = 1 << 23

    /// Paints it over the whole clip, laid out across `frame`, as the light has it. It can take several paints, so one that's faded or blended
    /// goes in a transparency layer, as `RenderLayers` does it.
    static func draw(_ iridescence: Iridescence, frame: CGRect, light: RenderLight, in context: CGContext) {
        let clip = context.boundingBoxOfClipPath
        guard !clip.isNull, !clip.isEmpty, [clip.minX, clip.minY, clip.maxX, clip.maxY].allSatisfy(\.isFinite) else { return }
        let device = context.pixelTransform, scale = abs(device.a * device.d - device.b * device.c).squareRoot()
        guard scale.isFinite, scale > 1e-9, device.tx.isFinite, device.ty.isFinite else { return }
        let layout = IridescenceLayout(iridescence, frame: frame, light: light)
        // A clip along whole pixels can be a hair past them.
        let covered = clip.applying(device).insetBy(dx: 1e-4, dy: 1e-4).integral
        if scale >= leastScale, covered.width * covered.height <= mostPixels, max(covered.minX.magnitude, covered.minY.magnitude) < 1e9 {
            drawPixels(iridescence, layout, covered: covered, device: device, in: context)
        } else {
            drawParts(iridescence, layout, clip: clip, in: context)
        }
    }

    // MARK: Pixel by pixel

    /// Works out every pixel of the destination under the clip.
    private static func drawPixels(_ iridescence: Iridescence, _ layout: IridescenceLayout, covered: CGRect, device: CGAffineTransform, in context: CGContext) {
        guard covered.width >= 1, covered.height >= 1 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(device.inverted())
        context.interpolationQuality = .none
        let width = Int(covered.width), rows = max(mostAtOnce / width, 1)
        for top in stride(from: 0, to: Int(covered.height), by: rows) {
            let height = min(rows, Int(covered.height) - top)
            // The picture's rows run down from its top, and the destination's up.
            let place = CGRect(x: covered.minX, y: covered.maxY - Double(top + height), width: covered.width, height: Double(height))
            let transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: place.minX, ty: place.maxY).concatenating(device.inverted())
            guard let image = IridescenceCache.shared.image(IridescenceRaster(iridescence: iridescence, layout: layout, part: .whole, width: width, height: height,
                                                                              transform: transform)) else { continue }
            context.draw(image, in: place)
        }
    }

    // MARK: Gradients and pictures

    /// Draws it as gradients, with its texture as a picture between or over them.
    private static func drawParts(_ iridescence: Iridescence, _ layout: IridescenceLayout, clip: CGRect, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let texture = IridescenceRaster.texture(of: iridescence), palette = iridescence.palette
        drawGradient(layout.colors, over: clip, IridescenceColors.stops(palette).map { stop in
            RGBAColor(red: Double(stop >> 16 & 0xFF) / 255, green: Double(stop >> 8 & 0xFF) / 255, blue: Double(stop & 0xFF) / 255)
        }, in: context)
        if texture == .facets { drawPicture(iridescence, layout, .facets, clip: clip, in: context) }
        // White over a color is the same as a screen of gray, and black over it as a multiply. A PDF's gradients can't be see-through.
        let count = 256, lights = (0..<count).map { IridescenceColors.light(at: Double($0) / Double(count) * IridescenceColors.streaksInRound, palette) }
        context.setBlendMode(.screen)
        drawGradient(layout.light, over: clip, lights.map { RGBAColor(white: max($0, 0)) }, in: context)
        context.setBlendMode(.multiply)
        drawGradient(layout.light, over: clip, lights.map { RGBAColor(white: 1 + min($0, 0)) }, in: context)
        context.setBlendMode(.normal)
        if texture == .brushed || texture == .sparkle { drawPicture(iridescence, layout, .marks, clip: clip, in: context) }
    }

    /// Fills the clip with colors that come round again as `run` does.
    private static func drawGradient(_ run: IridescenceRun, over clip: CGRect, _ stops: [RGBAColor], in context: CGContext) {
        let square = run.x * run.x + run.y * run.y
        let corners = [CGPoint(x: clip.minX, y: clip.minY), CGPoint(x: clip.maxX, y: clip.minY), CGPoint(x: clip.minX, y: clip.maxY), CGPoint(x: clip.maxX, y: clip.maxY)].map(run.callAsFunction)
        guard let first = corners.min()?.rounded(.down), let last = corners.max()?.rounded(.up), last > first, first.isFinite, last.isFinite, square > 0, square.isFinite,
              !stops.isEmpty else { return }
        // Far more rounds than can be told apart are drawn as one that spans them all.
        let rounds = last - first <= 400 ? Int(last - first) : 1, step = stops.count > 16 && rounds > 16 ? stops.count / 16 : 1
        let stops = stride(from: 0, to: stops.count, by: step).map { stops[$0] }, count = rounds * stops.count
        let colors = stops.map(RenderPaint.color), all = (0...count).map { colors[$0 % stops.count] }
        guard let gradient = CGGradient(colorsSpace: RenderPaint.sRGB, colors: all as CFArray, locations: (0...count).map { CGFloat($0) / CGFloat(count) }) else { return }
        // Where the run is at its first and its last round, on the line through the origin.
        func point(_ value: Double) -> CGPoint { CGPoint(x: run.x * (value - run.start) / square, y: run.y * (value - run.start) / square) }
        context.drawLinearGradient(gradient, start: point(first), end: point(last), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Draws the texture as a picture, on a grid of its own from the frame's corner, so it's the same whatever part of it is drawn.
    private static func drawPicture(_ iridescence: Iridescence, _ layout: IridescenceLayout, _ part: IridescenceRaster.Part, clip: CGRect, in context: CGContext) {
        let scale = pictureScale / layout.scale, frame = layout.frame
        // No further out than any bleed goes, however large the clip is.
        let covered = clip.intersection(frame.insetBy(dx: -50 * layout.scale, dy: -50 * layout.scale))
        guard !covered.isNull else { return }
        let left = ((covered.minX - frame.minX) * scale).rounded(.down), right = ((covered.maxX - frame.minX) * scale).rounded(.up)
        let top = ((covered.minY - frame.minY) * scale).rounded(.down), bottom = ((covered.maxY - frame.minY) * scale).rounded(.up)
        guard [left, right, top, bottom].allSatisfy(\.isFinite), right > left, bottom > top, right - left <= 40_000, (right - left) * (bottom - top) <= Double(1 << 26) else { return }
        let width = Int(right - left), height = Int(bottom - top)
        let transform = CGAffineTransform(a: 1 / scale, b: 0, c: 0, d: 1 / scale, tx: frame.minX + left / scale, ty: frame.minY + top / scale)
        guard let image = IridescenceCache.shared.image(IridescenceRaster(iridescence: iridescence, layout: layout, part: part, width: width, height: height,
                                                                          transform: transform)) else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: transform.tx, y: transform.ty + Double(height) / scale)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: Double(width) / scale, height: Double(height) / scale))
        context.restoreGState()
    }
}

/// The pictures of hologram fills made last, so drawing the same card again makes none. Safe to use from any thread.
final class IridescenceCache: @unchecked Sendable {
    static let shared = IridescenceCache()

    /// The most pictures kept, and bytes in them.
    static let mostImages = 24, mostBytes = 128 * 1024 * 1024
    /// The most sets of brushed lines kept, half a megabyte each.
    private static let mostLines = 8

    private struct Key: Hashable {
        let palette: IridescencePalette
        let texture: IridescenceTexture
        let strength: Double
        let seed: Int
        let layout: IridescenceLayout
        let part: IridescenceRaster.Part
        let width: Int
        let height: Int
        /// The transform's six numbers.
        let transform: [Double]

        init(_ raster: IridescenceRaster) {
            palette = raster.iridescence.palette
            texture = raster.iridescence.texture
            strength = IridescenceRaster.strength(of: raster.iridescence)
            seed = raster.iridescence.seed
            layout = raster.layout
            part = raster.part
            width = raster.width
            height = raster.height
            transform = [raster.transform.a, raster.transform.b, raster.transform.c, raster.transform.d, raster.transform.tx, raster.transform.ty]
        }
    }

    private let lock = NSLock()
    /// Oldest first.
    private var images: [(key: Key, image: CGImage)] = []
    private var lines: [(seed: Int, lines: (still: [Int8], turned: [Int8]))] = []

    var byteCount: Int { lock.withLock { images.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height } } }
    var count: Int { lock.withLock { images.count } }

    func removeAll() {
        lock.withLock {
            images.removeAll()
            lines.removeAll()
        }
    }

    func image(_ raster: IridescenceRaster) -> CGImage? {
        let key = Key(raster)
        let known = lock.withLock { () -> CGImage? in
            guard let index = images.lastIndex(where: { $0.key == key }) else { return nil }
            let found = images.remove(at: index)
            images.append(found)
            return found.image
        }
        if let known { return known }
        // Made outside the lock, so a slow one holds nothing else up. Two threads can make the same one, to no harm.
        guard let image = raster.image() else { return nil }
        guard image.bytesPerRow * image.height <= Self.mostBytes / 2 else { return image }
        lock.withLock {
            images.append((key, image))
            var bytes = images.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
            while images.count > Self.mostImages || bytes > Self.mostBytes {
                let oldest = images.removeFirst()
                bytes -= oldest.image.bytesPerRow * oldest.image.height
            }
        }
        return image
    }

    func lines(seed: Int) -> (still: [Int8], turned: [Int8]) {
        if let known = lock.withLock({ lines.last { $0.seed == seed }?.lines }) { return known }
        let made = IridescenceMarks.Brush.lines(seed: seed)
        lock.withLock {
            lines.append((seed, made))
            if lines.count > Self.mostLines { lines.removeFirst() }
        }
        return made
    }
}

extension CGContext {
    /// From the space being drawn in to the destination's pixels, with y running up, as Core Graphics draws pictures: one pixel to a unit in it, a
    /// picture is copied as it is.
    var pixelTransform: CGAffineTransform {
        let device = userSpaceToDeviceSpaceTransform, own = ctm
        let isTurnedOver = (device.a * device.d - device.b * device.c < 0) != (own.a * own.d - own.b * own.c < 0)
        return isTurnedOver ? device.concatenating(CGAffineTransform(scaleX: 1, y: -1)) : device
    }
}
