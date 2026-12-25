import CoreGraphics
import CoreText
import Foundation

/// Drawing microtext layers, in a layer's own space: millimeters from its frame's top-left corner, y running down.
enum RenderMicrotext {
    // PLACEHOLDER (microtext worker)

    /// Draws microtext as it looks.
    static func draw(_ microtext: MicrotextContent, size: CGSize, pass: RenderPass, in context: CGContext) {
        context.stroke(CGRect(origin: .zero, size: size), width: 0.2)
    }

    /// Draws what one shade of ink makes of it (see `RenderInk`).
    static func drawInk(_ microtext: MicrotextContent, as part: RenderPart, size: CGSize, pass: RenderPass) {}
}
