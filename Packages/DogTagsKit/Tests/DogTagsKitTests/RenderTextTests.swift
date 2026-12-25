import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct RenderTextTests {
    private let box = CGRect(x: 10, y: 10, width: 48, height: 9)

    private func textLayer(_ text: TextContent, frame: CGRect? = nil) -> Layer {
        Layer(name: "Text", content: .text(text), placement: Placement(frame: frame ?? box))
    }

    @Test func shrinkToFitShrinksLongTextDownToTheMinimum() {
        let long = TextContent(string: "Maximiliana Alexandrina Featherstonehaugh-Worthington", font: .bold.withSize(14), alignment: .left)
        let fitted = CardRenderer.fittedFontSize(for: long, width: box.width, height: box.height)
        #expect(fitted < 14)
        #expect(fitted >= long.minimumFontSize)
        // It fits at that size: one line in the box, no word broken.
        let layout = CardRenderer.textLayout(of: long, width: box.width, height: box.height)
        #expect(layout.fontSize == fitted)
        #expect(layout.bounds.height <= box.height + 0.01)

        let short = TextContent(string: "Al", font: .bold.withSize(14))
        #expect(CardRenderer.fittedFontSize(for: short, width: box.width, height: box.height) == 14)

        var unfitted = long
        unfitted.fit = .none
        #expect(CardRenderer.fittedFontSize(for: unfitted, width: box.width, height: box.height) == 14)

        var tiny = long
        tiny.minimumFontSize = 6
        #expect(CardRenderer.fittedFontSize(for: tiny, width: 3, height: 2) == 6)

        var empty = long
        empty.string = ""
        #expect(CardRenderer.fittedFontSize(for: empty, width: 3, height: 2) == 14)
    }

    @Test func shrinkToFitAvoidsBreakingWords() throws {
        // Two lines' room, but one long word: it shrinks until the word fits a line.
        let word = TextContent(string: "Featherstonehaugh", font: .default.withSize(30), minimumFontSize: 4)
        let size = CardRenderer.fittedFontSize(for: word, width: 30, height: 30)
        let layout = CardRenderer.textLayout(of: word, width: 30, height: 30)
        #expect(size < 30)
        #expect(layout.lines.count == 1)
        // A single letter wider than its box shrinks too.
        let letter = TextContent(string: "W", font: .bold.withSize(60), minimumFontSize: 4)
        let shrunk = CardRenderer.fittedFontSize(for: letter, width: 5, height: 40)
        #expect(shrunk < 20)
        let line = try #require(CardRenderer.textLayout(of: letter, width: 5, height: 40).lines.first)
        #expect(line.width <= 5.01)
    }

    @Test(.timeLimit(.minutes(1))) func shrinkingStopsWhenSizesCantGetAnyCloser() {
        // Ordinary sizes narrow to a twentieth of a point.
        let ordinary = RenderTextCache.largestFitting(from: 1, to: 100) { $0 <= 12.34 }
        #expect(ordinary <= 12.34 && 12.34 - ordinary < 0.05)

        // Sizes far past any card's are more than a twentieth of a point apart, so the gap stops shrinking before then.
        var tries = 0
        let found = RenderTextCache.largestFitting(from: 5, to: 1e25) { size in
            tries += 1
            return size < 3e20
        }
        #expect(found < 3e20 && found > 3e20 * 0.999_999)
        #expect(tries < 200)

        // A damaged file's text, far larger than any card, in a box nearly as large.
        let huge = TextContent(string: "Hello", font: .default.withSize(1e25), fit: .shrinkToFit, minimumFontSize: 5)
        let size = CardRenderer.fittedFontSize(for: huge, width: 1e20, height: 1e20)
        #expect(size >= 5 && size < 1e25)
        // Or a size near the largest number there is, which rounding to hundredths of a point mustn't overflow.
        let largest = TextContent(string: "Hello", font: .default.withSize(1.7e308), fit: .shrinkToFit, minimumFontSize: 5)
        let fitted = CardRenderer.fittedFontSize(for: largest, width: 1e306, height: 1e306)
        #expect(fitted.isFinite && fitted >= 5 && fitted < 1.7e308)
    }

    @Test func textDrawsInItsBox() throws {
        let text = TextContent(string: "Full Name", font: .bold.withSize(14), alignment: .left)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([textLayer(text)])))
        #expect(bitmap.darkPixels(in: box) > 200)
        #expect(bitmap.darkPixels(in: CGRect(x: 10, y: 25, width: 48, height: 9)) == 0)

        var empty = text
        empty.string = ""
        let blank = try #require(RenderProbe.render(RenderProbe.design([textLayer(empty)])))
        #expect(blank.darkPixels(in: box) == 0)
    }

    @Test func textColorIsUsed() throws {
        let text = TextContent(string: "IIIIIIII", font: .bold.withSize(24), color: RGBAColor(red: 1, green: 0, blue: 0))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([textLayer(text, frame: CGRect(x: 10, y: 10, width: 60, height: 15))])))
        let layout = CardRenderer.textLayout(of: text, width: 60, height: 15)
        let line = try #require(layout.lines.first)
        // Somewhere along the middle of the letters, a pure red pixel.
        let y = 10 + line.origin.y - line.ascent / 3
        let reds = (0..<600).map { bitmap.at(10 + Double($0) / 10, y) }.filter { $0.isClose(to: RenderPixel(255, 0, 0), tolerance: 3) }
        #expect(!reds.isEmpty)
    }

    @Test func alignmentMovesTheText() throws {
        func inkCenter(_ alignment: TextAlignment, _ vertical: VerticalAlignment = .middle) throws -> CGPoint {
            let text = TextContent(string: "ID", font: .bold.withSize(10), alignment: alignment, verticalAlignment: vertical, fit: .none)
            let frame = CGRect(x: 10, y: 10, width: 60, height: 30)
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([textLayer(text, frame: frame)])))
            var sumX = 0.0, sumY = 0.0, count = 0.0
            for y in stride(from: frame.minY, to: frame.maxY, by: 0.1) {
                for x in stride(from: frame.minX, to: frame.maxX, by: 0.1) where bitmap.at(x, y).red < 128 {
                    sumX += x
                    sumY += y
                    count += 1
                }
            }
            return CGPoint(x: sumX / max(count, 1), y: sumY / max(count, 1))
        }
        let left = try inkCenter(.left), center = try inkCenter(.center), right = try inkCenter(.right)
        #expect(left.x < 20)
        #expect(abs(center.x - 40) < 3)
        #expect(right.x > 60)
        let top = try inkCenter(.center, .top), bottom = try inkCenter(.center, .bottom)
        #expect(top.y < 16)
        #expect(abs(center.y - 25) < 3)
        #expect(bottom.y > 34)
    }

    @Test func underlinesDrawBelowTheBaseline() throws {
        let frame = CGRect(x: 10, y: 10, width: 60, height: 20)
        var text = TextContent(string: "nnnnnn", font: .default.withSize(20), alignment: .left)
        let layout = CardRenderer.textLayout(of: text, width: frame.width, height: frame.height)
        let line = try #require(layout.lines.first)
        let band = CGRect(x: frame.minX + 1, y: frame.minY + line.origin.y + 0.2, width: 20, height: line.descent * 0.8)
        let plain = try #require(RenderProbe.render(RenderProbe.design([textLayer(text, frame: frame)])))
        #expect(plain.darkPixels(in: band) == 0)
        text.isUnderlined = true
        let underlined = try #require(RenderProbe.render(RenderProbe.design([textLayer(text, frame: frame)])))
        #expect(underlined.darkPixels(in: band) > 50)
    }

    @Test func outlinesGoAroundTheLetters() throws {
        let red = RGBAColor(red: 1, green: 0, blue: 0)
        let text = TextContent(string: "O", font: .bold.withSize(60), color: .black, outline: Stroke(color: red, width: 3))
        let frame = CGRect(x: 20, y: 5, width: 40, height: 40)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([textLayer(text, frame: frame)])))
        var reds = 0, blacks = 0
        for y in stride(from: frame.minY, to: frame.maxY, by: 0.2) {
            for x in stride(from: frame.minX, to: frame.maxX, by: 0.2) {
                let pixel = bitmap.at(x, y)
                if pixel.isClose(to: RenderPixel(255, 0, 0), tolerance: 8) { reds += 1 }
                if pixel.isClose(to: .black, tolerance: 8) { blacks += 1 }
            }
        }
        #expect(reds > 100)
        #expect(blacks > 100)
    }

    @Test func caseSpacingAndLinesShapeTheLayout() throws {
        var text = TextContent(string: "Full Name", font: .default.withSize(10), alignment: .left, fit: .none)
        text.textCase = .uppercase
        #expect(CardRenderer.textLayout(of: text, width: 60, height: 20).string == "FULL NAME")

        let plainWidth = try #require(CardRenderer.textLayout(of: text, width: 60, height: 20).lines.first).width
        text.letterSpacing = 4
        let spacedWidth = try #require(CardRenderer.textLayout(of: text, width: 60, height: 20).lines.first).width
        #expect(spacedWidth > plainWidth + Units.millimeters(fromPoints: 4) * 7)

        var lines = TextContent(string: "First\nSecond", font: .default.withSize(10), fit: .none)
        let single = CardRenderer.textLayout(of: lines, width: 60, height: 20)
        #expect(single.lines.count == 2)
        lines.lineSpacing = 2
        let double = CardRenderer.textLayout(of: lines, width: 60, height: 20)
        let step = single.lines[1].origin.y - single.lines[0].origin.y
        let doubled = double.lines[1].origin.y - double.lines[0].origin.y
        #expect(abs(doubled - step * 2) < 0.01)
    }

    @Test func justifiedLinesFillTheWidth() throws {
        let text = TextContent(string: "If found, please return this badge to the front desk of the building.", font: .default.withSize(10),
                               alignment: .justified, fit: .none)
        let layout = CardRenderer.textLayout(of: text, width: 40, height: 30)
        #expect(layout.lines.count >= 3)
        let first = try #require(layout.lines.first)
        #expect(first.width > 39.5 && first.width < 42)
        let last = try #require(layout.lines.last)
        #expect(last.width < 39)
    }

    @Test func editorLayoutHasCaretsAndLines() throws {
        let empty = CardRenderer.textLayout(of: TextContent(string: "", alignment: .center), width: 40, height: 10)
        #expect(empty.lines.count == 1)
        #expect(abs(empty.caretRect(at: 0).minX - 20) < 0.01)

        let trailing = CardRenderer.textLayout(of: TextContent(string: "One\n", alignment: .left, fit: .none), width: 40, height: 10)
        #expect(trailing.lines.count == 2)
        #expect(trailing.lineIndex(forOffset: 4) == 1)
        #expect(trailing.caretRect(at: 4).minY > trailing.caretRect(at: 0).minY)

        let text = TextContent(string: "Avery Quinn", alignment: .left, fit: .none)
        let layout = CardRenderer.textLayout(of: text, width: 40, height: 10)
        let line = try #require(layout.lines.first)
        #expect(line.range == 0..<11)
        #expect(line.caretPositions.count == 12)
        #expect(zip(line.caretPositions, line.caretPositions.dropFirst()).allSatisfy { $0 < $1 })
        let caret = layout.caretRect(at: 5)
        #expect(layout.offset(at: CGPoint(x: caret.minX + 0.05, y: caret.midY)) == 5)
        #expect(layout.offset(at: CGPoint(x: -5, y: caret.midY)) == 0)
        #expect(layout.offset(at: CGPoint(x: 100, y: caret.midY)) == 11)

        // Past the end of a wrapped line, the caret stays on it, before its space.
        let wrapped = CardRenderer.textLayout(of: text, width: 15, height: 20)
        #expect(wrapped.lines.map(\.range) == [0..<6, 6..<11])
        let first = try #require(wrapped.lines.first)
        #expect(wrapped.offset(at: CGPoint(x: 14.9, y: first.origin.y)) == 5)
        #expect(wrapped.lineIndex(forOffset: 6) == 1)
    }

    @Test func missingFontsFallBackToTheirFamilyOrHelveticaNeue() {
        let missing = FontSpec(name: "NoSuchFace-BoldItalic", family: "No Such Family", size: 12)
        let font = FontRequests.shared.font(missing, size: 12)
        #expect(CTFontCopyFamilyName(font) as String == "Helvetica Neue")
        let traits = CTFontGetSymbolicTraits(font)
        #expect(traits.contains(.traitBold))
        #expect(traits.contains(.traitItalic))

        let familyOnly = FontSpec(name: "NoSuchFace-Regular", family: "Times New Roman", size: 12)
        if FontRequests.installedFamily("Times New Roman") != nil {
            #expect(CTFontCopyFamilyName(FontRequests.shared.font(familyOnly, size: 12)) as String == "Times New Roman")
        }
        #expect(CTFontCopyPostScriptName(FontRequests.shared.font(.bold, size: 9)) as String == "HelveticaNeue-Bold")
        #expect(CTFontGetSize(FontRequests.shared.font(.bold, size: 9)) == 9)
    }

    /// Some names are written with another form of a letter, which counts as the same text but isn't drawn the same: one person's mustn't be
    /// drawn as the last one's was.
    @Test func anotherFormOfALetterIsDrawnAsItself() throws {
        let forms = ["\u{795E}\u{8C37}", "\u{FA19}\u{8C37}"], font = FontSpec(name: "HiraginoSans-W6", family: "Hiragino Sans", size: 24)
        #expect(forms[0] == forms[1])
        for fit in TextFit.allCases {
            let drawn = try forms.map { form in
                let layer = Layer(name: "Name", content: .text(TextContent(string: form, font: font, fit: fit)), placement: Placement(x: 10, y: 10, width: 40, height: 14))
                return try #require(RenderProbe.render(RenderProbe.design([layer])))
            }
            #expect(isDifferent(drawn[0], drawn[1]), "\(fit)")
        }
        let small = try forms.map { form in
            var microtext = MicrotextContent(string: form)
            microtext.font = font.withSize(8)
            let layer = Layer(name: "Name", content: .microtext(microtext), placement: Placement(x: 10, y: 10, width: 40, height: 14))
            return try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 600))
        }
        #expect(isDifferent(small[0], small[1]))
    }

    /// Looking at the corner the names begin in.
    private func isDifferent(_ one: RenderProbe.Bitmap, _ other: RenderProbe.Bitmap) -> Bool {
        let places = stride(from: 10.0, to: 28, by: 25.4 / one.dpi)
        return places.contains { x in places.contains { !one.at(x, $0).isClose(to: other.at(x, $0), tolerance: 40) } }
    }
}
