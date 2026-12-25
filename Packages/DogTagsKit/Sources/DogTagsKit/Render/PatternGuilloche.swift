import Foundation

// Guilloches: many copies of one wave, each a little further along than the last, weaving between two edges. An engraver's lathe draws
// them in one go, and nobody can by hand.

/// How the lines of a ribbon lie across it, from -1 at one edge to 1 at the other, by how many loops they've come along it.
///
/// Two strands wind round each other, crossing between one loop and the next, and in some there's a third down the middle.
private struct PatternBraid {
    struct Strand {
        /// How far it swings from the middle to either side, and which first.
        var sway: Double
        /// Half its own width.
        var half: Double
        /// How many times each line crosses it and comes back, for each loop: a whole number of halves.
        var weaves: Double
        /// How many lines there are.
        var lines: Int
    }

    var strands: [Strand]
    /// How much thinner a strand is where the two cross.
    var pinch: Double
    /// How round the lines are where they turn.
    var roundness: Double

    /// The most times a line crosses its strand and comes back in a loop, and at least once.
    var waves: Double { strands.map(\.weaves).reduce(1, max) }

    /// - Parameters:
    ///   - half: Half the ribbon's width, in millimeters.
    ///   - loop: The length of a loop, and how many there are.
    init(_ shape: PatternShape, half: Double, loop: Double, loops: Double, dice: inout PatternDice) {
        let sway = 0.56 * shape.depth, thick = 1 - sway
        let tightness = dice.number(2.6...4.4), hasCore = dice.next() & 1 == 0, coreHalf = dice.number(0.16...0.3), coreTightness = dice.number(3...5)
        pinch = dice.number(0.1...0.45)
        roundness = dice.number(0...0.5)
        let spacing = shape.spacing
        func strand(_ sway: Double, _ part: Double, _ tightness: Double) -> Strand {
            let tall = part * half
            // A wave about as long as it's tall looks round, whatever the size of the loops.
            // But on a ribbon that's very long and thin, no more of them than can be drawn smoothly.
            let weaves = max(min((loop / (tightness * tall) * 2).rounded(), (PatternLimits.waves * 2 / loops).rounded(.down)), 1) / 2
            // From one line to the next along the ribbon and across it, for each line there is.
            let along = loop / weaves, across = 2 * .pi * tall
            let lines = 1 / (spacing * (1 / (along * along) + 1 / (across * across)).squareRoot())
            // An even number, so that at the ends every line going up meets one coming down.
            let pieces = Double(shape.pieces(waves: 1)) * weaves * loops
            let most = min(Double(PatternLimits.lines), Double(PatternLimits.points) / pieces) / 9
            return Strand(sway: sway, half: part, weaves: weaves, lines: max(Int((min(lines, most) / 2).rounded()) * 2, 4))
        }
        strands = [strand(sway, thick, tightness), strand(-sway, thick, tightness)]
        if hasCore, shape.depth > 0.25 { strands.append(strand(0, coreHalf, coreTightness)) }
    }

    /// Where a line is: how far across the ribbon, and how far to move it along it as a part of a loop.
    ///
    /// - Parameter line: Its number among the strand's. One between two whole numbers is between those two lines.
    func place(_ strand: Strand, line: Double, loops: Double) -> (across: Double, along: Double) {
        let phase = 2 * Double.pi * (strand.weaves * loops + line / Double(strand.lines))
        let half = strand.half * (1 - pinch * (1 + cos(2 * .pi * loops)) / 2)
        return (strand.sway * sin(.pi * loops) + half * sin(phase), roundness * cos(phase) / (2 * .pi * strand.weaves))
    }

    /// The lines of a braid that's joined end to end, `loops` long.
    ///
    /// - Parameters:
    ///   - pieces: How many a line is made of, once round.
    ///   - loop: How many loops there have been by so much of the way round, from 0 to 1.
    ///   - point: Where so much of the way round is, which can be a little before or after it, and so far across.
    func closed(loops: Int, pieces: Int, loop: (Double) -> Double, point: (Double, Double) -> PatternPoint) -> [PatternCurve] {
        strands.enumerated().flatMap { index, strand -> [PatternCurve] in
            // The two strands' lines go between each other's. After an odd number of loops one strand goes on as the other, so there each
            // line moves over by half the way to the next as it goes round, and after going round twice it's where the next one starts.
            let isSwapped = index < 2 && loops % 2 == 1
            if isSwapped, index == 1 { return [] }
            let isHalf = (strand.weaves * Double(loops)).truncatingRemainder(dividingBy: 1) != 0, laps = isSwapped || isHalf ? 2 : 1
            // Going round twice, half as many lines are all of them.
            let own = isSwapped || !isHalf ? strand.lines : strand.lines / 2
            return (0..<own).map { line in
                PatternCurve(pieces: pieces * laps, isClosed: !isSwapped) { part in
                    let gone = part * Double(laps), lap = gone.rounded(.down), round = gone - lap
                    let number = Double(line) + (isSwapped ? gone / 2 : Double(index) / 2)
                    let place = place(strand, line: number, loops: loop(round) + lap * Double(loops))
                    return point(round + place.along / Double(loops), place.across)
                }
            }
        }
    }
}

extension PatternShape {
    /// A braid from one end of the frame to the other, along its longer edges. At the ends each line going up meets one coming down.
    var ribbon: [PatternCurve] {
        var dice = dice
        let isTall = height > width, length = max(width, height) - margin * 2, half = shortEdge / 2 - margin
        let loops = Double(repeats), braid = PatternBraid(self, half: half, loop: length / loops, loops: loops, dice: &dice)
        return braid.strands.enumerated().flatMap { index, strand in
            let pieces = pieces(waves: loops * max(strand.weaves, 1))
            return (0..<strand.lines).map { line in
                PatternCurve(pieces: pieces) { part in
                    let place = braid.place(strand, line: Double(line) + (index == 1 ? 0 : 0.5), loops: part * loops)
                    // The ends stay where they are.
                    let hold = min(max(min(part, 1 - part) * loops * 2, 0), 1), eased = hold * hold * (3 - 2 * hold)
                    let along = part * length + place.along * eased * length / loops - length / 2, across = place.across * half
                    return center + (isTall ? PatternPoint(-across, along) : PatternPoint(along, across))
                }
            }
        }
    }

    /// A braid all the way round the inside of the frame. Each corner is in the middle of a loop, so all four are alike.
    var border: [PatternCurve] {
        var dice = dice
        let half = min(shortEdge * 0.062, 7), track = PatternTrack(shape: self, half: half, loops: repeats)
        let braid = PatternBraid(self, half: half, loop: track.length / Double(repeats), loops: Double(repeats), dice: &dice)
        return braid.closed(loops: repeats, pieces: pieces(waves: Double(repeats) * braid.waves + 8), loop: { track.loops(at: $0) + 0.5 }) { round, across in
            let place = track.place(round)
            return place.point + place.out * (across * half)
        }
    }

    /// Rings of braid turning about the middle, one inside another, each with a loop to a petal.
    var rosette: [PatternCurve] {
        var dice = dice
        let across = width / 2 - margin, down = height / 2 - margin, mean = (across * down).squareRoot(), turn = 2 * Double.pi
        // From the outside in: where each ring's edges are, as parts of the way out, and how far round it's turned, in loops.
        let hole = dice.number(0.1...0.17), waist = dice.number(0.5...0.62), overlap = dice.number(0.02...0.12), isTriple = dice.whole(0...2) > 0
        let inner = hole + (waist - hole) * dice.number(0.38...0.5)
        var rings = [(inner: waist - overlap, outer: 1.0, turned: 0.5)]
        rings.append((inner: isTriple ? inner : hole, outer: waist + overlap / 2, turned: dice.next() & 1 == 0 ? 0 : 0.5))
        if isTriple { rings.append((inner: hole, outer: inner + overlap / 2, turned: 0.5)) }
        return rings.flatMap { ring in
            let half = (ring.outer - ring.inner) / 2, away = (ring.outer + ring.inner) / 2, loops = Double(repeats)
            let braid = PatternBraid(self, half: half * mean, loop: turn * away * mean / loops, loops: loops, dice: &dice)
            return braid.closed(loops: repeats, pieces: pieces(waves: loops * braid.waves + 4), loop: { $0 * loops + ring.turned }) { round, over in
                let around = round * turn + angle, far = away + over * half
                return center + PatternPoint(sin(around) * across, -cos(around) * down) * far
            }
        }
    }
}

/// The way round the inside of a frame that a border's middle follows, clockwise from the middle of the top left corner, with as many loops
/// to each side as suit its length.
private struct PatternTrack {
    private let sides: [(length: Double, loops: Double)]
    /// Its corners, if they were square.
    private let box: (left: Double, top: Double, right: Double, bottom: Double)
    private let corner: PatternCorner
    /// The length of a corner, and how much of each side it takes.
    private let bend: Double
    private let taken: Double
    let length: Double

    init(shape: PatternShape, half: Double, loops: Int) {
        let inset = shape.margin + half
        box = (inset, inset, max(shape.width - inset, inset), max(shape.height - inset, inset))
        let wide = box.right - box.left, tall = box.bottom - box.top, corner = PatternCorner()
        // Tight, but not so tight that lines on the inside of it run into each other.
        let bend = min(half * 4, min(wide, tall) / 2 / corner.end.x), taken = bend * corner.end.x
        let across = wide - taken * 2 + bend, down = tall - taken * 2 + bend
        length = (across + down) * 2
        // Two and two alike. One left over goes to one of the longer sides.
        let isWide = across >= down
        let few = min(Int((Double(loops) * min(across, down) / length).rounded()), loops / 2), rest = loops - few * 2
        let short = Double(few), long = [Double(rest - rest / 2), Double(rest / 2)]
        sides = isWide ? [(across, long[0]), (down, short), (across, long[1]), (down, short)]
            : [(across, short), (down, long[0]), (across, short), (down, long[1])]
        (self.corner, self.bend, self.taken) = (corner, bend, taken)
    }

    /// The side so much of the way round is on, and how far along it from the middle of the corner before.
    private func side(_ part: Double) -> (index: Int, distance: Double) {
        var distance = (part - part.rounded(.down)) * length, index = 0
        while index < 3, distance >= sides[index].length {
            distance -= sides[index].length
            index += 1
        }
        return (index, min(distance, sides[index].length))
    }

    /// How many loops there have been by there. From one side to the next they change length smoothly.
    func loops(at part: Double) -> Double {
        let (index, distance) = side(part), side = sides[index]
        func share(with other: (length: Double, loops: Double)) -> Double {
            guard side.loops > 0, other.loops > 0 else { return 0 }
            let own = side.loops / side.length, others = other.loops / other.length
            return 2 * own * others / (own + others) * side.length
        }
        let start = share(with: sides[(index + 3) % 4]), end = share(with: sides[(index + 1) % 4])
        let way = distance / side.length, square = way * way, cube = square * way
        return sides[..<index].reduce(0) { $0 + $1.loops } + (cube - 2 * square + way) * start + (3 * square - 2 * cube) * side.loops + (cube - square) * end
    }

    /// Where so much of the way round is, and which way is out from there.
    func place(_ part: Double) -> (point: PatternPoint, out: PatternPoint) {
        let (index, distance) = side(part), straight = sides[index].length - bend
        // Along the side from the box's corner and in from it, and then which way the track runs there.
        let along: Double, inward: Double, turned: Double
        if distance < bend / 2 {
            let place = corner.place(0.5 - distance / bend)
            (along, inward, turned) = (taken - place.point.x * bend, place.point.y * bend, -place.turned)
        } else if distance > bend / 2 + straight {
            let place = corner.place((distance - straight) / bend - 0.5)
            (along, inward, turned) = (taken + straight + place.point.x * bend, place.point.y * bend, place.turned)
        } else {
            (along, inward, turned) = (taken + distance - bend / 2, 0, 0)
        }
        let start = [PatternPoint(box.left, box.top), PatternPoint(box.right, box.top), PatternPoint(box.right, box.bottom), PatternPoint(box.left, box.bottom)][index]
        let way = [PatternPoint(1, 0), PatternPoint(0, 1), PatternPoint(-1, 0), PatternPoint(0, -1)][index], out = PatternPoint(way.y, -way.x)
        return (start + way * along - out * inward, turned == 0 ? out : out * cos(turned) + way * sin(turned))
    }
}

/// A quarter turn to the right that starts and ends gently, for a track of length 1 that comes in along x. On a plain arc, lines beside the
/// track would have a kink where it starts.
private struct PatternCorner {
    private static let marks = 40
    /// How much of it the turn takes to come on, and to go off again.
    private static let ease = 0.35
    private let points: [PatternPoint]
    var end: PatternPoint { points[Self.marks] }

    init() {
        var points = [PatternPoint(0, 0)]
        for mark in 0..<Self.marks {
            // Simpson's rule: the middle counts four times.
            let ways = [0, 0.5, 1].map { step in
                let turned = Self.turned((Double(mark) + step) / Double(Self.marks))
                return PatternPoint(cos(turned), sin(turned))
            }
            points.append(points[mark] + (ways[0] + ways[1] * 4 + ways[2]) / 6 / Double(Self.marks))
        }
        self.points = points
    }

    /// How far it has turned by a part of the way, in radians.
    private static func turned(_ part: Double) -> Double {
        let most = .pi / 2 / (1 - ease)
        if part < ease { return most * part * part / ease / 2 }
        if part > 1 - ease { return .pi / 2 - most * (1 - part) * (1 - part) / ease / 2 }
        return most * (part - ease / 2)
    }

    /// Where a part of the way is, from 0 to 1, and how far it has turned.
    func place(_ part: Double) -> (point: PatternPoint, turned: Double) {
        let length = 1 / Double(Self.marks), mark = min(max(Int(part / length), 0), Self.marks - 1), way = part / length - Double(mark)
        func step(_ part: Double) -> PatternPoint {
            let turned = Self.turned(part)
            return PatternPoint(cos(turned), sin(turned)) * length
        }
        let square = way * way, cube = square * way
        let start = points[mark] * (2 * cube - 3 * square + 1) + step(Double(mark) * length) * (cube - 2 * square + way)
        let end = points[mark + 1] * (3 * square - 2 * cube) + step(Double(mark + 1) * length) * (cube - square)
        return (start + end, Self.turned(part))
    }
}
