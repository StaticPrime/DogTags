import AppKit

/// Keeps the canvas centered when it's smaller than what's visible: the clip view less its insets, where the rulers
/// float over its edges.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        let frame = document.frame, insets = contentInsets
        let width = rect.width - insets.left - insets.right, height = rect.height - insets.top - insets.bottom
        if frame.width < width { rect.origin.x = (frame.width - width) / 2 - insets.left }
        if frame.height < height { rect.origin.y = (frame.height - height) / 2 - insets.top }
        return rect
    }
}

/// The scroll view around the canvas. It keeps the card centered, zooms with a pinch or a ⌘-scroll about the pointer,
/// takes ⌘= as Zoom In, and holds the rulers.
final class CanvasScrollView: NSScrollView {
    /// Asked to zoom by a factor, keeping a point on the canvas (in its coordinates) where it is on screen.
    var onZoom: ((_ factor: CGFloat, _ canvasPoint: NSPoint) -> Void)?
    /// ⌘= (the menu's Zoom In is ⌘+, which needs Shift on most keyboards).
    var onZoomIn: (() -> Void)?
    /// Called after the scroll view lays out its parts, as the window, split, rulers or scrollers change.
    var onTile: (() -> Void)?
    /// Called after the canvas scrolls or zooms, which moves the card under a pointer that stays still.
    var onScroll: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CenteringClipView()
        drawsBackground = true
        backgroundColor = .underPageBackgroundColor
        hasHorizontalScroller = true
        hasVerticalScroller = true
        autohidesScrollers = true
        // The canvas sits below the toolbar (see `CanvasViewController`), so the rulers do too.
        automaticallyAdjustsContentInsets = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func magnify(with event: NSEvent) {
        guard let onZoom, let document = documentView else { return super.magnify(with: event) }
        onZoom(1 + event.magnification, document.convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command), let onZoom, let document = documentView else {
            return super.scrollWheel(with: event)
        }
        // A trackpad gives points; a mouse wheel gives lines, a notch at a time.
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 200 : event.scrollingDeltaY / 8
        guard delta != 0 else { return }
        onZoom(exp(max(min(delta, 0.5), -0.5)), document.convert(event.locationInWindow, from: nil))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if modifiers == .command, event.charactersIgnoringModifiers == "=", let onZoomIn {
            onZoomIn()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func tile() {
        super.tile()
        onTile?()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        horizontalRulerView?.needsDisplay = true
        verticalRulerView?.needsDisplay = true
        onScroll?()
    }
}
