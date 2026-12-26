import CoreGraphics
import Foundation

/// Pictures a card as a printer will make it.
///
/// It's drawn from the very page the printer is sent (`CardComposer.page`), taken apart by the rule its driver goes by, or for a driver
/// of DogTags' own from the very panels that are sent (`CardComposer.panels`), so what lands on which panel is right. How it looks is only
/// a fair impression, not a match for any ribbon:
///
/// - Dyes print colors a little softer than a screen shows them: here 8% less saturated, black no darker than a brown of 44, 36, 32
///   (of 255), and half of each dot spread into the ones around it.
/// - Resin is solid black with hard edges, or the ribbon's own color when it has another. White is a pale gray here, to be seen on the card.
/// - The edge the printer leaves bare is white, and so is all that the ribbon has no panel for.
/// - Where the clear coat leaves a part of the card bare, there's a faint outline. A coat that's in the shape of some layers is a faint
///   tint, as it shows on a card that's held to the light.
public enum PrintSimulator {
    /// The darkest a dye prints, blue first: of the three colors together, and of the black one.
    private static let darkestColors = (32, 36, 44), darkestGray = (42, 40, 40)
    /// How much of a color's difference from gray dyes keep, in 256ths.
    private static let saturation = 236

    /// A side as it will come out: the page the printer is sent, split into panels the way its driver does it, with dyes' softer colors,
    /// solid resin, the bare edge and whatever the ribbon can't print left out. With `panel`, what that panel alone puts on the card.
    ///
    /// It's drawn in the printer's own dots, then sized to `dotsPerInch` if that's another number. `raster` is where the printer has the
    /// card among them, when that isn't just the card, and `bleed` is how far the artwork runs past the card there. Like
    /// `CardRenderer.image`, it's see-through outside the card's rounded corners. A panel the ribbon doesn't have gives a bare card.
    ///
    /// `bare` is where the clear coat is left out, for a driver that says (`DirectDriver.barePlaces`); otherwise it's where the design has
    /// its stripe or chip.
    public static func image(of side: SideKind, in design: BadgeDesign, assets: AssetStore, plan: CardPlan, dotsPerInch: Double? = nil,
                             panel: Panel? = nil, raster: CardRaster? = nil, bleed: Double = 0, bare: [CGRect]? = nil) -> CGImage? {
        let isAlone = raster == nil, raster = raster ?? CardRaster(card: design.size, dotsPerInch: plan.dotsPerInch)
        let shown = CardRaster(card: design.size, dotsPerInch: dotsPerInch ?? raster.dotsPerInch)
        guard raster.isDrawable, shown.isDrawable,
              let context = CGContext(data: nil, width: shown.width, height: shown.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: shown.width, height: shown.height)
        // In the card's millimeters, stretched by part of a dot to fill the picture, as `CardRenderer.image` is.
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: bounds.width / design.size.width, y: -bounds.height / design.size.height)
        context.addPath(RenderShapes.cardOutline(design.bounds, cornerRadius: design.stock.cornerRadius, bleed: 0))
        context.clip()
        context.setFillColor(RenderPaint.color(.white))
        context.fill(design.bounds)

        /// Where the printer's dots are in the picture.
        let place: CGRect
        if isAlone {
            place = bounds
        } else {
            let scale = shown.dotsPerInch / raster.dotsPerInch, dot = shown.dotsPerInch / Units.millimetersPerInch
            let height = Double(raster.height) * scale
            place = CGRect(x: -raster.origin.x * dot, y: bounds.height + raster.origin.y * dot - height, width: Double(raster.width) * scale, height: height)
        }
        let ribbon = plan.panels(on: side)
        let gaps = ribbon.contains(.overlay) ? bare ?? self.gaps(on: side, of: design, plan: plan) : []
        // Only a driver of DogTags' own takes a picture for each panel.
        let panels = plan.shapes == nil ? nil : CardComposer.panels(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed)
        let coat = ribbon.contains(.overlay) ? panels?.others[.overlay] : nil
        if panel == .overlay {
            if ribbon.contains(.overlay) { drawSheen(on: design.bounds, except: gaps, shape: coat, at: place, in: context) }
            return context.makeImage()
        }
        let printed = if let panels {
            self.printed(panels, side: side, plan: plan, panel: panel)
        } else {
            self.printed(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed, panel: panel)
        }
        if let printed {
            context.saveGState()
            let margin = plan.margin.isFinite ? max(plan.margin, 0) : 0
            context.clip(to: design.bounds.insetBy(dx: min(margin, design.size.width / 2), dy: min(margin, design.size.height / 2)))
            context.concatenate(context.ctm.inverted())
            // Seen larger than it prints, its dots show.
            context.interpolationQuality = shown.dotsPerInch >= raster.dotsPerInch ? .none : .high
            context.draw(printed, in: place)
            context.restoreGState()
        }
        if panel == nil, let coat {
            drawSheen(on: design.bounds, except: gaps, shape: coat, at: place, strength: 0.22, in: context)
        } else if panel == nil {
            for gap in gaps where gap != design.bounds { drawGap(gap, in: context) }
        }
        return context.makeImage()
    }

    // MARK: Panels

    /// What's on the card once it's printed, or what one panel puts there, on white; nil when that's nothing.
    private static func printed(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double,
                                panel: Panel?) -> CGImage? {
        let ribbon = plan.panels(on: side)
        if let panel, !ribbon.contains(panel) { return nil }
        if panel == .uv || panel == .metallic {
            return panel.flatMap { CardComposer.panels(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed)?.others[$0] }
        }
        let hasColor = ribbon.contains(.color), hasDye = hasColor || ribbon.contains(.dyeBlack)
        let hasResin = ribbon.contains(.resinBlack) && (plan.black != .color || !hasDye)
        guard hasDye || hasResin, let page = CardComposer.drawPage(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed),
              let dots = DotBuffer(page) else { return nil }
        // A driver whose rule isn't known is sure to take pure black for resin.
        let resin = hasResin ? PanelPixels.darkDots(of: dots, upTo: plan.resin?.threshold ?? 0) : []
        let showsDye = hasDye && panel != .resinBlack, showsResin = hasResin && panel != .color && panel != .dyeBlack
        if showsDye {
            // The driver prints black under the resin with its colors too, unless it's told not to.
            if hasResin, plan.black == .resinOnly { PanelPixels.paint(resin, .max, on: dots) }
            PanelPixels.soften(dots)
            PanelPixels.printInDye(dots, darkest: hasColor ? darkestColors : darkestGray, saturation: saturation)
        } else {
            PanelPixels.clear(dots)
        }
        if showsResin { PanelPixels.paint(resin, 0xFF00_0000, on: dots) }
        return page.makeImage()
    }

    /// The same from the panels a driver of DogTags' own sends.
    private static func printed(_ panels: CardPanels, side: SideKind, plan: CardPlan, panel: Panel?) -> CGImage? {
        let ribbon = plan.panels(on: side)
        if let panel, !ribbon.contains(panel) { return nil }
        if panel == .uv || panel == .metallic { return panel.flatMap { panels.others[$0] } }
        let hasColor = ribbon.contains(.color), hasDye = hasColor || ribbon.contains(.dyeBlack)
        let dye = hasColor ? panels.color : panels.others[.dyeBlack] ?? panels.color
        guard hasDye || ribbon.contains(.resinBlack), let page = CGContext(data: nil, width: dye.width, height: dye.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                                          space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                                              | CGBitmapInfo.byteOrder32Little.rawValue),
              let dots = DotBuffer(page) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: dye.width, height: dye.height)
        page.setFillColor(RenderPaint.color(.white))
        page.fill(whole)
        let resin = ribbon.contains(.resinBlack) ? panels.others[.resinBlack].flatMap(PanelDots.init)?.values.map { 255 - $0 } : nil
        if hasDye, panel != .resinBlack {
            page.draw(dye, in: whole)
            // Black that's in resin alone leaves the color panels bare under it.
            if let resin, plan.black == .resinOnly { PanelPixels.paint(resin, .max, on: dots) }
            PanelPixels.soften(dots)
            PanelPixels.printInDye(dots, darkest: hasColor ? darkestColors : darkestGray, saturation: saturation)
        }
        if let resin, panel != .color, panel != .dyeBlack { PanelPixels.paint(resin, self.resin(of: plan), on: dots) }
        return page.makeImage()
    }

    /// The color resin has on the card.
    private static func resin(of plan: CardPlan) -> UInt32 {
        guard let ink = plan.ink else { return 0xFF00_0000 }
        let shown = RenderInk.isPaper(ink) ? RGBAColor(white: 0.86) : ink
        return [shown.red, shown.green, shown.blue].reduce(0xFF) { $0 << 8 | UInt32((min(max($1, 0), 1) * 255).rounded()) }
    }

    // MARK: The clear coat

    /// The parts of a side the clear coat leaves bare, in millimeters.
    static func gaps(on side: SideKind, of design: BadgeDesign, plan: CardPlan) -> [CGRect] {
        plan.gaps(on: side).compactMap { gap in
            let kinds: [ZoneKind]
            switch gap {
            case .everything: return design.bounds
            case .magneticStripe: kinds = [.magneticStripe, .magneticStripeTwoTrack]
            case .chip: kinds = [.contactChip]
            }
            // Where the design has the stripe or the chip, or else where the standards do.
            let zones = design[side].zones.filter { kinds.contains($0.kind) }.compactMap { ZoneGeometry.rect(for: $0, in: design, side: side) }
            return zones.first ?? ZoneGeometry.standardRect(for: kinds[0], stock: design.stock, orientation: design.orientation, side: side)
        }
    }

    private static func drawGap(_ gap: CGRect, in context: CGContext) {
        context.setFillColor(RenderPaint.color(RGBAColor(white: 1, alpha: 0.12)))
        context.fill(gap)
        context.setStrokeColor(RenderPaint.color(RGBAColor(white: 0.5, alpha: 0.45)))
        context.setLineWidth(0.15)
        context.setLineDash(phase: 0, lengths: [1.2, 0.8])
        context.stroke(gap.insetBy(dx: 0.075, dy: 0.075))
        context.setLineDash(phase: 0, lengths: [])
    }

    /// - Parameters:
    ///   - shape: Black where the coat goes, when it isn't everywhere, for the picture's own dots at `place`.
    ///   - strength: Less than 1 for a tint over what's printed.
    private static func drawSheen(on card: CGRect, except gaps: [CGRect], shape: CGImage? = nil, at place: CGRect = .zero, strength: Double = 1, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(strength)
        if let shape {
            // White is where a mask lets color through.
            guard let ink = PanelDots(shape), let mask = PanelPixels.image(grays: ink.values, width: ink.width) else { return }
            for gap in gaps {
                context.addRects([card, gap])
                context.clip(using: .evenOdd)
            }
            let toCard = context.ctm.inverted()
            context.concatenate(toCard)
            context.clip(to: place, mask: mask)
            context.concatenate(toCard.inverted())
        }
        let pale = RGBAColor(red: 0.80, green: 0.87, blue: 0.95), light = RGBAColor(red: 0.93, green: 0.96, blue: 0.99)
        let stops = [(pale, 0), (light, 0.35), (pale, 0.55), (light, 0.8), (pale, 1)].map { GradientStop(color: $0, location: $1) }
        RenderPaint.fill(.linearGradient(Gradient(stops: stops, angle: 25)), path: CGPath(rect: card, transform: nil), frame: card, in: context)
        guard shape == nil else { return }
        context.setFillColor(RenderPaint.color(.white))
        for gap in gaps { context.fill(gap) }
    }
}
