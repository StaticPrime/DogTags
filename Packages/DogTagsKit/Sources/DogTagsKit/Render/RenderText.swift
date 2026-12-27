import CoreGraphics
import CoreText
import Foundation

/// Text laid out by Core Text at one type size and width, as the renderer draws it. Lengths are in points, from the
/// top-left corner of the layer's box with y running down, before the text is aligned vertically in the box. Made and
/// used only through `FontRequests`, since laying out text and drawing it can ask the font service for fonts.
final class RenderTextLayout: @unchecked Sendable {
    /// The string as drawn, its case applied.
    let string: String
    /// The type size, in points.
    let fontSize: Double
    let font: CTFont
    let lines: [CTLine]
    /// Each line's characters, in UTF-16 units of `string`.
    let ranges: [CFRange]
    /// Where each line's baseline starts.
    let origins: [CGPoint]
    let ascents: [Double]
    let descents: [Double]
    let widths: [Double]
    /// From the top of the first line to the bottom of the last; one empty line's height for empty text.
    let height: Double
    /// The step from one baseline to the next, for a line after the last (the caret after a final Return).
    let lineStep: Double
    /// Whether a word was too wide for the box and had to be broken inside, or a single letter is wider than the box.
    let overflowsWidth: Bool
    /// Whether some of it is emoji, which come in their own colors.
    let hasColorGlyphs: Bool
    /// The glyphs' outlines in the drawing space (points, y up, the box's top edge at y = 0), for text with an outline.
    let glyphOutlines: CGPath?

    /// The tallest box laid out; text past it isn't laid out.
    static let frameHeight: CGFloat = 100_000

    init(_ text: TextContent, fontSize: Double, width: Double) {
        string = text.displayString
        self.fontSize = fontSize
        font = FontRequests.shared.font(text.font, size: fontSize)
        let attributed = Self.attributedString(text, string: string, font: font)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(width, 0.01), height: Self.frameHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        self.lines = lines
        var frameOrigins = [CGPoint](repeating: .zero, count: lines.count)
        if !lines.isEmpty { CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &frameOrigins) }
        let ranges = lines.map(CTLineGetStringRange)
        self.ranges = ranges

        // Lines stack by the font's own line height times the spacing (taller for lines with taller fallback glyphs);
        // the first line's top is the box's top whatever the spacing.
        let fontAscent = Double(CTFontGetAscent(font)), fontDescent = Double(CTFontGetDescent(font))
        let fontLeading = max(Double(CTFontGetLeading(font)), 0)
        let spacing = text.lineSpacing.isFinite && text.lineSpacing > 0 ? min(text.lineSpacing, 10) : 1
        var origins: [CGPoint] = [], ascents: [Double] = [], descents: [Double] = [], widths: [Double] = []
        var baseline = 0.0, previousDescent = 0.0, previousLeading = 0.0
        var widest = 0.0
        for (index, line) in lines.enumerated() {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            widest = max(widest, Double(lineWidth - CTLineGetTrailingWhitespaceWidth(line)))
            let lineAscent = max(Double(ascent), fontAscent), lineDescent = max(Double(descent), fontDescent)
            baseline = index == 0 ? lineAscent : baseline + (previousDescent + previousLeading + lineAscent) * spacing
            origins.append(CGPoint(x: frameOrigins[index].x, y: baseline))
            ascents.append(lineAscent)
            descents.append(lineDescent)
            widths.append(Double(lineWidth))
            previousDescent = lineDescent
            previousLeading = max(Double(leading), fontLeading)
        }
        self.origins = origins
        self.ascents = ascents
        self.descents = descents
        self.widths = widths
        height = lines.isEmpty ? fontAscent + fontDescent : baseline + previousDescent
        lineStep = (fontAscent + fontDescent + fontLeading) * spacing

        let breaks = Self.breakOpportunities(in: string)
        overflowsWidth = widest > width + 0.01 || ranges.dropFirst().contains { !breaks.contains($0.location) }
        glyphOutlines = text.outline == nil ? nil : Self.outlines(of: lines, origins: origins)
        hasColorGlyphs = lines.contains { line in
            Self.fonts(in: line).contains { CTFontGetSymbolicTraits($0).contains(.traitColorGlyphs) }
        }
    }

    /// The fonts a line is drawn in: the text's own, and any that stand in for letters it doesn't have.
    private static func fonts(in line: CTLine) -> [CTFont] {
        (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).compactMap { run in
            guard let value = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String],
                  CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { return nil }
            return (value as! CTFont)
        }
    }

    /// Whether the text fits its box's width, and a box `height` points tall, without breaking a word.
    func fits(height boxHeight: Double) -> Bool {
        string.isEmpty || (!overflowsWidth && height <= boxHeight + 0.01)
    }

    /// How far down the box the text starts for `alignment`. Text taller than its box starts at the top and runs past
    /// the bottom.
    func verticalOffset(boxHeight: Double, alignment: VerticalAlignment) -> Double {
        let free = boxHeight - height
        guard free > 0, free.isFinite else { return 0 }
        switch alignment {
        case .top: return 0
        case .middle: return free / 2
        case .bottom: return free
        }
    }

    /// The box around the lines' typographic bounds, in points from the box's top-left, before vertical alignment.
    var usedRect: CGRect {
        guard !lines.isEmpty else { return CGRect(x: 0, y: 0, width: 0, height: height) }
        let minX = origins.map(\.x).min() ?? 0
        let maxX = zip(origins, widths).map { $0.x + $1 }.max() ?? 0
        return CGRect(x: minX, y: 0, width: maxX - minX, height: height)
    }

    // MARK: Drawing

    /// Draws the text in a context set up in millimeters (y down) from the box's top-left corner. Call through
    /// `FontRequests`.
    func draw(_ text: TextContent, boxHeight: Double, in context: CGContext) {
        guard !lines.isEmpty else { return }
        let offset = verticalOffset(boxHeight: boxHeight, alignment: text.verticalAlignment)
        context.saveGState()
        context.scaleBy(x: 1 / Units.pointsPerMillimeter, y: 1 / Units.pointsPerMillimeter)
        context.translateBy(x: 0, y: offset)
        context.scaleBy(x: 1, y: -1)
        if let outline = text.outline, let glyphOutlines, outline.width.isFinite, outline.width > 0, outline.color.alpha > 0 {
            // The outline goes behind the letters, twice its width so its full width shows around them.
            context.saveGState()
            RenderPaint.setStrokeStyle(outline, width: outline.width * 2, in: context, join: .round)
            if outline.dash == .solid { context.setLineCap(.round) }
            context.setStrokeColor(RenderPaint.color(outline.color))
            context.addPath(glyphOutlines)
            context.strokePath()
            context.restoreGState()
        }
        context.textMatrix = .identity
        for (line, origin) in zip(lines, origins) {
            context.textPosition = CGPoint(x: origin.x, y: -origin.y)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    // MARK: Building

    private static func attributedString(_ text: TextContent, string: String, font: CTFont) -> CFAttributedString {
        let attributed = CFAttributedStringCreateMutable(nil, 0)!
        CFAttributedStringReplaceString(attributed, CFRange(location: 0, length: 0), string as CFString)
        let length = CFAttributedStringGetLength(attributed)
        guard length > 0 else { return attributed }
        var attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: RenderPaint.color(text.color),
            kCTParagraphStyleAttributeName: paragraphStyle(text.alignment),
        ]
        if text.isUnderlined { attributes[kCTUnderlineStyleAttributeName] = NSNumber(value: CTUnderlineStyle.single.rawValue) }
        CFAttributedStringSetAttributes(attributed, CFRange(location: 0, length: length), attributes as CFDictionary, true)
        // Letter spacing goes after every character but the last, so it doesn't push the text off center. (A kern of
        // zero would turn the font's own kerning off, so none is set when there's no spacing.)
        let spacing = text.letterSpacing.isFinite ? text.letterSpacing : 0
        if spacing != 0 {
            let last = (string as NSString).rangeOfComposedCharacterSequence(at: length - 1).location
            if last > 0 {
                CFAttributedStringSetAttribute(attributed, CFRange(location: 0, length: last), kCTKernAttributeName, NSNumber(value: spacing))
            }
        }
        return attributed
    }

    private static func paragraphStyle(_ alignment: TextAlignment) -> CTParagraphStyle {
        var textAlignment: CTTextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        var lineBreak = CTLineBreakMode.byWordWrapping
        return withUnsafeBytes(of: &textAlignment) { alignmentBytes in
            withUnsafeBytes(of: &lineBreak) { breakBytes in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: alignmentBytes.count, value: alignmentBytes.baseAddress!),
                    CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: breakBytes.count, value: breakBytes.baseAddress!),
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
    }

    /// Where lines may break: the start and end of each unit the line breaking rules keep together (words, with
    /// their spaces; single characters in scripts written without spaces).
    private static func breakOpportunities(in string: String) -> Set<Int> {
        let text = string as CFString
        let length = CFStringGetLength(text)
        var result: Set<Int> = [0, length]
        guard length > 0, let tokenizer = CFStringTokenizerCreate(nil, text, CFRange(location: 0, length: length),
                                                                   kCFStringTokenizerUnitLineBreak, nil) else { return result }
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            result.insert(range.location)
            result.insert(range.location + range.length)
        }
        return result
    }

    private static func outlines(of lines: [CTLine], origins: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let count = CTRunGetGlyphCount(run)
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard count > 0, let value = attributes[kCTFontAttributeName as String],
                      CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { continue }
                let runFont = value as! CTFont
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                for (glyph, position) in zip(glyphs, positions) {
                    var transform = CGAffineTransform(translationX: origin.x + position.x, y: -origin.y + position.y)
                    if let outline = CTFontCreatePathForGlyph(runFont, glyph, &transform) { path.addPath(outline) }
                }
            }
        }
        return path
    }
}

/// Text layouts and shrunk type sizes, kept while the text and its box stay the same, so the canvas doesn't lay text
/// out again on every redraw. Used only through `FontRequests`, whose lock guards it.
final class RenderTextCache: @unchecked Sendable {
    static let shared = RenderTextCache()

    private struct LayoutKey: Hashable {
        /// The words byte by byte: text that counts as the same can be written with other forms of a letter, which look different.
        var bytes: [UInt8]
        var text: TextContent
        var fontSize: Double
        var width: Double
    }

    private struct FitKey: Hashable {
        var bytes: [UInt8]
        var text: TextContent
        var width: Double
        var height: Double
    }

    private var layouts: [LayoutKey: RenderTextLayout] = [:]
    private var fittedSizes: [FitKey: Double] = [:]
    /// Plenty for every text on a card through a drag; resizing makes a new entry for each size it passes.
    private let limit = 512

    func removeAll() {
        FontRequests.shared.one {
            layouts.removeAll()
            fittedSizes.removeAll()
        }
    }

    /// The text laid out at `fontSize` in a box `width` points wide.
    func layout(_ text: TextContent, fontSize: Double, width: Double) -> RenderTextLayout {
        FontRequests.shared.one {
            let key = LayoutKey(bytes: Array(text.string.utf8), text: text, fontSize: fontSize, width: width)
            if let known = layouts[key] { return known }
            if layouts.count >= limit { layouts.removeAll(keepingCapacity: true) }
            let layout = RenderTextLayout(text, fontSize: fontSize, width: width)
            layouts[key] = layout
            return layout
        }
    }

    /// The type size the text is drawn at in a box `width` × `height` points: its own size, or for text that shrinks
    /// to fit, the largest size (down to its minimum) at which it fits without breaking a word or running past a side.
    func fittedSize(_ text: TextContent, width: Double, height: Double) -> Double {
        let size = text.font.size.isFinite && text.font.size > 0 ? text.font.size : FontSpec.default.size
        guard text.fit == .shrinkToFit, !text.displayString.isEmpty, width > 0 else { return size }
        return FontRequests.shared.one {
            let key = FitKey(bytes: Array(text.string.utf8), text: text, width: width, height: height)
            if let known = fittedSizes[key] { return known }
            if fittedSizes.count >= limit { fittedSizes.removeAll(keepingCapacity: true) }
            let fitted = Self.search(text, size: size, width: width, height: height)
            fittedSizes[key] = fitted
            return fitted
        }
    }

    private static func search(_ text: TextContent, size: Double, width: Double, height: Double) -> Double {
        let minimum = min(max(text.minimumFontSize.isFinite ? text.minimumFontSize : 1, 1), size)
        func fits(_ candidate: Double) -> Bool { RenderTextLayout(text, fontSize: candidate, width: width).fits(height: height) }
        if fits(size) { return size }
        if minimum >= size || !fits(minimum) { return minimum }
        let low = largestFitting(from: minimum, to: size, fits: fits)
        // Hundredths of a point, rounded down so it still fits (unless a hundred times the size is past the largest number).
        let hundredths = (low * 100).rounded(.down) / 100
        return max(minimum, hundredths.isFinite ? hundredths : low)
    }

    /// The largest size found between `low`, which fits, and `high`, which doesn't, by halving the gap between them
    /// until it's under a twentieth of a point, or until there's no size left between them.
    static func largestFitting(from low: Double, to high: Double, fits: (Double) -> Bool) -> Double {
        var low = low, high = high
        while high - low > 0.05 {
            let middle = (low + high) / 2
            // Numbers as large as a damaged file's sizes can be are more than a twentieth apart, so the gap can stop
            // shrinking before it's that small.
            guard middle > low, middle < high else { break }
            if fits(middle) { low = middle } else { high = middle }
        }
        return low
    }
}

// MARK: Drawing text layers

enum RenderText {
    /// The layout a text layer is drawn with in a box of `size` millimeters, shrunk to fit if it shrinks.
    static func layout(_ text: TextContent, size: CGSize) -> RenderTextLayout {
        let width = Double(size.width) * Units.pointsPerMillimeter, height = Double(size.height) * Units.pointsPerMillimeter
        let fontSize = RenderTextCache.shared.fittedSize(text, width: width, height: height)
        return RenderTextCache.shared.layout(text, fontSize: fontSize, width: width)
    }

    /// Draws a text layer's content in its own space (millimeters, y down, the box's top-left at the origin).
    static func draw(_ text: TextContent, size: CGSize, in context: CGContext) {
        guard !text.displayString.isEmpty, size.width > 0 else { return }
        let layout = layout(text, size: size)
        FontRequests.shared.one {
            layout.draw(text, boxHeight: Double(size.height) * Units.pointsPerMillimeter, in: context)
        }
    }

    /// Where the text's paint can reach, in its own space: its box and the lines' bounds (text that doesn't fit runs
    /// past the bottom), with room for glyphs that overhang their bounds and for an outline.
    static func paintBounds(_ text: TextContent, size: CGSize) -> CGRect {
        let box = CGRect(origin: .zero, size: size)
        guard !text.displayString.isEmpty, size.width > 0 else { return box }
        let layout = layout(text, size: size)
        let offset = layout.verticalOffset(boxHeight: Double(size.height) * Units.pointsPerMillimeter, alignment: text.verticalAlignment)
        let mmPerPoint = 1 / Units.pointsPerMillimeter
        let used = layout.usedRect.offsetBy(dx: 0, dy: offset)
        let lines = CGRect(x: used.minX * mmPerPoint, y: used.minY * mmPerPoint, width: used.width * mmPerPoint, height: used.height * mmPerPoint)
        let outline = text.outline.map { RenderPaint.millimeters(fromPoints: $0.width) * 2 } ?? 0
        let overhang = layout.fontSize * mmPerPoint * 0.5 + outline
        return box.union(lines).insetBy(dx: -overhang, dy: -overhang)
    }
}

// MARK: Text layout for the canvas's text editor

/// Text laid out exactly as `CardRenderer` draws it, so an editor typing on the card can put its caret, selection and
/// lines where the card shows them. Lengths are in millimeters from the top-left corner of the layer's box (before
/// its rotation and flips), y running down, with the text already aligned in the box; offsets count UTF-16 units of
/// `string`.
public struct CardTextLayout: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// The line's characters in `string`, a final Return included.
        public var range: Range<Int>
        /// Where the line's baseline starts.
        public var origin: CGPoint
        /// The line's typographic width, its trailing spaces included.
        public var width: Double
        public var ascent: Double
        public var descent: Double
        /// The caret's x position for each offset from `range.lowerBound` through `range.upperBound`.
        public var caretPositions: [Double]

        /// The line's box: from the top of its tallest letters to the bottom of its descenders.
        public var frame: CGRect { CGRect(x: origin.x, y: origin.y - ascent, width: width, height: ascent + descent) }
    }

    /// The text as drawn, its case applied.
    public var string: String
    /// The type size the text is drawn at, in points, after shrinking to fit.
    public var fontSize: Double
    /// The lines, top to bottom. Empty text, and text ending in a Return, end with an empty line for the caret.
    public var lines: [Line]

    /// The box around the lines.
    public var bounds: CGRect {
        lines.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }

    /// The line the caret is on at `offset`: the one holding it, the next one just after a Return.
    public func lineIndex(forOffset offset: Int) -> Int {
        guard !lines.isEmpty else { return 0 }
        if let index = lines.firstIndex(where: { offset >= $0.range.lowerBound && offset < $0.range.upperBound }) { return index }
        // The end of the text: on the last line (the empty one after a final Return when there is one).
        return lines.count - 1
    }

    /// The caret at `offset`: a zero-width rectangle as tall as its line.
    public func caretRect(at offset: Int) -> CGRect {
        guard !lines.isEmpty else { return .zero }
        let line = lines[lineIndex(forOffset: offset)]
        let index = min(max(offset - line.range.lowerBound, 0), line.caretPositions.count - 1)
        let x = line.caretPositions.isEmpty ? line.origin.x : line.caretPositions[index]
        return CGRect(x: x, y: line.origin.y - line.ascent, width: 0, height: line.ascent + line.descent)
    }

    /// The offset nearest `point`: on the line at its height (the first or last beyond them), at the closest caret
    /// position.
    public func offset(at point: CGPoint) -> Int {
        guard !lines.isEmpty else { return 0 }
        let line = lines.first { point.y < $0.origin.y + $0.descent } ?? lines[lines.count - 1]
        guard !line.caretPositions.isEmpty else { return line.range.lowerBound }
        var best = 0
        for (index, x) in line.caretPositions.enumerated() where abs(x - point.x) < abs(line.caretPositions[best] - point.x) {
            best = index
        }
        var offset = line.range.lowerBound + best
        // The end of a line that wraps, or ends in a Return, is the start of the next one; past its end, the caret
        // stays on this line, before the space or Return it ends with.
        if offset == line.range.upperBound, offset > line.range.lowerBound, line != lines.last,
           Self.isSpaceOrBreak(before: offset, in: string) {
            offset -= 1
        }
        return offset
    }

    private static func isSpaceOrBreak(before offset: Int, in string: String) -> Bool {
        let utf16 = string.utf16
        guard offset > 0, offset <= utf16.count,
              let scalar = Unicode.Scalar(utf16[utf16.index(utf16.startIndex, offsetBy: offset - 1)]) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}

extension CardRenderer {
    /// How a text layer's text is laid out in its box of `width` × `height` millimeters, as it's drawn.
    public static func textLayout(of text: TextContent, width: Double, height: Double) -> CardTextLayout {
        let size = CGSize(width: max(width, 0), height: max(height, 0))
        let layout = RenderText.layout(text, size: size)
        return FontRequests.shared.one {
            let mmPerPoint = 1 / Units.pointsPerMillimeter
            let boxHeight = Double(size.height) * Units.pointsPerMillimeter
            let offset = layout.verticalOffset(boxHeight: boxHeight, alignment: text.verticalAlignment)
            var lines: [CardTextLayout.Line] = []
            for index in layout.lines.indices {
                let range = layout.ranges[index]
                let line = layout.lines[index]
                let origin = layout.origins[index]
                let carets = (range.location...(range.location + range.length)).map { stringIndex in
                    Double(CTLineGetOffsetForStringIndex(line, stringIndex, nil)) * mmPerPoint + origin.x * mmPerPoint
                }
                lines.append(CardTextLayout.Line(range: range.location..<(range.location + range.length),
                                                 origin: CGPoint(x: origin.x * mmPerPoint, y: (origin.y + offset) * mmPerPoint),
                                                 width: layout.widths[index] * mmPerPoint, ascent: layout.ascents[index] * mmPerPoint,
                                                 descent: layout.descents[index] * mmPerPoint, caretPositions: carets))
            }
            // Empty text, or text ending in a Return, has an empty line after the last one for the caret.
            let length = (layout.string as NSString).length
            let endsWithBreak = length > 0 && CharacterSet.newlines.contains(UnicodeScalar((layout.string as NSString).character(at: length - 1)) ?? " ")
            if lines.isEmpty || endsWithBreak {
                let ascent = Double(CTFontGetAscent(layout.font)), descent = Double(CTFontGetDescent(layout.font))
                let baseline = layout.lines.isEmpty ? ascent : (layout.origins.last?.y ?? 0) + layout.lineStep
                let width = Double(size.width) * Units.pointsPerMillimeter
                let x: Double = switch text.alignment {
                case .left, .justified: 0
                case .center: width / 2
                case .right: width
                }
                lines.append(CardTextLayout.Line(range: length..<length, origin: CGPoint(x: x * mmPerPoint, y: (baseline + offset) * mmPerPoint),
                                                 width: 0, ascent: ascent * mmPerPoint, descent: descent * mmPerPoint,
                                                 caretPositions: [x * mmPerPoint]))
            }
            return CardTextLayout(string: layout.string, fontSize: layout.fontSize, lines: lines)
        }
    }
}
