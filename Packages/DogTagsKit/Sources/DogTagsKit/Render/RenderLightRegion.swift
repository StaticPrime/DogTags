import CoreGraphics
import Foundation

/// A part of the destination's pixels, to work something out for each of them in bitmaps of its own. What's drawn in one lands on the same pixels
/// it would in the destination, whichever way that is turned.
struct RenderRegion {
    /// The most pixels worked on. A larger part is done in fewer, and drawn larger.
    static let mostPixels = 1 << 25

    let width: Int
    let height: Int
    /// From the space being drawn in to the bitmaps' pixels, y running up.
    let transform: CGAffineTransform
    /// The whole of the bitmaps, in the space `outward` leads from.
    private let outward: CGAffineTransform
    /// Whether a bitmap's pixels are the destination's own.
    private let isExact: Bool

    /// What of `rect` can be seen; nil when that's nothing.
    init?(_ rect: CGRect, in context: CGContext) {
        let seen = rect.intersection(context.boundingBoxOfClipPath), pixels = context.pixelTransform
        guard !seen.isNull, !seen.isEmpty, abs(pixels.a * pixels.d - pixels.b * pixels.c) > 1e-18 else { return nil }
        let frame = seen.applying(pixels).insetBy(dx: 1e-4, dy: 1e-4).integral
        guard frame.width >= 1, frame.height >= 1, [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy({ $0.magnitude < 1e8 }) else { return nil }
        let scale = min((Double(Self.mostPixels) / (frame.width * frame.height)).squareRoot(), 1)
        isExact = scale == 1
        width = max(Int(frame.width * scale), 1)
        height = max(Int(frame.height * scale), 1)
        guard width <= Self.mostPixels, height <= Self.mostPixels else { return nil }
        let inward = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
            .concatenating(CGAffineTransform(scaleX: Double(width) / frame.width, y: Double(height) / frame.height))
        transform = pixels.concatenating(inward)
        outward = transform.inverted()
    }

    /// How many pixels a millimeter is.
    var scale: Double { abs(transform.a * transform.d - transform.b * transform.c).squareRoot() }

    /// A bitmap of the region with nothing on it, or white all over, ready to draw the card in.
    func bitmap(isWhite: Bool) -> CGContext? {
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                     bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        if isWhite {
            bitmap.setFillColor(RenderPaint.color(.white))
            bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        bitmap.interpolationQuality = .high
        bitmap.concatenate(transform)
        return bitmap
    }

    /// How much of each pixel `draw` puts ink on, from 0 to 255 with rows from the top, by the rule that a printer's panel with one shade of ink
    /// goes by: the darker it draws, the more ink.
    func coverage(_ draw: (CGContext) -> Void) -> [UInt8]? {
        guard let bitmap = bitmap(isWhite: true) else { return nil }
        draw(bitmap)
        guard let drawn = DotBuffer(bitmap) else { return nil }
        nonisolated(unsafe) let dots = drawn
        let width = width, count = width * height
        return [UInt8](unsafeUninitializedCapacity: count) { cover, filled in
            nonisolated(unsafe) let cover = cover.baseAddress!
            eachRow { y in
                let row = dots.row(y), own = cover + y * width
                for x in 0..<width { own[x] = UInt8(255 &- PanelPixels.luma(row[x])) }
            }
            filled = count
        }
    }

    /// Draws a picture of the region in its place.
    func draw(_ image: CGImage, in context: CGContext) {
        context.saveGState()
        context.concatenate(outward)
        context.interpolationQuality = isExact ? .none : .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
    }

    /// Cuts what's drawn from here on to where `cover` is, as much as it is there.
    func clip(_ context: CGContext, to cover: [UInt8]) {
        guard cover.count == width * height, let provider = CGDataProvider(data: Data(cover) as CFData),
              let mask = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
                                 intent: .defaultIntent) else {
            context.clip(to: .zero)
            return
        }
        context.concatenate(outward)
        context.clip(to: CGRect(x: 0, y: 0, width: width, height: height), mask: mask)
        context.concatenate(transform)
    }

    /// Works on rows of the region, a lot of them at a time, each by whichever processor is free. `work` may touch only its own rows.
    func eachRow(_ work: @Sendable (Int) -> Void) {
        let atOnce = 32, lots = (height + atOnce - 1) / atOnce, height = height
        @Sendable func some(_ lot: Int) {
            for row in lot * atOnce..<min((lot + 1) * atOnce, height) { work(row) }
        }
        if width * height > 60_000 {
            DispatchQueue.concurrentPerform(iterations: lots, execute: some)
        } else {
            for lot in 0..<lots { some(lot) }
        }
    }

    // MARK: Soft edges

    /// `cover` spread softly over about `reach` millimeters all round, worked out in fewer pixels.
    func softened(_ cover: [UInt8], reach: Double) -> SoftCover {
        SoftCover(cover, width: width, height: height, reach: reach * scale)
    }
}

/// How much is around each pixel: something's cover, blurred. It's kept in cells of several pixels, since it changes slowly.
struct SoftCover {
    /// Pixels to a cell, each way.
    let cell: Int
    let columns: Int
    let rows: Int
    private(set) var values: [Float]

    init(_ cover: [UInt8], width: Int, height: Int, reach: Double) {
        let cell = max(Int((min(max(reach, 0), 4096) / 4).rounded()), 1)
        // A cell past each edge, so there's one on both sides of every pixel.
        let columns = (width + cell - 1) / cell + 2, rows = (height + cell - 1) / cell + 2
        self.cell = cell
        self.columns = columns
        self.rows = rows
        var values = [Float](repeating: 0, count: columns * rows)
        cover.withUnsafeBufferPointer { cover in
            values.withUnsafeMutableBufferPointer { values in
                for y in 0..<height {
                    let line = cover.baseAddress! + y * width, own = values.baseAddress! + (y / cell + 1) * columns + 1
                    var x = 0, column = 0
                    while x < width {
                        let end = min(x + cell, width)
                        var total: Int32 = 0
                        while x < end {
                            total &+= Int32(line[x])
                            x += 1
                        }
                        own[column] += Float(total)
                        column += 1
                    }
                }
                let share = 1 / Float(cell * cell)
                for index in values.indices { values[index] *= share }
            }
        }
        // Three passes of a plain average over five cells are close to a bell.
        for _ in 0..<3 {
            values = Self.averaged(values, count: columns, lines: rows, step: 1, lineStep: columns)
            values = Self.averaged(values, count: rows, lines: columns, step: columns, lineStep: 1)
        }
        self.values = values
    }

    private static func averaged(_ values: [Float], count: Int, lines: Int, step: Int, lineStep: Int) -> [Float] {
        var result = values
        values.withUnsafeBufferPointer { values in
            result.withUnsafeMutableBufferPointer { result in
                for line in 0..<lines {
                    let start = line * lineStep
                    var total: Float = 0
                    for index in 0..<min(2, count) { total += values[start + index * step] }
                    for index in 0..<count {
                        if index + 2 < count { total += values[start + (index + 2) * step] }
                        if index >= 3 { total -= values[start + (index - 3) * step] }
                        result[start + index * step] = max(total, 0) / 5
                    }
                }
            }
        }
        return result
    }

    /// Writes a row of pixels' worth to `row`, from 0 to 255, the cells run into one another.
    func read(_ y: Int, into row: UnsafeMutablePointer<Float>, width: Int) {
        let size = Float(cell), place = (Float(y) + 0.5) / size + 0.5, first = min(max(Int(place), 0), rows - 2), down = place - Float(first)
        values.withUnsafeBufferPointer { values in
            let above = values.baseAddress! + first * columns, below = above + columns
            for x in 0..<width {
                let place = (Float(x) + 0.5) / size + 0.5, column = min(max(Int(place), 0), columns - 2), across = place - Float(column)
                let high = above[column] + (above[column + 1] - above[column]) * across, low = below[column] + (below[column + 1] - below[column]) * across
                row[x] = high + (low - high) * down
            }
        }
    }
}
