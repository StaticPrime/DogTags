import CoreGraphics
import CoreText
import Foundation

/// Pictures of a badge file for Finder: its icon, and what the space bar shows. They show the design as the canvas does with no record chosen,
/// never one of the people in it.
///
/// Finder asks for them in a program of its own that has little time and memory, often for files that came from somebody else. So no more of
/// a file is read than the picture takes, and one that's crafted to take long, or much memory, gets no picture (see `PreviewLimits`).
public enum BadgePreview {
    /// The front of the card, no larger than this on its longer edge; nil when the file isn't a badge that can be drawn.
    public static func icon(of file: Data, maxPixelSize: Double) -> CGImage? {
        icon(of: file, fitting: CGSize(width: maxPixelSize, height: maxPixelSize))
    }

    /// The front of the card, as large as fits in `box` pixels, its corners cut and a thin line round it; nil when the file isn't a badge
    /// that can be drawn.
    public static func icon(of file: Data, fitting box: CGSize) -> CGImage? {
        icon(of: file, fitting: box, care: RenderCare(seconds: usualSeconds))
    }

    /// Every side the card has, on nothing, with what each is under it, and how many people the badge has; nil when the file isn't a
    /// badge that can be drawn. `pixelsPerPoint` is how fine it is.
    public static func sides(of file: Data, pixelsPerPoint: Double = 2) -> CGImage? {
        sides(of: file, pixelsPerPoint: pixelsPerPoint, care: RenderCare(seconds: usualSeconds))
    }

    /// How long a picture may take, in seconds. Nearly all take well under a tenth of one.
    public static let usualSeconds = 5.0
    /// The most pixels an icon has along an edge: twice the largest that Finder shows.
    static let largestIcon = 2048.0

    // MARK: Icons

    static func icon(of file: Data, fitting box: CGSize, care: RenderCare) -> CGImage? {
        guard let badge = PreviewFile(file), let pixels = pixels(for: badge.size, in: box) else { return nil }
        let longEdge = max(pixels.width, pixels.height)
        // DogTags keeps a picture of the front in the file. It takes a moment to read, however much is on the card.
        if let own = badge.ownPreview(longEdge: longEdge, isEnough: true) {
            return picture(of: badge, pixels: pixels) { draw(own, over: badge.size, in: $0) }
        }
        let drawn = care.inTurn { () -> CGImage? in
            guard let (design, assets) = badge.design(showing: [.front]) else { return nil }
            return picture(of: badge, pixels: pixels) {
                draw(.front, of: design, assets: assets, scale: Double(longEdge) / max(badge.size.width, badge.size.height), care: care, in: $0)
            }
        }
        if let drawn { return drawn }
        // Better a soft picture than none.
        guard let own = badge.ownPreview(longEdge: longEdge, isEnough: false) else { return nil }
        return picture(of: badge, pixels: pixels) { draw(own, over: badge.size, in: $0) }
    }

    /// How many pixels a card has in a box; nil when it would be a sliver of less than one, or the box isn't one.
    static func pixels(for card: CGSize, in box: CGSize) -> (width: Int, height: Int)? {
        guard card.width > 0, card.height > 0, box.width.isFinite, box.height.isFinite, box.width >= 1, box.height >= 1 else { return nil }
        let scale = min(min(box.width, largestIcon) / card.width, min(box.height, largestIcon) / card.height)
        let width = (card.width * scale).rounded(), height = (card.height * scale).rounded()
        guard width >= 1, height >= 1 else { return nil }
        return (Int(min(width, box.width.rounded(.down))), Int(min(height, box.height.rounded(.down))))
    }

    /// A bitmap that the card fills, drawn into in millimeters from the card's top-left corner with y running down, and its edge drawn over it.
    private static func picture(of badge: PreviewFile, pixels: (width: Int, height: Int), draw: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        drawCard(badge, frame: frame, line: edgeWidth(forLongEdge: Double(max(pixels.width, pixels.height))), in: context, draw: draw)
        return context.makeImage()
    }

    /// How wide the line round a card is, in pixels: a hair, but still seen on a large picture.
    static func edgeWidth(forLongEdge pixels: Double) -> Double { max(1, (pixels / 640).rounded()) }

    /// The gray of the line round a card and of the words under it: it can be told from white and from a dark window alike.
    static let edgeColor = RGBAColor(white: 0.5, alpha: 0.55), wordColor = RGBAColor(white: 0.5)

    /// Draws a card so that it fills `frame`, in a context with y running up, and the line just inside its edge, so white shows on white.
    private static func drawCard(_ badge: PreviewFile, frame: CGRect, line: Double, in context: CGContext, draw: (CGContext) -> Void) {
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: frame.width / badge.size.width, y: -frame.height / badge.size.height)
        draw(context)
        context.restoreGState()
        let scale = frame.width / badge.size.width, edge = frame.insetBy(dx: line / 2, dy: line / 2)
        guard edge.width > 0, edge.height > 0 else { return }
        context.saveGState()
        context.setStrokeColor(RenderPaint.color(edgeColor))
        context.setLineWidth(line)
        context.addPath(RenderShapes.roundedRect(edge, radius: max(badge.cornerRadius * scale - line / 2, 0)))
        context.strokePath()
        context.restoreGState()
    }

    /// Draws a side as the canvas shows it, `scale` pixels to a millimeter.
    private static func draw(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, scale: Double, care: RenderCare, in context: CGContext) {
        var options = RenderOptions.screen
        options.dotsPerInch = scale * Units.millimetersPerInch
        options.care = care
        options.largestPicture = PreviewLimits.drawnPicture
        // None: the keys are DogTags' own, in its Keychain.
        options.keyring = SigningKeyring()
        CardRenderer.draw(side, of: design, assets: assets, in: context, options: options)
    }

    /// Draws the picture kept in the file over the card.
    private static func draw(_ own: CGImage, over card: CGSize, in context: CGContext) {
        context.translateBy(x: 0, y: card.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(own, in: CGRect(origin: .zero, size: card))
    }

    // MARK: Both sides

    static func sides(of file: Data, pixelsPerPoint: Double, care: RenderCare) -> CGImage? {
        guard let badge = PreviewFile(file), pixelsPerPoint.isFinite, pixelsPerPoint > 0 else { return nil }
        let drawn = care.inTurn { () -> CGImage? in
            guard let (design, assets) = badge.design(showing: [.front, .back]),
                  let layout = SidesLayout(card: badge.size, sides: design.sides, peopleCount: badge.peopleCount, pixelsPerPoint: pixelsPerPoint) else { return nil }
            return picture(of: badge, layout: layout) { side, scale, context in draw(side, of: design, assets: assets, scale: scale, care: care, in: context) }
        }
        if let drawn { return drawn }
        // The file only has a picture of the front.
        guard let layout = SidesLayout(card: badge.size, sides: [.front], peopleCount: badge.peopleCount, pixelsPerPoint: pixelsPerPoint),
              let own = badge.ownPreview(longEdge: Int(max(layout.cards[0].frame.width, layout.cards[0].frame.height)), isEnough: false) else { return nil }
        return picture(of: badge, layout: layout) { _, _, context in draw(own, over: badge.size, in: context) }
    }

    private static func picture(of badge: PreviewFile, layout: SidesLayout, draw: (SideKind, Double, CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: layout.width, height: layout.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        for (side, frame) in layout.cards {
            // A shadow, so the card lies on whatever the window has behind it.
            let radius = badge.cornerRadius * frame.width / badge.size.width
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -2 * layout.scale), blur: 10 * layout.scale, color: RenderPaint.color(RGBAColor(white: 0, alpha: 0.3)))
            context.setFillColor(RenderPaint.color(.white))
            context.addPath(RenderShapes.roundedRect(frame, radius: radius))
            context.fillPath()
            context.restoreGState()
            drawCard(badge, frame: frame, line: edgeWidth(forLongEdge: max(frame.width, frame.height)), in: context) {
                draw(side, frame.width / badge.size.width, $0)
            }
        }
        for (words, middle) in layout.words { write(words, around: middle, size: SidesLayout.typeSize * layout.scale, in: context) }
        return context.makeImage()
    }

    /// Writes a line of words with its middle at a point, in a context with y running up.
    private static func write(_ words: String, around middle: CGPoint, size: Double, in context: CGContext) {
        FontRequests.shared.one {
            guard let font = CTFontCreateUIFontForLanguage(.system, size, nil) else { return }
            let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: RenderPaint.color(wordColor)]
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, words as CFString, attributes as CFDictionary))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: (middle.x - width / 2).rounded(), y: (middle.y - CTFontGetCapHeight(font) / 2).rounded())
            CTLineDraw(line, context)
        }
    }
}

/// Where a card's sides go in the picture the space bar shows, in pixels from its bottom-left corner: one above the other for a wide card,
/// next to each other for a tall one, so the picture is never a strip.
struct SidesLayout {
    let width: Int
    let height: Int
    /// Pixels to a point.
    let scale: Double
    let cards: [(side: SideKind, frame: CGRect)]
    /// What's written, and where the middle of it goes.
    let words: [(String, CGPoint)]

    /// In points: a card's longer edge, the most the whole picture may be, the room round it and between the cards, and a line of words.
    static let cardEdge = 800.0, most = 1200.0, margin = 32.0, gap = 24.0, typeSize = 13.0, lineHeight = 26.0

    init?(card: CGSize, sides: [SideKind], peopleCount: Int, pixelsPerPoint scale: Double) {
        guard card.width > 0, card.height > 0, !sides.isEmpty else { return nil }
        let isStacked = card.width >= card.height, count = Double(sides.count), names = sides.count > 1
        let across = isStacked ? 1 : count, down = isStacked ? count : 1
        // What isn't card.
        let people = peopleCount > 0 ? Self.lineHeight : 0, caption = names ? Self.lineHeight : 0
        let besideWidth = Self.margin * 2 + (across - 1) * Self.gap, besideHeight = Self.margin * 2 + (down - 1) * Self.gap + down * caption + people
        let size = min(Self.cardEdge / max(card.width, card.height), (Self.most - besideWidth) / (card.width * across), (Self.most - besideHeight) / (card.height * down))
        // In whole pixels, so the edges are sharp.
        let cardWidth = (card.width * size * scale).rounded(), cardHeight = (card.height * size * scale).rounded()
        guard cardWidth >= 1, cardHeight >= 1 else { return nil }
        let width = (cardWidth * across + besideWidth * scale).rounded(.up), height = (cardHeight * down + besideHeight * scale).rounded(.up)
        var cards: [(SideKind, CGRect)] = [], words: [(String, CGPoint)] = []
        for (index, side) in sides.enumerated() {
            let step = Double(index)
            let x = (Self.margin * scale).rounded() + (isStacked ? 0 : step * (cardWidth + (Self.gap * scale).rounded()))
            let top = height - (Self.margin * scale).rounded() - (isStacked ? step * (cardHeight + ((Self.gap + caption) * scale).rounded()) : 0)
            let frame = CGRect(x: x, y: top - cardHeight, width: cardWidth, height: cardHeight)
            cards.append((side, frame))
            if names { words.append((side.title, CGPoint(x: frame.midX, y: frame.minY - Self.lineHeight * scale * 0.6))) }
        }
        if peopleCount > 0 {
            let title = peopleCount == 1 ? "1 person" : "\(peopleCount.formatted()) people"
            words.append((title, CGPoint(x: width / 2, y: (Self.margin + Self.lineHeight * 0.4) * scale)))
        }
        (self.width, self.height, self.scale, self.cards, self.words) = (Int(width), Int(height), scale, cards, words)
    }
}
