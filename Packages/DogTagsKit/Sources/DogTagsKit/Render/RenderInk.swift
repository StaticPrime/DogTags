import CoreGraphics
import CoreText
import Foundation

/// Drawing layers for a panel with one shade of ink, black on white: resin black, UV, metallic, the clear coat.
///
/// - Letters, bars and lines are solid ink whatever their color, unless it's white (or nearly), which leaves the card bare.
///   Over ink they're ink or bare by which is darker, they or what's behind them, so white letters on a dark band stay white and
///   black ones on a red band that's all ink can still be read.
/// - A dark fill is solid ink and a light one a pattern of dots, as few as it's light. So are a picture's shades and a
///   gradient's, but a picture that's all but black and white, a logo or a signature, is cut clean between the two.
/// - A hologram fill has no shade of its own, and its colors would only make a mess of dots. In a layer that's for the panel it's solid ink.
///   Where a ribbon has nothing but resin for the whole card, it's light, so it's left bare, as white is (`RenderLayers`).
/// - A faded layer is a pattern of dots too. Letters, bars and fine lines at least half there are solid, and so is all of a
///   group that's at least half there and has some in it (`RenderPanel.solid`).
/// - Bars and what's behind them are never both ink or both bare, so they still scan: the darker of the two is ink.
/// - There's no shadow: a soft one would be loose dots.
///
/// The patterns come later (`PanelPixels.dither`): here those shades are drawn in gray.
enum RenderInk {
    /// What counts as opaque, and as half of it.
    static let opaque = 0.995, half = 0.5
    /// How much of a dot letters have to cover to print it. Under half, so the thin strokes of small type don't break up.
    static let letterCoverage = 0.42

    static func isOpaque(_ alpha: Double) -> Bool { RenderPaint.unitValue(alpha, or: 1) >= opaque }

    /// Whether a color stands for the bare card.
    static func isPaper(_ color: RGBAColor) -> Bool { min(color.red, color.green, color.blue) >= 0.85 }

    /// Whether a color puts nothing at all on a white card.
    static func isBare(_ color: RGBAColor) -> Bool { color.alpha == 0 || min(color.red, color.green, color.blue) >= 0.99 }

    /// From 0 for white to 1 for black, as it looks.
    static func darkness(_ color: RGBAColor) -> Double { 1 - (0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue) }

    /// Whether a layer is made of things too fine to be broken up into dots: letters, bars or thin lines.
    static func isFine(_ layer: Layer) -> Bool {
        switch layer.content {
        case .text, .barcode, .pattern, .microtext: true
        case .shape, .image, .placeholder, .group: false
        }
    }

    // MARK: Colors

    /// A fill's color as `part` has it; nil for nothing.
    private static func shade(_ color: RGBAColor, as part: RenderPart) -> RGBAColor? {
        guard color.alpha > 0 else { return nil }
        let dark = isPaper(color) ? 0 : darkness(color) >= half ? 1 : darkness(color)
        switch part {
        case .asItLooks:
            return color
        case .ink:
            return RGBAColor(white: 1 - dark, alpha: color.alpha)
        case .cover:
            return isOpaque(color.alpha) ? .white : nil
        case .under:
            // The dots cover `alpha * dark` of what's under them, and the rest of it is to look as it would under the whole color.
            let bare = 1 - color.alpha * dark
            let alpha = bare > 0 ? color.alpha * (1 - dark) / bare : 0
            return alpha > 0 ? RGBAColor(white: 1, alpha: alpha) : nil
        }
    }

    static func fill(_ fill: Fill, as part: RenderPart) -> Fill {
        guard let gradient = fill.gradient else {
            switch fill {
            case let .solid(color):
                return shade(color, as: part).map(Fill.solid) ?? .none
            case .iridescent:
                return switch part {
                case .asItLooks: fill
                case .ink: .solid(.black)
                case .cover: .solid(.white)
                case .under: .none
                }
            default:
                return fill
            }
        }
        let colors = gradient.stops.map(\.color)
        var changed = gradient
        switch part {
        case .asItLooks:
            return fill
        case .cover:
            return colors.allSatisfy { isOpaque($0.alpha) } ? .solid(.white) : .none
        case .ink:
            // Dark all the way across, it's solid like any dark fill.
            if colors.allSatisfy({ darkness($0) >= half && isOpaque($0.alpha) }) { return .solid(.black) }
            for index in changed.stops.indices { changed.stops[index].color = RGBAColor(white: 1 - darkness(colors[index]), alpha: colors[index].alpha) }
        case .under:
            if colors.allSatisfy({ darkness($0) >= half && isOpaque($0.alpha) }) { return .none }
            for index in changed.stops.indices { changed.stops[index].color = RGBAColor(white: 1, alpha: colors[index].alpha) }
        }
        if case .radialGradient = fill { return .radialGradient(changed) }
        return .linearGradient(changed)
    }

    // MARK: Layers

    /// Draws a part of a layer's content in its own space, `size` in millimeters.
    static func draw(_ content: LayerContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        let context = pass.context
        context.saveGState()
        defer { context.restoreGState() }
        let isHard = part == .cover || part == .ink(isHard: true)
        if isHard { context.setShouldAntialias(false) }
        switch content {
        case let .shape(shape):
            draw(shape, as: part, size: size, pass: pass)
        case let .text(text):
            draw(text, as: part, size: size, pass: pass)
        case let .barcode(barcode):
            draw(barcode, as: part, size: size, pass: pass)
        case let .image(image):
            draw(image, as: part, size: size, pass: pass)
        case let .placeholder(placeholder):
            if pass.options.showsPlaceholders, case .ink = part { RenderPlaceholders.draw(placeholder, size: size, in: context) }
        case let .pattern(pattern):
            RenderPatterns.drawInk(pattern, as: part, size: size, pass: pass)
        case let .microtext(microtext):
            RenderMicrotext.drawInk(microtext, as: part, size: size, pass: pass)
        case .group:
            break
        }
    }

    /// The length of one of the context's dots, in millimeters.
    static func dot(in context: CGContext) -> Double {
        let transform = context.ctm
        let scale = abs(transform.a * transform.d - transform.b * transform.c).squareRoot()
        return scale.isFinite && scale > 0 ? 1 / scale : 0
    }

    // MARK: Shapes

    /// Draws a shape's fill, and then its line: solid ink or bare, as letters are, and at least a dot wide so it isn't lost
    /// between two.
    private static func draw(_ shape: ShapeContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        let context = pass.context, isHard = part == .cover || part == .ink(isHard: true)
        var filled = shape, stroke = shape.stroke
        filled.stroke = nil
        filled.fill = fill(shape.fill, as: part)
        if shape.kind == .line {
            // With no stroke it's a point wide, in its fill.
            filled.fill = .none
            if stroke == nil { stroke = shape.fill.representativeColor.map { Stroke(color: $0, width: 1) } }
        }
        RenderShapes.draw(filled, size: size, in: context)
        guard var stroke, stroke.width.isFinite, stroke.width > 0, stroke.color.alpha > 0 else { return }
        let color = stroke.color, line = isPaper(color) ? color : RGBAColor(white: 0, alpha: color.alpha)
        var outline = shape
        outline.fill = .none
        guard isHard else {
            guard let shade = shade(line, as: part) else { return }
            stroke.color = shade
            outline.stroke = stroke
            RenderShapes.draw(outline, size: size, in: context)
            return
        }
        if part == .cover, !isOpaque(color.alpha) { return }
        stroke.width = max(stroke.width, Units.points(fromMillimeters: dot(in: context)))
        stroke.color = .black
        outline.stroke = stroke
        let bounds = RenderLayers.localBounds(of: .shape(outline), size: size)
        paintHard(bounds, coverage: half, shade: { mask in
            RGBAColor(white: part != .cover && isInk(color, over: mask, pass: pass) ? 0 : 1, alpha: color.alpha)
        }, in: context) { mask in
            mask.setShouldAntialias(false)
            RenderShapes.draw(outline, size: size, in: mask)
        }
    }

    // MARK: Text

    private static func draw(_ text: TextContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        guard !text.displayString.isEmpty, size.width > 0 else { return }
        // The letters, and before them any outline, which is behind them. One of their own color just makes them bolder.
        if let outline = text.outline, outline.width > 0, outline.width.isFinite {
            if part == .ink(isHard: true), outline.color == text.color, !RenderText.layout(text, size: size).hasColorGlyphs {
                draw(text, color: text.color, as: part, size: size, pass: pass) {
                    $0.color = $1
                    $0.outline?.color = $1
                }
                return
            }
            var around = text
            around.color = .clear
            draw(around, color: outline.color, as: part, size: size, pass: pass) { $0.outline?.color = $1 }
        }
        var letters = text
        letters.outline = nil
        if RenderText.layout(letters, size: size).hasColorGlyphs {
            drawWithEmoji(letters, as: part, size: size, pass: pass)
        } else {
            draw(letters, color: text.color, as: part, size: size, pass: pass) { $0.color = $1 }
        }
    }

    /// Draws text with emoji in it. They're little pictures, printed in their own shades: solid, they'd be a blot. The letters beside
    /// them are ink or bare like any others.
    private static func drawWithEmoji(_ text: TextContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        let context = pass.context, bounds = RenderText.paintBounds(text, size: size), color = text.color
        guard color.alpha > 0 else { return }
        let alpha = color.alpha >= half ? 1 : color.alpha
        func lettered(_ white: Double, alpha: Double = 1) -> TextContent {
            var text = text
            text.color = RGBAColor(white: white, alpha: alpha)
            return text
        }
        func cut(coverage: Double, alpha: Double) {
            paintHard(bounds, coverage: coverage, shade: { _ in RGBAColor(white: 1, alpha: alpha) }, in: context) { RenderText.draw(lettered(0), size: size, in: $0) }
        }
        switch part {
        case .asItLooks:
            break
        case .cover:
            if isOpaque(color.alpha) { cut(coverage: half, alpha: 1) }
        case .under:
            // Just the dots that the resin is on, black letters' too, so nothing pale shows around them.
            cut(coverage: letterCoverage, alpha: alpha)
        case .ink(isHard: false):
            RenderText.draw(lettered(isPaper(color) ? 1 : 0, alpha: alpha), size: size, in: context)
        case .ink(isHard: true):
            guard let device = dots(of: bounds, in: context), let picture = bitmap(of: device, like: context),
                  let mask = InkMask(device, coverage: letterCoverage, transform: context.ctm, draw: { RenderText.draw(lettered(0), size: size, in: $0) }) else { return }
            RenderText.draw(lettered(isInk(color, over: mask, pass: pass, isRead: true) ? 0 : 1), size: size, in: picture)
            PanelPixels.cutEdges(picture, coverage: letterCoverage)
            guard let made = picture.makeImage() else { return }
            context.saveGState()
            context.setAlpha(alpha)
            draw(made, onDots: device, in: context)
            context.restoreGState()
        }
    }

    /// Draws text that has one color in it, which `recolor` changes.
    private static func draw(_ text: TextContent, color: RGBAColor, as part: RenderPart, size: CGSize, pass: RenderPass,
                             recolor: (inout TextContent, RGBAColor) -> Void) {
        guard color.alpha > 0 else { return }
        // Where only its shape counts, opaque text is drawn as it is, so its layout is the one that's already there.
        let keepsColor = isOpaque(color.alpha) && (part == .cover || part == .ink(isHard: true))
        drawLetters(color, as: part, bounds: RenderText.paintBounds(text, size: size), pass: pass, isRead: text.color.alpha > 0) { shade, context in
            var shaded = text
            if !keepsColor { recolor(&shaded, shade) }
            RenderText.draw(shaded, size: size, in: context)
        }
    }

    /// Draws letters of one color, which `draw` paints in the shade it's given, inside `bounds`. `isRead` is false for what's only an
    /// outline round others.
    static func drawLetters(_ color: RGBAColor, as part: RenderPart, bounds: CGRect, pass: RenderPass, isRead: Bool = true,
                            draw: (RGBAColor, CGContext) -> Void) {
        guard color.alpha > 0 else { return }
        let context = pass.context, alpha = color.alpha >= half ? 1 : color.alpha
        switch part {
        case .asItLooks:
            break
        case .cover:
            if isOpaque(color.alpha) { paintHard(bounds, coverage: half, shade: { _ in .white }, in: context) { draw(.black, $0) } }
        case .under:
            if isPaper(color) { draw(RGBAColor(white: 1, alpha: alpha), context) }
        case .ink(isHard: false):
            draw(RGBAColor(white: isPaper(color) ? 1 : 0, alpha: alpha), context)
        case .ink(isHard: true):
            paintHard(bounds, coverage: letterCoverage, shade: { mask in
                RGBAColor(white: isInk(color, over: mask, pass: pass, isRead: isRead) ? 0 : 1, alpha: alpha)
            }, in: context) { draw(.black, $0) }
        }
    }

    /// Whether letters or lines of a color are ink where they go: on the bare card, unless they're white. Ink and bare card are all
    /// there is to tell them from any ink behind them, so there the darker of the two is ink. What's to be read (`isRead`) is never
    /// lost in solid ink: black letters on a red band that came out black are bare.
    static func isInk(_ color: RGBAColor, over mask: InkMask, pass: RenderPass, isRead: Bool = false) -> Bool {
        guard pass.panel?.isResin == true, !isPaper(color) else { return !isPaper(color) }
        // Beside them and not under them, where the same letters may be already, from a layer that's there twice.
        let own = darkness(color), behind = mask.darknessAround(in: pass.context)
        if isRead, behind >= 0.95 { return false }
        return own >= 0.95 || own > behind
    }

    // MARK: Barcodes

    private static func draw(_ barcode: BarcodeContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        let context = pass.context, frame = CGRect(origin: .zero, size: size)
        guard frame.width > 0, frame.height > 0, RenderBarcodes.canDraw(barcode, pass: pass) else { return }
        let background = barcode.background.flatMap { $0.alpha > 0 ? $0 : nil }
        // Bars have to be told from what's behind them by a scanner, so there's nothing between ink and bare, and the two are never
        // the same: black bars on red are ink on the bare card, and yellow ones on black are bare on ink.
        let own = darkness(barcode.color), isOver = background.map { darkness($0) * $0.alpha > own } ?? false
        var isBare = isPaper(barcode.color) || isOver
        if let background {
            let isInk = isBare && !isPaper(background)
            let color: RGBAColor? = switch part {
            case .asItLooks: background
            case .cover: isOpaque(background.alpha) ? .white : nil
            case .under: isInk ? nil : background
            case .ink: RGBAColor(white: isInk ? 0 : 1, alpha: background.alpha)
            }
            if let color {
                context.setFillColor(RenderPaint.color(color))
                context.fill(frame)
            }
        }
        guard barcode.color.alpha > 0 else { return }
        if part == .ink(isHard: true), let panel = pass.panel, panel.isResin, background.map({ isOpaque($0.alpha) }) != true {
            // What's under them is ink too, or with nothing but resin on the ribbon a pattern of dots. Just the middle counts: a line
            // around the bars is no trouble.
            let under = darknessUnder(frame.insetBy(dx: frame.width / 10, dy: frame.height / 10), in: context)
            if under >= 0.95 || panel.isResinAlone {
                isBare = isBare || under > own
                if under > (isBare ? own : 0) + 0.02, abs(under - (isBare ? 1 : 0)) > 0.02 {
                    context.setFillColor(RenderPaint.color(isBare ? .black : .white))
                    context.fill(frame)
                }
            }
        }
        var bars = barcode
        bars.background = nil
        bars.color = .black
        switch part {
        case .asItLooks:
            break
        case .under:
            guard isBare else { return }
            bars.color = .white
            RenderBarcodes.draw(bars, size: size, pass: pass, in: context)
        case .ink(isHard: false):
            bars.color = isBare ? .white : .black
            RenderBarcodes.draw(bars, size: size, pass: pass, in: context)
        case .cover, .ink(isHard: true):
            if part == .cover, !isOpaque(barcode.color.alpha) || background.map({ isOpaque($0.alpha) }) == true { return }
            let color: RGBAColor = part == .cover || isBare ? .white : .black
            paintHard(frame, coverage: half, shade: { _ in color }, in: context) { RenderBarcodes.draw(bars, size: size, pass: pass, in: $0) }
        }
    }

    /// How dark what's drawn so far is in a frame, from 0 to 1.
    private static func darknessUnder(_ frame: CGRect, in context: CGContext) -> Double {
        guard let device = dots(of: frame, in: context), let mask = InkMask(device, coverage: half, transform: context.ctm, draw: { $0.fill(frame) }) else { return 0 }
        return mask.darknessUnder(in: context)
    }

    // MARK: Pictures

    private static func draw(_ image: ImageContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        let context = pass.context, frame = CGRect(origin: .zero, size: size)
        func drawPicture(in context: CGContext) {
            RenderImages.draw(image, size: size, assets: pass.assets, screenSized: pass.options.screenSizedPictures, largest: pass.options.largestPicture, in: context)
        }
        switch part {
        case .asItLooks, .ink(isHard: false):
            drawPicture(in: context)
        case .under:
            context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil)
            drawPicture(in: context)
            context.setBlendMode(.sourceIn)
            context.setFillColor(RenderPaint.color(.white))
            context.fill(frame.insetBy(dx: -1, dy: -1))
            context.endTransparencyLayer()
        case .cover:
            paintHard(frame, coverage: half, shade: { _ in .white }, in: context, draw: drawPicture)
        case .ink(isHard: true):
            guard let device = dots(of: frame, in: context) else { return }
            // Its edges fade once it's ink and paper, so that what's cut clean between the two still fades, in a pattern of dots.
            var sharp = image
            sharp.look.edgeFade = 0
            func picture(_ image: ImageContent, isKept: (CGContext) -> Bool) -> CGImage? {
                guard let picture = bitmap(of: device, like: context) else { return nil }
                picture.setShouldAntialias(false)
                RenderImages.draw(image, size: size, assets: pass.assets, screenSized: pass.options.screenSizedPictures, largest: pass.options.largestPicture, in: picture)
                return isKept(picture) ? picture.makeImage() : nil
            }
            var made: CGImage?
            if image.look.tone == .tinted, darkness(image.look.tint) * image.look.tint.alpha >= half {
                // A signature in a dark color is solid ink, as letters in it are, though nothing in it is near black.
                var gray = sharp
                gray.look.tone = .gray
                made = picture(gray) { PanelPixels.sharpenIfTwoTone($0) }
            }
            made = made ?? picture(sharp) {
                PanelPixels.sharpenIfTwoTone($0)
                return true
            }
            guard let made else { return }
            context.saveGState()
            RenderImages.fadeEdges(of: image, size: size, assets: pass.assets, in: context)
            draw(made, onDots: device, in: context)
            context.restoreGState()
        }
    }

    // MARK: Hard edges

    /// The dots something in the context's space is on, in the bitmap's own.
    private static func dots(of bounds: CGRect, in context: CGContext) -> CGRect? {
        let device = bounds.applying(context.ctm).insetBy(dx: -1, dy: -1).integral
            .intersection(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        guard !device.isNull, device.width >= 1, device.height >= 1 else { return nil }
        return device
    }

    /// A bitmap of some of the context's dots with nothing on it, where drawing lands on the same ones.
    private static func bitmap(of device: CGRect, like context: CGContext) -> CGContext? {
        guard let bitmap = CGContext(data: nil, width: Int(device.width), height: Int(device.height), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        bitmap.translateBy(x: -device.minX, y: -device.minY)
        bitmap.concatenate(context.ctm)
        return bitmap
    }

    /// Draws a picture or a mask of whole dots exactly on them.
    private static func draw(_ image: CGImage, onDots device: CGRect, in context: CGContext) {
        context.saveGState()
        context.concatenate(context.ctm.inverted())
        context.interpolationQuality = .none
        context.draw(image, in: device)
        context.restoreGState()
    }

    /// Paints the dots that `draw` covers enough of in one shade, and no others. A dot's `coverage` is told by how opaque it's
    /// drawn, which is as good as drawing it many times finer.
    static func paintHard(_ bounds: CGRect, coverage: Double, shade: (InkMask) -> RGBAColor, in context: CGContext,
                          draw: (CGContext) -> Void) {
        guard let device = dots(of: bounds, in: context), let mask = InkMask(device, coverage: coverage, transform: context.ctm, draw: draw),
              let image = mask.image else { return }
        context.saveGState()
        context.setFillColor(RenderPaint.color(shade(mask)))
        self.draw(image, onDots: device, in: context)
        context.restoreGState()
    }
}

/// Which dots something covers: 0 for those it does and 255 for the others, as Core Graphics has a mask.
struct InkMask {
    private let frame: CGRect
    private let width: Int
    private let height: Int
    private var bytes: [UInt8]

    /// - Parameters:
    ///   - frame: Whole dots of the bitmap being drawn in.
    ///   - transform: That bitmap's, for `draw`.
    init?(_ frame: CGRect, coverage: Double, transform: CGAffineTransform, draw: (CGContext) -> Void) {
        self.frame = frame
        width = Int(frame.width)
        height = Int(frame.height)
        bytes = [UInt8](repeating: 0, count: width * height)
        let least = UInt8(min(max(coverage * 255, 1), 255))
        let (width, height) = (width, height)
        let isDrawn = bytes.withUnsafeMutableBufferPointer { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.translateBy(x: -frame.minX, y: -frame.minY)
            context.concatenate(transform)
            draw(context)
            for index in buffer.indices { buffer[index] = buffer[index] >= least ? 0 : 255 }
            return true
        }
        guard isDrawn else { return nil }
    }

    var image: CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, provider: provider, decode: nil,
                       shouldInterpolate: false)
    }

    /// How dark what's drawn so far is under the dots, from 0 to 1, in the bitmap the mask is for.
    func darknessUnder(in context: CGContext) -> Double {
        guard let data = context.data, context.bitsPerPixel == 32 else { return 0 }
        let rowBytes = context.bytesPerRow, top = context.height - Int(frame.maxY), left = Int(frame.minX)
        guard top >= 0, left >= 0, top + height <= context.height, left + width <= context.width else { return 0 }
        var total = 0, count = 0
        bytes.withUnsafeBufferPointer { mask in
            for y in 0..<height {
                let row = data.advanced(by: (top + y) * rowBytes + left * 4).assumingMemoryBound(to: UInt32.self)
                for x in 0..<width where mask[y * width + x] == 0 {
                    total += 255 - PanelPixels.luma(row[x])
                    count += 1
                }
            }
        }
        return count > 0 ? Double(total) / Double(count) / 255 : 0
    }

    /// How dark what's drawn so far is just beside the dots, from 0 to 1.
    func darknessAround(in context: CGContext) -> Double {
        guard let data = context.data, context.bitsPerPixel == 32 else { return 0 }
        let rowBytes = context.bytesPerRow, top = context.height - Int(frame.maxY), left = Int(frame.minX), reach = 2
        let rows = max(-reach, -top)..<max(min(height + reach, context.height - top), 0)
        let columns = max(-reach, -left)..<max(min(width + reach, context.width - left), 0)
        // The mask with as much room around it as is looked at, so nothing has to be kept from looking past its edges.
        let across = width + reach * 4, start = reach * 2
        var padded = [UInt8](repeating: 255, count: across * (height + reach * 4))
        for y in 0..<height {
            let first = (y + start) * across + start
            padded.replaceSubrange(first..<first + width, with: bytes[y * width..<(y + 1) * width])
        }
        var total = 0, count = 0
        padded.withUnsafeBufferPointer { mask in
            for y in rows {
                let row = data.advanced(by: (top + y) * rowBytes).assumingMemoryBound(to: UInt32.self) + left
                let own = mask.baseAddress! + (y + start) * across + start
                for x in columns where own[x] != 0 && own[x - reach] & own[x + reach] & own[x - reach * across] & own[x + reach * across] == 0 {
                    total += 255 - PanelPixels.luma(row[x])
                    count += 1
                }
            }
        }
        return count > 0 ? Double(total) / Double(count) / 255 : darknessUnder(in: context)
    }
}
