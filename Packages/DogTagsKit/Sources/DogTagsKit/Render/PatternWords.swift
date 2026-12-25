import CoreGraphics
import CoreText
import Foundation

// The kinds made of words: rows of small ones, and one large one made of coarse dots among fine ones.

/// A pattern's word as outlines, its type size 1 and y running down. Its baseline starts at zero.
struct PatternWord {
    let outline: CGPath
    let width: Double
    /// How tall its capitals are.
    let capHeight: Double
    /// How many pieces the outline is made of.
    let pieces: Int

    /// Plenty for a word or a name, and what a damaged file can hold more than.
    static let longest = 200

    /// Nil for a string with nothing to draw in it. Emoji are little pictures and have no outline, so they're left out.
    init?(_ pattern: PatternContent) {
        let line = pattern.string.unicodeScalars.prefix(Self.longest).map { CharacterSet.newlines.contains($0) ? " " : String($0) }.joined()
        let string = line.trimmingCharacters(in: .whitespaces)
        guard !string.isEmpty else { return nil }
        // Strokes as heavy as there are make a word of dots easiest to read.
        let font = pattern.kind == .copyMark ? FontSpec(name: "HelveticaNeue-CondensedBlack", family: "Helvetica Neue", size: 100) : FontSpec.bold.withSize(100)
        var text = TextContent(string: string, font: font, alignment: .left)
        text.outline = Stroke(color: .black, width: 1)
        let layout = RenderTextCache.shared.layout(text, fontSize: 100, width: 1_000_000)
        guard let glyphs = layout.glyphOutlines, !glyphs.isEmpty, let start = layout.origins.first, let width = layout.widths.first, width > 0 else { return nil }
        // Up from its baseline in points, as Core Text has it, to down from it.
        var place = CGAffineTransform(scaleX: 0.01, y: -0.01).translatedBy(x: -start.x, y: start.y)
        guard let outline = glyphs.copy(using: &place) else { return nil }
        var pieces = 0
        outline.applyWithBlock { _ in pieces += 1 }
        (self.outline, self.width, self.pieces) = (outline, width / 100, pieces)
        capHeight = FontRequests.shared.one { CTFontGetCapHeight(layout.font) / 100 }
    }

    init(outline: CGPath, width: Double, capHeight: Double, pieces: Int) {
        (self.outline, self.width, self.capHeight, self.pieces) = (outline, width, capHeight, pieces)
    }
}

/// Where a pattern's words go: the middle of each, all of one size and turned alike.
struct PatternRows {
    let middles: [PatternPoint]
    /// The type size, in millimeters.
    let typeSize: Double
    /// The word as large as it's drawn and turned, its middle at zero, and how many pieces that has.
    let outline: CGPath
    let pieces: Int
    private let bounds: CGRect

    init(middles: [PatternPoint], typeSize: Double, outline: CGPath, pieces: Int) {
        (self.middles, self.typeSize, self.outline, self.pieces) = (middles, typeSize, outline, pieces)
        bounds = outline.boundingBox
    }

    /// The box round the word at one of its places.
    func box(at middle: PatternPoint) -> CGRect { bounds.offsetBy(dx: middle.x, dy: middle.y) }

    func path(at middles: [PatternPoint]) -> CGPath {
        let path = CGMutablePath()
        for middle in middles { path.addPath(outline, transform: CGAffineTransform(translationX: middle.x, y: middle.y)) }
        return path
    }
}

extension PatternShape {
    /// The size of the type in rows so far apart.
    static let rowsType = 0.62

    /// Rows of a word all over the frame, each shifted by half a word against the last. One is right in the middle.
    func rows(of word: PatternWord) -> PatternRows {
        let along = PatternPoint(cos(angle), sin(angle)), across = PatternPoint(-along.y, along.x)
        let reach = abs(along.x) * width / 2 + abs(along.y) * height / 2, rise = abs(across.x) * width / 2 + abs(across.y) * height / 2
        // From one word to the next, and half of what one takes up, for rows 1 apart.
        let step = (word.width + 1.1) * Self.rowsType, half = PatternPoint(word.width / 2, 0.6) * Self.rowsType
        // Spread out if there would be too many to draw.
        let most = Double(min(PatternLimits.words, max(PatternLimits.outlines / max(word.pieces, 1), 1)))
        var gap = spacing
        while (reach * 2 / (step * gap) + 2) * (rise * 2 / gap + 2) > most, gap < (reach + rise) * 4 { gap *= 1.05 }
        let rows = Int((rise / gap + half.y).rounded(.up)), columns = Int((reach / (step * gap) + half.x / step + 0.5).rounded(.up))
        /// Half the box round a turned word.
        let box = PatternPoint(abs(along.x) * half.x + abs(across.x) * half.y, abs(along.y) * half.x + abs(across.y) * half.y) * gap
        var middles: [PatternPoint] = []
        for row in -rows...rows {
            for column in -columns...columns {
                let shift = row % 2 == 0 ? 0 : 0.5, middle = center + across * (Double(row) * gap) + along * ((Double(column) + shift) * step * gap)
                guard middle.x + box.x > 0, middle.x - box.x < width, middle.y + box.y > 0, middle.y - box.y < height else { continue }
                middles.append(middle)
            }
        }
        let size = gap * Self.rowsType
        var turned = CGAffineTransform(a: along.x * size, b: along.y * size, c: across.x * size, d: across.y * size, tx: 0, ty: 0)
            .translatedBy(x: -word.width / 2, y: word.capHeight / 2)
        return PatternRows(middles: middles, typeSize: size, outline: word.outline.copy(using: &turned) ?? word.outline, pieces: word.pieces)
    }
}

/// The dots of a copy mark: a word made of coarse ones with fine ones all around it.
///
/// The frame is divided into small squares. A square in the word has one coarse dot in it and any other four fine ones, each half as wide, so
/// there's just as much ink in every square, and from a little way off the frame is an even tint. A photocopier that can't make out the fine
/// dots loses them and keeps the coarse ones, and the word shows up.
///
/// **Only some copiers do that.** Many scanners and copiers of today catch the fine dots as well, or have a setting that does, and the copy
/// then looks like the badge. On the card itself the word can be found by looking closely, and a printer with coarse dots of its own, or dyes
/// that run, can make one of the two a little darker. It's one more thing to get wrong for whoever copies a badge, and proves nothing.
struct PatternDots: Sendable {
    let coarse: [CGRect]
    let fine: [CGRect]
    /// How much of the frame has ink on it, from 0 to 1.
    let tint: Double
    /// From one fine dot to the next, in millimeters.
    let finePitch: Double
    /// Whether they're all made of the device's own dots.
    let isOnDots: Bool
}

extension PatternShape {
    /// - Parameter dots: The printer's dots, when they're known. Every dot of the pattern is then made of whole ones and in step with them, so
    ///   none come out larger than others. For a layer that's turned they're of the right size but not in step.
    func copyMark(of word: PatternWord, dots: RenderDots?) -> PatternDots {
        // Larger squares if there would be too many to draw, their dots just as dark.
        let least = max((width * height / Double(PatternLimits.cells)).squareRoot(), max(width, height) * 4 / Double(PatternLimits.cells))
        let scale = max(least / spacing, 1)
        let cell: PatternPoint, dot: PatternPoint, corner: PatternPoint, inFrom: PatternPoint, fineInFrom: PatternPoint
        if let dots {
            let size = PatternPoint(dots.width, dots.height), mean = (dots.width * dots.height).squareRoot()
            // Even numbers, so half of one is whole.
            func even(_ length: Double) -> Double { (length / mean / 2).rounded() * 2 }
            let across = max(even(spacing * scale), 4), wide = min(max(even(lineWidth * scale), 2), across - 2)
            let middle = ((center - PatternPoint(dots.x, dots.y)) / size).rounded(.toNearestOrAwayFromZero)
            (cell, dot, corner) = (size * across, size * wide, PatternPoint(dots.x, dots.y) + middle * size)
            (inFrom, fineInFrom) = (size * (across - wide) / 2, size * ((across - wide) / 4).rounded(.down))
        } else {
            let across = spacing * scale, wide = min(lineWidth * scale, across * 0.75)
            (cell, dot, corner) = (PatternPoint(repeating: across), PatternPoint(repeating: wide), center)
            (inFrom, fineInFrom) = ((cell - dot) / 2, (cell - dot) / 4)
        }
        let first = (-corner / cell).rounded(.down), last = ((PatternPoint(width, height) - corner) / cell).rounded(.up)
        let columns = Int(last.x - first.x), rows = Int(last.y - first.y)
        let word = PatternSpans(of: word.outline.placed(in: self), rows: rows, from: corner.y + (first.y + 0.5) * cell.y, step: cell.y)
        var coarse: [CGRect] = [], fine: [CGRect] = []
        // A dot that would be cut by the frame's edge isn't there.
        func add(_ place: PatternPoint, _ size: PatternPoint, to dots: inout [CGRect]) {
            guard place.x > -1e-6, place.y > -1e-6, place.x + size.x < width + 1e-6, place.y + size.y < height + 1e-6 else { return }
            dots.append(CGRect(x: place.x, y: place.y, width: size.x, height: size.y))
        }
        for row in 0..<max(rows, 0) {
            for column in 0..<max(columns, 0) {
                let place = corner + (first + PatternPoint(Double(column), Double(row))) * cell
                if word.contains(place.x + cell.x / 2, row: row) {
                    add(place + inFrom, dot, to: &coarse)
                } else {
                    for step in [PatternPoint(0, 0), PatternPoint(0.5, 0), PatternPoint(0, 0.5), PatternPoint(0.5, 0.5)] {
                        add(place + step * cell + fineInFrom, dot / 2, to: &fine)
                    }
                }
            }
        }
        return PatternDots(coarse: coarse, fine: fine, tint: dot.x * dot.y / (cell.x * cell.y), finePitch: cell.x / 2, isOnDots: dots?.isAligned == true)
    }
}

private extension CGPath {
    /// A word's outline turned and as large as fits in the middle of a pattern's frame.
    func placed(in shape: PatternShape) -> CGPath {
        let box = boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return self }
        let across = abs(cos(shape.angle)), up = abs(sin(shape.angle))
        let size = min(shape.width * 0.9 / (box.width * across + box.height * up), shape.height * 0.84 / (box.width * up + box.height * across))
        var place = CGAffineTransform(translationX: shape.width / 2, y: shape.height / 2).rotated(by: shape.angle).scaledBy(x: size, y: size)
            .translatedBy(x: -box.midX, y: -box.midY)
        return copy(using: &place) ?? self
    }
}

/// Where rows of points are inside an outline. It's worked out here and not by drawing, so it's the same whatever draws the badge.
private struct PatternSpans {
    /// For each row, where the outline is entered or left, and by how much that turns round it.
    private var crossings: [[(x: Double, turn: Int)]]

    init(of path: CGPath, rows: Int, from top: Double, step: Double) {
        crossings = Array(repeating: [], count: max(rows, 0))
        var start = CGPoint.zero, last = CGPoint.zero, crossings = crossings
        func line(to end: CGPoint) {
            defer { last = end }
            guard last.y != end.y else { return }
            let (upper, lower, turn) = last.y < end.y ? (last, end, 1) : (end, last, -1)
            let first = max(((upper.y - top) / step).rounded(.up), 0), past = min(((lower.y - top) / step).rounded(.up), Double(crossings.count))
            guard first < past else { return }
            for row in Int(first)..<Int(past) {
                let part = (top + Double(row) * step - upper.y) / (lower.y - upper.y)
                crossings[row].append((upper.x + (lower.x - upper.x) * part, turn))
            }
        }
        func curve(_ point: (Double) -> CGPoint) { for piece in 1...12 { line(to: point(Double(piece) / 12)) } }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                line(to: start)
                start = points[0]
                last = start
            case .addLineToPoint:
                line(to: points[0])
            case .addQuadCurveToPoint:
                let (from, by, to) = (last, points[0], points[1])
                curve { part in
                    let rest = 1 - part, a = rest * rest, b = 2 * rest * part, c = part * part
                    return CGPoint(x: a * from.x + b * by.x + c * to.x, y: a * from.y + b * by.y + c * to.y)
                }
            case .addCurveToPoint:
                let (from, one, two, to) = (last, points[0], points[1], points[2])
                curve { part in
                    let rest = 1 - part, a = rest * rest * rest, b = 3 * rest * rest * part, c = 3 * rest * part * part, d = part * part * part
                    return CGPoint(x: a * from.x + b * one.x + c * two.x + d * to.x, y: a * from.y + b * one.y + c * two.y + d * to.y)
                }
            case .closeSubpath:
                line(to: start)
            @unknown default:
                break
            }
        }
        line(to: start)
        self.crossings = crossings
    }

    func contains(_ x: Double, row: Int) -> Bool { crossings[row].reduce(0) { $1.x <= x ? $0 + $1.turn : $0 } != 0 }
}
