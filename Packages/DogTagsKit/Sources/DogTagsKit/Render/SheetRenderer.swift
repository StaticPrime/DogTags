import CoreGraphics
import Foundation

/// Draws pages of badges, and the test page a printer is calibrated with.
public enum SheetRenderer {
    /// PLACEHOLDER (sheets worker): draws a page into a context set to millimeters from the page's top-left corner, y down.
    /// `badge` gives the design (already merged with its record) for a badge's number. Artwork that runs off the card fills
    /// the bleed, as far as halfway to the next card.
    public static func draw(_ page: SheetLayout.Page, layout: SheetLayout, assets: AssetStore, in context: CGContext,
                            options: RenderOptions = .print, badge: (Int) -> BadgeDesign?) {}

    /// PLACEHOLDER (sheets worker): draws the calibration page: the template's places outlined, with rulers at two corners to
    /// read how far off the printer is.
    public static func drawCalibrationPage(_ layout: SheetLayout, side: SideKind, in context: CGContext) {}
}
