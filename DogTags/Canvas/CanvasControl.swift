import AppKit

/// A control floating over the bottom of the canvas on a pane of glass: the zoom, the record shown, and a preview's. Scrolling, pinching
/// and dropping pictures over it work as they do on the canvas under it.
class CanvasControl: NSView {
    /// Where scrolling and pinching over the control go: the canvas's scroll view.
    weak var scrollTarget: NSView?
    /// Where pictures dragged over the control go: the canvas, which takes them as if dropped on it there.
    weak var dropTarget: NSView? {
        didSet {
            if let dropTarget { registerForDraggedTypes(dropTarget.registeredDraggedTypes) } else { unregisterDraggedTypes() }
        }
    }

    /// A control's height, in points: one row's.
    static let height: CGFloat = 28

    private let pane = GlassPane(cornerRadius: CanvasControl.height / 2, fill: CanvasControl.fill)
    /// How high the pane is, for a control with more than one row.
    private(set) lazy var paneHeight = pane.heightAnchor.constraint(equalToConstant: Self.height)

    /// A wash over the glass, so the numbers read over a white card and in a window that isn't in front.
    private static let fill = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.12, alpha: 0.5) : NSColor(white: 1, alpha: 0.6)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        if !GlassLook.isLiquid { wantsLayer = true }
        addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor),
            pane.topAnchor.constraint(equalTo: topAnchor),
            pane.bottomAnchor.constraint(equalTo: bottomAnchor),
            paneHeight,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Puts views in a row on the glass.
    func hold(_ views: [NSView]) {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 0
        // What's in the row says how wide it is.
        row.setHuggingPriority(.init(1), for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        pane.content.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: pane.centerYAnchor),
        ])
    }

    /// Puts one view on the glass, all over it, that lays itself out.
    func fill(with view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        pane.content.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            view.topAnchor.constraint(equalTo: pane.topAnchor),
            view.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
        ])
    }

    // MARK: Frosted glass's edge

    override var wantsUpdateLayer: Bool { !GlassLook.isLiquid }

    /// Frosted glass (before Liquid Glass) is pale on a pale canvas: a fine edge and a soft shadow set it apart.
    override func updateLayer() {
        guard !GlassLook.isLiquid, let layer else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let radius = min(bounds.height, Self.height) / 2
        layer.cornerRadius = radius
        layer.borderWidth = 1 / max(window?.backingScaleFactor ?? 2, 1)
        layer.borderColor = (dark ? NSColor(white: 1, alpha: 0.2) : NSColor(white: 0, alpha: 0.18)).cgColor
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = dark ? 0.45 : 0.18
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: -1.5)
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func layout() {
        super.layout()
        // The shadow follows the control's size.
        if !GlassLook.isLiquid { needsDisplay = true }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if !GlassLook.isLiquid { needsDisplay = true }
    }

    static func symbolButton(_ symbol: String, label: String, help: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) ?? NSImage()
        let button = NSButton(image: image, target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        button.toolTip = help
        button.setAccessibilityLabel(label)
        return button
    }

    // Scrolling and pinching over the control move the canvas under it.
    override func scrollWheel(with event: NSEvent) {
        if let scrollTarget { scrollTarget.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        if let scrollTarget { scrollTarget.magnify(with: event) } else { super.magnify(with: event) }
    }

    // Pictures dropped on the control land on the canvas under it.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropTarget?.draggingEntered(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropTarget?.draggingUpdated(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget?.draggingExited(sender) }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropTarget?.draggingEnded(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropTarget?.performDragOperation(sender) ?? false }
}
