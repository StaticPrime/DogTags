import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Where a pattern's lines, words and dots go.
@Suite struct PatternGeometryTests {
    private typealias P = PatternProbe
    private static let sizes = [P.card, CGSize(width: 53.98, height: 85.6), CGSize(width: 25, height: 25), CGSize(width: 80, height: 6), CGSize(width: 4, height: 60)]

    private func shape(_ pattern: PatternContent, _ size: CGSize = P.card) throws -> PatternShape { try #require(PatternShape(pattern, size: size)) }

    private func distance(_ one: PatternPoint, _ two: PatternPoint) -> Double { let way = one - two; return (way * way).sum().squareRoot() }

    /// How long all of a pattern's lines are, inside its frame.
    private func length(_ pattern: PatternContent, _ size: CGSize = P.card) throws -> Double {
        let frame = CGRect(origin: .zero, size: size)
        return try shape(pattern, size).curves.reduce(0) { sum, curve in
            let points = curve.points + (curve.isClosed ? [curve.points[0]] : [])
            return sum + zip(points, points.dropFirst()).reduce(0) { frame.contains(CGPoint(($1.0 + $1.1) / 2)) ? $0 + distance($1.0, $1.1) : $0 }
        }
    }

    // MARK: Staying inside

    @Test(arguments: [PatternKind.rosette, .ribbon, .frame], sizes) func linesStayInTheirFrame(_ kind: PatternKind, _ size: CGSize) throws {
        for (depth, repeats, seed) in [(0, 1, 1), (0.5, kind.usualRepeats, 1), (1, 7, 2), (0.8, 60, 3), (1, 1, 4)] {
            for width in [0.25, 2] {
                let pattern = P.pattern(kind) { ($0.depth, $0.repeats, $0.seed, $0.lineWidth) = (Double(depth), repeats, seed, width) }
                let shape = try shape(pattern, size), inside = CGRect(origin: .zero, size: size).insetBy(dx: shape.margin - 0.02, dy: shape.margin - 0.02)
                let box = shape.curves.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
                #expect(inside.contains(box), "\(kind) \(size) \(depth) \(repeats): \(box)")
                // And they fill it.
                #expect(box.width > size.width * 0.7 && box.height > size.height * 0.7, "\(kind) \(size) \(depth) \(repeats): \(box)")
            }
        }
    }

    @Test(arguments: sizes) func aCopyMarksDotsAreWhole(_ size: CGSize) throws {
        for (angle, spacing, width) in [(0.0, 0.5, 0.5), (30, 0.7, 1), (0, 1, 5)] {
            let mark = try shape(P.pattern(.copyMark) { ($0.angle, $0.spacing, $0.lineWidth) = (angle, spacing, width) }, size).copyMark(of: P.word, dots: nil)
            #expect((mark.coarse + mark.fine).allSatisfy(CGRect(origin: .zero, size: size).insetBy(dx: -1e-5, dy: -1e-5).contains))
            #expect(!mark.coarse.isEmpty && !mark.fine.isEmpty)
            // Four fine ones have as much ink as a coarse one.
            #expect(abs(mark.coarse[0].width - mark.fine[0].width * 2) < 1e-9 && abs(mark.coarse[0].height - mark.fine[0].height * 2) < 1e-9)
        }
    }

    /// Dots a printer can make: whole ones, in step with its own.
    @Test(arguments: [200.0, 300, 600, 1200]) func aCopyMarksDotsAreThePrinters(_ dpi: Double) throws {
        let scale = dpi / Units.millimetersPerInch, off = CGPoint(x: 0.31, y: 0.77)
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: off.x, ty: 900 + off.y)
        let dots = try #require(RenderDots(perMillimeter: scale, transform: transform, size: P.card))
        for (spacing, width) in [(0.5, 0.5), (0.05, 0.1), (0.8, 1), (0.33, 3)] {
            let mark = try shape(P.pattern(.copyMark) { ($0.spacing, $0.lineWidth) = (spacing, width) }).copyMark(of: P.word, dots: dots)
            #expect(mark.isOnDots && !mark.coarse.isEmpty && !mark.fine.isEmpty)
            func isWhole(_ value: Double) -> Bool { abs(value - value.rounded()) < 1e-6 }
            for dot in mark.coarse + mark.fine {
                let box = dot.applying(transform)
                guard isWhole(box.minX), isWhole(box.minY), isWhole(box.width), isWhole(box.height), box.width > 0.5, box.height > 0.5 else {
                    Issue.record("\(dpi) \(spacing) \(width): \(box)")
                    break
                }
            }
        }
    }

    // MARK: Seams

    @Test(arguments: [PatternKind.rosette, .frame], [1, 2, 5, 12, 23, 24, 60]) func linesThatGoRoundHaveNoSeam(_ kind: PatternKind, _ repeats: Int) throws {
        for seed in 1...6 {
            let curves = try shape(P.pattern(kind) { ($0.repeats, $0.seed, $0.depth) = (repeats, seed, 0.7) }).curves
            var starts = curves.filter { !$0.isClosed }.map { ($0.points[0], $0.steps[0]) }
            for curve in curves {
                let (last, step) = (curve.points[curve.points.count - 1], curve.steps[curve.steps.count - 1])
                if curve.isClosed {
                    // The piece that closes it is no longer than the others are, and turns no more.
                    let gap = zip(curve.points, curve.points.dropFirst()).map { distance($0, $1) }.max() ?? 0
                    let turn = zip(curve.steps, curve.steps.dropFirst()).map { distance($0, $1) }.max() ?? 0
                    #expect(distance(last, curve.points[0]) < gap * 1.1 && distance(step, curve.steps[0]) < turn * 1.1, "\(kind) \(repeats) \(seed)")
                } else if let next = starts.firstIndex(where: { distance($0.0, last) < 1e-6 && distance($0.1, step) < 1e-6 }) {
                    // It ends where the next one starts, and each start is one line's end.
                    starts.remove(at: next)
                } else {
                    Issue.record("A line of \(kind) with \(repeats) loops and seed \(seed) ends nowhere")
                }
            }
            #expect(starts.isEmpty)
        }
    }

    @Test(arguments: [1, 5, 6, 60]) func aRibbonsLinesMeetAtItsEnds(_ repeats: Int) throws {
        for (seed, size) in [(1, CGSize(width: 80, height: 12)), (2, CGSize(width: 12, height: 80)), (3, CGSize(width: 40, height: 30))] {
            let curves = try shape(P.pattern(.ribbon) { ($0.repeats, $0.seed) = (repeats, seed) }, size).curves
            for ends in [curves.map { $0.points[0] }, curves.map { $0.points[$0.points.count - 1] }] {
                let alone = ends.enumerated().count { index, end in !ends.enumerated().contains { $0 != index && distance($1, end) < 1e-6 } }
                // In each of up to three strands, the lines at its top and its bottom are just then going neither up nor down.
                #expect(alone <= 6 && alone < ends.count / 2, "\(repeats) loops, seed \(seed): \(alone) of \(ends.count)")
                // All on one straight line across the frame.
                let places = ends.map { size.width > size.height ? $0.x : $0.y }
                #expect(places.max()! - places.min()! < 1e-6)
            }
        }
    }

    /// No line has a corner in it, or a loop where there shouldn't be one.
    @Test(arguments: PatternProbe.lined) func linesAreSmooth(_ kind: PatternKind) throws {
        for (depth, repeats, seed) in [(0.5, kind.usualRepeats, 1), (1, kind.usualRepeats, 2), (0.3, 20, 3), (0, 9, 4)] {
            for curve in try shape(P.pattern(kind) { ($0.depth, $0.repeats, $0.seed) = (Double(depth), repeats, seed) }).curves {
                // The curves themselves, each in twelve pieces.
                var places: [PatternPoint] = []
                for index in 1..<curve.points.count {
                    let start = curve.points[index - 1], end = curve.points[index], one = start + curve.steps[index - 1] / 3, two = end - curve.steps[index] / 3
                    for piece in 0..<12 {
                        let part = Double(piece) / 12, rest = 1 - part
                        let near = start * (rest * rest * rest) + one * (3 * rest * rest * part), far = two * (3 * rest * part * part) + end * (part * part * part)
                        places.append(near + far)
                    }
                }
                let steps = zip(places, places.dropFirst()).map { $1 - $0 }.filter { distance($0, .zero) > 0.01 }
                let least = zip(steps, steps.dropFirst()).map { ($0 * $1).sum() / distance($0, .zero) / distance($1, .zero) }.min() ?? 1
                guard least > 0.7 else {
                    Issue.record("\(kind) \(depth) \(repeats): \(least)")
                    return
                }
            }
        }
    }

    // MARK: Settings

    @Test func everySeedIsAnotherPattern() throws {
        for kind in P.lined {
            let seeds = Array(-10...30) + [Int.min, Int.max, 1 << 32, 1 << 53]
            let sums = try seeds.map { seed in P.checksum(try P.numbers(P.pattern(kind) { ($0.seed, $0.spacing) = (seed, 4) }, size: CGSize(width: 30, height: 20))) }
            #expect(Set(sums).count == seeds.count, "\(kind)")
        }
    }

    /// The inspector shows a setting only where it does something, and there it can be seen.
    @Test(arguments: PatternKind.allCases) func settingsChangeTheKindsTheyApplyTo(_ kind: PatternKind) throws {
        let frame = CGRect(x: 10, y: 10, width: 50, height: 30), usual = P.pattern(kind) { $0.string = kind.hasWords ? "OK" : "" }
        func picture(_ pattern: PatternContent) throws -> [Int] {
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([P.layer(pattern, frame)]), dpi: 300))
            return (120..<470).flatMap { y in (120..<708).map { bitmap.pixel($0, y).red } }
        }
        let before = try picture(usual), ink = before.count { $0 < 200 }
        func check(_ name: String, _ uses: Bool, _ change: (inout PatternContent) -> Void) throws {
            var pattern = usual
            change(&pattern)
            let sources = try [pattern, usual].map { PatternFigure.Source($0, shape: try shape($0), dots: nil) }
            #expect((sources[0] != sources[1]) == uses, "\(kind) \(name)")
            let changed = zip(before, try picture(pattern)).count { abs($0 - $1) > 40 }
            #expect(uses ? changed > ink / 8 : changed == 0, "\(kind) \(name): \(changed) of \(ink)")
        }
        try check("repeats", kind.usesRepeats) { $0.repeats += 2 }
        try check("depth", kind.usesDepth) { $0.depth = 0.75 }
        try check("angle", kind.usesAngle) { $0.angle += 25 }
        try check("spacing", kind.usesSpacing) { $0.spacing *= 1.4 }
        try check("seed", kind.usesSeed) { $0.seed += 1 }
        try check("line width", kind.usesLineWidth) { $0.lineWidth *= 3 }
        try check("words", kind.hasWords) { $0.string = "NO" }
    }

    @Test func linesAreAsFarApartAsAsked() throws {
        for spacing in [0.4, 0.8, 2] {
            let lines = try shape(P.pattern(.fineLines) { ($0.depth, $0.spacing) = (0, spacing) }).curves
            #expect(zip(lines, lines.dropFirst()).allSatisfy { abs(distance($0.points[0], $1.points[0]) - spacing) < 0.05 * spacing })
            let rows = try shape(P.pattern(.words) { ($0.angle, $0.spacing) = (0, spacing * 3) }).rows(of: P.word)
            let heights = Set(rows.middles.map { ($0.y * 1000).rounded() }).sorted()
            #expect(zip(heights, heights.dropFirst()).allSatisfy { abs($1 - $0 - spacing * 3000) < 2 })
        }
        for kind in P.lined {
            // Half as far apart, there are about twice as many.
            let wide = try length(P.pattern(kind) { $0.spacing = 1.2 }), close = try length(P.pattern(kind) { $0.spacing = 0.6 })
            #expect((1.6...2.5).contains(close / wide), "\(kind): \(close / wide)")
        }
    }

    @Test func raysHaveNoBlotInTheMiddle() throws {
        for (repeats, seed, spacing) in [(1, 1, 0.8), (3, 2, 0.5), (6, 3, 1.2)] {
            let curves = try shape(P.pattern(.rays) { ($0.repeats, $0.seed, $0.spacing) = (repeats, seed, spacing) }).curves
            let middle = PatternPoint(P.card.width / 2, P.card.height / 2)
            // How many lines go through a circle, against how many would be `spacing` apart on it.
            for radius in [1.5, 3, 6, 12, 25] {
                let crossing = curves.count { distance($0.points[0], middle) < radius }
                #expect(Double(crossing) * spacing < 2 * .pi * radius * 1.8, "\(radius) mm out: \(crossing)")
            }
        }
    }

    @Test func aWordIsInTheMiddleOfItsRows() throws {
        for angle in [0.0, -30, 90, 200] {
            let rows = try shape(P.pattern(.words) { $0.angle = angle }).rows(of: P.word)
            #expect(rows.middles.contains { abs($0.x - P.card.width / 2) < 1e-9 && abs($0.y - P.card.height / 2) < 1e-9 })
            // None is drawn that isn't seen.
            let frame = CGRect(origin: .zero, size: P.card).insetBy(dx: -rows.typeSize, dy: -rows.typeSize)
            #expect(rows.middles.allSatisfy { rows.box(at: $0).intersects(frame) })
        }
    }

    // MARK: Damaged files

    @Test(arguments: PatternKind.allCases) func numbersThatAreNoNumbers(_ kind: PatternKind) throws {
        for bad in [Double.nan, .infinity, -.infinity, -1, 1e300, -1e300, 1e-300] {
            for change in [{ $0.lineWidth = bad }, { $0.spacing = bad }, { $0.depth = bad }, { $0.angle = bad }] as [(inout PatternContent) -> Void] {
                guard let shape = PatternShape(P.pattern(kind, change), size: CGSize(width: 30, height: 20)) else { continue }
                #expect([shape.lineWidth, shape.spacing, shape.depth, shape.angle].allSatisfy(\.isFinite) && shape.spacing >= PatternShape.leastSpacing)
                #expect(try P.numbers(P.pattern(kind, change), size: CGSize(width: 30, height: 20)).allSatisfy(\.isFinite), "\(kind) \(bad)")
            }
            #expect((PatternShape(P.pattern(kind), size: CGSize(width: bad, height: 20)) == nil) == (bad != 1e300))
            #expect((PatternShape(P.pattern(kind), size: CGSize(width: 20, height: bad)) == nil) == (bad != 1e300))
        }
        for repeats in [Int.min, -1, 0, 61, Int.max] {
            #expect(try P.numbers(P.pattern(kind) { ($0.repeats, $0.seed) = (repeats, repeats) }).allSatisfy(\.isFinite))
        }
        #expect(PatternShape(P.pattern(kind), size: .zero) == nil && PatternShape(P.pattern(kind), size: CGSize(width: 1e-300, height: 20)) == nil)
        #expect((PatternShape(P.pattern(kind) { $0.lineWidth = 0 }, size: P.card) == nil) == kind.usesLineWidth)
    }

    /// The finest settings on frames of any shape are made of no more than can be drawn, in no more than a moment.
    @Test(arguments: PatternKind.allCases) func extremesAreBounded(_ kind: PatternKind) throws {
        for size in [P.card, CGSize(width: 1e5, height: 1e5), CGSize(width: 1e5, height: 0.1), CGSize(width: 0.01, height: 0.3)] {
            for (spacing, repeats, depth) in [(0.0, 60, 1.0), (1e5, 1, 0)] {
                let string = String(repeating: spacing == 0 ? "I" : "Wg&", count: 100_000)
                let pattern = P.pattern(kind) { ($0.spacing, $0.repeats, $0.depth, $0.lineWidth, $0.string) = (spacing, repeats, depth, 0.01, string) }
                let shape = try shape(pattern, size)
                var figure: PatternFigure?
                let seconds = WorkTimer.seconds { figure = PatternFigure(PatternFigure.Source(pattern, shape: shape, dots: nil), pattern: pattern) }
                #if DEBUG
                #expect(seconds < 8, "\(kind) \(size) \(spacing): \(seconds)")
                #else
                #expect(seconds < 0.1, "\(kind) \(size) \(spacing): \(seconds)")
                #endif
                let made = try #require(figure)
                #expect(made.lines.count <= PatternLimits.lines && made.cost < 300_000, "\(kind) \(size) \(spacing): \(made.lines.count) lines, \(made.cost)")
                #expect((made.words?.middles.count ?? 0) <= PatternLimits.words)
                #expect((made.words.map { $0.middles.count * $0.pieces } ?? 0) <= PatternLimits.outlines * 2)
            }
        }
    }

    @Test func wordsThatAreNoWords() {
        for string in ["", "   ", "\n\n", "🦊"] { #expect(PatternWord(P.pattern(.words) { $0.string = string }) == nil, "\(string)") }
        for string in ["Ana\nSilva", "e" + String(repeating: "\u{301}", count: 5000), "\u{202E}abc", "שלום", "\u{0}A", "日本"] {
            let word = PatternWord(P.pattern(.words) { $0.string = string })
            #expect(word.map { $0.width.isFinite && $0.width > 0 && $0.pieces < 100_000 } == true, "\(string.prefix(9))")
        }
        // The same as the first two hundred characters.
        #expect(PatternWord(P.pattern(.words) { $0.string = String(repeating: "A", count: 1_000_000) })?.width == PatternWord(P.pattern(.words) { $0.string = String(repeating: "A", count: 200) })?.width)
    }
}
