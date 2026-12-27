import CoreGraphics
import CoreText
import Foundation

/// Drawing barcode layers.
enum RenderBarcodes {
    /// Draws a barcode as a pass has it.
    static func draw(_ barcode: BarcodeContent, size: CGSize, pass: RenderPass, in context: CGContext) {
        draw(barcode, size: size, dotsPerMillimeter: pass.options.dotsPerInch.map { $0 / Units.millimetersPerInch },
             showsProblems: pass.options.showsPlaceholders, fields: pass.fields, keyring: pass.options.keyring, in: context)
    }

    /// Whether there's a code to draw: with a value that can't be encoded or signed, not even its background is printed.
    static func canDraw(_ barcode: BarcodeContent, pass: RenderPass) -> Bool {
        if pass.options.showsPlaceholders { return true }
        if case .success = printedCode(of: barcode, keyring: pass.options.keyring) { return true }
        return false
    }

    /// The code a barcode prints as, signed if it's to be.
    static func printedCode(of barcode: BarcodeContent, keyring: SigningKeyring) -> Result<RenderBarcode, BarcodeError> {
        code(of: barcode) { try barcode.printedValue(with: keyring) }
    }

    /// The code for what a barcode holds. What it holds is found first, and when that can't be, neither can the code: the bare value of
    /// one that's to be signed never gets as far as this.
    private static func code(of barcode: BarcodeContent, holding value: () throws -> String) -> Result<RenderBarcode, BarcodeError> {
        do {
            return RenderBarcodeCache.shared.code(try value(), symbology: barcode.symbology, correction: barcode.correction)
        } catch {
            return .failure(error as? BarcodeError ?? .tooLong(barcode.symbology))
        }
    }

    /// Draws a barcode in its own space, `size` in millimeters. With `dotsPerMillimeter` (the printer's), every module is a
    /// whole number of dots wide. A value that can't be encoded shows as a marked box when `showsProblems` is set, and as
    /// nothing otherwise.
    ///
    /// `fields` are the badge's. With them, only a token that names one gets a stand-in; other text in braces is part of the
    /// value, and drawn as it prints. Without them, any token does.
    static func draw(_ barcode: BarcodeContent, size: CGSize, dotsPerMillimeter: Double?, showsProblems: Bool, fields: FieldIndex? = nil,
                     keyring: SigningKeyring = .shared, in context: CGContext) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return }
        // A design shown without a record still names its fields. A code of the right kind stands in for theirs.
        let isUnfilled = showsProblems && FieldTokens.tokens(in: barcode.value).contains { fields == nil || fields?.index(named: $0.name) != nil }
        let made = if isUnfilled {
            code(of: barcode) { try barcode.standInValue(with: keyring) }
        } else if showsProblems {
            code(of: barcode) { try barcode.encodedValue(with: keyring) }
        } else {
            printedCode(of: barcode, keyring: keyring)
        }
        switch made {
        case let .success(code):
            draw(code, barcode: barcode, size: size, dotsPerMillimeter: dotsPerMillimeter, in: context)
        case let .failure(error):
            if showsProblems { drawProblem(error, size: size, in: context) }
        }
    }

    private static func draw(_ code: RenderBarcode, barcode: BarcodeContent, size: CGSize, dotsPerMillimeter: Double?, in context: CGContext) {
        let dots = dotsPerMillimeter.flatMap { RenderDots(perMillimeter: $0, transform: context.ctm, size: size) }
        let layout = RenderBarcodeLayout(code.symbol, size: size, showsText: barcode.showsText, includesQuietZone: barcode.includesQuietZone,
                                         captionWidths: barcode.showsText ? code.captionWidths : [], dots: dots)
        context.saveGState()
        defer { context.restoreGState() }
        if let background = barcode.background, background.alpha > 0 {
            context.setFillColor(RenderPaint.color(background))
            context.fill(CGRect(origin: .zero, size: size))
        }
        guard barcode.color.alpha > 0 else { return }
        context.setFillColor(RenderPaint.color(barcode.color))
        // One path filled at once, so modules that touch leave no line between them.
        let path = CGMutablePath()
        if code.symbol.rows == 1 {
            path.addRects(code.bars.map { bar in
                let columns = Int(bar.minX)..<Int(bar.maxX)
                let isTall = code.symbol.tallColumns.contains { $0.lowerBound <= columns.lowerBound && $0.upperBound >= columns.upperBound }
                return CGRect(x: layout.x(columns.lowerBound), y: layout.top, width: Double(columns.count) * layout.moduleWidth,
                              height: (isTall ? layout.tallBottom : layout.bottom) - layout.top)
            })
        } else {
            path.addRects(code.bars, transform: CGAffineTransform(a: layout.moduleWidth, b: 0, c: 0, d: layout.rowHeight, tx: layout.x(0), ty: layout.top))
        }
        context.saveGState()
        if layout.isOnDots { context.setShouldAntialias(false) }
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        if barcode.showsText, layout.fontSize > 0 {
            for (index, run) in code.symbol.text.enumerated() {
                let center = layout.x(run.columns.lowerBound) + Double(run.columns.count) * layout.moduleWidth / 2
                code.drawCaption(index, center: center, baseline: layout.baseline, size: layout.fontSize, in: context)
            }
        }
    }

    // MARK: Problems

    /// A pale box with a dashed outline where a code can't be made, saying why when there's room.
    private static func drawProblem(_ error: BarcodeError, size: CGSize, in context: CGContext) {
        let ink = RGBAColor(red: 0.7, green: 0.16, blue: 0.12), paper = RGBAColor(red: 1, green: 0.93, blue: 0.92)
        let shortEdge = min(size.width, size.height)
        let line = min(0.25, shortEdge / 10)
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(RenderPaint.color(paper))
        context.fill(CGRect(origin: .zero, size: size))
        context.setStrokeColor(RenderPaint.color(ink))
        context.setLineWidth(line)
        context.setLineDash(phase: 0, lengths: [line * 5, line * 3])
        context.stroke(CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2))
        let margin = min(1, shortEdge / 8)
        let box = CGSize(width: size.width - margin * 2, height: size.height - margin * 2)
        let text = TextContent(string: error.localizedDescription, font: .default.withSize(7), color: ink, minimumFontSize: 4)
        guard RenderText.layout(text, size: box).fits(height: Double(box.height) * Units.pointsPerMillimeter) else { return }
        context.translateBy(x: margin, y: margin)
        RenderText.draw(text, size: box, in: context)
    }
}

// MARK: Dots

/// Where the printer's dots fall in a layer's own space: their edges are at `x + n * width` across and `y + n * height` down,
/// in millimeters.
struct RenderDots: Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Whether the edges are the device's own. They can't be for a layer that's turned, whose dots are only a size.
    var isAligned: Bool

    /// - Parameters:
    ///   - perMillimeter: The printer's dots to a millimeter of the layer, or between the two directions when it's stretched
    ///     more one way than the other (their geometric mean).
    ///   - transform: From the layer's space to the device's, which for a bitmap has its pixels at whole numbers. When those are
    ///     the printer's dots, give or take the rounding that makes a card whole pixels, they're used as they are; otherwise (a
    ///     page in points on its way to a printer) dots are counted off from the device's origin.
    init?(perMillimeter: Double, transform: CGAffineTransform, size: CGSize) {
        guard perMillimeter.isFinite, perMillimeter > 0 else { return nil }
        let reach = max(size.width, size.height)
        let across: (scale: Double, offset: Double), down: (scale: Double, offset: Double)
        // A layer turned by a quarter runs along the device's other direction.
        if max(abs(transform.b), abs(transform.c)) * reach < 0.01 {
            across = (transform.a, transform.tx)
            down = (transform.d, transform.ty)
        } else if max(abs(transform.a), abs(transform.d)) * reach < 0.01 {
            across = (transform.b, transform.ty)
            down = (transform.c, transform.tx)
        } else {
            self.init(x: 0, y: 0, width: 1 / perMillimeter, height: 1 / perMillimeter, isAligned: false)
            return
        }
        // A page stretched more one way than the other, to put a printer right, still lands on dots that are square: there's one
        // size of dot, by the stretch between the two.
        let ratio = (abs(across.scale) * abs(down.scale)).squareRoot() / perMillimeter
        guard ratio.isFinite, ratio > 0 else { return nil }
        let unitsPerDot = abs(ratio - 1) < 0.05 ? 1 : ratio
        guard let x = Self.edges(across.scale, across.offset, unitsPerDot: unitsPerDot),
              let y = Self.edges(down.scale, down.offset, unitsPerDot: unitsPerDot) else { return nil }
        self.init(x: x.edge, y: y.edge, width: x.length, height: y.length, isAligned: true)
    }

    init(x: Double, y: Double, width: Double, height: Double, isAligned: Bool) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.isAligned = isAligned
    }

    /// One dot's edge and the length of a dot along one direction, given the device's units to a millimeter, where the layer's
    /// zero is on it, and the device's units to a dot.
    private static func edges(_ scale: Double, _ offset: Double, unitsPerDot: Double) -> (edge: Double, length: Double)? {
        guard scale.isFinite, offset.isFinite, scale != 0 else { return nil }
        let nearest = (offset / unitsPerDot).rounded() * unitsPerDot
        return ((nearest - offset) / scale, unitsPerDot / abs(scale))
    }

    /// The dots that fit whole between 0 and `length`, by their edges. A frame drawn a hair short of whole dots counts as whole.
    static func whole(in length: Double, edge: Double, dot: Double) -> Range<Int> {
        let slack = 0.05
        let first = ((0 - edge) / dot - slack).rounded(.up), last = ((length - edge) / dot + slack).rounded(.down)
        // A frame from a damaged file can be more dots than there are numbers for.
        guard first.isFinite, last.isFinite, last > first, abs(first) < 1e9, last < 1e9 else { return 0..<0 }
        return Int(first)..<Int(last)
    }
}

// MARK: Layout

/// Where a barcode's modules and the text under them go in its layer's frame, in millimeters.
struct RenderBarcodeLayout: Equatable {
    /// The left edge of the first column.
    private(set) var left = 0.0
    private(set) var top = 0.0
    private(set) var moduleWidth = 0.0
    /// For a code of rows.
    private(set) var rowHeight = 0.0
    /// The bottom of a one-dimensional code's bars, and of its guard bars, which can reach down past them.
    private(set) var bottom = 0.0
    private(set) var tallBottom = 0.0
    /// The em of the text under the bars, 0 for none.
    private(set) var fontSize = 0.0
    private(set) var baseline = 0.0
    /// Whether the modules' edges are on the device's own dots.
    private(set) var isOnDots = false

    func x(_ column: Int) -> Double { left + Double(column) * moduleWidth }

    /// - Parameter captionWidths: The width of each of the symbol's runs of text for each unit of type size.
    init(_ symbol: BarcodeSymbol, size: CGSize, showsText: Bool, includesQuietZone: Bool, captionWidths: [Double], dots: RenderDots?) {
        let zone = includesQuietZone ? symbol.quietZone : .init(all: 0)
        var before = zone.left, after = zone.right
        let captions = showsText ? symbol.text : []
        // Digits written beside the bars need their place even when the quiet zone is left out.
        for run in captions {
            before = max(before, -run.columns.lowerBound)
            after = max(after, run.columns.upperBound - symbol.columns)
        }
        let columns = before + symbol.columns + after
        guard columns > 0, symbol.rows > 0 else { return }
        if symbol.rows == 1 {
            place(columns: columns, before: before, size: size, dots: dots)
            layOutCaptions(captions, widths: captionWidths, size: size, dots: dots)
        } else {
            place(columns: columns, before: before, rows: symbol.rows, zone: zone, moduleHeight: symbol.moduleHeight, size: size, dots: dots)
        }
    }

    /// One row of bars: across the whole frame, or as much of it as whole dots allow.
    private mutating func place(columns: Int, before: Int, size: CGSize, dots: RenderDots?) {
        moduleWidth = size.width / Double(columns)
        left = Double(before) * moduleWidth
        guard let dots else { return }
        let across = RenderDots.whole(in: size.width, edge: dots.x, dot: dots.width)
        let perModule = across.count / columns
        // Finer than the dots, a thumbnail's say, it's drawn as it falls.
        guard perModule >= 1 else { return }
        let start = across.lowerBound + (across.count - perModule * columns) / 2
        moduleWidth = Double(perModule) * dots.width
        left = dots.x + Double(start + before * perModule) * dots.width
        isOnDots = dots.isAligned
    }

    /// Rows of modules: as large as fit, in the middle of the frame.
    private mutating func place(columns: Int, before: Int, rows: Int, zone: BarcodeSymbol.QuietZone, moduleHeight: Double, size: CGSize,
                                dots: RenderDots?) {
        // The quiet zone's modules are square, whatever the rows' are.
        let units = Double(rows) * moduleHeight + Double(zone.top + zone.bottom)
        moduleWidth = min(size.width / Double(columns), size.height / units)
        rowHeight = moduleWidth * moduleHeight
        left = (size.width - moduleWidth * Double(columns)) / 2 + Double(before) * moduleWidth
        top = (size.height - moduleWidth * units) / 2 + Double(zone.top) * moduleWidth
        bottom = top + rowHeight * Double(rows)
        guard let dots else { return }
        let across = RenderDots.whole(in: size.width, edge: dots.x, dot: dots.width)
        let down = RenderDots.whole(in: size.height, edge: dots.y, dot: dots.height)
        let perModule = min(across.count / columns, Int(Double(down.count) / units))
        guard perModule >= 1 else { return }
        let perRow = Int((Double(perModule) * moduleHeight).rounded(.down))
        let used = perRow * rows + perModule * (zone.top + zone.bottom)
        let startX = across.lowerBound + (across.count - perModule * columns) / 2
        let startY = down.lowerBound + (down.count - used) / 2
        moduleWidth = Double(perModule) * dots.width
        rowHeight = Double(perRow) * dots.height
        left = dots.x + Double(startX + before * perModule) * dots.width
        top = dots.y + Double(startY + zone.top * perModule) * dots.height
        bottom = top + rowHeight * Double(rows)
        isOnDots = dots.isAligned
    }

    /// The text under one row of bars, and how far down that lets them reach.
    private mutating func layOutCaptions(_ captions: [BarcodeSymbol.TextRun], widths: [Double], size: CGSize, dots: RenderDots?) {
        bottom = size.height
        tallBottom = size.height
        if !captions.isEmpty {
            // Ten modules an em makes digits about as wide as the bars of one. A short code's modules can be very wide, so no
            // more than a share of the height; and a long one's very fine, so no less than can be read, if it fits.
            fontSize = max(min(moduleWidth * 10, size.height * 0.24), min(1.6, size.height * 0.24))
            for (run, width) in zip(captions, widths) where width > 0 {
                fontSize = min(fontSize, Double(run.columns.count) * moduleWidth * 0.98 / width)
            }
            // Capitals and digits are 0.72 of an em tall. A little is left under them for tails.
            let gap = max(min(moduleWidth, fontSize * 0.25), fontSize * 0.12)
            baseline = size.height - fontSize * 0.2
            bottom = max(baseline - fontSize * 0.72 - gap, size.height * 0.5)
            tallBottom = min(bottom + moduleWidth * 5, baseline - fontSize * 0.36)
        }
        guard isOnDots, let dots else { return }
        let down = RenderDots.whole(in: size.height, edge: dots.y, dot: dots.height)
        guard !down.isEmpty else { return }
        func edge(_ dot: Int) -> Double { dots.y + Double(dot) * dots.height }
        /// The last dot's edge at or above `y`, with at least a dot of bar over it.
        func above(_ y: Double) -> Double {
            let dot = ((y - dots.y) / dots.height + 0.05).rounded(.down)
            return edge(min(max(Int(exactly: dot) ?? down.upperBound, down.lowerBound + 1), down.upperBound))
        }
        top = edge(down.lowerBound)
        bottom = above(bottom)
        tallBottom = above(tallBottom)
    }
}

// MARK: Prepared codes

/// A code ready to draw: its modules, the same as rectangles, and its text laid out.
final class RenderBarcode: @unchecked Sendable {
    let symbol: BarcodeSymbol
    /// The dark modules in as few rectangles as rows and columns alike allow, in columns and rows.
    let bars: [CGRect]
    /// The text's lines, at `lineSize`. Made and used only through `FontRequests`.
    private var lines: [CTLine]?
    private static let lineSize = 100.0
    private static let font = FontSpec(name: "HelveticaNeue-Medium", family: "Helvetica Neue", size: lineSize)

    init(_ symbol: BarcodeSymbol) {
        self.symbol = symbol
        bars = Self.bars(of: symbol)
    }

    /// Runs of dark modules, those with the same run under them made one.
    private static func bars(of symbol: BarcodeSymbol) -> [CGRect] {
        var bars: [CGRect] = []
        /// Bars that reach down to the row before, by the column they start at.
        var open: [Int: Int] = [:]
        for row in 0..<symbol.rows {
            var stillOpen: [Int: Int] = [:]
            var column = 0
            while column < symbol.columns {
                guard symbol[column, row] else {
                    column += 1
                    continue
                }
                let start = column
                while column < symbol.columns, symbol[column, row] { column += 1 }
                if let index = open[start], Int(bars[index].width) == column - start {
                    bars[index].size.height += 1
                    stillOpen[start] = index
                } else {
                    stillOpen[start] = bars.count
                    bars.append(CGRect(x: start, y: row, width: column - start, height: 1))
                }
            }
            open = stillOpen
        }
        return bars
    }

    // MARK: Text

    /// The width of each run of text for each unit of type size.
    var captionWidths: [Double] {
        FontRequests.shared.one { captionLines().map { CTLineGetTypographicBounds($0, nil, nil, nil) / Self.lineSize } }
    }

    /// Draws a run of text centered on `center`, `size` the em, in a context with y running down.
    func drawCaption(_ index: Int, center: Double, baseline: Double, size: Double, in context: CGContext) {
        FontRequests.shared.one {
            let line = captionLines()[index]
            let scale = size / Self.lineSize
            context.saveGState()
            context.translateBy(x: center - CTLineGetTypographicBounds(line, nil, nil, nil) * scale / 2, y: baseline)
            context.scaleBy(x: scale, y: -scale)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private func captionLines() -> [CTLine] {
        if let lines { return lines }
        let attributes: [CFString: Any] = [kCTFontAttributeName: FontRequests.shared.font(Self.font, size: Self.lineSize),
                                           kCTForegroundColorFromContextAttributeName: true]
        let made = symbol.text.map { run in
            CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, run.string as CFString, attributes as CFDictionary))
        }
        lines = made
        return made
    }
}

/// Codes already made, and values that can't be, so the canvas doesn't encode a badge's again on every redraw.
final class RenderBarcodeCache: @unchecked Sendable {
    static let shared = RenderBarcodeCache()

    private struct Key: Hashable {
        /// Bytes and not a string: strings are equal when they only look the same, an é in one part or two, but their codes
        /// aren't.
        var value: [UInt8]
        var symbology: Symbology
        var correction: ErrorCorrection
    }

    private let lock = NSLock()
    private var codes: [Key: Result<RenderBarcode, BarcodeError>] = [:]
    /// Plenty for the badges in view. A run of prints has a new code on every card.
    let limit = 256

    var count: Int { lock.withLock { codes.count } }

    func removeAll() { lock.withLock { codes.removeAll() } }

    func code(_ value: String, symbology: Symbology, correction: ErrorCorrection) -> Result<RenderBarcode, BarcodeError> {
        // A value too long for any kind is refused as fast as it's found here, and isn't worth keeping.
        guard value.utf8.count <= 8192 else { return Self.make(value, symbology: symbology, correction: correction) }
        let key = Key(value: Array(value.utf8), symbology: symbology, correction: symbology.hasCorrection ? correction : .medium)
        if let known = lock.withLock({ codes[key] }) { return known }
        // Made outside the lock, so a slow one holds nothing else up. Two threads can make the same one, to no harm.
        let made = Self.make(value, symbology: symbology, correction: correction)
        lock.withLock {
            if codes.count >= limit { codes.removeAll(keepingCapacity: true) }
            codes[key] = made
        }
        return made
    }

    private static func make(_ value: String, symbology: Symbology, correction: ErrorCorrection) -> Result<RenderBarcode, BarcodeError> {
        do {
            return .success(RenderBarcode(try BarcodeEncoder.encode(value, as: symbology, correction: correction)))
        } catch {
            return .failure(error as? BarcodeError ?? .tooLong(symbology))
        }
    }
}
