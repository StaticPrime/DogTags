import CoreGraphics
import Foundation

/// The line microtext runs along: the middle of its capitals. In points from its frame's top-left corner, y running down.
///
/// It's kept as short arcs. Along each, `text` tells how far the text has come, which is less than how far the line has: where it bends,
/// letters get a little more room, so they don't touch on the inside of the bend.
struct MicrotextTrack {
    struct Arc {
        var start: CGPoint
        /// Which way it's going at its start, in radians clockwise from rightward.
        var angle: Double
        /// How fast that changes, in radians a point: over 0 when it turns to the right.
        var bend: Double
        /// How far the text has come at its start, and how much more of the line than its own length it takes along this arc.
        var text: Double
        var room: Double
    }

    private(set) var arcs: [Arc] = []
    /// How much text there's room for.
    private(set) var length = 0.0
    let isClosed: Bool
    private let bending: Bending

    /// How a line's bends change the room text needs.
    struct Bending {
        /// From the middle of the capitals to the baseline.
        var halfHeight: Double
        /// Letters that are joined meet at the baseline, so they're spaced by that: neither pulled apart nor pushed together.
        var isJoined: Bool

        func room(at bend: Double) -> Double {
            // Four fifths of what would leave them as far apart on the inside as on a straight line: more looks loose.
            let share = isJoined ? bend * halfHeight : abs(bend) * halfHeight * 0.8
            return 1 / min(max(1 - share, 1 / 3), 3)
        }
    }

    init(isClosed: Bool, bending: Bending) {
        self.isClosed = isClosed
        self.bending = bending
    }

    mutating func add(from start: CGPoint, angle: Double, bend: Double, length: Double) {
        guard length > 0 else { return }
        let room = bending.room(at: bend)
        arcs.append(Arc(start: start, angle: angle, bend: bend, text: self.length, room: room))
        self.length += length / room
    }

    /// How long the line itself is.
    var distance: Double {
        arcs.indices.reduce(0) { $0 + ((($1 + 1 < arcs.count) ? arcs[$1 + 1].text : length) - arcs[$1].text) * arcs[$1].room }
    }

    /// The place `text` points along, and the line's direction there. `arc` is where to start looking, and is left where it was found.
    func place(at text: Double, from arc: inout Int) -> (point: CGPoint, angle: Double) {
        while arc + 1 < arcs.count, arcs[arc + 1].text <= text { arc += 1 }
        while arc > 0, arcs[arc].text > text { arc -= 1 }
        let own = arcs[arc]
        return Self.point(along: own, (text - own.text) * own.room)
    }

    private static func point(along arc: Arc, _ distance: Double) -> (CGPoint, Double) {
        let turn = arc.bend * distance
        guard abs(turn) > 1e-9 else {
            return (CGPoint(x: arc.start.x + cos(arc.angle) * distance, y: arc.start.y + sin(arc.angle) * distance), arc.angle + turn)
        }
        let chord = 2 * sin(turn / 2) / arc.bend, middle = arc.angle + turn / 2
        return (CGPoint(x: arc.start.x + cos(middle) * chord, y: arc.start.y + sin(middle) * chord), arc.angle + turn)
    }

    /// How far a line can bend: letters turned on a tighter one than this many times their own size can't be read.
    static let tightest = 0.95
    /// The most arcs that make up a curve.
    private static let mostArcs = 20_000

    // MARK: The paths

    /// Around the inside of a rectangle, clockwise from the left end of its top edge, its corners round. `rect` is where the line runs.
    static func rectangle(_ rect: CGRect, radius: Double, bending: Bending) -> MicrotextTrack {
        var track = MicrotextTrack(isClosed: true, bending: bending)
        let radius = min(max(radius, 0), min(rect.width, rect.height) / 2), across = rect.width - radius * 2, down = rect.height - radius * 2
        let quarter = Double.pi / 2, corner = radius * quarter, bend = radius > 0 ? 1 / radius : 0
        track.add(from: CGPoint(x: rect.minX + radius, y: rect.minY), angle: 0, bend: 0, length: across)
        track.add(from: CGPoint(x: rect.maxX - radius, y: rect.minY), angle: 0, bend: bend, length: corner)
        track.add(from: CGPoint(x: rect.maxX, y: rect.minY + radius), angle: quarter, bend: 0, length: down)
        track.add(from: CGPoint(x: rect.maxX, y: rect.maxY - radius), angle: quarter, bend: bend, length: corner)
        track.add(from: CGPoint(x: rect.maxX - radius, y: rect.maxY), angle: quarter * 2, bend: 0, length: across)
        track.add(from: CGPoint(x: rect.minX + radius, y: rect.maxY), angle: quarter * 2, bend: bend, length: corner)
        track.add(from: CGPoint(x: rect.minX, y: rect.maxY - radius), angle: quarter * 3, bend: 0, length: down)
        track.add(from: CGPoint(x: rect.minX, y: rect.minY + radius), angle: quarter * 3, bend: bend, length: corner)
        return track
    }

    /// Around an oval, clockwise from its left end, so the text starts by rising over the top.
    static func oval(_ rect: CGRect, step: Double, bending: Bending) -> MicrotextTrack {
        let a = rect.width / 2, b = rect.height / 2
        guard a > 0, b > 0 else { return MicrotextTrack(isClosed: true, bending: bending) }
        // Short enough to follow it, and at its ends, where a flat one turns fastest.
        let steps = steps(max(2 * Double.pi * max(a, b) / step, 120 * max(a / b, b / a)))
        return curve(steps: steps, isClosed: true, bending: bending) { part in
            let turn = part * 2 * .pi
            return (CGPoint(x: rect.midX - a * cos(turn), y: rect.midY - b * sin(turn)), CGVector(dx: a * sin(turn), dy: -b * cos(turn)))
        }
    }

    /// A wave from the left edge of `rect` to its right one, first up and then down, `count` times.
    static func wave(_ rect: CGRect, count: Int, step: Double, tightest: Double, bending: Bending) -> MicrotextTrack {
        let pace = 2 * Double.pi * Double(count) / rect.width
        // No taller than text can follow.
        let height = min(rect.height / 2, 1 / (pace * pace * tightest))
        let steps = steps(max(rect.width / step * hypot(1, height * pace), Double(count) * 60))
        return curve(steps: steps, isClosed: false, bending: bending) { part in
            let x = part * rect.width
            return (CGPoint(x: rect.minX + x, y: rect.midY - height * sin(x * pace)), CGVector(dx: 1, dy: -height * pace * cos(x * pace)))
        }
    }

    private static func steps(_ wanted: Double) -> Int { Int(min(max(wanted.isFinite ? wanted.rounded(.up) : 0, 8), Double(mostArcs))) }

    /// A curve from what it is at each part of the way from 0 to 1: the point, and which way it's going there.
    private static func curve(steps: Int, isClosed: Bool, bending: Bending, at place: (Double) -> (CGPoint, CGVector)) -> MicrotextTrack {
        var track = MicrotextTrack(isClosed: isClosed, bending: bending)
        track.arcs.reserveCapacity(steps)
        var (point, heading) = place(0), angle = atan2(heading.dy, heading.dx)
        for index in 1...steps {
            let (nextPoint, nextHeading) = place(Double(index) / Double(steps))
            let turned = atan2(heading.dx * nextHeading.dy - heading.dy * nextHeading.dx, heading.dx * nextHeading.dx + heading.dy * nextHeading.dy)
            let chord = hypot(nextPoint.x - point.x, nextPoint.y - point.y)
            // The arc that turns as much between the two.
            let length = abs(turned) > 1e-9 ? chord * (turned / 2) / sin(turned / 2) : chord
            if length > 0 { track.add(from: point, angle: angle, bend: turned / length, length: length) }
            (point, heading) = (nextPoint, nextHeading)
            angle += turned
        }
        return track
    }

    // MARK: Trimming

    /// The line without `start` and `end` points of the text it has room for.
    func trimmed(start: Double, end: Double) -> MicrotextTrack {
        guard start > 0 || end > 0, start + end < length else { return self }
        var track = MicrotextTrack(isClosed: false, bending: bending)
        for (index, arc) in arcs.enumerated() {
            let from = max(arc.text, start), to = min(index + 1 < arcs.count ? arcs[index + 1].text : length, length - end)
            guard to > from else { continue }
            let (point, angle) = Self.point(along: arc, (from - arc.text) * arc.room)
            track.add(from: point, angle: angle, bend: arc.bend, length: (to - from) * arc.room)
        }
        return track
    }

    /// The line itself, moved `offset` points to its left (outward, on a closed one).
    func path(offset: Double) -> CGPath {
        let path = CGMutablePath()
        func moved(_ place: (point: CGPoint, angle: Double)) -> CGPoint {
            CGPoint(x: place.point.x + sin(place.angle) * offset, y: place.point.y - cos(place.angle) * offset)
        }
        for (index, arc) in arcs.enumerated() {
            let end = index + 1 < arcs.count ? arcs[index + 1].text : length, distance = (end - arc.text) * arc.room
            // A few straight lines for a corner, whose arc is long.
            let parts = max(Int((abs(arc.bend) * distance / 0.2).rounded(.up)), 1)
            if index == 0 { path.move(to: moved(Self.point(along: arc, 0))) }
            for part in 1...parts { path.addLine(to: moved(Self.point(along: arc, distance * Double(part) / Double(parts)))) }
        }
        if isClosed { path.closeSubpath() }
        return path
    }
}
