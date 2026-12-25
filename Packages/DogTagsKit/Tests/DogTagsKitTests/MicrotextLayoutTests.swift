import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import DogTagsKit

/// Where microtext's letters go. Lengths are in points.
@Suite struct MicrotextLayoutTests {
    private static let points = Units.pointsPerMillimeter
    /// Letters with room round them in every pair, so their boxes tell whether they touch.
    private static let plain = "HINO MED 3085"

    private func layout(_ microtext: MicrotextContent, _ width: Double, _ height: Double) -> MicrotextLayout {
        RenderMicrotext.layout(microtext, size: CGSize(width: width, height: height))
    }

    private func unit(_ microtext: MicrotextContent) throws -> MicrotextUnit { try #require(FontRequests.shared.one { MicrotextUnit(microtext) }) }

    /// The corners of a piece's ink, where it's placed: between the baseline and the top of the capitals.
    private func corners(_ place: MicrotextLayout.Placed, in unit: MicrotextUnit) -> [CGPoint] {
        let piece = unit.pieces[place.piece], left = piece.roomBefore - piece.width / 2, right = piece.width / 2 - piece.roomAfter, half = unit.capHeight / 2
        return [(left, -half), (right, -half), (right, half), (left, half)].map { x, y in
            CGPoint(x: place.middle.x + cos(place.angle) * x - sin(place.angle) * y, y: place.middle.y + sin(place.angle) * x + cos(place.angle) * y)
        }
    }

    /// How deep two boxes are in each other; 0 or less when there's a line between them.
    private func overlap(_ first: [CGPoint], _ second: [CGPoint]) -> Double {
        var least = Double.infinity
        for box in [first, second] {
            for side in 0..<2 {
                let edge = CGVector(dx: box[side + 1].x - box[side].x, dy: box[side + 1].y - box[side].y), length = hypot(edge.dx, edge.dy)
                guard length > 0 else { continue }
                func along(_ points: [CGPoint]) -> [Double] { points.map { ($0.x * edge.dx + $0.y * edge.dy) / length } }
                let own = along(first), other = along(second)
                least = min(least, min(own.max()!, other.max()!) - max(own.min()!, other.min()!))
            }
        }
        return least
    }

    // MARK: Closed paths

    /// On a circle every bend is the same, so the step from each letter to the next one is too, wherever it is: the end meets the
    /// beginning like any two repeats.
    @Test(arguments: [("AUTHENTIC", " • "), ("Ana Silva A-1042", " • "), ("VISITOR", " "), ("OK", ""), ("Ana Silva, Springfield Library, member since 2024", " / ")])
    func aCircleComesRoundWithNoSeam(_ text: String, _ separator: String) throws {
        for (size, across) in [(3.0, 20.0), (3, 23.7), (2, 11), (6, 61.3)] {
            let microtext = MicrotextContent(string: text, path: .oval, font: FontSpec.bold.withSize(size), separator: separator)
            let layout = layout(microtext, across, across), unit = try unit(microtext), count = unit.pieces.count
            #expect(layout.fit.repeats >= 1 && !layout.fit.isCut)
            guard layout.placed.count == layout.fit.repeats * count else {
                // Only without what goes between repeats, when there's room for just one.
                #expect(layout.fit.repeats == 1 && layout.placed.count < count)
                continue
            }
            func step(_ index: Int) -> Double {
                let place = layout.placed[index], next = layout.placed[(index + 1) % layout.placed.count]
                return hypot(next.middle.x - place.middle.x, next.middle.y - place.middle.y)
            }
            for index in layout.placed.indices { #expect(abs(step(index) - step(index % count)) < 1e-3, "\(text) \(size) \(index)") }
            // And round once: turned by the same between them all, a whole turn altogether.
            let turned = try #require(layout.placed.last).angle - layout.placed[0].angle
            #expect(turned > 1.7 * .pi && turned < 2 * .pi)
        }
    }

    @Test(arguments: [MicrotextPath.frame, .oval, .wave]) func lettersOnAPathDontTouch(_ path: MicrotextPath) throws {
        for (width, height, radius) in [(36.0, 20.0, 2.0), (30, 12, 0), (18, 9, 4), (60, 40, 1), (25, 25, 12.5), (41.3, 7.7, 2)] {
            for size in [2.0, 3, 4] {
                let microtext = MicrotextContent(string: Self.plain, path: path, font: FontSpec.bold.withSize(size), cornerRadius: radius)
                let layout = layout(microtext, width, height), unit = try unit(microtext)
                #expect(layout.fit.repeats > 0, "\(width) × \(height)")
                for index in layout.placed.indices where path != .wave || index + 1 < layout.placed.count {
                    let place = layout.placed[index], next = layout.placed[(index + 1) % layout.placed.count]
                    guard !unit.pieces[place.piece].isSpace, !unit.pieces[next.piece].isSpace else { continue }
                    let depth = overlap(corners(place, in: unit), corners(next, in: unit))
                    #expect(depth <= size * 0.005, "\(width) × \(height), \(size) pt, \(index): \(depth)")
                }
            }
        }
    }

    @Test func everyLettersMiddleIsOnTheCircle() throws {
        let microtext = MicrotextContent(string: "Ana Silva A-1042", path: .oval), layout = layout(microtext, 24, 24), unit = try unit(microtext)
        let center = 12 * Self.points, radius = center - unit.ascent + unit.capHeight / 2
        #expect(layout.placed.count > 50)
        for place in layout.placed {
            #expect(abs(hypot(place.middle.x - center, place.middle.y - center) - radius) < 1e-3)
            // Turned with the circle, its top outward.
            let up = CGVector(dx: sin(place.angle), dy: -cos(place.angle))
            #expect(abs((up.dx * (place.middle.x - center) + up.dy * (place.middle.y - center)) / radius - 1) < 1e-4)
        }
        // From the left end, over the top.
        #expect(layout.placed[0].middle.x < center / 4 && layout.placed[1].middle.y < layout.placed[0].middle.y)
    }

    @Test func everyLettersMiddleIsOnTheFrame() throws {
        let microtext = MicrotextContent(string: "Ana Silva A-1042", cornerRadius: 5), layout = layout(microtext, 40, 22), unit = try unit(microtext)
        let inset = unit.ascent - unit.capHeight / 2, radius = 5 * Self.points - inset
        let inside = CGRect(x: inset + radius, y: inset + radius, width: 40 * Self.points - (inset + radius) * 2, height: 22 * Self.points - (inset + radius) * 2)
        var sides = Set<Int>()
        for place in layout.placed {
            // As far as the corners' radius from the rectangle through their middles, and turned to it.
            let x = place.middle.x - min(max(place.middle.x, inside.minX), inside.maxX), y = place.middle.y - min(max(place.middle.y, inside.minY), inside.maxY)
            #expect(abs(hypot(x, y) - radius) < 1e-6)
            #expect(abs((sin(place.angle) * x - cos(place.angle) * y) / radius - 1) < 1e-6)
            if abs(place.angle.truncatingRemainder(dividingBy: .pi / 2)) < 1e-9 { sides.insert(Int((place.angle * 2 / .pi).rounded())) }
        }
        #expect(sides == [0, 1, 2, 3] && layout.placed[0].angle == 0 && abs(layout.placed[0].middle.x - inside.minX) < 3)
    }

    @Test func everyLettersMiddleIsOnTheWave() throws {
        let microtext = MicrotextContent(string: "Ana Silva A-1042", path: .wave, waves: 3), layout = layout(microtext, 50, 8), unit = try unit(microtext)
        let width = 50 * Self.points, height = 8 * Self.points, half = unit.capHeight / 2, top = unit.ascent - half, bottom = height - unit.descent - half
        for place in layout.placed {
            #expect(abs(place.middle.y - ((top + bottom) / 2 - (bottom - top) / 2 * sin(place.middle.x / width * 6 * .pi))) < 0.02)
        }
        // As tall as its frame, and from one end of it to the other, with a whole text at the end.
        #expect(try #require(layout.placed.map(\.middle.y).min()) < top + 0.3 && #require(layout.placed.map(\.middle.y).max()) > bottom - 0.3)
        let last = try #require(layout.placed.last)
        #expect(layout.placed[0].middle.x < 3 && last.middle.x > width - 3 && last.piece == unit.pieces.lastIndex { !$0.isSeparator })
        #expect(layout.fit.repeats > 3 && !layout.fit.isCut)
    }

    /// Waves too many or too tall for letters to follow are flatter.
    @Test func wavesAreNeverTighterThanTextCanTurn() throws {
        for (waves, height) in [(40, 20.0), (12, 30), (1, 50)] {
            let layout = layout(MicrotextContent(string: Self.plain, path: .wave, waves: waves), 40, height), track = try #require(layout.track)
            #expect(track.arcs.allSatisfy { abs($0.bend) * 3 * MicrotextTrack.tightest < 1.05 })
            #expect(layout.fit.repeats > 0)
        }
    }

    // MARK: Too long, too small

    @Test func textLongerThanItsPathIsCutAndSaysSo() throws {
        let long = String(repeating: "Ana Silva ", count: 30)
        for path in [MicrotextPath.frame, .oval, .wave] {
            let fit = CardRenderer.microtextFit(of: MicrotextContent(string: long, path: path), width: 30, height: 12)
            #expect(fit.isCut && fit.repeats == 0 && fit.letters > 20, "\(path)")
            #expect(!CardRenderer.microtextFit(of: MicrotextContent(string: "Ana Silva", path: path), width: 30, height: 12).isCut)
            // As much as fits, from its beginning.
            let layout = layout(MicrotextContent(string: long, path: path), 30, 12)
            #expect(layout.placed.map(\.piece) == Array(0..<fit.letters))
        }
        // Lines go on from one to the next, so there it takes far more.
        #expect(!CardRenderer.microtextFit(of: MicrotextContent(string: long, path: .lines), width: 30, height: 20).isCut)
        #expect(CardRenderer.microtextFit(of: MicrotextContent(string: long, path: .lines), width: 30, height: 5).isCut)
    }

    @Test func aTextWithRoomForOneIsThereOnce() throws {
        // It fits, and what goes between repeats doesn't: it isn't cut, and there's a gap before it begins again.
        let microtext = MicrotextContent(string: "SPRINGFIELD CLUB", path: .oval, separator: String(repeating: "—", count: 30)), unit = try unit(microtext)
        let layout = layout(microtext, 12, 12), first = layout.placed[0], last = try #require(layout.placed.last)
        #expect(layout.fit == MicrotextFit(repeats: 1, isCut: false, letters: 16) && unit.pieces.count == 46)
        #expect(hypot(first.middle.x - last.middle.x, first.middle.y - last.middle.y) > unit.pieces[0].width)
    }

    @Test func aFrameSmallerThanALetterIsLeftEmpty() {
        for path in MicrotextPath.allCases {
            for (width, height) in [(0.4, 0.4), (0.5, 40), (40, 0.5), (0, 10), (10, 0)] {
                let microtext = MicrotextContent(string: "WWW", path: path, font: FontSpec.bold.withSize(6)), layout = layout(microtext, width, height)
                #expect(layout.placed.isEmpty && layout.strips.isEmpty && layout.fit.letters == 0, "\(path) \(width) × \(height)")
                #expect(layout.fit.isCut == (width > 0 && height > 0))
            }
            for empty in ["", "  \n\t "] {
                #expect(layout(MicrotextContent(string: empty, path: path), 40, 20).fit == MicrotextFit(repeats: 0, isCut: false, letters: 0))
            }
        }
        // A strip as tall as the letters and not as their line has one line of them, in the middle.
        let strip = layout(MicrotextContent(string: "MEMBER", path: .lines), 40, 0.9)
        #expect(strip.rows.count == 1 && strip.fit.repeats > 3 && abs(strip.placed[0].middle.y - 0.45 * Self.points) < 0.1)
    }

    // MARK: Lines

    @Test func linesFillTheFrameFromTheTop() throws {
        let microtext = MicrotextContent(string: "MEMBER", path: .lines, lineSpacing: 1.5), layout = layout(microtext, 40, 20), unit = try unit(microtext)
        let step = (unit.ascent + unit.descent + unit.leading) * 1.5, height = 20 * Self.points
        #expect(abs(layout.rows[0].baseline - unit.ascent) < 1e-9)
        for (row, next) in zip(layout.rows, layout.rows.dropFirst()) { #expect(abs(next.baseline - row.baseline - step) < 1e-9) }
        let last = try #require(layout.rows.last).baseline
        #expect(last + unit.descent <= height + 0.02 && last + step + unit.descent > height)
        // From edge to edge.
        #expect(layout.rows.allSatisfy { abs($0.start) < 1e-9 && abs($0.end - 40 * Self.points) < 1e-6 })
        #expect(layout.placed.allSatisfy { $0.angle == 0 })
    }

    @Test func linesStartFurtherIntoTheText() {
        let layout = layout(MicrotextContent(string: "MEMBER 1042", path: .lines), 50, 30)
        let starts = Dictionary(grouping: layout.placed, by: { $0.middle.y }).sorted { $0.key < $1.key }.map { $0.value[0].piece }
        #expect(starts.count > 15 && starts[0] == 0)
        // Neither like the one above nor the one before that.
        for index in 2..<starts.count { #expect(starts[index] != starts[index - 1] && starts[index] != starts[index - 2]) }
    }

    @Test func longTextGoesOnInTheNextLine() throws {
        let microtext = MicrotextContent(string: "Valid only with a photo and a signature on the back, at every door", path: .lines), layout = layout(microtext, 30, 20)
        let unit = try unit(microtext)
        var expected = 0
        for place in layout.placed {
            // Only a space is ever left out, where a line ends.
            while place.piece != expected {
                try #require(unit.pieces[expected].isSpace)
                expected = (expected + 1) % unit.pieces.count
            }
            expected = (expected + 1) % unit.pieces.count
        }
        #expect(layout.fit.repeats >= 3 && !layout.fit.isCut)
    }

    // MARK: Scripts

    @Test func accentsStayWithTheirLetters() throws {
        let name = "Nguyễn Thị Ngọc Ấnh"
        for form in [name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping] {
            let unit = try unit(MicrotextContent(string: form, separator: ""))
            #expect(unit.pieces.count == name.count)
            // Whichever way they're typed they take as much room.
            #expect(abs(unit.width - (try self.unit(MicrotextContent(string: name, separator: ""))).width) < 0.05)
        }
    }

    @Test func arabicLettersStayJoined() throws {
        let microtext = MicrotextContent(string: "عبد الرحمن", path: .lines), unit = try unit(microtext), layout = layout(microtext, 40, 1.4)
        #expect(unit.isRightToLeft && unit.hasJoins)
        // Read from the right: the first letter is at the right edge.
        let first = layout.placed[0]
        #expect(first.piece == unit.pieces.count - 1 && first.middle.x > 40 * Self.points - 2)
        var joined = 0
        for (place, next) in zip(layout.placed, layout.placed.dropFirst()) {
            let step = place.middle.x - next.middle.x, natural = (unit.pieces[place.piece].width + unit.pieces[next.piece].width) / 2
            if unit.pieces[next.piece].isJoined {
                joined += 1
                #expect(abs(step - natural) < 1e-9)
            } else {
                #expect(step > natural)
            }
        }
        #expect(joined > 20)
    }

    /// What goes between repeats stays there when its letters or digits are read in the other direction to the text beside them. They came
    /// among the text's own, and the last repeat on a line left out some of a name.
    @Test func theSeparatorIsAfterTheText() throws {
        for (string, separator) in [("محمد ABC", " / XYZ / "), ("דנה 7 Lee", " VALID "), ("Dana דנה", " 26 "), ("Dana דנה", " • "), ("عبد الرحمن", " • ")] {
            let microtext = MicrotextContent(string: string, path: .wave, separator: separator), unit = try unit(microtext)
            let reading = unit.isRightToLeft ? Array(unit.pieces.reversed()) : unit.pieces, letters = reading.count { !$0.isSeparator }
            #expect(letters == string.count && reading.prefix(letters).allSatisfy { !$0.isSeparator }, "\(string)\(separator)")
            // All of the text is there each time, the last too, with nothing after it.
            let layout = layout(microtext, 80, 5), count = layout.placed.count { !unit.pieces[$0.piece].isSeparator }
            #expect(layout.fit.repeats >= 2 && count == layout.fit.repeats * letters, "\(string)\(separator)")
            #expect(layout.placed.count == layout.fit.repeats * reading.count - (reading.count - letters), "\(string)\(separator)")
            // It takes as much room, and no piece is lost or drawn twice.
            #expect(Set(unit.pieces.flatMap { Array($0.glyphs) }).count == unit.glyphs.count && unit.pieces.reduce(0) { $0 + $1.glyphs.count } == unit.glyphs.count)
        }
    }

    /// Joined letters meet on the baseline, round a bend as on a straight line.
    @Test func arabicLettersMeetOnACurve() throws {
        for path in [MicrotextPath.oval, .frame, .wave] {
            let microtext = MicrotextContent(string: "محمد الكندي", path: path), unit = try unit(microtext), layout = layout(microtext, 24, 12), half = unit.capHeight / 2
            func end(_ place: MicrotextLayout.Placed, _ side: Double) -> CGPoint {
                let along = side * unit.pieces[place.piece].width / 2
                return CGPoint(x: place.middle.x + cos(place.angle) * along - sin(place.angle) * half, y: place.middle.y + sin(place.angle) * along + cos(place.angle) * half)
            }
            #expect(layout.fit.repeats > 0)
            for (place, next) in zip(layout.placed, layout.placed.dropFirst()) where unit.pieces[place.piece].isJoined {
                let right = end(place, 1), left = end(next, -1)
                // Less than the thickness of a stroke.
                #expect(hypot(right.x - left.x, right.y - left.y) < 3 * 0.09, "\(path)")
            }
        }
    }

    /// One word is drawn just as a text layer draws it.
    @Test(arguments: ["محمد", "الكندي", "शर्मा", "Ấnh", "שרה"]) func wordsLookAsTheyDoInText(_ word: String) throws {
        let font = FontSpec.default.withSize(40), frame = CGRect(x: 10, y: 10, width: 60, height: 30)
        // Only once: there's room for no other.
        let micro = CardProbe.layer(.microtext(MicrotextContent(string: word, path: .lines, font: font, separator: String(repeating: " ", count: 60))), frame, .color)
        let text = CardProbe.layer(.text(TextContent(string: word, font: font, color: .black, alignment: .left, fit: .none)), frame, .color)
        func ink(_ layer: Layer) throws -> (box: CGRect, dark: Int) {
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([layer])))
            var box = CGRect.null, dark = 0
            // Clear of the card's round corners.
            for y in 50..<bitmap.height - 50 {
                for x in 50..<bitmap.width - 50 {
                    let shade = 255 - bitmap.pixel(x, y).red
                    dark += shade
                    if shade > 100 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) }
                }
            }
            return (box, dark)
        }
        let own = try ink(micro), other = try ink(text)
        // Letters that aren't joined are further apart: a hair, and what's added to fill the line.
        let microtext = MicrotextContent(string: word, path: .lines, font: font, separator: ""), unit = try unit(microtext)
        let row = try #require(RenderMicrotext.layout({ var spaced = microtext; spaced.separator = String(repeating: " ", count: 60); return spaced }(), size: frame.size).rows.first)
        let opened = row.end - row.start - unit.width + Double(unit.pieces.dropLast().count { !$0.isJoined }) * font.size * MicrotextUnit.openness
        #expect(abs(own.box.width - other.box.width - opened / Self.points * RenderProbe.dpi / Units.millimetersPerInch) <= 4, "\(own.box) \(other.box)")
        // Text has the Mac's smoothing, which makes it a little bolder.
        #expect(abs(own.box.height - other.box.height) <= 2 && (0.9...1.02).contains(Double(own.dark) / Double(other.dark)))
    }

    @Test func emojiAreLeftOut() throws {
        let with = MicrotextContent(string: "Ana ⭐️🐶 7"), without = try unit(MicrotextContent(string: "Ana  7"))
        let unit = try unit(with)
        #expect(unit.pieces.count == without.pieces.count && abs(unit.width - without.width) < 1e-6)
        #expect(CardRenderer.microtextFit(of: with, width: 40, height: 20).leavesOutCharacters)
        #expect(!CardRenderer.microtextFit(of: MicrotextContent(string: "Ana 7"), width: 40, height: 20).leavesOutCharacters)
        #expect(CardRenderer.microtextFit(of: MicrotextContent(string: "🐶"), width: 40, height: 20) == MicrotextFit(repeats: 0, isCut: false, letters: 0, leavesOutCharacters: true))
    }

    // MARK: The same forever

    /// What a badge printed years from now has to match.
    @Test func theSameSettingsGiveTheSamePlaces() throws {
        func summary(_ microtext: MicrotextContent, _ width: Double, _ height: Double) -> [Double] {
            let layout = layout(microtext, width, height), places = [layout.placed.count / 3, layout.placed.count - 1].map { layout.placed[$0] }
            return ([Double(layout.placed.count)] + places.flatMap { [$0.middle.x, $0.middle.y, $0.angle] }).map { ($0 * 1000).rounded() / 1000 }
        }
        func isSame(_ found: [Double], _ known: [Double]) -> Bool { found.count == known.count && zip(found, known).allSatisfy { abs($0 - $1) < 0.006 } }
        for (path, known) in Self.known {
            let found = summary(MicrotextContent(string: "Ana Silva A-1042", path: path), 40, 20)
            #expect(isSame(found, known), "\(path): \(found)")
        }
    }

    private static let known: [(MicrotextPath, [Double])] = [
        (.lines, [1031, 79.819, 17.971, 0, 112.492, 54.235, 0]),
        (.frame, [209, 110.771, 3.383, 0.928, 5.087, 1.899, 6.13]),
        (.oval, [171, 79.295, 4.209, 0.215, 1.864, 28.841, 4.674]),
        (.wave, [149, 35.831, 48.001, 1.104, 112.03, 32.387, -1.24]),
    ]

    // MARK: Hostile numbers

    @Test func numbersFromADamagedFileDoNoHarm() throws {
        let numbers = [Double.nan, .infinity, -.infinity, -1, 0, 1e-300, 1e300, 100_000]
        let time = WorkTimer.seconds {
            for path in MicrotextPath.allCases {
                for number in numbers {
                    for change in 0..<6 {
                        var microtext = MicrotextContent(string: "Ana Silva", path: path), width = 40.0, height = 20.0
                        switch change {
                        case 0: microtext.font.size = number
                        case 1: microtext.lineSpacing = number
                        case 2: microtext.cornerRadius = number
                        case 3: width = number
                        case 4: height = number
                        default: microtext.waves = number.isFinite && abs(number) < 1e6 ? Int(number) : number > 0 ? .max : .min
                        }
                        let layout = layout(microtext, width, height)
                        #expect(layout.placed.count <= MicrotextLayout.mostPieces)
                        #expect(layout.placed.allSatisfy { $0.middle.x.isFinite && $0.middle.y.isFinite && $0.angle.isFinite })
                    }
                }
            }
        }
        #expect(time < 20, "\(time) s")
    }

    @Test func thereAreOnlySoManyLetters() throws {
        // The smallest type on the largest card, and a text longer than a book.
        let book = String(repeating: "Ana Silva \u{1F436} عبد الرحمن\n", count: 60_000)
        for path in MicrotextPath.allCases {
            for (text, side) in [("A", 100_000.0), (book, 100_000), (book, 50)] {
                let microtext = MicrotextContent(string: text, path: path, font: FontSpec.bold.withSize(1), separator: text == "A" ? "" : book)
                var letters = 0
                let time = WorkTimer.seconds { letters = CardRenderer.microtextFit(of: microtext, width: side, height: side).letters }
                #expect(letters > 0 && letters <= MicrotextLayout.mostPieces)
                #expect(time < 5, "\(path) \(side): \(time) s")
            }
        }
        #expect(CardRenderer.microtextFit(of: MicrotextContent(string: book, path: .lines), width: 100, height: 100).isCut)
    }

    @Test func aMissingFontHasAStandIn() throws {
        let microtext = MicrotextContent(string: "Ana", font: FontSpec(name: "NoSuchFace-Bold", family: "No Such Family", size: 3))
        #expect(layout(microtext, 40, 20).fit.repeats > 5)
    }
}
