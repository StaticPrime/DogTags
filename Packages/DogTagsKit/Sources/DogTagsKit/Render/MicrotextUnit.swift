import CoreGraphics
import CoreText
import Foundation

/// A microtext's words once, with what goes between one repeat and the next, shaped by Core Text and taken apart into the pieces
/// that stay whole when it's laid along a path: a letter with its accents, a ligature, a syllable of an Indian script. Lengths are in
/// points, with y running up from the baseline.
///
/// Make one through `FontRequests`: shaping text asks for fonts.
struct MicrotextUnit {
    struct Glyph {
        /// Which of `fonts` it's in.
        var font: Int
        var glyph: CGGlyph
        /// From the start of its piece, on the baseline.
        var offset: CGPoint
    }

    struct Piece {
        var glyphs: Range<Int>
        /// From where it starts to where the next one does.
        var width: Double
        /// Whether it's joined to the next one, as Arabic letters are, so nothing may come between them.
        var isJoined = false
        var isSpace = false
        /// Whether it's part of what goes between repeats.
        var isSeparator = false
        /// How far its ink starts after it does, and ends before the next one starts. Both 0 for one with no ink.
        var roomBefore = 0.0, roomAfter = 0.0
    }

    private(set) var fonts: [CTFont] = []
    private(set) var glyphs: [Glyph] = []
    /// In the order they're seen, left to right.
    private(set) var pieces: [Piece] = []
    /// Whether it's read from right to left.
    let isRightToLeft: Bool
    /// Whether some of the text was left out because there's far too much of it.
    let isShortened: Bool
    /// Whether some characters were left out: emoji, which are a blot at this size, and any that no font has.
    private(set) var leavesOutCharacters = false
    /// The type size, and the typeface's own measures at it: its capitals' height, and its lines'.
    let size: Double, capHeight: Double, ascent: Double, descent: Double, leading: Double
    /// How far the ink reaches above the baseline and below it.
    private(set) var inkTop = 0.0, inkBottom = 0.0

    /// How much further apart letters are than the typeface has them, in type sizes. Small type is easier to read like that, and on a card
    /// printer's dots letters don't run into each other.
    static let openness = 0.04

    /// The most characters of a text that are used, and of what goes between repeats.
    static let longestText = 20_000, longestSeparator = 200

    /// Nil when there's nothing to draw: no text, or a size that isn't one.
    init?(_ microtext: MicrotextContent) {
        let size = microtext.font.size
        guard size.isFinite, size > 0, size <= DecodingLimits.typeSize.upperBound else { return nil }
        let whole = Self.oneLine(microtext.string, most: Self.longestText)
        let text = whole.text.trimmed
        guard !text.isEmpty else { return nil }
        isShortened = whole.isShortened
        let separator = Self.oneLine(microtext.separator, most: Self.longestSeparator).text
        let font = FontRequests.shared.font(microtext.font, size: size)
        self.size = size
        capHeight = Double(CTFontGetCapHeight(font))
        ascent = Double(CTFontGetAscent(font))
        descent = Double(CTFontGetDescent(font))
        leading = max(Double(CTFontGetLeading(font)), 0)

        let string = text + separator
        // The whole line's direction, from its first letter, and not from the Mac's language.
        isRightToLeft = Self.isRightToLeft(string)
        // Only the ligatures a script can't do without: spaced a little, a joined "fi" stands out from the letters beside it.
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                         NSAttributedString.Key(kCTLigatureAttributeName as String): 0,
                                                         NSAttributedString.Key(kCTParagraphStyleAttributeName as String): Self.direction(isRightToLeft: isRightToLeft)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let characters = Characters(string, separatorStart: text.utf16.count)
        // The space a line read from the right ends with hangs out past its left end.
        collect(runs, from: isRightToLeft ? -Double(CTLineGetTrailingWhitespaceWidth(line)) : 0, characters)
        guard pieces.contains(where: { !$0.isSpace && !$0.isSeparator }) else { return nil }
        measureInk()
    }

    /// The length of one repeat, with what goes after it.
    var width: Double { pieces.reduce(0) { $0 + $1.width } }

    /// Whether any letters are joined to each other.
    var hasJoins: Bool { pieces.contains(where: \.isJoined) }

    // MARK: Text

    /// Text on one line: anything that isn't seen in a line of type is a space.
    private static func oneLine(_ text: String, most: Int) -> (text: String, isShortened: Bool) {
        var result = "", count = 0
        for character in text {
            count += character.utf16.count
            guard count <= most else { return (result, true) }
            let isBreak = character.unicodeScalars.contains { $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}" }
            result.append(isBreak ? " " : character)
        }
        return (result, false)
    }

    private static func isRightToLeft(_ string: String) -> Bool {
        for scalar in string.unicodeScalars where scalar.properties.isAlphabetic { return isRightToLeft(scalar) }
        return false
    }

    private static func direction(isRightToLeft: Bool) -> CTParagraphStyle {
        var direction: CTWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
        return withUnsafeBytes(of: &direction) { bytes in
            let setting = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: bytes.count, value: bytes.baseAddress!)
            return CTParagraphStyleCreate([setting], 1)
        }
    }

    /// Hebrew, Arabic and the scripts beside them.
    private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }

    /// Scripts whose letters touch: Arabic and its relatives, Mongolian, and the Indian ones that hang from a line.
    private static func joins(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0600...0x07FF, 0x0840...0x085F, 0x0860...0x08FF, 0x0900...0x0A7F, 0x1800...0x18AF, 0xA840...0xA87F, 0xFB50...0xFDFF, 0xFE70...0xFEFF,
             0x10D00...0x10D3F, 0x1E900...0x1E95F:
            scalar.properties.isAlphabetic || scalar.properties.generalCategory == .nonspacingMark || scalar.value == 0x0640
        default:
            false
        }
    }

    /// What's known of a text's characters, by where they start in UTF-16 units.
    private struct Characters {
        /// For each unit, where its character starts.
        private(set) var starts: [Int] = []
        private(set) var joining: Set<Int> = []
        private(set) var spaces: Set<Int> = []
        let separatorStart: Int

        init(_ string: String, separatorStart: Int) {
            self.separatorStart = separatorStart
            starts.reserveCapacity(string.utf16.count)
            for character in string {
                let start = starts.count
                starts += repeatElement(start, count: character.utf16.count)
                if character.isWhitespace { spaces.insert(start) }
                if let first = character.unicodeScalars.first, MicrotextUnit.joins(first) { joining.insert(start) }
            }
        }

        func start(of index: Int) -> Int { starts.indices.contains(index) ? starts[index] : 0 }
    }

    // MARK: Glyphs

    /// Takes a line's glyphs apart, the first of them at `start`.
    private mutating func collect(_ runs: [CTRun], from start: Double, _ characters: Characters) {
        /// For each piece, its character, and where it starts along the line.
        var found: [(character: Int, start: Double)] = [], byCharacter: [Int: Int] = [:]
        // Where a run starts in the line as it was shaped, and where it does without what's left out.
        var shaped = start, pen = 0.0
        for run in runs {
            let count = CTRunGetGlyphCount(run), start = shaped, attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let value = attributes[kCTFontAttributeName as String], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { continue }
            let font = value as! CTFont, all = CFRange(location: 0, length: 0)
            shaped += CTRunGetTypographicBounds(run, all, nil, nil, nil)
            // Emoji come in colors of their own, and a box stands for a letter that no font has.
            guard !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs), !(CTFontCopyPostScriptName(font) as String).contains("LastResort") else {
                leavesOutCharacters = true
                continue
            }
            var names = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count), indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, all, &names)
            CTRunGetPositions(run, all, &positions)
            CTRunGetAdvances(run, all, &advances)
            CTRunGetStringIndices(run, all, &indices)
            let index = fonts.firstIndex { CFEqual($0, font) } ?? fonts.count
            if index == fonts.count { fonts.append(font) }
            var inRun = 0.0
            for glyph in 0..<count {
                let character = characters.start(of: indices[glyph])
                let own = Glyph(font: index, glyph: names[glyph], offset: CGPoint(x: pen + Double(positions[glyph].x) - start, y: Double(positions[glyph].y)))
                if let known = byCharacter[character], known < pieces.count {
                    // More of a character that has begun, with whatever is between: all of it stays together.
                    while pieces.count > known + 1 {
                        let last = pieces.removeLast(), gone = found.removeLast()
                        byCharacter[gone.character] = known
                        pieces[known].glyphs = pieces[known].glyphs.lowerBound..<last.glyphs.upperBound
                        pieces[known].isSpace = pieces[known].isSpace && last.isSpace
                    }
                    pieces[known].glyphs = pieces[known].glyphs.lowerBound..<glyphs.count + 1
                } else {
                    byCharacter[character] = pieces.count
                    found.append((character, pen + inRun))
                    pieces.append(Piece(glyphs: glyphs.count..<glyphs.count + 1, width: 0, isSpace: characters.spaces.contains(character),
                                        isSeparator: character >= characters.separatorStart))
                }
                glyphs.append(own)
                inRun += Double(advances[glyph].width)
            }
            pen += inRun
        }
        for index in pieces.indices.dropLast() {
            pieces[index].isJoined = characters.joining.contains(found[index].character) && characters.joining.contains(found[index + 1].character)
        }
        let room = size * Self.openness / 2
        for index in pieces.indices {
            let start = found[index].start, end = index + 1 < pieces.count ? found[index + 1].start : pen
            // Half of it on each side, but none where it's joined to the next piece.
            let before = index > 0 && pieces[index - 1].isJoined ? 0 : room, after = pieces[index].isJoined ? 0 : room
            pieces[index].width = max(end - start, 0) + before + after
            for glyph in pieces[index].glyphs { glyphs[glyph].offset.x += before - start }
        }
        keepSeparatorLast()
    }

    /// Puts what goes between repeats after all of the text, where it's read. Its letters or digits can land among the text's own when the two
    /// are read in different directions, and then a line's last repeat would end with it and leave out some of the text.
    private mutating func keepSeparatorLast() {
        let text = pieces.filter { !$0.isSeparator }, separator = pieces.filter(\.isSeparator)
        let ordered = isRightToLeft ? separator + text : text + separator
        guard ordered.map(\.glyphs) != pieces.map(\.glyphs) else { return }
        // Only letters that are still side by side are joined.
        let next = Dictionary(uniqueKeysWithValues: zip(pieces, pieces.dropFirst()).map { ($0.glyphs, $1.glyphs) })
        pieces = ordered
        for index in pieces.indices where index + 1 == pieces.count || next[pieces[index].glyphs] != pieces[index + 1].glyphs { pieces[index].isJoined = false }
    }

    private mutating func measureInk() {
        var boxes = [CGRect](repeating: .null, count: glyphs.count)
        for font in fonts.indices {
            let own = glyphs.indices.filter { glyphs[$0].font == font }
            var names = own.map { glyphs[$0].glyph }, rects = [CGRect](repeating: .zero, count: own.count)
            CTFontGetBoundingRectsForGlyphs(fonts[font], .default, &names, &rects, own.count)
            for (glyph, rect) in zip(own, rects) where rect.width > 0 && rect.height > 0 {
                boxes[glyph] = rect.offsetBy(dx: glyphs[glyph].offset.x, dy: glyphs[glyph].offset.y)
            }
        }
        for index in pieces.indices {
            let ink = pieces[index].glyphs.reduce(CGRect.null) { $0.union(boxes[$1]) }
            guard !ink.isNull else { continue }
            pieces[index].roomBefore = ink.minX
            pieces[index].roomAfter = pieces[index].width - ink.maxX
            inkTop = max(inkTop, ink.maxY)
            inkBottom = max(inkBottom, -ink.minY)
        }
    }
}
