import CoreGraphics
import Foundation

/// What a pattern's lines are worked out from: its settings, with everything a damaged file can hold put right, and its frame.
///
/// **What's worked out from one never changes.** A badge printed in three years has to match today's, so there's no system randomness,
/// no date and no hash in it, and `PatternLockTests` holds every kind to what it was. A better looking pattern is a new kind.
struct PatternShape: Hashable, Sendable {
    let kind: PatternKind
    /// The frame, in millimeters.
    let width: Double
    let height: Double
    /// How thick the lines are, in millimeters.
    let lineWidth: Double
    let spacing: Double
    let depth: Double
    let repeats: Int
    /// In radians, clockwise.
    let angle: Double
    let seed: Int

    /// The least from one line to the next, in millimeters: finer than any card printer's dots.
    static let leastSpacing = 0.05

    /// The narrowest frame that has a pattern in it, in millimeters. No printer could show one in less.
    static let leastSize = 0.001

    /// Nil when there's nothing to draw: a frame or a line of no size, or of one that isn't a number.
    init?(_ pattern: PatternContent, size: CGSize) {
        let usual = PatternContent(kind: pattern.kind), kind = pattern.kind
        let width = Double(size.width), height = Double(size.height)
        guard width.isFinite, height.isFinite, width >= Self.leastSize, height >= Self.leastSize else { return nil }
        self.kind = kind
        self.width = min(width, DecodingLimits.length.upperBound)
        self.height = min(height, DecodingLimits.length.upperBound)
        // What a kind has no use for is left out, so changing it draws nothing again.
        let line = pattern.lineWidth.isFinite ? DecodingLimits.clamp(pattern.lineWidth, to: DecodingLimits.thickness) : usual.lineWidth
        guard line > 0 || !kind.usesLineWidth else { return nil }
        lineWidth = kind.usesLineWidth ? Units.millimeters(fromPoints: line) : 0
        spacing = max(pattern.spacing.isFinite ? min(pattern.spacing, DecodingLimits.length.upperBound) : usual.spacing, Self.leastSpacing)
        depth = kind.usesDepth ? RenderPaint.unitValue(pattern.depth, or: usual.depth) : 0
        repeats = kind.usesRepeats ? min(max(pattern.repeats, PatternContent.repeatLimits.lowerBound), PatternContent.repeatLimits.upperBound) : 1
        angle = kind.usesAngle ? DecodingLimits.angle(pattern.angle.isFinite ? pattern.angle : usual.angle) * .pi / 180 : 0
        seed = kind.usesSeed ? pattern.seed : 0
    }

    var center: PatternPoint { PatternPoint(width / 2, height / 2) }
    var shortEdge: Double { min(width, height) }

    /// How far in from the frame's edges lines that stay inside it are kept, so their thickness does too.
    var margin: Double { min(lineWidth / 2, shortEdge / 4) }

    /// The lines of the kinds made of them.
    var curves: [PatternCurve] {
        switch kind {
        case .fineLines: fineLines
        case .rosette: rosette
        case .ribbon: ribbon
        case .frame: border
        case .rays: rays
        case .words, .copyMark: []
        }
    }

    /// A pattern's own choices, by its seed.
    var dice: PatternDice {
        // Numbers of their own: the order of a list in the code can change.
        let number: UInt64 = switch kind {
        case .fineLines: 1
        case .rosette: 2
        case .ribbon: 3
        case .frame: 4
        case .rays: 5
        case .words: 6
        case .copyMark: 7
        }
        return PatternDice(seed: UInt64(bitPattern: Int64(seed)), stream: number)
    }
}

typealias PatternPoint = SIMD2<Double>

/// The most a pattern is made of, so the finest one on the largest card is still drawn in a moment. Past it the lines are spread out.
enum PatternLimits {
    static let lines = 1200
    /// In all of a pattern's lines.
    static let points = 160_000
    /// Along one line.
    static let waves = 600.0
    static let words = 12_000
    /// In all the outlines of a pattern's words.
    static let outlines = 400_000
    /// The squares of a copy mark, each with a dot in it or four.
    static let cells = 60_000
}

/// Numbers that look random and are the same on every Mac, always: Steele, Lea and Flood's SplitMix64.
struct PatternDice {
    private var state: UInt64

    init(seed: UInt64, stream: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 ^ stream &* 0xD1B5_4A32_D192_ED03
        // Seeds next to each other have to start far apart.
        for _ in 0..<2 { _ = next() }
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ mixed >> 30) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ mixed >> 27) &* 0x94D0_49BB_1331_11EB
        return mixed ^ mixed >> 31
    }

    /// From 0 to 1, without 1.
    mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }

    mutating func number(_ range: ClosedRange<Double>) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * unit() }

    mutating func whole(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }

    /// 1 or -1.
    mutating func sign() -> Double { next() & 1 == 0 ? 1 : -1 }

    /// Part of a whole turn, in radians.
    mutating func turn() -> Double { unit() * 2 * .pi }
}

/// A line of a pattern: points along it, close enough together that a smooth curve through them is the one that's meant, and which way it
/// runs at each.
struct PatternCurve: Sendable {
    let points: [PatternPoint]
    /// How far the line goes from one point to the next, going by each point alone.
    let steps: [PatternPoint]
    let isClosed: Bool

    /// - Parameters:
    ///   - count: How many pieces the line is made of.
    ///   - point: Where the line is, from 0 at its start to 1 at its end. It's asked for a little before and after them too, which for a
    ///     closed line is the other end of it.
    init(pieces count: Int, isClosed: Bool = false, point: (Double) -> PatternPoint) {
        let count = max(count, isClosed ? 3 : 1), length = Double(count)
        var around: [PatternPoint] = []
        around.reserveCapacity(count + 5)
        for index in -2...(count + 2) {
            // A closed line ends on just the point it started from.
            let index = isClosed ? (index + count) % count : index
            around.append(point(Double(index) / length))
        }
        let kept = isClosed ? count : count + 1
        var steps: [PatternPoint] = []
        steps.reserveCapacity(kept)
        for index in 2..<kept + 2 {
            let near = around[index + 1] - around[index - 1], far = around[index + 2] - around[index - 2]
            steps.append((near * 8 - far) / 12)
        }
        points = Array(around[2..<kept + 2])
        self.steps = steps
        self.isClosed = isClosed
    }

    /// How many times a line that loops can go back and forth across the box around it and still be drawn as one, and how many pieces are
    /// drawn at once of one that does so more often. In a frame that's all but flat its loops lie over each other by the hundred, and
    /// Core Graphics takes many seconds to work out where they all cross.
    private static let mostCrossings = 12.0, piecesAtOnce = 120

    var path: CGPath { points.isEmpty ? CGMutablePath() : path(0..<pieces) }

    private var pieces: Int { isClosed ? points.count : points.count - 1 }

    /// A line that loops, whole or a run at a time.
    var runs: [CGPath] {
        let count = pieces
        guard let first = points.first, count > Self.piecesAtOnce else { return [path] }
        var least = first, most = first, way = PatternPoint(0, 0)
        for index in 0..<count {
            let one = points[index], other = points[(index + 1) % points.count]
            (least, most) = (PatternPoint(min(least.x, other.x), min(least.y, other.y)), PatternPoint(max(most.x, other.x), max(most.y, other.y)))
            way = way + PatternPoint(abs(other.x - one.x), abs(other.y - one.y))
        }
        let box = most - least
        guard way.x > box.x * Self.mostCrossings || way.y > box.y * Self.mostCrossings else { return [path] }
        return stride(from: 0, to: count, by: Self.piecesAtOnce).map { path($0..<min($0 + Self.piecesAtOnce, count)) }
    }

    /// Some of its pieces.
    private func path(_ pieces: Range<Int>) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(points[pieces.lowerBound]))
        for start in pieces {
            let end = (start + 1) % points.count
            path.addCurve(to: CGPoint(points[end]), control1: CGPoint(points[start] + steps[start] / 3), control2: CGPoint(points[end] - steps[end] / 3))
        }
        if isClosed, pieces.count == points.count { path.closeSubpath() }
        return path
    }
}

extension CGPoint {
    init(_ point: PatternPoint) { self.init(x: point.x, y: point.y) }
}

extension PatternShape {
    /// How many pieces a line with so many waves in it needs to be smooth.
    func pieces(waves: Double) -> Int { Int((min(max(waves, 1.2), PatternLimits.waves) * 10).rounded(.up)) }

    /// How many lines go side by side, `wanted` if that many of so many pieces can be drawn.
    func lineCount(_ wanted: Double, pieces: Int, share: Double = 1) -> Int {
        let most = min(Double(PatternLimits.lines), Double(PatternLimits.points) / Double(max(pieces, 1))) * share
        return max(Int(min(wanted, most)), 1)
    }
}
