import CoreGraphics
import Foundation

/// A pattern worked out for a frame of one size, ready to draw.
final class PatternFigure: @unchecked Sendable {
    /// What a pattern is made from: two alike are the same figure.
    struct Source: Hashable {
        var shape: PatternShape
        /// Bytes and not a string: strings are equal when they only look the same.
        var string: [UInt8]
        /// For a copy mark, the printer's dots.
        var dots: RenderDots?

        init(_ pattern: PatternContent, shape: PatternShape, dots: RenderDots?) {
            self.shape = shape
            string = pattern.kind.hasWords ? Array(pattern.string.utf8.prefix(PatternWord.longest * 4)) : []
            self.dots = pattern.kind == .copyMark ? dots : nil
        }
    }

    /// Lines to stroke, each by itself, and the box around each without its thickness.
    let lines: [CGPath]
    let boxes: [CGRect]
    /// How thick they are, in millimeters.
    let lineWidth: Double
    let words: PatternRows?
    let dots: PatternDots?
    /// About how much it takes to draw and to keep.
    let cost: Int
    let source: Source

    init(_ source: Source, pattern: PatternContent) {
        let shape = source.shape
        self.source = source
        lineWidth = shape.lineWidth
        let word = pattern.kind.hasWords ? PatternWord(pattern) : nil
        switch pattern.kind {
        case .words:
            words = word.map(shape.rows)
            cost = words.map { $0.middles.count * 2 + $0.pieces } ?? 1
            (lines, boxes, dots) = ([], [], nil)
        case .copyMark:
            // With no word it's a tint of fine dots.
            dots = shape.copyMark(of: word ?? PatternWord(outline: CGMutablePath(), width: 0, capHeight: 0, pieces: 0), dots: source.dots)
            cost = dots.map { $0.coarse.count + $0.fine.count } ?? 1
            (lines, boxes, words) = ([], [], nil)
        case .fineLines, .rosette, .ribbon, .frame, .rays:
            let frame = CGRect(x: 0, y: 0, width: shape.width, height: shape.height).insetBy(dx: -shape.lineWidth, dy: -shape.lineWidth)
            var lines: [CGPath] = [], boxes: [CGRect] = [], cost = 1
            let hasLoops = [.rosette, .ribbon, .frame].contains(pattern.kind)
            for curve in shape.curves {
                let before = lines.count
                for path in hasLoops ? curve.runs : [curve.path] {
                    let box = path.boundingBox
                    // A line that swings into the frame can start and end outside it, but one that's never in it isn't drawn.
                    guard box.insetBy(dx: -shape.lineWidth, dy: -shape.lineWidth).intersects(frame) else { continue }
                    lines.append(path)
                    boxes.append(box)
                }
                if lines.count > before { cost += curve.points.count }
            }
            (self.lines, self.boxes, self.cost, words, dots) = (lines, boxes, cost, nil, nil)
        }
    }

    // MARK: Drawing

    /// Paints it in the context's own colors, set for both strokes and fills.
    ///
    /// - Parameters:
    ///   - lineWidth: How thick its lines are, in millimeters; as thick as they are for nil.
    ///   - part: The part of the frame that's wanted.
    func paint(lineWidth: Double? = nil, part: CGRect = .infinite, in context: CGContext) {
        if !lines.isEmpty {
            let width = lineWidth ?? self.lineWidth, reach = width / 2
            context.setLineWidth(width)
            // Lines end on others, or at a point where two meet.
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // One at a time: all in one path take far longer, for Core Graphics to work out where they cross.
            for (line, box) in zip(lines, boxes) where box.insetBy(dx: -reach, dy: -reach).intersects(part) {
                context.addPath(line)
                context.strokePath()
            }
        }
        if let words {
            // A few at a time, for the same reason.
            for start in stride(from: 0, to: words.middles.count, by: 32) {
                context.addPath(words.path(at: words.middles[start..<min(start + 32, words.middles.count)].filter { words.box(at: $0).intersects(part) }))
                context.fillPath()
            }
        }
        if let dots {
            context.fill(part.isInfinite ? dots.coarse : dots.coarse.filter(part.intersects))
            context.fill(part.isInfinite ? dots.fine : dots.fine.filter(part.intersects))
        }
    }

    /// How many lines are cut out at once. Where many cross, Core Graphics takes seconds to work out the outline of them all.
    private static let linesAtOnce = 4

    /// How many parts it's cut out in.
    var lots: Int { lines.isEmpty ? 1 : (lines.count + Self.linesAtOnce - 1) / Self.linesAtOnce }

    /// Keeps what's drawn from now on to where one of its parts paints.
    func clip(_ context: CGContext, toLot lot: Int) {
        if let dots {
            context.clip(to: dots.coarse + dots.fine)
            return
        }
        context.beginPath()
        if let words { context.addPath(words.path(at: words.middles)) }
        for line in lines.dropFirst(lot * Self.linesAtOnce).prefix(Self.linesAtOnce) { context.addPath(line.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)) }
        // An empty path would leave everything in.
        if context.isPathEmpty { context.clip(to: .zero) } else { context.clip() }
    }
}

/// What the pages of one PDF, or of one print, share: the lines of patterns, of which a page can have megabytes. All of its pages are drawn with
/// the same one in their options.
///
/// What's kept for the whole program can go between two pages, when a badge has more of the finest patterns than there's room for, or something else
/// is drawn meanwhile. The next page would then have a copy of its own.
public final class RenderDocument: Sendable {
    /// Room for a dozen of the finest patterns. Those with people's own words in them come and go.
    let layers = RecentCache<PatternCache.LayerKey, PatternCache.SharedLayer>(costLimit: 2_400_000, countLimit: 64)

    public init() {}
}

/// Patterns already worked out, and how they look at the size they're drawn, so the canvas can draw the card again on every mouse move.
/// Safe to use from any thread.
final class PatternCache: @unchecked Sendable {
    static let shared = PatternCache()

    /// A pattern as pixels: how much of each it covers, or with an `ink`, how it looks painted with that.
    struct PictureKey: Hashable {
        var source: PatternFigure.Source
        var ink: Fill?
        var light = RenderLight.room
        /// From millimeters to the picture's own dots.
        var a, b, c, d, x, y: Double
        var width, height: Int
    }

    /// A pattern's lines as a PDF has them, painted.
    struct LayerKey: Hashable {
        var source: PatternFigure.Source
        var ink: Fill
        var light: RenderLight
    }

    /// How much more of a layer there is all around its pattern, in millimeters.
    static let layerMargin = 1.0

    private let layers = RecentCache<LayerKey, SharedLayer>(costLimit: 600_000, countLimit: 32)

    /// A layer is only drawn into once, before anyone else has it.
    struct SharedLayer: @unchecked Sendable {
        let layer: CGLayer
    }

    /// A pattern's lines, `size` in millimeters, to draw in any number of PDFs' pages; each PDF keeps them once. Nil when they can't be kept.
    ///
    /// - Parameter document: The one whose page it's for. It has the same layer on every page, though it isn't kept here any more.
    func layer(_ key: LayerKey, cost: Int, size: CGSize, for document: RenderDocument? = nil, make: (CGContext) -> Void) -> CGLayer? {
        if let known = document?.layers[key] { return known.layer }
        guard let shared = layers[key] ?? made(key, cost: cost, size: size, make: make) else { return nil }
        return (document?.layers.keepFirst(shared, for: key, cost: cost) ?? shared).layer
    }

    private func made(_ key: LayerKey, cost: Int, size: CGSize, make: (CGContext) -> Void) -> SharedLayer? {
        let margin = Self.layerMargin
        // One that's made for a PDF keeps lines as lines.
        guard let consumer = CGDataConsumer(data: NSMutableData()), let document = CGContext(consumer: consumer, mediaBox: nil, nil),
              let layer = CGLayer(document, size: CGSize(width: size.width + margin * 2, height: size.height + margin * 2), auxiliaryInfo: RenderPaint.layerInfo),
              let context = layer.context else { return nil }
        context.translateBy(x: margin, y: margin)
        make(context)
        // If two make it at once, the pages of both PDFs go on with the first: one that changed between two pages would be in the PDF twice.
        return layers.keepFirst(SharedLayer(layer: layer), for: key, cost: cost)
    }

    private let lock = NSLock()
    private var figures: [PatternFigure.Source: PatternFigure] = [:]
    private var figureCost = 0
    private var pictures: [PictureKey: CGImage] = [:]
    private var pictureBytes = 0
    let costLimit: Int
    let byteLimit: Int

    /// - Parameters:
    ///   - costLimit: Points in all, about 100 bytes each: a few hundred ordinary patterns, or a few of the finest.
    ///   - byteLimit: Room for a card that fills a large screen, and then some.
    init(costLimit: Int = 600_000, byteLimit: Int = 128 << 20) { (self.costLimit, self.byteLimit) = (costLimit, byteLimit) }

    /// What's kept, for tests: how many of each, and how much that is.
    var contents: (figures: Int, cost: Int, pictures: Int, bytes: Int) { lock.withLock { (figures.count, figureCost, pictures.count, pictureBytes) } }

    func removeAll() {
        layers.removeAll()
        lock.withLock {
            figures.removeAll()
            figureCost = 0
            pictures.removeAll()
            pictureBytes = 0
        }
    }

    func figure(_ source: PatternFigure.Source, pattern: PatternContent) -> PatternFigure {
        if let known = lock.withLock({ figures[source] }) { return known }
        // Made outside the lock, so a slow one holds nothing else up. Two threads can make the same one, to no harm.
        let made = PatternFigure(source, pattern: pattern)
        lock.withLock {
            guard made.cost <= costLimit, figures[source] == nil else { return }
            if figureCost + made.cost > costLimit {
                figures.removeAll()
                figureCost = 0
            }
            figures[source] = made
            // Even the least takes some room.
            figureCost += made.cost + 100
        }
        return made
    }

    func picture(_ key: PictureKey, make: () -> CGImage?) -> CGImage? {
        if let known = lock.withLock({ pictures[key] }) { return known }
        guard let made = make() else { return nil }
        let bytes = made.bytesPerRow * made.height + 1000
        lock.withLock {
            guard bytes <= byteLimit, pictures[key] == nil else { return }
            if pictureBytes + bytes > byteLimit {
                pictures.removeAll()
                pictureBytes = 0
            }
            pictures[key] = made
            pictureBytes += bytes
        }
        return made
    }
}
