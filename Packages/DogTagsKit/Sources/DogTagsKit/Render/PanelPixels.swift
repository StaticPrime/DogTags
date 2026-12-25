import CoreGraphics
import Foundation

/// Work on every dot of a picture for a printer. Pictures are 32 bits a dot, blue first and whatever is over it last, as
/// Core Graphics keeps them on a Mac, with rows from the top.
enum PanelPixels {
    /// How light a dot looks, from 0 to 255.
    @inline(__always) static func luma(_ dot: UInt32) -> Int {
        Int(((dot >> 16 & 0xFF) * 54 + (dot >> 8 & 0xFF) * 183 + (dot & 0xFF) * 19) >> 8)
    }

    @inline(__always) static func brightest(_ dot: UInt32) -> Int {
        Int(max(dot >> 16 & 0xFF, dot >> 8 & 0xFF, dot & 0xFF))
    }

    // MARK: Ink

    /// How light each dot of a drawing is.
    static func grays(of drawing: DotBuffer) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: drawing.count) { grays, count in
            for y in 0..<drawing.height {
                let row = drawing.row(y), start = y * drawing.width
                for x in 0..<drawing.width { grays[start + x] = UInt8(luma(row[x])) }
            }
            count = drawing.count
        }
    }

    /// Turns shades of gray into black and white dots, as many black ones as it's dark, by spreading each dot's error over the
    /// next ones (Floyd and Steinberg's way, one row left to right and the next right to left).
    ///
    /// Black, white and what's all but either stay as they are and pass no error on, so solid areas get no holes, white ones no
    /// specks, and their edges stay clean. A shade is taken as the share of dots left white. By light alone that prints a middle
    /// gray too pale, and the way melted resin spreads round each dot makes up for about that much.
    static func dither(_ grays: inout [UInt8], width: Int) {
        guard width > 0, !grays.isEmpty else { return }
        let height = grays.count / width
        // Room for a dot past each end.
        var here = [Int32](repeating: 0, count: width + 2), next = here
        grays.withUnsafeMutableBufferPointer { grays in
            for y in 0..<height {
                let row = grays.baseAddress! + y * width
                here.withUnsafeMutableBufferPointer { here in
                    next.withUnsafeMutableBufferPointer { next in
                        let step = y % 2 == 0 ? 1 : -1
                        var x = step > 0 ? 0 : width - 1, ahead: Int32 = 0
                        for _ in 0..<width {
                            let gray = Int32(row[x])
                            if gray <= 4 || gray >= 251 {
                                row[x] = gray <= 4 ? 0 : 255
                                ahead = 0
                            } else {
                                // Errors are kept in sixteenths.
                                let wanted = gray * 16 + here[x + 1] + ahead
                                let isWhite = wanted >= 2040
                                row[x] = isWhite ? 255 : 0
                                let error = wanted - (isWhite ? 4080 : 0)
                                ahead = error * 7 / 16
                                next[x + 1 - step] += error * 3 / 16
                                next[x + 1] += error * 5 / 16
                                next[x + 1 + step] += error / 16
                            }
                            x += step
                        }
                        for x in here.indices { here[x] = 0 }
                    }
                }
                swap(&here, &next)
            }
        }
    }

    /// The most of a picture that can be between black and white for it to count as neither.
    private static let mostBetween = 0.12

    /// Cuts a picture that's all but black and white (a logo, a signature) clean between the two: the shades along its edges
    /// would only make them ragged. One with real shades of gray is left alone. Says whether it was cut.
    @discardableResult static func sharpenIfTwoTone(_ context: CGContext) -> Bool {
        guard let dots = DotBuffer(context) else { return false }
        var between = 0, dark = 0, covered = 0
        for y in 0..<dots.height {
            let row = dots.row(y)
            for x in 0..<dots.width where row[x] >> 24 > 0 {
                let gray = luma(row[x]) + 255 - Int(row[x] >> 24)
                covered += 1
                if gray < 56 { dark += 1 } else if gray < 200 { between += 1 }
            }
        }
        // Thin strokes are nearly all edge, but there's little of them on what they're drawn on.
        guard dark > 0, Double(between) <= Double(max(covered, dots.count / 2)) * mostBetween, between < dark * 2 else { return false }
        for y in 0..<dots.height {
            let row = dots.row(y)
            for x in 0..<dots.width {
                let alpha = Int(row[x] >> 24)
                // On its own, whatever is see-through is left out of its lightness.
                row[x] = alpha < 128 ? 0 : luma(row[x]) * 2 >= alpha ? 0xFFFF_FFFF : 0xFF00_0000
            }
        }
        return true
    }

    /// Makes each dot of a drawing one that's all there, in shades of gray, or not there at all, by how much of it is covered.
    static func cutEdges(_ context: CGContext, coverage: Double) {
        guard let dots = DotBuffer(context) else { return }
        let least = max(Int(coverage * 255), 1)
        for y in 0..<dots.height {
            let row = dots.row(y)
            for x in 0..<dots.width {
                let alpha = Int(row[x] >> 24)
                row[x] = alpha < least ? 0 : 0xFF00_0000 | UInt32(min(luma(row[x]) * 255 / alpha, 255)) &* 0x0001_0101
            }
        }
    }

    // MARK: Color

    /// How much is added to each of a dot's three colors, by the brightest of them, so nothing is as dark as what a driver takes
    /// for resin.
    ///
    /// Black goes up to the rule's `lift`, and the shades above it make room by less and less, up to two and a half times as
    /// light, where nothing changes: so a photo's shadows keep their order and run on into the rest with no step. Adding the
    /// same to all three keeps a color's hue, and doesn't stir up the noise in a dark photo as multiplying them would.
    static func lifts(for rule: ResinRule) -> [UInt8] {
        let lift = Double(rule.lift), end = min(lift * 2.5, 255), room = end - lift
        return (0...255).map { value in
            let value = Double(value)
            guard value < end else { return 0 }
            guard room > 0 else { return UInt8(end - value) }
            let raised = lift + room * pow(value / end, end / room)
            return UInt8(min(max((raised - value).rounded(), 0), 255 - value))
        }
    }

    static func lift(_ dots: DotBuffer, by rule: ResinRule) {
        lifts(for: rule).withUnsafeBufferPointer { lifts in
            for y in 0..<dots.height {
                let row = dots.row(y)
                for x in 0..<dots.width { row[x] &+= UInt32(lifts[brightest(row[x])]) &* 0x0001_0101 }
            }
        }
    }

    /// Gives each dot the gray that's as light as it looks.
    static func turnGray(_ dots: DotBuffer) {
        for y in 0..<dots.height {
            let row = dots.row(y)
            for x in 0..<dots.width { row[x] = 0xFF00_0000 | UInt32(luma(row[x])) &* 0x0001_0101 }
        }
    }

    /// Makes every dot white.
    static func clear(_ dots: DotBuffer) {
        for y in 0..<dots.height { dots.row(y).update(repeating: 0xFFFF_FFFF, count: dots.width) }
    }

    /// The dots in a frame that's inside the bitmap, row after row, and putting them back.
    static func copy(_ frame: CGRect, of dots: DotBuffer) -> [UInt32] {
        (Int(frame.minY)..<Int(frame.maxY)).flatMap { UnsafeBufferPointer(start: dots.row($0) + Int(frame.minX), count: Int(frame.width)) }
    }

    static func paste(_ copy: [UInt32], in frame: CGRect, of dots: DotBuffer) {
        let width = Int(frame.width)
        for (index, dot) in copy.enumerated() { dots.row(Int(frame.minY) + index / width)[Int(frame.minX) + index % width] = dot }
    }

    /// Paints the dots where `ink` is black.
    static func paint(_ ink: [UInt8], _ color: UInt32, on dots: DotBuffer) {
        ink.withUnsafeBufferPointer { ink in
            for y in 0..<dots.height {
                let row = dots.row(y), start = y * dots.width
                for x in 0..<dots.width where ink[start + x] == 0 { row[x] = color }
            }
        }
    }

    // MARK: How it comes out

    /// The dots whose colors are all at or below `threshold`: 0 for them and 255 for the others.
    static func darkDots(of dots: DotBuffer, upTo threshold: Int) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: dots.count) { dark, count in
            for y in 0..<dots.height {
                let row = dots.row(y), start = y * dots.width
                for x in 0..<dots.width { dark[start + x] = brightest(row[x]) <= threshold ? 0 : 255 }
            }
            count = dots.count
        }
    }

    /// Spreads each dot into the ones around it: half of it stays, across and then down.
    static func soften(_ dots: DotBuffer) {
        // Two colors at a time, with room over each for the sum.
        let colors: UInt32 = 0x00FF_00FF, rounding: UInt32 = 0x0002_0002
        @inline(__always) func blend(_ before: UInt32, _ dot: UInt32, _ after: UInt32) -> UInt32 {
            let low = (before & colors) &+ (dot & colors) &* 2 &+ (after & colors) &+ rounding
            let high = (before >> 8 & colors) &+ (dot >> 8 & colors) &* 2 &+ (after >> 8 & colors) &+ rounding
            return (low >> 2 & colors) | (high >> 2 & colors) << 8
        }
        let width = dots.width, height = dots.height
        guard width > 1, height > 1 else { return }
        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: width * height) { across in
            for y in 0..<height {
                let row = dots.row(y), out = across.baseAddress! + y * width
                out[0] = blend(row[0], row[0], row[1])
                for x in 1..<width - 1 { out[x] = blend(row[x - 1], row[x], row[x + 1]) }
                out[width - 1] = blend(row[width - 2], row[width - 1], row[width - 1])
            }
            for y in 0..<height {
                let row = dots.row(y), here = across.baseAddress! + y * width
                let above = y > 0 ? here - width : here, below = y < height - 1 ? here + width : here
                for x in 0..<width { row[x] = blend(above[x], here[x], below[x]) }
            }
        }
    }

    /// Gives colors the shorter range dyes have: nothing darker than `darkest` (blue, green, red), which dark shades run up against
    /// softly and middle ones hardly notice, and `saturation` 256ths as far from gray.
    static func printInDye(_ dots: DotBuffer, darkest: (Int, Int, Int), saturation: Int) {
        func range(_ darkest: Int) -> [UInt8] {
            (0...255).map { value in
                let value = Double(value), floor = Double(darkest) * (1 - value / 255)
                return UInt8(min(max(hypot(value, floor).rounded(), 0), 255))
            }
        }
        let blues = range(darkest.0), greens = range(darkest.1), reds = range(darkest.2)
        blues.withUnsafeBufferPointer { blues in
            greens.withUnsafeBufferPointer { greens in
                reds.withUnsafeBufferPointer { reds in
                    for y in 0..<dots.height {
                        let row = dots.row(y)
                        for x in 0..<dots.width {
                            let dot = row[x]
                            // Most of most cards is bare.
                            if dot | 0xFF00_0000 == .max { continue }
                            let gray = luma(dot) * (256 - saturation)
                            let blue = blues[(Int(dot & 0xFF) * saturation + gray) >> 8]
                            let green = greens[(Int(dot >> 8 & 0xFF) * saturation + gray) >> 8]
                            let red = reds[(Int(dot >> 16 & 0xFF) * saturation + gray) >> 8]
                            row[x] = 0xFF00_0000 | UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue)
                        }
                    }
                }
            }
        }
    }

    // MARK: Pictures

    /// A picture of gray bytes.
    static func image(grays: [UInt8], width: Int) -> CGImage? {
        guard width > 0, let provider = CGDataProvider(data: Data(grays) as CFData), let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else {
            return nil
        }
        return CGImage(width: width, height: grays.count / width, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}

/// The dots of a bitmap being drawn in.
struct DotBuffer {
    let width: Int
    let height: Int
    private let rowBytes: Int
    private let base: UnsafeMutableRawPointer
    /// Keeps the memory there.
    private let context: CGContext

    init?(_ context: CGContext) {
        guard let base = context.data, context.bitsPerPixel == 32 else { return nil }
        self.context = context
        self.base = base
        width = context.width
        height = context.height
        rowBytes = context.bytesPerRow
    }

    var count: Int { width * height }

    /// A row's dots, counting from the top.
    @inline(__always) func row(_ y: Int) -> UnsafeMutablePointer<UInt32> {
        (base + y * rowBytes).assumingMemoryBound(to: UInt32.self)
    }
}
