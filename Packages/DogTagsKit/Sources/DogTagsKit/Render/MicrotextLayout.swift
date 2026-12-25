import CoreGraphics
import CoreText
import Foundation

/// Microtext laid out in its frame. Lengths are in points from the frame's top-left corner, y running down.
///
/// Make and draw one through `FontRequests`, since both can ask the font service for fonts.
final class MicrotextLayout: @unchecked Sendable {
    /// A piece of the text (`MicrotextUnit.Piece`) where it goes.
    struct Placed {
        var piece: Int
        /// The middle of its width, halfway up the capitals.
        var middle: CGPoint
        /// In radians clockwise.
        var angle: Double
    }

    /// Glyphs of one font that are turned alike, so they're drawn at once: their positions are along the way they're turned and up from it.
    struct Strip {
        var font: Int
        var angle: Double
        var glyphs: [CGGlyph]
        var positions: [CGPoint]
    }

    let placed: [Placed]
    let strips: [Strip]
    let fonts: [CTFont]
    let fontSize: Double
    /// See `MicrotextFit`.
    let fit: MicrotextFit
    /// What the text runs along; nil for lines.
    let track: MicrotextTrack?
    /// For lines, each one's baseline, where it starts and where it ends.
    let rows: [Row]
    let size: CGSize
    private let unit: MicrotextUnit?

    struct Row {
        var baseline: Double
        var start: Double
        var end: Double
    }

    /// The most letters there are. A whole card of the smallest type that prints has a fifth of this.
    static let mostPieces = 100_000

    /// `size` is the frame's, in millimeters.
    init(_ microtext: MicrotextContent, size: CGSize) {
        let points = Units.pointsPerMillimeter
        let width = Double(size.width) * points, height = Double(size.height) * points
        let isDrawable = width.isFinite && height.isFinite && width > 0 && height > 0
        self.size = isDrawable ? CGSize(width: width, height: height) : .zero
        fontSize = microtext.font.size
        unit = isDrawable ? MicrotextUnit(microtext) : nil
        guard let unit else {
            (placed, strips, fonts, track, rows) = ([], [], [], nil, [])
            fit = MicrotextFit(repeats: 0, isCut: false, letters: 0, leavesOutCharacters: isDrawable && fontSize > 0 && !microtext.string.trimmed.isEmpty)
            return
        }
        var setting = Setting(unit: unit, width: width, height: height)
        switch microtext.path {
        case .lines: setting.fillLines(spacing: microtext.lineSpacing)
        case .frame, .oval, .wave: setting.follow(microtext)
        }
        placed = setting.placed
        rows = setting.rows
        track = setting.track
        // Text that was shortened isn't all there however much of it fits.
        fit = MicrotextFit(repeats: setting.repeats, isCut: setting.isCut || unit.isShortened, letters: placed.count, leavesOutCharacters: unit.leavesOutCharacters)
        fonts = unit.fonts
        strips = Self.strips(of: setting.placed, in: unit)
    }

    /// What it takes to keep.
    var cost: Int { placed.count + 100 }

    /// What `fit` says of whether the text is cut, without putting the letters in their places.
    static func isCut(_ microtext: MicrotextContent, size: CGSize) -> Bool {
        let width = Double(size.width) * Units.pointsPerMillimeter, height = Double(size.height) * Units.pointsPerMillimeter
        guard width.isFinite, height.isFinite, width > 0, height > 0, let unit = MicrotextUnit(microtext) else { return false }
        let setting = Setting(unit: unit, width: width, height: height)
        return unit.isShortened || (microtext.path == .lines ? setting.linesAreCut(spacing: microtext.lineSpacing) : setting.pathIsCut(microtext))
    }

    private static func strips(of placed: [Placed], in unit: MicrotextUnit) -> [Strip] {
        var strips: [Strip] = [], last = [Int?](repeating: nil, count: unit.fonts.count)
        for place in placed {
            let piece = unit.pieces[place.piece]
            guard !piece.isSpace else { continue }
            // Its start on the baseline, along and up from the way it's turned.
            let across = cos(place.angle), down = sin(place.angle)
            let along = place.middle.x * across + place.middle.y * down - piece.width / 2
            let up = place.middle.x * down - place.middle.y * across - unit.capHeight / 2
            for index in piece.glyphs {
                let glyph = unit.glyphs[index]
                let position = CGPoint(x: along + glyph.offset.x, y: up + glyph.offset.y)
                if let strip = last[glyph.font], strips[strip].angle == place.angle {
                    strips[strip].glyphs.append(glyph.glyph)
                    strips[strip].positions.append(position)
                } else {
                    last[glyph.font] = strips.count
                    strips.append(Strip(font: glyph.font, angle: place.angle, glyphs: [glyph.glyph], positions: [position]))
                }
            }
        }
        return strips
    }

    // MARK: Drawing

    /// Draws the letters in `color` in a context in millimeters. With `snaps`, letters that run along the context's dots start on whole ones,
    /// so each is the same wherever it is and its stems are as sharp as they can be: for ink that takes a dot whole or not at all.
    func draw(_ color: CGColor, snaps: Bool = false, in context: CGContext) {
        guard !strips.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(color)
        context.setTextDrawingMode(.fill)
        // Smoothing makes letters bolder, by a setting of the Mac's, and small ones fill in.
        context.setShouldSmoothFonts(false)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(true)
        context.setShouldSubpixelQuantizeFonts(true)
        context.textMatrix = .identity
        context.scaleBy(x: 1 / Units.pointsPerMillimeter, y: 1 / Units.pointsPerMillimeter)
        let base = context.ctm
        for strip in strips {
            // Along the way it's turned, and up from it.
            let turned = CGAffineTransform(a: cos(strip.angle), b: sin(strip.angle), c: sin(strip.angle), d: -cos(strip.angle), tx: 0, ty: 0)
            context.saveGState()
            context.concatenate(turned)
            let positions = snaps ? Self.snapped(strip.positions, by: turned.concatenating(base)) : strip.positions
            CTFontDrawGlyphs(fonts[strip.font], strip.glyphs, positions, strip.glyphs.count, context)
            context.restoreGState()
        }
    }

    /// Positions moved to whole dots, when the text runs along them; otherwise as they are.
    private static func snapped(_ positions: [CGPoint], by transform: CGAffineTransform) -> [CGPoint] {
        let scale = abs(transform.a * transform.d - transform.b * transform.c).squareRoot(), slack = scale * 1e-6
        let isAlong = abs(transform.b) < slack && abs(transform.c) < slack || abs(transform.a) < slack && abs(transform.d) < slack
        guard isAlong, scale > 0, scale.isFinite else { return positions }
        let back = transform.inverted()
        return positions.map { position in
            let dot = position.applying(transform)
            return CGPoint(x: dot.x.rounded(), y: dot.y.rounded()).applying(back)
        }
    }

    // MARK: Type too small to see

    /// How much of the type's ink there is, and how it's spread up and down its line.
    private struct Tone {
        /// The band as dark as the text: from the baseline to its middle, how tall it is, and how much of it is ink.
        var middle: Double
        var height: Double
        var darkness: Double
    }

    /// Worked out the first time it's needed, under the lock drawing is done with.
    private lazy var tone: Tone? = unit.flatMap(Self.tone)

    /// Draws a band as dark as the letters would look, for a screen on which they're too small to be seen. Quick, and it doesn't shimmer
    /// as the card is zoomed.
    func drawTone(_ color: RGBAColor, in context: CGContext) {
        guard let tone, !placed.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: 1 / Units.pointsPerMillimeter, y: 1 / Units.pointsPerMillimeter)
        func shade(_ darkness: Double) -> CGColor { RenderPaint.color(color).copy(alpha: color.alpha * min(darkness, 1)) ?? RenderPaint.color(color) }
        guard let track else {
            let step = rows.count > 1 ? rows[1].baseline - rows[0].baseline : tone.height
            guard let first = rows.first, let last = rows.last else { return }
            let transform = context.ctm, scale = abs(transform.a * transform.d - transform.b * transform.c).squareRoot()
            if step * scale < 3 || step <= tone.height {
                // The lines themselves are too close to see: one even shade.
                context.setFillColor(shade(tone.darkness * tone.height / step))
                context.fill(CGRect(x: 0, y: first.baseline - tone.middle - step / 2, width: size.width, height: last.baseline - first.baseline + step))
            } else {
                context.setFillColor(shade(tone.darkness))
                context.fill(rows.map { CGRect(x: $0.start, y: $0.baseline - tone.middle - tone.height / 2, width: $0.end - $0.start, height: tone.height) })
            }
            return
        }
        // Spaced out to come round, or where the line bends, the letters are thinner on it.
        let share = unit.map { unit in placed.reduce(0) { $0 + unit.pieces[$1.piece].width } / max(track.distance, 0.01) } ?? 1
        context.setStrokeColor(shade(tone.darkness * share))
        context.setLineWidth(tone.height)
        context.setLineCap(.butt)
        context.setLineJoin(.round)
        context.addPath(track.path(offset: tone.middle - (unit?.capHeight ?? 0) / 2))
        context.strokePath()
    }

    /// Measured from a small drawing of the text, or as much of it as gives a fair idea.
    private static func tone(of unit: MicrotextUnit) -> Tone? {
        let sample = unit.pieces.prefix(200), width = sample.reduce(0) { $0 + $1.width }, up = unit.inkTop, down = unit.inkBottom
        guard width > 0, up + down > 0, unit.capHeight > 0 else { return nil }
        let scale = min(16 / unit.capHeight, 8_000 / width), wide = max(Int((width * scale).rounded(.up)), 1), high = max(Int(((up + down) * scale).rounded(.up)), 1)
        guard high <= 2_000, let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(),
                                                     bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue), let data = context.data else { return nil }
        context.setShouldSmoothFonts(false)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: down)
        context.textMatrix = .identity
        var pen = 0.0
        for piece in sample {
            for index in piece.glyphs {
                let glyph = unit.glyphs[index]
                CTFontDrawGlyphs(unit.fonts[glyph.font], [glyph.glyph], [CGPoint(x: pen + glyph.offset.x, y: glyph.offset.y)], 1, context)
            }
            pen += piece.width
        }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var total = 0.0, first = 0.0, second = 0.0
        for row in 0..<high {
            var sum = 0
            for x in 0..<wide { sum += Int(bytes[row * wide + x]) }
            // Rows run from the top.
            let above = (Double(high - row) - 0.5) / scale - down, ink = Double(sum) / 255 / (scale * scale)
            total += ink
            first += ink * above
            second += ink * above * above
        }
        guard total > 0 else { return nil }
        // An even band that's spread as far up and down as the ink is.
        let middle = first / total, height = max((max(second / total - middle * middle, 0) * 12).squareRoot(), unit.capHeight / 10)
        return Tone(middle: middle, height: height, darkness: min(total / (width * height), 1))
    }
}

/// Setting microtext's letters: how many repeats, and where each piece goes.
private struct Setting {
    let unit: MicrotextUnit
    let width: Double
    let height: Double
    private(set) var placed: [MicrotextLayout.Placed] = []
    private(set) var rows: [MicrotextLayout.Row] = []
    private(set) var track: MicrotextTrack?
    private(set) var repeats = 0
    private(set) var isCut = false
    /// The pieces in the order they're read. A place past the last is in the next repeat.
    private let order: [Int]
    /// How many of them, from the start, are the text and not what goes between repeats.
    private let textCount: Int
    /// The length of a repeat.
    private let whole: Double
    /// How far the letters reach up and down from the middle of the capitals, and how far the typeface's lines do.
    private let ink: (above: Double, below: Double), line: (above: Double, below: Double)

    init(unit: MicrotextUnit, width: Double, height: Double) {
        self.unit = unit
        self.width = width
        self.height = height
        order = unit.isRightToLeft ? unit.pieces.indices.reversed() : Array(unit.pieces.indices)
        textCount = order.count { !unit.pieces[$0].isSeparator }
        whole = unit.width
        let half = unit.capHeight / 2
        ink = (unit.inkTop - half, unit.inkBottom + half)
        line = (max(unit.inkTop, unit.ascent) - half, max(unit.inkBottom, unit.descent) + half)
    }

    private func piece(_ place: Int) -> MicrotextUnit.Piece { unit.pieces[order[place % order.count]] }

    /// Whether a line may be broken, or letters spaced, between a piece and the next one read.
    private func mayPart(after place: Int) -> Bool {
        let place = place % order.count
        // Pieces know whether they're joined to the one on their right.
        return place == order.count - 1 || !unit.pieces[order[unit.isRightToLeft ? place + 1 : place]].isJoined
    }

    // MARK: Lines

    /// The most lines there are.
    private static let mostRows = 5_000

    /// Fills the frame with lines. Text that's longer than one goes on in the next; shorter text starts further along in each, so its
    /// repeats don't stand in columns.
    mutating func fillLines(spacing: Double) {
        let (middle, step, count) = lines(spacing: spacing), half = unit.capHeight / 2
        let flows = whole > width, starts = flows ? [] : self.starts
        var next = 0, shown = 0
        for row in 0..<count {
            // The golden ratio's share of the text further on: it's long before a line comes back to where another began.
            if !flows { next = start(nearest: (Double(row) * 0.381966).truncatingRemainder(dividingBy: 1) * whole, in: starts) }
            guard let end = fillLine(from: next, baseline: middle + half + Double(row) * step) else { break }
            shown += end - next
            next = end
        }
        repeats = shown / order.count
        // Shorter text is whole in the first line, whatever the others begin with.
        isCut = flows ? shown < textCount : rows.isEmpty
        if repeats == 0, !isCut { repeats = 1 }
    }

    /// How many lines there's room for, how far apart, and where the middle of the first one's capitals is.
    private func lines(spacing: Double) -> (middle: Double, step: Double, count: Int) {
        let step = max((line.above + line.below + unit.leading) * (spacing.isFinite ? max(spacing, 0.4) : 1.1), 0.01)
        if line.above + line.below <= height + 0.01 {
            return (line.above, step, Int(min((height + 0.01 - line.above - line.below) / step, Double(Self.mostRows - 1))) + 1)
        }
        // Room for the letters if not for all of their line: a strip with a single one.
        if ink.above + ink.below <= height + 0.01 { return ((height + ink.above - ink.below) / 2, step, 1) }
        return (line.above, step, 0)
    }

    /// Whether `fillLines` would leave some of the text out.
    func linesAreCut(spacing: Double) -> Bool {
        let count = lines(spacing: spacing).count
        // Text that fits in one line is whole in the first.
        guard whole > width else { return count == 0 }
        var next = 0, shown = 0
        for _ in 0..<count where shown < textCount {
            guard let line = lineOfText(from: next, most: MicrotextLayout.mostPieces - shown) else { break }
            shown += line.end - next
            next = line.end
        }
        return shown < textCount
    }

    /// Where a line can begin, and how far into the text that is.
    private var starts: [(place: Int, along: Double)] {
        var starts: [(place: Int, along: Double)] = [], along = 0.0
        for place in order.indices {
            if !piece(place).isSpace, place == 0 || mayPart(after: place - 1) { starts.append((place, along)) }
            along += piece(place).width
        }
        return starts
    }

    private func start(nearest along: Double, in starts: [(place: Int, along: Double)]) -> Int {
        starts.min { abs($0.along - along) < abs($1.along - along) }?.place ?? 0
    }

    /// The text of the line that goes on from a place: where it starts and ends, and how long it is. Nil when there's no room for any of it.
    private func lineOfText(from first: Int, most: Int) -> (start: Int, end: Int, length: Double)? {
        var start = first
        // A line doesn't begin with a space, or end with one.
        while piece(start).isSpace { start += 1 }
        var place = start, length = 0.0, end = start, endLength = 0.0
        while place - start < most, length + piece(place).width <= width + 1e-6 {
            length += piece(place).width
            place += 1
            if !piece(place - 1).isSpace, mayPart(after: place - 1) { (end, endLength) = (place, length) }
        }
        // Joined letters that don't fit are parted after all, rather than leaving the line empty.
        if end == start { (end, endLength) = (place, length) }
        return end > start ? (start, end, endLength) : nil
    }

    /// Sets a line of the text from a place on, spaced to reach both edges, and says where the next one goes on. Nil when there's no room
    /// for any of it.
    private mutating func fillLine(from first: Int, baseline: Double) -> Int? {
        guard let (start, end, endLength) = lineOfText(from: first, most: MicrotextLayout.mostPieces - placed.count) else { return nil }
        let gaps = (start..<end - 1).count { mayPart(after: $0) }, extra = gaps > 0 ? min((width - endLength) / Double(gaps), unit.size * 0.3) : 0
        var pen = 0.0
        for place in start..<end {
            let own = piece(place).width, middle = pen + own / 2
            placed.append(.init(piece: order[place % order.count], middle: CGPoint(x: unit.isRightToLeft ? width - middle : middle, y: baseline - unit.capHeight / 2), angle: 0))
            pen += own + (place < end - 1 && mayPart(after: place) ? extra : 0)
        }
        rows.append(.init(baseline: baseline, start: unit.isRightToLeft ? width - pen : 0, end: unit.isRightToLeft ? width : pen))
        return end
    }

    // MARK: Paths

    /// Runs along a path. The text goes round a closed one a whole number of times, its letters spaced a little so its end meets its
    /// beginning, and an open one ends with a whole one too.
    mutating func follow(_ microtext: MicrotextContent) {
        guard let track = trimmedTrack(for: microtext) else {
            isCut = true
            return
        }
        self.track = track
        let run = run(along: track)
        (repeats, isCut) = (run.repeats, run.isCut)
        // Along the line letters go from left to right, whichever way they're read.
        let places = unit.isRightToLeft ? (0..<run.count).reversed() : Array(0..<run.count)
        placed.reserveCapacity(places.count)
        var pen = 0.0, arc = 0
        for (index, place) in places.enumerated() {
            let own = piece(place).width, (point, angle) = track.place(at: pen + own / 2, from: &arc)
            placed.append(.init(piece: order[place % order.count], middle: point, angle: angle))
            guard index + 1 < places.count else { break }
            pen += own + (mayPart(after: min(place, places[index + 1])) ? run.extra : 0)
        }
    }

    /// Whether `follow` would leave some of the text out.
    func pathIsCut(_ microtext: MicrotextContent) -> Bool {
        guard let track = trimmedTrack(for: microtext) else { return true }
        return run(along: track).isCut
    }

    /// The line the text runs along; nil when the frame has no room for it.
    private func trimmedTrack(for microtext: MicrotextContent) -> MicrotextTrack? {
        guard let track = track(for: microtext) else { return nil }
        guard !track.isClosed else { return track }
        // Turned at the ends, letters would reach out past the frame.
        var arc = 0
        let (first, last) = (track.place(at: 0, from: &arc).angle, track.place(at: track.length, from: &arc).angle)
        func reach(_ angle: Double) -> Double { min(max(ink.above, ink.below) * abs(tan(angle)), track.length / 4) }
        return track.trimmed(start: reach(first), end: reach(last))
    }

    /// Where the middle of the capitals runs; nil when the frame has no room for it.
    private func track(for microtext: MicrotextContent) -> MicrotextTrack? {
        let bending = MicrotextTrack.Bending(halfHeight: unit.capHeight / 2, isJoined: unit.hasJoins), tightest = unit.size * MicrotextTrack.tightest
        // The typeface's own height keeps one person's name where another's is. In a frame too small for that, just the letters' does.
        for (above, below) in [line, ink] {
            // Text on one side of a closed path doesn't run into the text on the other.
            guard (microtext.path == .wave ? height : min(width, height) / 2) >= above + below else { continue }
            let inside = CGRect(x: above, y: above, width: width - above * 2, height: height - above * 2)
            switch microtext.path {
            case .lines:
                return nil
            case .frame:
                let corner = microtext.cornerRadius.isFinite ? Units.points(fromMillimeters: microtext.cornerRadius) : 0
                return .rectangle(inside, radius: max(corner - above, tightest), bending: bending)
            case .oval:
                return .oval(inside, step: unit.size / 2, bending: bending)
            case .wave:
                let waves = min(max(microtext.waves, MicrotextContent.waveLimits.lowerBound), MicrotextContent.waveLimits.upperBound)
                return .wave(CGRect(x: 0, y: above, width: width, height: height - above - below), count: waves, step: unit.size / 2, tightest: tightest,
                             bending: bending)
            }
        }
        return nil
    }

    private struct Run {
        /// How many pieces there are, in reading order, and how much is added between those that may part.
        var count = 0
        var extra = 0.0
        var repeats = 0
        var isCut = false
    }

    /// How many repeats go along a line, and how they're spaced.
    private func run(along track: MicrotextTrack) -> Run {
        let count = order.count, room = track.length, most = MicrotextLayout.mostPieces / count
        let separator = (textCount..<count).reduce(0) { $0 + piece($1).width }, text = whole - separator
        let gaps = (0..<count).count { mayPart(after: $0) }, textGaps = (0..<textCount - 1).count { mayPart(after: $0) }
        /// What goes between letters for that many repeats to take all of the line; nil when they don't fit. On an open line there's
        /// nothing after the last one.
        func extra(_ number: Int) -> Double? {
            let free = room - Double(number) * whole + (track.isClosed ? 0 : separator), between = number * gaps - (track.isClosed ? 0 : gaps - textGaps)
            if between <= 0 { return free >= 0 ? 0 : nil }
            let extra = free / Double(between)
            return extra >= -leastSqueeze ? extra : nil
        }
        let nearly = Int(min(((room + (track.isClosed ? 0 : separator)) / whole).rounded(.up), Double(most)))
        // One more than fits, if that only brings the letters imperceptibly closer.
        for number in [nearly, nearly - 1] where number >= 1 {
            guard let extra = extra(number) else { continue }
            return Run(count: number * count - (track.isClosed ? 0 : count - textCount), extra: number == most ? min(extra, unit.size) : extra, repeats: number)
        }
        // Once, without what goes between repeats. On a closed line there's at least a little space before it begins again.
        let end = track.isClosed ? unit.size * 0.3 : 0
        if text + end <= room {
            let between = textGaps + (track.isClosed ? 1 : 0)
            return Run(count: textCount, extra: between > 0 ? (room - text - end) / Double(between) : 0, repeats: 1)
        }
        // As much of it as fits.
        var fits = 0, fitLength = 0.0, length = 0.0, place = 0
        while place < textCount, length + piece(place).width + end <= room {
            length += piece(place).width
            place += 1
            if !piece(place - 1).isSpace, mayPart(after: place - 1) { (fits, fitLength) = (place, length) }
        }
        if fits == 0 { (fits, fitLength) = (place, length) }
        let between = (0..<max(fits - 1, 0)).count { mayPart(after: $0) } + (track.isClosed ? 1 : 0)
        return Run(count: fits, extra: between > 0 ? (room - fitLength - end) / Double(between) : 0, isCut: true)
    }

    /// How much closer letters may be brought without anyone noticing: a fiftieth of the type size, and never so that two come nearer
    /// than half as far apart as they were.
    private var leastSqueeze: Double {
        var least = unit.size * 0.02
        for index in unit.pieces.indices {
            let own = unit.pieces[index], next = unit.pieces[(index + 1) % unit.pieces.count]
            guard !own.isJoined, !own.isSpace, !next.isSpace else { continue }
            least = min(least, max(own.roomAfter + next.roomBefore, 0) / 2)
        }
        return least
    }
}

/// How microtext comes out in its frame.
public struct MicrotextFit: Hashable, Sendable {
    /// How many times the whole text is there.
    public var repeats: Int
    /// Whether it's longer than there's room for, so the end of it is left off, or all of it (`letters` is 0).
    public var isCut: Bool
    /// How many letters are drawn, counting spaces, and a letter with its accents once.
    public var letters: Int
    /// Whether some characters aren't drawn: emoji, which would be a blot at this size, and any that no font on this Mac has.
    public var leavesOutCharacters: Bool

    public init(repeats: Int, isCut: Bool, letters: Int, leavesOutCharacters: Bool = false) {
        self.repeats = repeats
        self.isCut = isCut
        self.letters = letters
        self.leavesOutCharacters = leavesOutCharacters
    }
}

extension CardRenderer {
    /// How microtext comes out in a frame of `width` × `height` millimeters. Empty text isn't cut: there's none.
    public static func microtextFit(of microtext: MicrotextContent, width: Double, height: Double) -> MicrotextFit {
        RenderMicrotext.layout(microtext, size: CGSize(width: width, height: height)).fit
    }
}
