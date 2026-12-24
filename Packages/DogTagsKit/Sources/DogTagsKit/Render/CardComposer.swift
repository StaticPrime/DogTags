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

    // PLACEHOLDER (panels worker)
    /// A card (in millimeters) centered on a paper (in points, turned the way the card is), in whole dots.
    public init(card: CGSize, paper: CGSize, dotsPerInch: Double) {
        self.init(width: 0, height: 0, dotsPerInch: dotsPerInch, origin: .zero)
    }

    // PLACEHOLDER (panels worker)
    /// The card alone, with `bleed` millimeters all round.
    public init(card: CGSize, bleed: Double = 0, dotsPerInch: Double) {
        self.init(width: 0, height: 0, dotsPerInch: dotsPerInch, origin: .zero)
    }

    /// The page's size in points, as it's drawn in a print.
    public var pointSize: CGSize { CGSize(width: Double(width) * 72 / dotsPerInch, height: Double(height) * 72 / dotsPerInch) }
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
public enum CardComposer {
    // PLACEHOLDER (panels worker)
    /// A side taken apart by panel.
    public static func panels(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double = 0) -> CardPanels? { nil }

    // PLACEHOLDER (panels worker)
    /// The one picture of a side a maker's driver is sent: pure black where resin prints, and nothing else dark enough to be taken for it.
    public static func page(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, plan: CardPlan, raster: CardRaster, bleed: Double = 0) -> CGImage? { nil }
}

/// Pictures a card as a printer will make it.
public enum PrintSimulator {
    // PLACEHOLDER (panels worker)
    /// A side as it will come out: the page the printer is sent, split into panels the way its driver does it, with dyes' softer colors,
    /// solid resin, the bare edge and whatever the ribbon can't print left out. With `panel`, what that panel alone puts on the card.
    public static func image(of side: SideKind, in design: BadgeDesign, assets: AssetStore, plan: CardPlan, dotsPerInch: Double? = nil,
                             panel: Panel? = nil) -> CGImage? { nil }
}
