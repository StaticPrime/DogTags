import CoreGraphics
import Foundation

/// What's on the foil of a hologram fill: fine brushed lines, specks and facets, each where its seed puts it, in millimeters.
///
/// Changing any number here changes badges people have already printed.
enum IridescenceMarks {
    // MARK: Chance

    /// A number that only depends on what it's made from, the same on every Mac and forever.
    @inline(__always) static func mixed(_ value: UInt64) -> UInt64 {
        var value = value &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ value >> 30) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ value >> 27) &* 0x94D0_49BB_1331_11EB
        return value ^ value >> 31
    }

    @inline(__always) static func mixed(_ seed: UInt64, _ column: Int, _ row: Int) -> UInt64 {
        mixed(mixed(seed ^ UInt64(bitPattern: Int64(column))) ^ UInt64(bitPattern: Int64(row)))
    }

    static func start(_ seed: Int, _ texture: IridescenceTexture) -> UInt64 {
        let own: UInt64 = switch texture {
        case .smooth: 0
        case .brushed: 0x6272_7573_6865_6401
        case .sparkle: 0x7370_6172_6B6C_6502
        case .facets: 0x6661_6365_7473_0003
        }
        return mixed(UInt64(bitPattern: Int64(seed)) ^ own)
    }

    /// Ten bits or so of a number, from 0 to 1.
    @inline(__always) static func part(_ value: UInt64, _ shift: UInt64) -> Double { Double(value >> shift & 0x3FF) / 1023 }

    /// How far a mirror leans, across and down: anywhere in a circle a little larger than the light can be tilted.
    @inline(__always) static func slant(_ value: UInt64) -> (x: Double, y: Double) {
        let turn = part(value, 0) * 2 * .pi, reach = part(value, 10).squareRoot() * 1.3
        return (cos(turn) * reach, sin(turn) * reach)
    }

    /// How much of the light a mirror sends to the eye, from 0 to 1.
    @inline(__always) static func glint(_ slant: (x: Double, y: Double), _ tilt: CGVector, width: Double) -> Double {
        let x = slant.x - tilt.dx, y = slant.y - tilt.dy
        return exp(-(x * x + y * y) / (2 * width * width))
    }

    // MARK: Brushed

    /// Fine lines as rows, one under the other, each row lighter and darker along its length. Both ways it comes round again.
    enum Brush {
        static let rows = 1024, columns = 256
        /// How far apart rows and columns are, in millimeters. Lines are about three rows wide, two dots of a card printer.
        static let row = 0.06, column = 0.25

        /// Two sets of lines, from -127 to 127. What's seen turns from one to the other as the card is tilted.
        static func lines(seed: Int) -> (still: [Int8], turned: [Int8]) {
            let start = IridescenceMarks.start(seed, .brushed)
            return (lines(start), lines(IridescenceMarks.mixed(start ^ 1)))
        }

        private static func lines(_ seed: UInt64) -> [Int8] {
            // Lines, thicker ones and broad bands, each with its own number of rows, columns to a change along it, and strength.
            let sizes = [(rows: 1, length: 32, strength: 1.0), (rows: 4, length: 64, strength: 0.55), (rows: 16, length: 64, strength: 0.35)]
            var total = [Float](repeating: 0, count: rows * columns)
            for (order, size) in sizes.enumerated() {
                let own = IridescenceMarks.mixed(seed ^ UInt64(order + 2)), knots = columns / size.length, groups = rows / size.rows
                var group = [Float](repeating: 0, count: groups * columns)
                for line in 0..<groups {
                    let shift = Int(IridescenceMarks.mixed(own, -1, line) % UInt64(columns))
                    let values = (0..<knots).map { Float(IridescenceMarks.part(IridescenceMarks.mixed(own, $0, line), 0) * 2 - 1) * Float(size.strength) }
                    for column in 0..<columns {
                        let place = (column + shift) % columns, knot = place / size.length
                        let part = Float(place % size.length) / Float(size.length), smooth = part * part * (3 - 2 * part)
                        group[line * columns + column] = values[knot] * (1 - smooth) + values[(knot + 1) % knots] * smooth
                    }
                }
                for row in 0..<rows {
                    // Thick lines run into one another; thin ones are softened below.
                    let place = (Float(row) + 0.5) / Float(size.rows) - 0.5, first = Int(place.rounded(.down)), part = place - Float(first)
                    let above = (first + groups) % groups * columns, below = (first + 1) % groups * columns
                    for column in 0..<columns { total[row * columns + column] += group[above + column] * (1 - part) + group[below + column] * part }
                }
            }
            return (0..<rows * columns).map { index in
                let row = index / columns, column = index % columns
                func value(_ row: Int) -> Float { total[(row + rows) % rows * columns + column] }
                let soft = value(row - 1) * 0.27 + value(row) * 0.46 + value(row + 1) * 0.27
                return Int8(min(max(soft * 92, -127), 127).rounded())
            }
        }

        /// The lines as the light has them, from 0 (dark) over 128 (nothing) to 255.
        static func seen(_ lines: (still: [Int8], turned: [Int8]), turn: Double) -> [UInt8] {
            let still = Int32((cos(turn) * 256).rounded()), turned = Int32((sin(turn) * 256).rounded())
            return [UInt8](unsafeUninitializedCapacity: rows * columns) { seen, count in
                lines.still.withUnsafeBufferPointer { a in
                    lines.turned.withUnsafeBufferPointer { b in
                        for index in 0..<rows * columns {
                            seen[index] = UInt8(truncatingIfNeeded: min(max((Int32(a[index]) &* still &+ Int32(b[index]) &* turned) >> 8, -128), 127) &+ 128)
                        }
                    }
                }
                count = rows * columns
            }
        }

        /// What each of those does to a color (see `IridescenceColors.packed`).
        static func lights(strength: Double) -> [UInt32] {
            (0..<256).map { index in
                let value = Double(index - 128) / 127
                return IridescenceColors.packed(value * strength * (value > 0 ? 0.80 : 0.34))
            }
        }
    }

    // MARK: Facets

    /// A grid of small square mirrors standing on their corners. Both ways it comes round again.
    enum Facets {
        static let side = 64
        /// How large a mirror is, in millimeters.
        static let size = 2.6

        /// What a mirror does to what's there: which color it shows, how that runs across it, and its light.
        struct Facet {
            /// In rounds of the palette, 2³² to a round.
            var turn: UInt32 = 0
            /// The same over the mirror's own size, in 256ths of it.
            var across: UInt32 = 0
            var down: UInt32 = 0
            var light: UInt32 = 256
        }

        static func seen(seed: Int, strength: Double, tilt: CGVector) -> [Facet] {
            let start = IridescenceMarks.start(seed, .facets)
            return (0..<side * side).map { index in
                let value = IridescenceMarks.mixed(start, index % side, index / side), slant = IridescenceMarks.slant(value)
                let glint = IridescenceMarks.glint(slant, tilt, width: 0.42)
                let turn = (IridescenceMarks.part(value, 20) - 0.5) * 0.5 + 0.45 * (slant.x * tilt.dx + slant.y * tilt.dy)
                let dull = 0.10 + 0.22 * IridescenceMarks.part(value, 30)
                func rounds(_ value: Double) -> UInt32 { UInt32(truncatingIfNeeded: Int64((value * strength * 4_294_967_296).rounded())) }
                return Facet(turn: rounds(turn), across: rounds(slant.x * 0.16 / 256), down: rounds(slant.y * 0.16 / 256),
                             light: IridescenceColors.packed(strength * (0.78 * glint - dull * (1 - glint))))
            }
        }

        /// How much of a mirror shows, in 256ths, from one edge of it to the other: they're a hair apart, and at least a pixel or so.
        static func edges(pixel: Double) -> [UInt32] {
            let gap = min(max(0.09, pixel * 1.2) / size, 0.5)
            return (0..<256).map { index in
                let place = (Double(index) + 0.5) / 256, part = min(min(place, 1 - place) / gap, 1)
                return UInt32((part * part * (3 - 2 * part) * 256).rounded())
            }
        }
    }

    // MARK: Sparkle

    struct Speck {
        /// In millimeters, from the frame's corner.
        var x: Double
        var y: Double
        var radius: Double
        /// How much it covers of what's under it, from 0 to 1.
        var cover: Double
        /// How much of the light it sends to the eye, from 0 for a dull one, in a color of its own, to 1 for white.
        var glint: Double
        /// Which color of the palette it has in it, on from the one it's on, in rounds.
        var turn: Double
    }

    enum Specks {
        /// How far apart they are, about, and the largest one's radius, in millimeters.
        static let step = 0.52, largest = 0.28
        /// How far the points of a bright one reach, for its radius.
        static let flare = 3.6

        /// The speck in a square of the grid.
        @inline(__always) static func speck(_ start: UInt64, _ column: Int, _ row: Int, strength: Double, tilt: CGVector) -> Speck {
            let value = IridescenceMarks.mixed(start, column, row), more = IridescenceMarks.mixed(value)
            let glint = IridescenceMarks.glint(IridescenceMarks.slant(value), tilt, width: 0.36), size = IridescenceMarks.part(more, 0)
            let dull = 0.35 + 0.35 * IridescenceMarks.part(value, 40)
            return Speck(x: (Double(column) + IridescenceMarks.part(more, 10)) * step, y: (Double(row) + IridescenceMarks.part(more, 20)) * step,
                         radius: 0.105 + (largest - 0.105) * size * size * size, cover: min(strength * (dull + 2.2 * glint), 1), glint: glint,
                         turn: (IridescenceMarks.part(more, 30) - 0.5) * 0.6)
        }
    }
}
