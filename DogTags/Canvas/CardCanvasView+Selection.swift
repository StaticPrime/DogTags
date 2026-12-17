import AppKit
import DogTagsKit

// PLACEHOLDER (canvas interaction worker): handles, rotation knob, marquee and smart guides.

extension CardCanvasView {
    /// What's drawn over the card for editing: the selection, its handles, the marquee and smart guides.
    func drawInteraction(in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1)
        for layer in controller.selectedLayers {
            let corners = layer.placement.corners.map(viewPoint(fromCard:))
            context.addLines(between: corners)
            context.closePath()
        }
        context.strokePath()
        context.restoreGState()
    }
}
