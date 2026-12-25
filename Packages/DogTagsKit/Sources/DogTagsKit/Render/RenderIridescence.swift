import CoreGraphics
import Foundation

/// Painting hologram fills.
enum RenderIridescence {
    // PLACEHOLDER (shine worker)

    /// Paints it over the whole clip, laid out across `frame`, as the light has it.
    static func draw(_ iridescence: Iridescence, frame: CGRect, light: RenderLight, in context: CGContext) {
        context.setFillColor(RenderPaint.color(iridescence.representativeColor))
        context.fill(context.boundingBoxOfClipPath)
    }
}
