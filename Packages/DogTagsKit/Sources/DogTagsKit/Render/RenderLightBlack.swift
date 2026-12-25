import CoreGraphics
import Foundation

/// The card in a dark room under a black light: the UV panel's ink glows, and the rest is all but dark. The clear coat is clear.
///
/// A UV panel has one ink, which glows in one color. What counts is how much of it a pixel gets, and that's worked out as the panel itself is
/// (`RenderPanel`, `RenderInk`): the darker the artwork, the more ink. So it doesn't matter what color a layer is, or what becomes of it on a
/// printer without the panel.
enum RenderBlackLight {
    /// How far the glow reaches into the dark around it, in millimeters.
    private static let halo = 1.7

    static func draw(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, in context: CGContext, options: RenderOptions, outline: CGPath, reach: CGRect) {
        let bounds = options.clipsToCard ? reach : reach.union(context.boundingBoxOfClipPath)
        guard let region = RenderRegion(bounds, in: context), let card = region.bitmap(isWhite: false) else { return }
        var room = options
        room.light = .room
        // It's cut to the card once, at the end.
        room.clipsToCard = false
        if options.drawsBackground {
            // The card itself is white, whatever is printed on it.
            card.setFillColor(RenderPaint.color(.white))
            card.fill(reach)
        }
        CardRenderer.draw(side, of: design, assets: assets, in: card, options: room, panel: nil, unseen: [.uv, .overlayMask], outline: outline, reach: reach)
        let glow = RenderCoverage.of(.uv, side, of: design, assets: assets, options: room, region: region)
        guard let dots = DotBuffer(card) else { return }
        darken(dots, region: region, glow: glow)
        guard let image = card.makeImage() else { return }
        context.saveGState()
        if options.clipsToCard {
            context.addPath(outline)
            context.clip()
        }
        region.draw(image, in: context)
        context.restoreGState()
    }

    // MARK: Pixels

    /// What the card looks like by how light it is: from ink, all but black, to the bare card.
    private static let dark: [SIMD4<Float>] = (0..<256).map { index in
        let light = Float(index) / 255
        return SIMD4(14 + 46 * light, 5 + 19 * light, 8 + 25 * light, 0)
    }

    /// The glow by how much ink there is, blue first: a deep blue where there's little, nearly white where it's solid.
    private static let lit: [SIMD4<Float>] = (0..<256).map { index in
        let ink = Double(index) / 255
        return SIMD4(Float(255 * pow(ink, 0.75)), Float(238 * pow(ink, 1.05)), Float(206 * pow(ink, 1.45)), 0)
    }

    /// The card where nothing glows, as whole pixels.
    private static let unlit: [UInt32] = dark.map { pixel($0, alpha: 255) }

    @inline(__always) private static func pixel(_ color: SIMD4<Float>, alpha: Float) -> UInt32 {
        let blue = UInt32(min(color.x, 255) + 0.5), green = UInt32(min(color.y, 255) + 0.5), red = UInt32(min(color.z, 255) + 0.5)
        // Light on nothing at all is there as much as it's bright.
        return max(UInt32(alpha + 0.5), blue, green, red) << 24 | red << 16 | green << 8 | blue
    }

    /// Darkens a drawing of the card and lights the ink that `glow` says is on it. Blue is first in every color here, as it is in the pixels.
    private static func darken(_ card: DotBuffer, region: RenderRegion, glow: [UInt8]?) {
        let halo = glow.map { region.softened($0, reach: Self.halo) }, width = region.width
        nonisolated(unsafe) let dots = card
        dark.withUnsafeBufferPointer { dark in
            lit.withUnsafeBufferPointer { lit in
                unlit.withUnsafeBufferPointer { unlit in
                    nonisolated(unsafe) let (dark, lit, unlit) = (dark, lit, unlit)
                    region.eachRow { y in
                        let row = dots.row(y)
                        guard let glow, let halo else {
                            for x in 0..<width where row[x] >> 24 > 0 { row[x] = shown(row[x], ink: 0, near: 0, dark, lit, unlit) }
                            return
                        }
                        withUnsafeTemporaryAllocation(of: Float.self, capacity: width) { around in
                            halo.read(y, into: around.baseAddress!, width: width)
                            glow.withUnsafeBufferPointer { glow in
                                let inks = glow.baseAddress! + y * width
                                for x in 0..<width { row[x] = shown(row[x], ink: Int(inks[x]), near: around[x] / 255, dark, lit, unlit) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// What becomes of a pixel with some ink on it, and `near` of it about.
    @inline(__always) private static func shown(_ dot: UInt32, ink: Int, near: Float, _ dark: UnsafeBufferPointer<SIMD4<Float>>, _ lit: UnsafeBufferPointer<SIMD4<Float>>,
                                                _ unlit: UnsafeBufferPointer<UInt32>) -> UInt32 {
        if ink == 0, near < 0.002 {
            if dot >> 24 == 255 { return unlit[PanelPixels.luma(dot)] }
            if dot == 0 { return 0 }
        }
        // The glow is brighter than what lights the card, and spills over beside it.
        let alpha = Float(dot >> 24), part = Float(ink) / 255, spill = SIMD4<Float>(150, 74, 44, 0) * (near * (1 - part * 0.85))
        let color = dark[PanelPixels.luma(dot)] * (alpha / 255 * (1 - part)) + lit[ink]
        return pixel(color + spill * (1 - color / 255), alpha: max(alpha, part * 255))
    }
}

/// How much ink of a panel each pixel gets.
enum RenderCoverage {
    /// What the panel for `channel` prints of a side, from 0 to 255 for each of the region's pixels; nil when no layer is for it.
    static func of(_ channel: PrintChannel, _ side: SideKind, of design: BadgeDesign, assets: AssetStore, options: RenderOptions, region: RenderRegion) -> [UInt8]? {
        guard RenderPanel.specialChannels(in: design[side].layers).contains(channel) else { return nil }
        let panel = RenderPanel(use: .special(channel), hasSpecial: true)
        var design = design
        design[side].layers = panel.solid(design[side].layers)
        var options = options
        options.light = .room
        options.clipsToCard = false
        options.drawsBackground = false
        // A layer for the panel that's in a group that isn't printed has no ink.
        options.includesPreviewOnly = false
        return region.coverage { bitmap in
            CardRenderer.draw(side, of: design, assets: assets, in: bitmap, options: options, panel: panel, outline: CGPath(rect: design.bounds, transform: nil),
                              reach: design.bounds)
        }
    }
}
