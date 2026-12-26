import CoreGraphics
import Foundation

/// Where a card lands on the page a printer is sent, in the printer's own dots. A page made of exactly these dots, drawn at their
/// size from the page's top-left corner, reaches the driver unchanged; one fitted to the paper is blurred by part of a dot.
public struct CardRaster: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var dotsPerInch: Double
    /// The card's top-left corner, in millimeters from the page's.
    public var origin: CGPoint

    public init(width: Int, height: Int, dotsPerInch: Double, origin: CGPoint) {
        self.width = width
        self.height = height
        self.dotsPerInch = dotsPerInch
        self.origin = origin
    }

    /// A card (in millimeters) centered on a paper (in points, turned the way the card is), in whole dots.
    ///
    /// The card's corner is on the dot nearest to where centering puts it, so everything is on the same dots as when the card is
    /// drawn alone. A card can be larger than the paper: a CR80 is 637.6 dots wide at 300 to the inch, on paper of 636. A size no
    /// picture can have gives a page of no dots, which nothing can be drawn on.
    public init(card: CGSize, paper: CGSize, dotsPerInch: Double) {
        let width = Self.dots(paper.width * dotsPerInch / 72), height = Self.dots(paper.height * dotsPerInch / 72)
        guard width > 0, height > 0 else {
            self.init(width: 0, height: 0, dotsPerInch: dotsPerInch, origin: .zero)
            return
        }
        func corner(_ page: Int, _ length: CGFloat) -> Double {
            let dots = ((Double(page) - Units.pixels(fromMillimeters: length, dpi: dotsPerInch)) / 2).rounded()
            return dots.isFinite ? dots * Units.millimetersPerInch / dotsPerInch : 0
        }
        self.init(width: width, height: height, dotsPerInch: dotsPerInch, origin: CGPoint(x: corner(width, card.width), y: corner(height, card.height)))
    }

    /// The card alone, with `bleed` millimeters all round, each in whole dots.
    public init(card: CGSize, bleed: Double = 0, dotsPerInch: Double) {
        let edge = bleed.isFinite && bleed > 0 ? Units.pixels(fromMillimeters: bleed, dpi: dotsPerInch).rounded() : 0
        let width = Self.dots(Units.pixels(fromMillimeters: card.width, dpi: dotsPerInch).rounded() + edge * 2)
        let height = Self.dots(Units.pixels(fromMillimeters: card.height, dpi: dotsPerInch).rounded() + edge * 2)
        guard width > 0, height > 0 else {
            self.init(width: 0, height: 0, dotsPerInch: dotsPerInch, origin: .zero)
            return
        }
        let corner = edge * Units.millimetersPerInch / dotsPerInch
        self.init(width: width, height: height, dotsPerInch: dotsPerInch, origin: CGPoint(x: corner, y: corner))
    }

    /// The page's size in points, as it's drawn in a print.
    public var pointSize: CGSize { CGSize(width: Double(width) * 72 / dotsPerInch, height: Double(height) * 72 / dotsPerInch) }

    /// Where some of its dots are on the card, in millimeters.
    func place(of dots: CGRect) -> CGRect {
        let dot = Units.millimetersPerInch / dotsPerInch
        return CGRect(x: dots.minX * dot - origin.x, y: dots.minY * dot - origin.y, width: dots.width * dot, height: dots.height * dot)
    }

    /// A whole number of dots a picture can have along an edge, 0 when it can't.
    private static func dots(_ length: Double) -> Int {
        let dots = length.rounded()
        return dots >= 1 && dots <= Double(CardRenderer.largestImage) ? Int(dots) : 0
    }

    /// Whether a picture can be made of it.
    var isDrawable: Bool {
        let edges = 1...CardRenderer.largestImage
        return edges.contains(width) && edges.contains(height) && dotsPerInch.isFinite && dotsPerInch > 0 && origin.x.isFinite && origin.y.isFinite
    }
}

/// A side taken apart into what each panel prints, a picture for each, all the same size.
public struct CardPanels: Sendable {
    /// 8-bit sRGB on white: everything the color panels print.
    public var color: CGImage
    /// 8-bit gray for each of the other panels a layer is for: black where it prints, white where it doesn't. Resin is only ever one
    /// or the other.
    public var others: [Panel: CGImage]

    public init(color: CGImage, others: [Panel: CGImage]) {
        self.color = color
        self.others = others
    }
}

/// Makes the pages card printers are sent, deciding every dot: resin black layers and barcodes come out in resin with hard edges,
/// and photos' shadows stay off the resin panel.
///
/// What the ribbon has decides where layers go:
///
/// - **Color and resin:** resin layers go to the resin panel and all others to the color ones. Resin prints last, on top, so it's
///   left out wherever an opaque color layer covers it, and the card looks as designed. See `RenderInk` for what one shade of ink
///   makes of a resin layer's own colors, pictures and fading.
/// - **Color without resin**, or with the driver's black set to color: resin layers print with the color panels in pure black, their
///   edges just as hard.
/// - **Resin alone:** everything prints in it, pictures and light colors as patterns of dots.
/// - **Dye black:** everything prints in shades of gray, resin layers in pure black.
/// - **Nothing** (a side the ribbon has no panels for): it's drawn as for color and resin. What a printer does with it is its
///   driver's business, and a blank page would only waste the card.
///
/// Work that isn't on the main thread is fine: everything here can be called from any.
public enum CardComposer {
    /// A side taken apart by panel: what a driver of DogTags' own prints. There's a picture for every panel that a layer is for, and
    /// always one for color.
    ///
    /// Of the special panels (UV, the clear coat, metallic), those the plan says are shaped have a picture, and layers for any other do
    /// what their fallback says. For a plan that says nothing of them each has a picture, whatever the ribbon and the fallback.
    ///
    /// A printer has one strength of clear coat, so in a shaped panel's picture each dot is all ink or none, as in resin's. One that its
    /// layers put nothing on has no picture: the clear coat goes over the whole card then.
    public static func panels(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double = 0) -> CardPanels? {
        let card = PanelDrawing(side, of: design, assets: assets, raster: raster, bleed: bleed)
        let ribbon = RibbonUse(plan, side: side), special = plan.shapes == nil ? RenderPanel.everySpecial : RenderPanel.everySpecial.filter { plan.reaches($0, on: side) }
        guard let color = card.draw(ribbon.color, special: special) else { return nil }
        var others: [Panel: CGImage] = [:]
        if let resin = ribbon.resin, let ink = card.ink(resin, special: special) {
            others[.resinBlack] = PanelPixels.image(grays: ink, width: raster.width)
        }
        if ribbon.isGray, let dots = DotBuffer(color) {
            others[.dyeBlack] = PanelPixels.image(grays: PanelPixels.grays(of: dots), width: raster.width)
            PanelPixels.clear(dots)
        }
        for channel in card.specialChannels where special.contains(channel) {
            guard let panel = Panel(channel) else { continue }
            if plan.shapes != nil {
                // Layers with nothing in them, as words can be for somebody, mark nothing.
                guard let ink = card.ink(.special(channel), special: special), ink.contains(0) else { continue }
                others[panel] = PanelPixels.image(grays: ink, width: raster.width)
            } else if let drawing = card.draw(.special(channel), special: special), let dots = DotBuffer(drawing) {
                others[panel] = PanelPixels.image(grays: PanelPixels.grays(of: dots), width: raster.width)
            }
        }
        return color.makeImage().map { CardPanels(color: $0, others: others) }
    }

    /// The one picture of a side a maker's driver is sent: pure black where resin prints, and nothing else dark enough to be taken for it.
    ///
    /// Whether color goes under the resin is up to the driver's own setting, since both are the same picture. Special layers print in
    /// color or not at all, as their fallback says. Off the card and its bleed it's white. When the driver's rule for resin isn't
    /// known, or it's set to print black with the color panels, nothing is lifted.
    public static func page(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double = 0) -> CGImage? {
        drawPage(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed)?.makeImage()
    }

    /// The page, still open to change.
    static func drawPage(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double = 0) -> CGContext? {
        let card = PanelDrawing(side, of: design, assets: assets, raster: raster, bleed: bleed)
        let ribbon = RibbonUse(plan, side: side)
        // A ribbon with only resin leaves the color panels empty, and so the page white.
        guard let page = card.draw(ribbon.color, special: []), let dots = DotBuffer(page) else { return nil }
        if ribbon.isGray { PanelPixels.turnGray(dots) }
        if ribbon.lifts, let rule = plan.resin {
            // A step that's covered, by a photo say, is like anything else there. One that isn't has little but its edges in other shades.
            let kept = card.exactFrames.map { ($0.frame, PanelPixels.copy($0.frame, of: dots), $0.color) }.filter { _, copy, color in
                copy.count { $0 & 0xFF_FFFF == color } > copy.count * 3 / 4
            }
            PanelPixels.lift(dots, by: rule)
            for (frame, copy, _) in kept { PanelPixels.paste(copy, in: frame, of: dots) }
        }
        if let resin = ribbon.resin {
            guard let ink = card.ink(resin, special: []) else { return nil }
            PanelPixels.paint(ink, 0xFF00_0000, on: dots)
        }
        return page
    }
}

/// What a ribbon's panels are used for on a side.
struct RibbonUse {
    /// What's drawn for the color panels, or the dye black one.
    var color = RenderPanel.Use.nothing
    /// What's drawn for the resin panel; nil when the ribbon has none, or it isn't used.
    var resin: RenderPanel.Use?
    /// Whether what's drawn as color prints in shades of gray.
    var isGray = false
    /// Whether the driver would take dark colors for resin.
    var lifts = false

    init(_ plan: CardPlan, side: SideKind) {
        let named = plan.panels(on: side)
        let ribbon = named.isDisjoint(with: [.color, .resinBlack, .dyeBlack]) ? [.color, .resinBlack] : named
        let hasDye = ribbon.contains(.color) || ribbon.contains(.dyeBlack)
        if hasDye {
            let usesResin = ribbon.contains(.resinBlack) && plan.black != .color
            color = .color(resin: usesResin)
            resin = usesResin ? .resin(everything: false) : nil
            isGray = !ribbon.contains(.color)
            lifts = usesResin
        } else {
            resin = .resin(everything: true)
        }
    }
}

/// A side being drawn a panel at a time on the dots of a page.
struct PanelDrawing {
    private let side: SideKind
    private let design: BadgeDesign
    private let assets: AssetStore
    private let raster: CardRaster
    private let bleed: Double

    init(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, raster: CardRaster, bleed: Double) {
        self.side = side
        self.design = design
        self.assets = assets
        self.raster = raster
        self.bleed = bleed.isFinite ? max(bleed, 0) : 0
    }

    private var dotsPerMillimeter: Double { raster.dotsPerInch / Units.millimetersPerInch }

    /// Draws what a panel prints on white. Layers for `special` channels are on panels of their own.
    func draw(_ use: RenderPanel.Use, special: Set<PrintChannel>, isTwoLevel: Bool = false) -> CGContext? {
        let panel = RenderPanel(use: use, special: special, isTwoLevel: isTwoLevel)
        guard raster.isDrawable,
              let context = CGContext(data: nil, width: raster.width, height: raster.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(RenderPaint.color(.white))
        context.fill(CGRect(x: 0, y: 0, width: raster.width, height: raster.height))
        context.interpolationQuality = .high
        context.setShouldAntialias(panel.isSoft)
        context.translateBy(x: 0, y: CGFloat(raster.height))
        context.scaleBy(x: dotsPerMillimeter, y: -dotsPerMillimeter)
        context.translateBy(x: raster.origin.x, y: raster.origin.y)
        var options = RenderOptions.print
        options.dotsPerInch = raster.dotsPerInch
        // The card's edges are seldom between two dots. It's drawn to the end of the ones they're on, so they aren't left pale.
        let edges = onDots(design.bounds.insetBy(dx: -bleed, dy: -bleed)) { $0.rounded(.down) } _: { $0.rounded(.up) }
        let radius = design.stock.cornerRadius.isFinite && design.stock.cornerRadius > 0 ? design.stock.cornerRadius + bleed : 0
        var design = design
        design[side].layers = panel.solid(design[side].layers)
        CardRenderer.draw(side, of: design, assets: assets, in: context, options: options, panel: panel,
                          outline: RenderShapes.roundedRect(edges, radius: radius), reach: edges)
        return context
    }

    /// The dots a panel of resin prints, or another that's all ink or none: 0 for ink and 255 for none.
    func ink(_ use: RenderPanel.Use, special: Set<PrintChannel>) -> [UInt8]? {
        guard let drawing = draw(use, special: special, isTwoLevel: true), let dots = DotBuffer(drawing) else { return nil }
        var grays = PanelPixels.grays(of: dots)
        PanelPixels.dither(&grays, width: raster.width)
        return grays
    }

    /// A rectangle on the card with its edges moved to dots.
    private func onDots(_ rect: CGRect, _ near: (Double) -> Double, _ far: (Double) -> Double) -> CGRect {
        let slack = 0.001, scale = dotsPerMillimeter
        // Dots are counted from the page's corner.
        func edge(_ value: Double, _ origin: Double, _ round: (Double) -> Double, _ slack: Double) -> Double {
            round((value + origin) * scale + slack) / scale - origin
        }
        let left = edge(rect.minX, raster.origin.x, near, slack), right = edge(rect.maxX, raster.origin.x, far, -slack)
        let top = edge(rect.minY, raster.origin.y, near, slack), bottom = edge(rect.maxY, raster.origin.y, far, -slack)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// The special panels that some layer of the side is for.
    var specialChannels: [PrintChannel] {
        let found = RenderPanel.specialChannels(in: design[side].layers)
        return PrintChannel.allCases.filter(found.contains)
    }

    /// Where dark shades are to reach the driver as they are, in dots from the page's top-left corner: a test card's steps, which
    /// show what the driver takes for resin. With each, its color as 0xRRGGBB.
    var exactFrames: [(frame: CGRect, color: UInt32)] {
        let page = CGRect(x: 0, y: 0, width: raster.width, height: raster.height)
        return design[side].allLayers.filter { TestCard.isExact($0) }.compactMap { layer in
            guard case let .solid(color)? = layer.shape?.fill else { return nil }
            let box = layer.placement.boundingBox.offsetBy(dx: raster.origin.x, dy: raster.origin.y)
            let frame = CGRect(x: (box.minX * dotsPerMillimeter).rounded(), y: (box.minY * dotsPerMillimeter).rounded(),
                               width: (box.width * dotsPerMillimeter).rounded(), height: (box.height * dotsPerMillimeter).rounded())
            let shown = frame.intersection(page)
            let values = [color.red, color.green, color.blue].map { UInt32(($0 * 255).rounded()) }
            return shown.isNull || shown.isEmpty ? nil : (shown, values[0] << 16 | values[1] << 8 | values[2])
        }
    }
}
