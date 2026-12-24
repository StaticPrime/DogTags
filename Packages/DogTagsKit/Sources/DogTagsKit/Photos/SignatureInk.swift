import CoreGraphics
import Foundation

/// A signature as it's drawn: strokes of ink on a pad, smoothed, and thicker where the pen pressed harder (or, drawn with
/// something that doesn't feel pressure, where it went slower). Lengths are the pad's points, y running down.
public final class SignatureInk {
    /// A spot on a stroke, and how wide the ink is there.
    struct Spot {
        var center: CGPoint
        var width: Double
    }

    struct Stroke {
        var spots: [Spot] = []
        var lastTime: TimeInterval = 0
        /// The ink's outline, built up spot by spot.
        let outline = InkOutline()
    }

    /// The ink's width with ordinary pressure.
    public static let penWidth = 3.0
    /// The most spots kept in one stroke; it's far more than any signature has.
    static let mostSpots = 20_000

    private(set) var strokes: [Stroke] = []

    public init() {}

    public var isEmpty: Bool { strokes.isEmpty }
    public var strokeCount: Int { strokes.count }

    /// The box around the ink.
    public var bounds: CGRect { strokes.reduce(CGRect.null) { $0.union($1.outline.bounds) } }

    // MARK: Drawing it

    /// Starts a stroke. `pressure` is 0 to 1, or nil from a mouse, which has none.
    public func beginStroke(at point: CGPoint, pressure: Double? = nil, time: TimeInterval) {
        guard point.x.isFinite, point.y.isFinite else { return }
        let stroke = Stroke(spots: [Spot(center: point, width: Self.width(pressure: pressure, speed: 0))], lastTime: time)
        stroke.outline.addDot(stroke.spots[0])
        strokes.append(stroke)
    }

    /// Takes the stroke on to a point. Returns the box the new ink is in, to draw again.
    @discardableResult
    public func continueStroke(to point: CGPoint, pressure: Double? = nil, time: TimeInterval) -> CGRect {
        guard point.x.isFinite, point.y.isFinite, var stroke = strokes.popLast() else { return .null }
        defer { strokes.append(stroke) }
        guard let last = stroke.spots.last, stroke.spots.count < Self.mostSpots else { return .null }
        // Each spot goes most of the way to the point, which takes the shake out of a hand on a mouse.
        let center = CGPoint(x: last.center.x + (point.x - last.center.x) * 0.65, y: last.center.y + (point.y - last.center.y) * 0.65)
        let distance = hypot(center.x - last.center.x, center.y - last.center.y)
        guard distance >= 0.35 else { return .null }
        let speed = distance / max(time - stroke.lastTime, 1.0 / 240)
        // The width changes gently along the stroke, as ink does.
        let width = last.width + (Self.width(pressure: pressure, speed: speed) - last.width) * 0.3
        stroke.lastTime = time
        stroke.spots.append(Spot(center: center, width: width))
        return stroke.addInk()
    }

    /// Ends the stroke where the pen was lifted.
    @discardableResult
    public func endStroke(at point: CGPoint, pressure: Double? = nil, time: TimeInterval) -> CGRect {
        // A pen being lifted presses less and less; the stroke doesn't thin away to nothing.
        let drawn = continueStroke(to: point, pressure: pressure.map { max($0, 0.35) }, time: time)
        return drawn.union(strokes.last?.finish() ?? .null)
    }

    public func undoStroke() {
        if !strokes.isEmpty { strokes.removeLast() }
    }

    public func clear() { strokes = [] }

    private static func width(pressure: Double?, speed: Double) -> Double {
        if let pressure, pressure.isFinite { return penWidth * (0.45 + 1.15 * min(max(pressure, 0), 1)) }
        // Slow ink is thick and fast ink thin, between about a half and one and a quarter times the pen's width.
        return penWidth * min(max(1.25 - speed / 1600, 0.5), 1.25)
    }

    // MARK: Pictures of it

    /// Fills the ink, in a context whose units are the pad's points.
    public func draw(in context: CGContext, color: CGColor) {
        context.setFillColor(color)
        for stroke in strokes {
            context.addPath(stroke.outline.path)
            context.fillPath(using: .winding)
        }
    }

    /// The signature alone, in black on nothing, trimmed to the ink: up to `longEdge` pixels on its long edge. Nil when
    /// there's no ink.
    public func image(longEdge: Int = 1200) -> CGImage? {
        let box = bounds
        guard !box.isNull, box.width > 0, box.height > 0 else { return nil }
        // A mark no larger than a dot isn't blown up into a blob.
        let scale = min(Double(longEdge) / max(box.width, box.height), 6)
        let width = max(1, Int((box.width * scale).rounded(.up))), height = max(1, Int((box.height * scale).rounded(.up)))
        guard let context = CGContext(data: nil, width: min(width, longEdge), height: min(height, longEdge), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: Double(context.height))
        context.scaleBy(x: Double(context.width) / box.width, y: -Double(context.height) / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        draw(in: context, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        return context.makeImage()
    }
}

extension SignatureInk.Stroke {
    /// Adds the ink up to the newest spot: a curve from halfway to it, through the spot before.
    fileprivate func addInk() -> CGRect {
        let count = spots.count
        guard count >= 2 else { return .null }
        let newest = spots[count - 1], before = spots[count - 2]
        let end = Self.middle(before, newest)
        let start = count >= 3 ? Self.middle(spots[count - 3], before) : before
        return outline.addCurve(from: start, through: before, to: end)
    }

    /// Adds the last bit of ink, from halfway to the last spot up to it.
    fileprivate func finish() -> CGRect {
        guard spots.count >= 2, let last = spots.last else { return .null }
        let start = Self.middle(spots[spots.count - 2], last)
        return outline.addCurve(from: start, through: Self.middle(start, last), to: last)
    }

    private static func middle(_ a: SignatureInk.Spot, _ b: SignatureInk.Spot) -> SignatureInk.Spot {
        SignatureInk.Spot(center: CGPoint(x: (a.center.x + b.center.x) / 2, y: (a.center.y + b.center.y) / 2), width: (a.width + b.width) / 2)
    }
}

/// A stroke's outline.
final class InkOutline {
    let path = CGMutablePath()
    private(set) var bounds = CGRect.null

    /// A round spot of ink.
    @discardableResult
    func addDot(_ spot: SignatureInk.Spot) -> CGRect {
        let box = CGRect(x: spot.center.x - spot.width / 2, y: spot.center.y - spot.width / 2, width: spot.width, height: spot.width)
        path.addEllipse(in: box)
        bounds = bounds.union(box)
        return box
    }

    /// Ink along a curve, its width changing evenly from one end to the other: a row of spots joined up. Everything is wound
    /// the same way, so filled in one go the pieces make one smooth shape.
    func addCurve(from start: SignatureInk.Spot, through control: SignatureInk.Spot, to end: SignatureInk.Spot) -> CGRect {
        let length = hypot(control.center.x - start.center.x, control.center.y - start.center.y)
            + hypot(end.center.x - control.center.x, end.center.y - control.center.y)
        let steps = Int(min(max((length / 1.5).rounded(.up), 1), 64))
        var last = start, drawn = CGRect.null
        for step in 1...steps {
            let t = Double(step) / Double(steps), u = 1 - t
            let center = CGPoint(x: u * u * start.center.x + 2 * u * t * control.center.x + t * t * end.center.x,
                                 y: u * u * start.center.y + 2 * u * t * control.center.y + t * t * end.center.y)
            let spot = SignatureInk.Spot(center: center, width: start.width + (end.width - start.width) * t)
            join(last, spot)
            drawn = drawn.union(addDot(spot))
            last = spot
        }
        return drawn.union(CGRect(x: start.center.x - start.width / 2, y: start.center.y - start.width / 2, width: start.width, height: start.width))
    }

    /// The four-sided piece between two spots.
    private func join(_ a: SignatureInk.Spot, _ b: SignatureInk.Spot) {
        let dx = b.center.x - a.center.x, dy = b.center.y - a.center.y, length = hypot(dx, dy)
        guard length > 0.001 else { return }
        // Across the stroke, a quarter turn from the way it's going, so every piece winds the way the spots do.
        let x = -dy / length / 2, y = dx / length / 2
        path.move(to: CGPoint(x: a.center.x - x * a.width, y: a.center.y - y * a.width))
        path.addLine(to: CGPoint(x: b.center.x - x * b.width, y: b.center.y - y * b.width))
        path.addLine(to: CGPoint(x: b.center.x + x * b.width, y: b.center.y + y * b.width))
        path.addLine(to: CGPoint(x: a.center.x + x * a.width, y: a.center.y + y * a.width))
        path.closeSubpath()
    }
}

// MARK: Signatures from pictures

extension SignatureInk {
    /// The writing in a picture of a signature, on nothing, trimmed to the ink: a sketch made on an iPhone or iPad, or a photo
    /// or scan of a signature on paper. The paper is judged place by place, so a shadow across it isn't taken for ink. Throws
    /// `RecordPhotoError.noInk` when there's no writing.
    public static func lifted(from image: CGImage) throws -> CGImage {
        let (picture, isTransparent) = try RecordPhotoImport.normalized(image)
        let width = picture.width, height = picture.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RecordPhotoError.damaged }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = PhotoPixels(context) else { throw RecordPhotoError.damaged }
        if !isTransparent { liftInk(pixels) }
        darkenIfLight(pixels)
        guard let box = inkBounds(pixels), let result = context.makeImage()?.cropping(to: box) else { throw RecordPhotoError.noInk }
        return result
    }

    private static func brightness(_ pixel: PhotoPixels.Pixel) -> Double {
        (0.299 * Double(pixel.red) + 0.587 * Double(pixel.green) + 0.114 * Double(pixel.blue)) / 255
    }

    /// Makes the paper transparent and the ink one color, by how much darker than the paper round it each pixel is.
    private static func liftInk(_ pixels: PhotoPixels) {
        let paper = PaperMap(pixels)
        var red = 0.0, green = 0.0, blue = 0.0, count = 0.0
        var coverage = [UInt8](repeating: 0, count: pixels.width * pixels.height)
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let pixel = pixels[x, y], paper = paper.brightness(x: x, y: y)
                let darker = (paper - brightness(pixel)) / max(paper, 0.05)
                let ink = min(max((darker - 0.18) / 0.3, 0), 1)
                coverage[y * pixels.width + x] = UInt8((ink * 255).rounded())
                if ink >= 1 {
                    red += Double(pixel.red)
                    green += Double(pixel.green)
                    blue += Double(pixel.blue)
                    count += 1
                }
            }
        }
        let average = count > 0 ? (red / count / 255, green / count / 255, blue / count / 255) : (0, 0, 0)
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let alpha = Double(coverage[y * pixels.width + x])
                pixels[x, y] = PhotoPixels.Pixel(red: UInt8(average.0 * alpha), green: UInt8(average.1 * alpha), blue: UInt8(average.2 * alpha),
                                                alpha: UInt8(alpha))
            }
        }
    }

    /// White ink (a sketch made in the dark) wouldn't show on a card, so it's made black.
    private static func darkenIfLight(_ pixels: PhotoPixels) {
        var light = 0.0, all = 0.0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let pixel = pixels[x, y]
                // The color is kept multiplied by the alpha.
                light += brightness(pixel) * 255
                all += Double(pixel.alpha)
            }
        }
        guard all > 0, light / all > 0.7 else { return }
        for y in 0..<pixels.height {
            for x in 0..<pixels.width { pixels[x, y] = PhotoPixels.Pixel(red: 0, green: 0, blue: 0, alpha: pixels[x, y].alpha) }
        }
    }

    /// The box around the pixels with ink in them, from the top-left, with a pixel to spare.
    private static func inkBounds(_ pixels: PhotoPixels) -> CGRect? {
        var left = Int.max, right = -1, top = Int.max, bottom = -1, inked = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels[x, y].alpha > 24 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                inked += 1
            }
        }
        // A few dark specks aren't writing.
        guard inked >= 12 else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1).insetBy(dx: -1, dy: -1)
            .intersection(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
    }

    /// How bright the paper is across a picture of writing: worked out for the squares of a coarse grid, and smooth between.
    private struct PaperMap {
        private static let across = 16
        private let columns: Int, rows: Int
        private let cellWidth: Double, cellHeight: Double
        private var cells: [Double]

        init(_ pixels: PhotoPixels) {
            columns = min(Self.across, max(pixels.width / 8, 1))
            rows = min(Self.across, max(pixels.height / 8, 1))
            cellWidth = Double(pixels.width) / Double(columns)
            cellHeight = Double(pixels.height) / Double(rows)
            cells = []
            for row in 0..<rows {
                for column in 0..<columns {
                    // The brightness only one pixel in ten is over: the paper, unless ink covers nearly all of the square.
                    var counts = [Int](repeating: 0, count: 256), total = 0
                    for y in stride(from: Int(Double(row) * cellHeight), to: min(Int(Double(row + 1) * cellHeight), pixels.height), by: 2) {
                        for x in stride(from: Int(Double(column) * cellWidth), to: min(Int(Double(column + 1) * cellWidth), pixels.width), by: 2) {
                            counts[Int(SignatureInk.brightness(pixels[x, y]) * 255)] += 1
                            total += 1
                        }
                    }
                    var level = 255, over = counts[255]
                    while level > 0, over * 10 < total {
                        level -= 1
                        over += counts[level]
                    }
                    cells.append(Double(level) / 255)
                }
            }
            // A square that's all ink takes the paper's brightness from the lighter squares round it.
            let found = cells
            for index in cells.indices {
                let row = index / columns, column = index % columns
                for y in max(row - 1, 0)...min(row + 1, rows - 1) {
                    for x in max(column - 1, 0)...min(column + 1, columns - 1) where found[y * columns + x] * 0.7 > cells[index] {
                        cells[index] = found[y * columns + x]
                    }
                }
            }
        }

        func brightness(x: Int, y: Int) -> Double {
            let column = min(max((Double(x) + 0.5) / cellWidth - 0.5, 0), Double(columns - 1))
            let row = min(max((Double(y) + 0.5) / cellHeight - 0.5, 0), Double(rows - 1))
            let left = Int(column), top = Int(row), right = min(left + 1, columns - 1), bottom = min(top + 1, rows - 1)
            let dx = column - Double(left), dy = row - Double(top)
            let upper = cells[top * columns + left] * (1 - dx) + cells[top * columns + right] * dx
            let lower = cells[bottom * columns + left] * (1 - dx) + cells[bottom * columns + right] * dx
            return upper * (1 - dy) + lower * dy
        }
    }
}
