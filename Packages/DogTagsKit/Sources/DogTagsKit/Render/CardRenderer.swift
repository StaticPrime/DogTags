import CoreGraphics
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
    /// Draw layers for a panel only some card printers have (UV, clear coat, metallic) even when they're to be left out
    /// without one (on screen, yes; when printing, no). The ones that print in color instead are always drawn.
    public var includesLeftOut: Bool
    /// Draw resin black layers in pure black, whatever color they have, for a printer whose driver finds its blacks by itself
    /// in a way that isn't known. White in them stays white, and pictures and light shades are drawn as they are.
    public var drawsResinAsBlack: Bool
    /// Draw pictures from copies sized to the destination's pixels, and PDF artwork as bitmaps of that size, so big
    /// photos and detailed artwork don't slow the canvas down. Off for printing and PDFs, which get pictures at a
    /// print resolution and artwork as vectors.
    public var screenSizedPictures: Bool
    /// Draw a stand-in where a person's picture goes and a mark where a barcode can't be made (on screen, yes; when
    /// printing, no: the place is left empty).
    public var showsPlaceholders: Bool
    /// The printer's resolution, when it's known, so barcodes' bars are whole numbers of its dots wide.
    public var dotsPerInch: Double?
    /// The light the card is seen in. Printing and exporting always use the room's.
    public var light: RenderLight
    /// The keys signed barcodes are made with.
    public var keyring: SigningKeyring
    /// What this page shares with the others of the PDF or the print it's in; nil for a page or a picture by itself.
    public var document: RenderDocument?
    /// Ends the drawing when it takes too long or too much, for pictures nobody can stop; nil draws all of it.
    var care: RenderCare?
    /// The longest edge of the bitmaps pictures are drawn from, in pixels.
    var largestPicture = RenderImageCache.largestBitmap

    public init(drawsBackground: Bool = true, clipsToCard: Bool = true, bleed: Double = 0, omittedLayers: Set<LayerID> = [],
                includesPreviewOnly: Bool = true, includesLeftOut: Bool = true, drawsResinAsBlack: Bool = false,
                screenSizedPictures: Bool = false, showsPlaceholders: Bool = true, dotsPerInch: Double? = nil, light: RenderLight = .room,
                keyring: SigningKeyring = .shared) {
        self.drawsBackground = drawsBackground
        self.clipsToCard = clipsToCard
        self.bleed = bleed
        self.omittedLayers = omittedLayers
        self.includesPreviewOnly = includesPreviewOnly
        self.includesLeftOut = includesLeftOut
        self.drawsResinAsBlack = drawsResinAsBlack
        self.screenSizedPictures = screenSizedPictures
        self.showsPlaceholders = showsPlaceholders
        self.dotsPerInch = dotsPerInch
        self.light = light
        self.keyring = keyring
    }

    /// For the screen.
    public static let screen = RenderOptions(screenSizedPictures: true)
    /// For printing and exporting.
    public static let print = RenderOptions(includesPreviewOnly: false, includesLeftOut: false, showsPlaceholders: false)
}

/// The light a card is seen in on screen.
public enum RenderLight: Hashable, Sendable {
    /// Ordinary light, the card held still: how it's designed and printed.
    case room
    /// A black light in a dark room: layers for the UV panel glow, and the rest of the card is all but dark.
    case blackLight
    /// Ordinary light, the card tilted: across, from -1 (its left edge away) to 1, and down, from -1 (its top edge away) to 1. Hologram
    /// fills change color, and the clear coat and metallic layers catch the light. At 0, 0 the fills are just as they print. Layers for the
    /// UV panel aren't seen: their ink only shows under a black light.
    case tilted(across: Double, down: Double)
}

/// Draws badges: one renderer for the canvas, thumbnails, exported pictures and PDFs, and printing.
///
/// Layers are drawn back to front, each placed by its transform, then faded, blended and shadowed as a whole (see
/// `RenderLayers`). Text is laid out by Core Text, pictures come from ImageIO (PDFs as vectors), and decoded pictures,
/// fonts and text layouts are kept between drawings, so the canvas can redraw the whole card on every mouse drag.
/// Everything is safe to call from any thread.
public enum CardRenderer {
    /// Draws a side of the card into `context`, whose user space is in millimeters with the origin at the card's
    /// top-left corner and y running down (the caller sets that up).
    public static func draw(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, in context: CGContext,
                            options: RenderOptions = .screen) {
        let bleed = options.bleed.isFinite ? max(options.bleed, 0) : 0
        let trim = design.bounds
        let outline = RenderShapes.cardOutline(trim, cornerRadius: design.stock.cornerRadius, bleed: bleed), reach = trim.insetBy(dx: -bleed, dy: -bleed)
        switch options.light {
        case .room:
            draw(side, of: design, assets: assets, in: context, options: options, panel: nil, outline: outline, reach: reach)
        case .blackLight:
            RenderBlackLight.draw(side, of: design, assets: assets, in: context, options: options, outline: outline, reach: reach)
        case .tilted:
            // Nobody sees UV ink in ordinary light, and the clear coat is only seen by the light on it.
            draw(side, of: design, assets: assets, in: context, options: options, panel: nil, unseen: [.uv, .overlayMask], outline: outline, reach: reach)
        }
    }

    /// Draws a side, or with `panel`, only what that panel of a card printer's ribbon is for. `outline` is the card with its
    /// bleed, which the drawing is clipped to when the options say so, and `reach` how far its background goes. Layers for the `unseen`
    /// panels aren't drawn.
    static func draw(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, in context: CGContext, options: RenderOptions,
                     panel: RenderPanel?, unseen: Set<PrintChannel> = [], outline: CGPath, reach: CGRect) {
        let card = design[side]
        context.saveGState()
        defer { context.restoreGState() }
        if options.clipsToCard {
            context.addPath(outline)
            context.clip()
        }
        if options.drawsBackground, let background = panel.map({ $0.background(card.background) }) ?? card.background {
            // A gradient runs across the card itself and carries on into the bleed.
            RenderPaint.fill(background, path: CGPath(rect: reach, transform: nil), frame: design.bounds, light: options.light,
                             isScreen: options.screenSizedPictures, in: context)
        }
        var pass = RenderPass(context: context, assets: assets, options: options, fields: FieldIndex.index(for: design.data.fields), panel: panel)
        pass.unseen = unseen
        if panel == nil, case .tilted = options.light, RenderPanel.specialChannels(in: card.layers).contains(.metallic) {
            pass.metal = RenderMetal(card: design.bounds, cuts: RenderCuts(card.layers))
        }
        for layer in card.layers { RenderLayers.draw(layer, pass: pass) }
        if panel == nil, case .tilted = options.light {
            RenderTilt.drawCoat(side, of: design, assets: assets, in: context, options: options, reach: reach)
        }
    }

    /// The pixel layout of the bitmaps the renderer makes: 8-bit sRGB with premultiplied alpha.
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// The most pixels a side's bitmap has along each edge.
    static let largestImage = 16_384

    /// A side as a bitmap at `dpi` dots per inch, the bleed included.
    public static func image(of side: SideKind, in design: BadgeDesign, assets: AssetStore, dpi: Double,
                             options: RenderOptions = .print) -> CGImage? {
        let bleed = options.bleed.isFinite ? max(options.bleed, 0) : 0
        let width = design.size.width + bleed * 2, height = design.size.height + bleed * 2
        guard dpi.isFinite, dpi > 0 else { return nil }
        // Checked before they're made whole numbers: a card from a damaged file can need more pixels than one holds.
        let wide = Units.pixels(fromMillimeters: width, dpi: dpi).rounded()
        let high = Units.pixels(fromMillimeters: height, dpi: dpi).rounded()
        guard wide >= 1, high >= 1, wide <= Double(largestImage), high <= Double(largestImage) else { return nil }
        let pixelsWide = Int(wide), pixelsHigh = Int(high)
        guard let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: RenderPaint.sRGB, bitmapInfo: bitmapInfo) else { return nil }
        context.interpolationQuality = .high
        // Whole pixels: the card (and its bleed) fills the bitmap exactly, from its top-left corner down.
        context.translateBy(x: 0, y: CGFloat(pixelsHigh))
        context.scaleBy(x: CGFloat(pixelsWide) / width, y: -CGFloat(pixelsHigh) / height)
        context.translateBy(x: bleed, y: bleed)
        var options = options
        if options.dotsPerInch == nil { options.dotsPerInch = dpi }
        draw(side, of: design, assets: assets, in: context, options: options)
        return context.makeImage()
    }

    /// A side as PNG data at `dpi`.
    public static func pngData(of side: SideKind, in design: BadgeDesign, assets: AssetStore, dpi: Double,
                               options: RenderOptions = .print) -> Data? {
        guard let image = image(of: side, in: design, assets: assets, dpi: dpi, options: options) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A PDF with a page for each of `sides`, each the size of the card plus the bleed, its text and shapes kept as
    /// vectors. Each page's trim box is the card; with a bleed, its bleed box is the whole page.
    public static func pdfData(of sides: [SideKind], in design: BadgeDesign, assets: AssetStore,
                               options: RenderOptions = .print) -> Data {
        let data = NSMutableData()
        let bleed = options.bleed.isFinite ? max(options.bleed, 0) : 0
        let size = design.size
        // A file is what's printed, not what's seen in some light.
        var options = options
        options.light = .room
        options.document = options.document ?? RenderDocument()
        let points = Units.pointsPerMillimeter
        var media = CGRect(x: 0, y: 0, width: (size.width + bleed * 2) * points, height: (size.height + bleed * 2) * points)
        let trim = CGRect(x: bleed * points, y: bleed * points, width: size.width * points, height: size.height * points)
        let info = [kCGPDFContextCreator: "DogTags"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, info) else { return Data() }
        for side in sides {
            var page: [CFString: Any] = [kCGPDFContextMediaBox: boxData(media), kCGPDFContextTrimBox: boxData(trim)]
            if bleed > 0 { page[kCGPDFContextBleedBox] = boxData(media) }
            context.beginPDFPage(page as CFDictionary)
            context.saveGState()
            context.translateBy(x: 0, y: media.height)
            context.scaleBy(x: points, y: -points)
            context.translateBy(x: bleed, y: bleed)
            draw(side, of: design, assets: assets, in: context, options: options)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A page box as the PDF context takes it.
    private static func boxData(_ rect: CGRect) -> CFData {
        var rect = rect
        return withUnsafeBytes(of: &rect) { Data($0) } as CFData
    }

    /// A small picture of a side for lists and choosers, at most `maxPixelSize` on its long edge.
    public static func thumbnail(of side: SideKind, in design: BadgeDesign, assets: AssetStore, maxPixelSize: Double) -> CGImage? {
        let longEdge = max(design.size.width, design.size.height)
        guard longEdge > 0, maxPixelSize.isFinite, maxPixelSize >= 1 else { return nil }
        let dpi = maxPixelSize / (longEdge / Units.millimetersPerInch)
        return image(of: side, in: design, assets: assets, dpi: dpi, options: .screen)
    }

    /// The type size, in points, a text layer is drawn at once it's shrunk to fit its box (its own size when it fits
    /// or doesn't shrink).
    public static func fittedFontSize(for text: TextContent, width: Double, height: Double) -> Double {
        let points = Units.pointsPerMillimeter
        let width = width.isFinite ? width * points : 0, height = height.isFinite ? height * points : 0
        return RenderTextCache.shared.fittedSize(text, width: width, height: height)
    }
}
