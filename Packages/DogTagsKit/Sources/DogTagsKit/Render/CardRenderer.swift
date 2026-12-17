import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// How a side is drawn.
public struct RenderOptions: Sendable {
    /// Draw the side's background.
    public var drawsBackground: Bool
    /// Clip to the card's rounded corners (and the bleed around them).
    public var clipsToCard: Bool
    /// How far past each edge to draw, in millimeters, for printers and print shops that trim.
    public var bleed: Double
    /// Layers left out: the text being typed on the canvas, say.
    public var omittedLayers: Set<LayerID>
    /// Draw layers marked preview only (on screen, yes; when printing, no).
    public var includesPreviewOnly: Bool

    public init(drawsBackground: Bool = true, clipsToCard: Bool = true, bleed: Double = 0, omittedLayers: Set<LayerID> = [],
                includesPreviewOnly: Bool = true) {
        self.drawsBackground = drawsBackground
        self.clipsToCard = clipsToCard
        self.bleed = bleed
        self.omittedLayers = omittedLayers
        self.includesPreviewOnly = includesPreviewOnly
    }

    /// For the screen.
    public static let screen = RenderOptions()
    /// For printing and exporting.
    public static let print = RenderOptions(includesPreviewOnly: false)
}

/// Draws badges: one renderer for the canvas, thumbnails, exported pictures and PDFs, and printing.
///
/// PLACEHOLDER (renderer worker): this draws only solid backgrounds, plain shapes, single-line text and pictures,
/// enough for the canvas to show something until the real renderer lands. The signatures are the contract.
public enum CardRenderer {
    /// Draws a side of the card into `context`, whose user space is in millimeters with the origin at the card's
    /// top-left corner and y running down (the caller sets that up).
    public static func draw(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, in context: CGContext,
                            options: RenderOptions = .screen) {
        let card = design[side]
        let bounds = design.bounds.insetBy(dx: -options.bleed, dy: -options.bleed)
        context.saveGState()
        defer { context.restoreGState() }
        if options.clipsToCard {
            let radius = min(design.stock.cornerRadius, bounds.width / 2, bounds.height / 2)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
        }
        if options.drawsBackground, case let .solid(color) = card.background {
            context.setFillColor(color.cgColor)
            context.fill(bounds)
        }
        for layer in card.layers { drawLayer(layer, assets: assets, in: context, options: options) }
    }

    private static func drawLayer(_ layer: Layer, assets: AssetStore, in context: CGContext, options: RenderOptions) {
        guard !layer.isHidden, !options.omittedLayers.contains(layer.id),
              options.includesPreviewOnly || layer.channel != .previewOnly else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(layer.opacity)
        context.setBlendMode(layer.blendMode.cgBlendMode)
        if let group = layer.group {
            for child in group.layers { drawLayer(child, assets: assets, in: context, options: options) }
            return
        }
        context.concatenate(layer.placement.transform)
        let rect = CGRect(x: 0, y: 0, width: layer.placement.width, height: layer.placement.height)
        switch layer.content {
        case let .shape(shape):
            let path = shape.kind == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
            if case let .solid(color) = shape.fill {
                context.setFillColor(color.cgColor)
                context.addPath(path)
                context.fillPath()
            }
        case let .text(text):
            let font = CTFontCreateWithName(text.font.name as CFString, Units.millimeters(fromPoints: text.font.size), nil)
            let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: text.color.cgColor] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text.displayString as CFString, attributes))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.translateBy(x: (rect.width - width) / 2, y: rect.height / 2 + CTFontGetAscent(font) / 2)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = .zero
            CTLineDraw(line, context)
        case let .image(image):
            guard let data = assets[image.asset], let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            context.translateBy(x: 0, y: rect.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: rect)
        case .group:
            break
        }
    }

    /// A side as a bitmap at `dpi` dots per inch, the bleed included.
    public static func image(of side: SideKind, in design: BadgeDesign, assets: AssetStore, dpi: Double,
                             options: RenderOptions = .print) -> CGImage? {
        let size = design.size
        let width = Int(Units.pixels(fromMillimeters: size.width + options.bleed * 2, dpi: dpi).rounded())
        let height = Int(Units.pixels(fromMillimeters: size.height + options.bleed * 2, dpi: dpi).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = Units.pixels(fromMillimeters: 1, dpi: dpi)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: options.bleed, y: options.bleed)
        draw(side, of: design, assets: assets, in: context, options: options)
        return context.makeImage()
    }

    /// A side as PNG data at `dpi`.
    public static func pngData(of side: SideKind, in design: BadgeDesign, assets: AssetStore, dpi: Double,
                               options: RenderOptions = .print) -> Data? {
        guard let image = image(of: side, in: design, assets: assets, dpi: dpi, options: options) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A PDF with a page for each of `sides`, each the size of the card plus the bleed, its text and shapes kept as
    /// vectors.
    public static func pdfData(of sides: [SideKind], in design: BadgeDesign, assets: AssetStore,
                               options: RenderOptions = .print) -> Data {
        let data = NSMutableData()
        let size = design.size
        let points = CGSize(width: Units.points(fromMillimeters: size.width + options.bleed * 2),
                            height: Units.points(fromMillimeters: size.height + options.bleed * 2))
        var box = CGRect(origin: .zero, size: points)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for side in sides {
            context.beginPDFPage(nil)
            context.saveGState()
            let scale = Units.pointsPerMillimeter
            context.translateBy(x: 0, y: points.height)
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: options.bleed, y: options.bleed)
            draw(side, of: design, assets: assets, in: context, options: options)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A small picture of a side for lists and choosers, at most `maxPixelSize` on its long edge.
    public static func thumbnail(of side: SideKind, in design: BadgeDesign, assets: AssetStore, maxPixelSize: Double) -> CGImage? {
        let longEdge = max(design.size.width, design.size.height)
        let dpi = maxPixelSize / (longEdge / Units.millimetersPerInch)
        return image(of: side, in: design, assets: assets, dpi: dpi, options: .screen)
    }

    /// The type size, in points, a text layer is drawn at once it's shrunk to fit its box (its own size when it fits
    /// or doesn't shrink).
    public static func fittedFontSize(for text: TextContent, width: Double, height: Double) -> Double {
        text.font.size
    }
}
