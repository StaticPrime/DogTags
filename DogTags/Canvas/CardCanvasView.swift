import AppKit
import DogTagsKit

/// The card being designed, drawn at the window's zoom, with the overlays and the selection over it. It's the canvas
/// scroll view's document view: the card sits centered in it, with room all round for handles and the bleed.
///
/// Parts of it live beside this file: the mouse and keyboard (`+Mouse`, `+Keyboard`), selection drawing
/// (`+Selection`, with `SelectionHandles` and `SmartGuides`), VoiceOver (`CanvasAccessibility`), overlays
/// (`+Overlays`), dropped files (`+Drop`) and typing text on the card (`+TextEditing`). The previews, as printed and in other light, are in
/// `Preview`.
final class CardCanvasView: NSView {
    let controller: DesignController
    /// View points per millimeter: the zoom times the points in a millimeter. Set by `CanvasViewController`.
    var scale: CGFloat = 4 {
        didSet { if scale != oldValue { needsDisplay = true } }
    }
    /// State kept by the overlays, dropping and text editing.
    let chrome = CanvasChrome()
    /// State kept by selecting and dragging: the layer under the pointer, the drag under way, the marquee.
    let interaction = CanvasInteraction()
    /// The card as a printer will make it, drawn in place of the design while View ▸ Preview as Printed is on.
    private(set) lazy var preview = PrintedPreview(canvas: self, controller: controller)
    /// The card under a black light, or tilted.
    private(set) lazy var light = LightPreview(canvas: self, controller: controller)
    /// Called as the pointer moves over the canvas with where it is on the card, in millimeters, and with nil as it
    /// leaves (for the rulers to follow it).
    var onPointerMove: ((CGPoint?) -> Void)?

    /// Room around the card, in view points, for handles, the bleed and the rotation knob.
    static let margin: CGFloat = 56

    init(controller: DesignController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        setUpDropping()
        #if DEBUG
        scheduleInteractionCheckIfRequested()
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var design: BadgeDesign { controller.design }

    // MARK: Geometry

    /// The card's size on screen at the current scale.
    var cardSizeInView: CGSize {
        CGSize(width: design.size.width * scale, height: design.size.height * scale)
    }

    /// The size the view needs at the current scale: the card and the margin all round. The canvas view controller
    /// makes the view at least as big as what's visible.
    var preferredSize: NSSize {
        NSSize(width: cardSizeInView.width + Self.margin * 2, height: cardSizeInView.height + Self.margin * 2)
    }

    /// The card's trim rectangle, in view coordinates, centered in the view.
    var cardRect: CGRect {
        let size = cardSizeInView
        return CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// From card millimeters to view points.
    var cardTransform: CGAffineTransform {
        CGAffineTransform(translationX: cardRect.minX, y: cardRect.minY).scaledBy(x: scale, y: scale)
    }

    func viewPoint(fromCard point: CGPoint) -> CGPoint { point.applying(cardTransform) }

    func cardPoint(fromView point: CGPoint) -> CGPoint { point.applying(cardTransform.inverted()) }

    func viewRect(fromCard rect: CGRect) -> CGRect { rect.applying(cardTransform) }

    func cardRect(fromView rect: CGRect) -> CGRect { rect.applying(cardTransform.inverted()) }

    /// A length of `points` on screen, in view points: handles and outlines stay the same size at every zoom.
    func interactionPoints(_ points: CGFloat) -> CGFloat {
        points / max(enclosingScrollView?.magnification ?? 1, 0.01)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG
        drawCount += 1
        #endif
        (light.isDark ? DarkRoom.wall : NSColor.underPageBackgroundColor).setFill()
        dirtyRect.fill()
        drawCard(in: context)
        drawOverlays(in: context)
        drawInteraction(in: context)
    }

    #if DEBUG
    /// How often the canvas has been drawn, for checks.
    private(set) var drawCount = 0
    #endif

    /// How the design is drawn on the canvas.
    var cardOptions: RenderOptions {
        var options = RenderOptions.screen
        if let editing = editingTextLayerID { options.omittedLayers = [editing] }
        options.light = light.renderLight
        return options
    }

    /// The card itself, with a soft shadow under it: the design, or a picture of it as printed.
    func drawCard(in context: CGContext) {
        let radius = design.stock.cornerRadius * scale
        let outline = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        // There's none in a dark room.
        if !light.isDark { context.setShadow(offset: light.shadowOffset, blur: 10, color: NSColor.black.withAlphaComponent(0.25).cgColor) }
        context.addPath(outline)
        context.setFillColor((light.isDark ? DarkRoom.stock : NSColor.white).cgColor)
        context.fillPath()
        context.restoreGState()
        if drawPrintedCard(in: context) { return }

        context.saveGState()
        context.concatenate(cardTransform)
        CardRenderer.draw(controller.currentSide, of: controller.shownDesign, assets: controller.assets, in: context, options: cardOptions)
        context.restoreGState()
    }

    /// Redraws the card and its shadow, and leaves the canvas round them as it is. However often that's asked for, it's drawn once for
    /// each frame of the display.
    func redrawCard() {
        setNeedsDisplay(cardRect.insetBy(dx: -32, dy: -32))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Moved to a screen with other pixels, the preview needs a picture made for them.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    // MARK: Updates

    /// Called by the window after every change to the design. A change of selection alone redraws only the
    /// selection's part of the view; anything else redraws it all.
    func designDidUpdate(_ update: DesignUpdate) {
        reconcileInteraction(with: update)
        preview.designDidUpdate(update)
        light.designDidUpdate(update)
        if update.isSubset(of: .selection) {
            invalidateSelectionDrawing()
        } else {
            needsDisplay = true
        }
        announceAccessibilityChanges(for: update)
    }

    // MARK: Pointer tracking

    /// One tracking area over the visible part of the view, for the hover outline, cursors and the rulers.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = interaction.trackingArea { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        interaction.trackingArea = area
    }
}
