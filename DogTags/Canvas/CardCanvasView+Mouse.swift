import AppKit
import DogTagsKit

// PLACEHOLDER (canvas interaction worker): selecting, moving, resizing, rotating, marquee, snapping.

extension CardCanvasView {
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = cardPoint(fromView: convert(event.locationInWindow, from: nil))
        if let layer = controller.side.layer(at: point) {
            controller.select([layer.id])
        } else {
            controller.select([])
        }
    }
}
