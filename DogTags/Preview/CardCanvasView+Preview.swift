import AppKit
import DogTagsKit

extension CardCanvasView {
    /// The screen's own pixels in a millimeter of the card, at the zoom it's seen at.
    var pixelsPerMillimeter: Double {
        Double(scale * (window?.backingScaleFactor ?? 2) * max(enclosingScrollView?.magnification ?? 1, 0.01))
    }

    /// Draws the card as it will be printed. False when the design itself is to be drawn: the preview is off, or has no picture of
    /// what's shown yet.
    func drawPrintedCard(in context: CGContext) -> Bool {
        guard let picture = preview.picture(), let image = picture.image else { return false }
        let pixels = pixelsPerMillimeter / Double(scale), card = cardRect
        var frame = card
        context.saveGState()
        defer { context.restoreGState() }
        let size = CGSize(width: Double(image.width) / pixels, height: Double(image.height) / pixels)
        if picture.detail != .dots, abs(size.width - card.width) * pixels < 1.5, abs(size.height - card.height) * pixels < 1.5 {
            // Made for this zoom: a pixel for each of the screen's, so nothing is blurred by part of one.
            frame.size = size
            context.interpolationQuality = .none
        } else {
            // The printer's dots, each seen as the square it is; or while the next picture is made, one from another zoom.
            context.interpolationQuality = picture.detail == .dots && card.width * pixels >= Double(image.width) * PreviewDetail.visibleDot * 0.99 ? .none : .medium
        }
        // The view's y runs down, and pictures are drawn upright only where it runs up.
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: frame.size))
        return true
    }

    /// Redraws the card alone: a new picture of it leaves the canvas round it as it is.
    func previewPictureDidChange() {
        setNeedsDisplay(cardRect.insetBy(dx: -2, dy: -2))
    }

    /// Scrolls a layer into view, if the card is zoomed in past it.
    func showOnScreen(_ id: LayerID) {
        guard let layer = controller.side.layer(id: id) else { return }
        scrollToVisible(viewRect(fromCard: layer.placement.boundingBox.intersection(design.bounds)).insetBy(dx: -24, dy: -24))
    }
}
