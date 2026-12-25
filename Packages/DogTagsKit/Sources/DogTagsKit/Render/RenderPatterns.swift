import CoreGraphics
import Foundation

/// Drawing pattern layers, in a layer's own space: millimeters from its frame's top-left corner, y running down.
enum RenderPatterns {
    // PLACEHOLDER (patterns worker)

    /// Draws a pattern as it looks, clipped to its frame.
    static func draw(_ pattern: PatternContent, size: CGSize, pass: RenderPass, in context: CGContext) {
        context.stroke(CGRect(origin: .zero, size: size), width: 0.2)
    }

    /// Draws what one shade of ink makes of it (see `RenderInk`).
    static func drawInk(_ pattern: PatternContent, as part: RenderPart, size: CGSize, pass: RenderPass) {}
}
