import CoreGraphics
import Foundation

/// A number that runs evenly across a surface: which color a place has, which line it's on.
struct IridescenceRun: Hashable {
    var x: Double
    var y: Double
    var start: Double

    func callAsFunction(_ place: CGPoint) -> Double { start + x * place.x + y * place.y }

    /// The same number for places given in another space, which `transform` takes to this one's.
    func through(_ transform: CGAffineTransform) -> IridescenceRun {
        IridescenceRun(x: x * transform.a + y * transform.b, y: x * transform.c + y * transform.d, start: self(CGPoint(x: transform.tx, y: transform.ty)))
    }

    /// How much it changes over one unit across and one down.
    var spread: Double { abs(x) + abs(y) }
}

/// Where everything in a hologram fill goes in its frame, in the light it's in. All of it is in rounds of whatever it's about: colors, streaks of
/// light, and textures, which come round again too.
struct IridescenceLayout: Hashable {
    let frame: CGRect
    let tilt: CGVector
    /// How much larger than usual a texture is: more than 1 only in a frame far larger than any card, so there's never more of it than can be drawn.
    let scale: Double
    let colors: IridescenceRun
    let light: IridescenceRun
    /// Along the brushed lines, and across them.
    let along: IridescenceRun
    let across: IridescenceRun
    /// The mirrors' two directions.
    let facetsAcross: IridescenceRun
    let facetsDown: IridescenceRun
    /// How far the brushed lines have turned from one set to the other.
    let brushTurn: Double

    init(_ iridescence: Iridescence, frame: CGRect, light seen: RenderLight) {
        func finite(_ value: Double, or other: Double = 0) -> Double { value.isFinite ? value : other }
        let frame = CGRect(x: finite(frame.minX), y: finite(frame.minY), width: finite(frame.width), height: finite(frame.height))
        self.frame = frame
        let tilt = seen.tilt
        self.tilt = tilt
        let bands = min(max(finite(iridescence.bands, or: 1), Iridescence.bandLimits.lowerBound), Iridescence.bandLimits.upperBound)
        let degrees = finite(iridescence.angle).truncatingRemainder(dividingBy: 360)

        /// From 0 to `rounds` across the frame in a direction, as a gradient runs, less `shift`. `across` is how much the tilt across it counts.
        func run(_ degrees: Double, rounds: Double, moving speed: Double, _ across: Double) -> IridescenceRun {
            let radians = degrees * .pi / 180, dx = cos(radians), dy = sin(radians)
            let length = max(abs(dx) * frame.width + abs(dy) * frame.height, 1e-3), step = rounds / length
            // What's tilted toward the light moves the way it's tilted.
            let shift = speed * (tilt.dx * dx + tilt.dy * dy) + across * (tilt.dy * dx - tilt.dx * dy)
            return IridescenceRun(x: dx * step, y: dy * step, start: rounds / 2 - shift - (frame.midX * dx + frame.midY * dy) * step)
        }
        colors = run(degrees, rounds: bands, moving: 0.85, 0.30)
        // The streaks cross the colors at a slant, so no two places are alike.
        light = run(degrees + 17, rounds: (1.1 + bands * 0.7) / IridescenceColors.streaksInRound, moving: 1.5 / IridescenceColors.streaksInRound,
                    0.5 / IridescenceColors.streaksInRound)

        let scale = max((frame.width * frame.height).squareRoot() / 250, max(frame.width, frame.height) / 1000, 1)
        self.scale = scale
        /// Even steps of `size` millimeters from the frame's corner, `count` to a round.
        func steps(_ degrees: Double, _ size: Double, _ count: Int) -> IridescenceRun {
            let radians = degrees * .pi / 180, step = 1 / (size * scale * Double(count)), dx = cos(radians) * step, dy = sin(radians) * step
            return IridescenceRun(x: dx, y: dy, start: -(frame.minX * dx + frame.minY * dy))
        }
        along = steps(degrees, IridescenceMarks.Brush.column, IridescenceMarks.Brush.columns)
        across = steps(degrees + 90, IridescenceMarks.Brush.row, IridescenceMarks.Brush.rows)
        facetsAcross = steps(45, IridescenceMarks.Facets.size, IridescenceMarks.Facets.side)
        facetsDown = steps(135, IridescenceMarks.Facets.size, IridescenceMarks.Facets.side)
        let radians = degrees * .pi / 180, dx = cos(radians), dy = sin(radians)
        brushTurn = 2.4 * (tilt.dx * dx + tilt.dy * dy) + 1.2 * (tilt.dy * dx - tilt.dx * dy)
    }
}

extension RenderLight {
    /// How far the card is tilted, each way from -1 to 1. Any other light finds it held still.
    var tilt: CGVector {
        guard case let .tilted(across, down) = self else { return .zero }
        func kept(_ value: Double) -> Double { value.isFinite ? min(max(value, -1), 1) + 0 : 0 }
        return CGVector(dx: kept(across), dy: kept(down))
    }
}

/// Makes the pixels of a hologram fill.
struct IridescenceRaster {
    /// What's in the picture.
    enum Part: Hashable {
        /// All of it, nothing see-through.
        case whole
        /// Just the facets, to go over the colors.
        case facets
        /// Just the brushed lines or the specks, to go over the light.
        case marks
    }

    let iridescence: Iridescence
    let layout: IridescenceLayout
    let part: Part
    let width: Int
    let height: Int
    /// From the picture's pixels, counted from its top-left corner, to the frame's space.
    let transform: CGAffineTransform

    /// The texture, or smooth when it's too weak to see.
    var texture: IridescenceTexture { Self.texture(of: iridescence) }

    static func texture(of iridescence: Iridescence) -> IridescenceTexture { strength(of: iridescence) > 0.004 ? iridescence.texture : .smooth }
    static func strength(of iridescence: Iridescence) -> Double { RenderPaint.unitValue(iridescence.strength, or: 0) }

    /// Rows made at a time, each lot by whichever processor is free.
    private static let rowsAtOnce = 48

    func image() -> CGImage? {
        let count = width * height
        guard width > 0, height > 0, count <= 1 << 26 else { return nil }
        let pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: count)
        paint(pixels)
        let info = CGImageAlphaInfo.premultipliedFirst, opaque = CGImageAlphaInfo.noneSkipFirst
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: count * 4, releaseData: { _, data, _ in data.deallocate() }) else {
            pixels.deallocate()
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: RenderPaint.sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: (part == .whole ? opaque : info).rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: part != .whole, intent: .defaultIntent)
    }

    private func paint(_ pixels: UnsafeMutablePointer<UInt32>) {
        let texture = part == .whole ? texture : part == .facets ? .facets : iridescence.texture
        let tables = Tables(self, texture)
        // Each lot writes its own rows and nothing else.
        nonisolated(unsafe) let pixels = pixels
        @Sendable func paint(_ lot: Int) {
            self.paint(lot * Self.rowsAtOnce..<min((lot + 1) * Self.rowsAtOnce, height), texture, tables, pixels)
        }
        let lots = (height + Self.rowsAtOnce - 1) / Self.rowsAtOnce
        if width * height > 60_000 {
            DispatchQueue.concurrentPerform(iterations: lots, execute: paint)
        } else {
            for lot in 0..<lots { paint(lot) }
        }
    }

    /// What every row looks things up in. Nothing changes them once they're made.
    private final class Tables: @unchecked Sendable {
        let colors: UnsafeBufferPointer<UInt32>
        let lights: UnsafeBufferPointer<UInt32>
        let seen: UnsafeBufferPointer<UInt8>
        let brushed: UnsafeBufferPointer<UInt32>
        let facets: UnsafeBufferPointer<IridescenceMarks.Facets.Facet>
        let edges: UnsafeBufferPointer<UInt32>

        init(_ raster: IridescenceRaster, _ texture: IridescenceTexture) {
            let shine = raster.iridescence, layout = raster.layout, transform = raster.transform, strength = IridescenceRaster.strength(of: shine)
            let pixel = abs(transform.a * transform.d - transform.b * transform.c).squareRoot()
            colors = Self.kept(IridescenceColors.table(shine.palette, spread: layout.colors.through(transform).spread))
            lights = Self.kept(IridescenceColors.lights(shine.palette, spread: layout.light.through(transform).spread))
            let isBrushed = texture == .brushed, isFaceted = texture == .facets
            seen = Self.kept(isBrushed ? IridescenceMarks.Brush.seen(IridescenceCache.shared.lines(seed: shine.seed), turn: layout.brushTurn) : [])
            brushed = Self.kept(isBrushed ? IridescenceMarks.Brush.lights(strength: strength) : [])
            facets = Self.kept(isFaceted ? IridescenceMarks.Facets.seen(seed: shine.seed, strength: strength, tilt: layout.tilt) : [])
            edges = Self.kept(isFaceted ? IridescenceMarks.Facets.edges(pixel: pixel / layout.scale) : [])
        }

        deinit {
            colors.deallocate()
            lights.deallocate()
            seen.deallocate()
            brushed.deallocate()
            facets.deallocate()
            edges.deallocate()
        }

        private static func kept<Element>(_ values: [Element]) -> UnsafeBufferPointer<Element> {
            let buffer = UnsafeMutableBufferPointer<Element>.allocate(capacity: values.count)
            _ = buffer.initialize(from: values)
            return UnsafeBufferPointer(buffer)
        }
    }

    // MARK: Rows

    /// Rounds as a whole number that comes round by itself, 2³² to a round.
    private static func turns(_ rounds: Double) -> UInt32 {
        guard rounds.isFinite else { return 0 }
        return UInt32(truncatingIfNeeded: Int64(((rounds - rounds.rounded(.down)) * 4_294_967_296).rounded()))
    }

    /// A run along a row of pixels: where it is at the first one's middle, and its step.
    private struct Along {
        var place: UInt32
        let step: UInt32

        init(_ run: IridescenceRun, row: Int) {
            place = turns(run(CGPoint(x: 0.5, y: Double(row) + 0.5)))
            step = turns(run.x)
        }
    }

    private func paint(_ rows: Range<Int>, _ texture: IridescenceTexture, _ tables: Tables, _ pixels: UnsafeMutablePointer<UInt32>) {
        let colors = layout.colors.through(transform), light = layout.light.through(transform)
        let isWhole = part == .whole
        for row in rows {
            let line = pixels + row * width
            var color = Along(colors, row: row), lit = Along(light, row: row)
            switch texture {
            case .smooth, .sparkle:
                guard isWhole else {
                    line.initialize(repeating: 0, count: width)
                    continue
                }
                for x in 0..<width {
                    line[x] = Self.shine(tables.colors[Int(color.place >> 22)], tables.lights[Int(lit.place >> 20)])
                    color.place &+= color.step
                    lit.place &+= lit.step
                }
            case .brushed:
                var along = Along(layout.along.through(transform), row: row), across = Along(layout.across.through(transform), row: row)
                for x in 0..<width {
                    let column = Int(along.place >> 24), first = Int(across.place >> 22), part = across.place >> 14 & 0xFF
                    let above = UInt32(tables.seen[first << 8 | column]), below = UInt32(tables.seen[((first &+ 1) & 1023) << 8 | column])
                    let brushed = tables.brushed[Int((above &* (256 &- part) &+ below &* part) >> 8)]
                    if isWhole {
                        line[x] = Self.shine(Self.shine(tables.colors[Int(color.place >> 22)], tables.lights[Int(lit.place >> 20)]), brushed)
                        color.place &+= color.step
                        lit.place &+= lit.step
                    } else {
                        let cover = 256 &- (brushed & 0x1FF)
                        line[x] = min(cover, 255) << 24 | (brushed >> 16) &* 0x01_0101
                    }
                    along.place &+= along.step
                    across.place &+= across.step
                }
            case .facets:
                var across = Along(layout.facetsAcross.through(transform), row: row), down = Along(layout.facetsDown.through(transform), row: row)
                for x in 0..<width {
                    let facet = tables.facets[Int((down.place >> 26) << 6 | across.place >> 26)]
                    let i = across.place >> 18 & 0xFF, j = down.place >> 18 & 0xFF
                    let shown = (tables.edges[Int(i)] &* tables.edges[Int(j)]) >> 8
                    let turn = color.place &+ facet.turn &+ (i &- 128) &* facet.across &+ (j &- 128) &* facet.down
                    let mirror = Self.shine(tables.colors[Int(turn >> 22)], facet.light)
                    if isWhole {
                        line[x] = Self.shine(Self.mix(tables.colors[Int(color.place >> 22)], mirror, shown), tables.lights[Int(lit.place >> 20)])
                        lit.place &+= lit.step
                    } else {
                        line[x] = Self.mix(0, mirror, shown)
                    }
                    color.place &+= color.step
                    across.place &+= across.step
                    down.place &+= down.step
                }
            }
        }
        if texture == .sparkle { paintSpecks(rows, tables, pixels) }
    }

    /// A color in some light (see `IridescenceColors.packed`).
    @inline(__always) private static func shine(_ color: UInt32, _ light: UInt32) -> UInt32 {
        let keep = light & 0x1FF, added = light >> 16
        let redBlue = ((color & 0xFF_00FF) &* keep) >> 8 & 0xFF_00FF, green = ((color >> 8 & 0xFF) &* keep) >> 8
        return 0xFF00_0000 | (redBlue &+ added &* 0x1_0001) | (green &+ added) << 8
    }

    /// `part` 256ths of a premultiplied color over another.
    @inline(__always) private static func mix(_ under: UInt32, _ over: UInt32, _ part: UInt32) -> UInt32 {
        let rest = 256 &- part
        let low = ((under & 0xFF_00FF) &* rest &+ (over & 0xFF_00FF) &* part) >> 8 & 0xFF_00FF
        let high = ((under >> 8 & 0xFF_00FF) &* rest &+ (over >> 8 & 0xFF_00FF) &* part) & 0xFF00_FF00
        return low | high
    }

    // MARK: Specks

    private func paintSpecks(_ rows: Range<Int>, _ tables: Tables, _ pixels: UnsafeMutablePointer<UInt32>) {
        typealias Specks = IridescenceMarks.Specks
        let determinant = transform.a * transform.d - transform.b * transform.c, scale = layout.scale
        guard abs(determinant) > 1e-12, abs(determinant).isFinite else { return }
        let toPixels = transform.inverted(), pixel = abs(determinant).squareRoot(), start = IridescenceMarks.start(iridescence.seed, .sparkle)
        let strength = Self.strength(of: iridescence), reach = Specks.largest * Specks.flare * scale + pixel
        // The squares of the grid that these rows are over.
        let corners = [CGPoint(x: 0, y: rows.lowerBound), CGPoint(x: width, y: rows.lowerBound), CGPoint(x: 0, y: rows.upperBound), CGPoint(x: width, y: rows.upperBound)]
            .map { $0.applying(transform) }
        let step = Specks.step * scale
        func square(_ value: Double) -> Int { Int(min(max((value / step).rounded(.down), -1e8), 1e8)) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let columns = square(xs.min()! - reach - frame.minX)...square(xs.max()! + reach - frame.minX)
        let lines = square(ys.min()! - reach - frame.minY)...square(ys.max()! + reach - frame.minY)
        // There are always several pixels to a square, but for a transform no badge has.
        guard Double(columns.count) * Double(lines.count) < Double(width * rows.count) + 10_000 else { return }
        for line in lines {
            for column in columns {
                let speck = Specks.speck(start, column, line, strength: strength, tilt: layout.tilt)
                paint(speck, middle: CGPoint(x: frame.minX + speck.x * scale, y: frame.minY + speck.y * scale), pixel: pixel, toPixels, rows, tables, pixels)
            }
        }
    }

    private var frame: CGRect { layout.frame }

    private func paint(_ speck: IridescenceMarks.Speck, middle: CGPoint, pixel: Double, _ toPixels: CGAffineTransform, _ rows: Range<Int>, _ tables: Tables,
                       _ pixels: UnsafeMutablePointer<UInt32>) {
        // One smaller than a pixel covers just part of it.
        let own = speck.radius * layout.scale, radius = max(own, pixel * 0.6), strength = speck.cover * (own / radius) * (own / radius)
        // The largest ones get four thin points as they light up.
        let flare = speck.radius > 0.17 ? min(max(speck.glint * 2.5 - 0.75, 0), 1) : 0, isStar = flare > 0, star = radius * IridescenceMarks.Specks.flare
        let place = middle.applying(toPixels), reach = (isStar ? star : radius * 1.15) / pixel + 1
        // A stretched picture's pixels aren't square; the few places that is so, the reach is a little generous.
        let stretch = max(hypot(toPixels.a, toPixels.b), hypot(toPixels.c, toPixels.d)) * pixel
        let across = clamped(place.x - reach * stretch, place.x + reach * stretch, 0..<width), down = clamped(place.y - reach * stretch, place.y + reach * stretch, rows)
        guard !across.isEmpty, !down.isEmpty else { return }
        let rounds = layout.colors(middle) + speck.turn, color = tables.colors[Int(Self.turns(rounds) >> 22)]
        // A dull one is a darker shade of its color.
        let light = min(speck.glint * 1.6, 1), tint = Self.mix(Self.shine(color, UInt32(256 - 34 * (1 - light))), 0xFFFF_FFFF, UInt32(light * 256))
        let soft = radius * 0.6
        for y in down {
            let row = pixels + y * width
            for x in across {
                let dx = Double(x) + 0.5 - place.x, dy = Double(y) + 0.5 - place.y
                let mx = transform.a * dx + transform.c * dy, my = transform.b * dx + transform.d * dy
                let away = (mx * mx + my * my).squareRoot()
                var cover = min(max((radius * 1.15 - away) / soft, 0), 1)
                cover = cover * cover * (3 - 2 * cover)
                if isStar {
                    let point = 1 - ((abs(mx) / star).squareRoot() + (abs(my) / star).squareRoot())
                    cover = max(cover, min(max(point * 2.2, 0), 1) * flare)
                }
                guard cover > 0 else { continue }
                row[x] = Self.mix(row[x], tint, UInt32(cover * strength * 256))
            }
        }
    }

    private func clamped(_ low: Double, _ high: Double, _ range: Range<Int>) -> Range<Int> {
        guard low.isFinite, high.isFinite else { return 0..<0 }
        let first = Int(min(max(low.rounded(.down), Double(range.lowerBound)), Double(range.upperBound)))
        return first..<max(first, Int(min(max(high.rounded(.up), Double(range.lowerBound)), Double(range.upperBound))))
    }
}
