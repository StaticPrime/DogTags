import AppKit

/// The zoom control floating over the bottom of the canvas, on a pane of glass: zoom out, the zoom (click it to fit)
/// and zoom in.
final class ZoomControl: NSView {
    var onZoomOut: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onFit: (() -> Void)?
    /// Where scrolling and pinching over the control go: the canvas's scroll view.
    weak var scrollTarget: NSView?
    /// Where pictures dragged over the control go: the canvas, which takes them as if dropped on it there.
    weak var dropTarget: NSView? {
        didSet {
            if let dropTarget { registerForDraggedTypes(dropTarget.registeredDraggedTypes) } else { unregisterDraggedTypes() }
        }
    }

    /// The control's height, in points.
    static let height: CGFloat = 28

    private let pane = GlassPane(cornerRadius: ZoomControl.height / 2, fill: ZoomControl.fill)
    private let zoomOut = ZoomControl.symbolButton("minus", label: "Zoom Out", help: "Zoom out")
    private let zoomIn = ZoomControl.symbolButton("plus", label: "Zoom In", help: "Zoom in")
    private let percentage = NSButton(title: "100%", target: nil, action: nil)

    /// A wash over the glass, so the numbers read over a white card and in a window that isn't in front.
    private static let fill = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.12, alpha: 0.5) : NSColor(white: 1, alpha: 0.6)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        if !GlassLook.isLiquid { wantsLayer = true }
        percentage.isBordered = false
        percentage.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percentage.contentTintColor = .labelColor
        percentage.toolTip = "Zoom to fit"
        percentage.setAccessibilityLabel("Zoom to Fit")
        percentage.target = self
        percentage.action = #selector(fit(_:))
        zoomOut.target = self
        zoomOut.action = #selector(zoomOut(_:))
        zoomIn.target = self
        zoomIn.action = #selector(zoomIn(_:))

        let row = NSStackView(views: [zoomOut, percentage, zoomIn])
        row.orientation = .horizontal
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        pane.content.addSubview(row)
        addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor),
            pane.topAnchor.constraint(equalTo: topAnchor),
            pane.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: pane.centerYAnchor),
            pane.heightAnchor.constraint(equalToConstant: Self.height),
            zoomOut.widthAnchor.constraint(equalToConstant: 26),
            zoomIn.widthAnchor.constraint(equalToConstant: 26),
            zoomOut.heightAnchor.constraint(equalToConstant: Self.height),
            zoomIn.heightAnchor.constraint(equalToConstant: Self.height),
            // Wide enough for "1600%", so the control keeps its size as the zoom changes.
            percentage.widthAnchor.constraint(equalToConstant: 48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Frosted glass's edge

    override var wantsUpdateLayer: Bool { !GlassLook.isLiquid }

    /// Frosted glass (before Liquid Glass) is pale on a pale canvas: a fine edge and a soft shadow set it apart.
    override func updateLayer() {
        guard !GlassLook.isLiquid, let layer else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let radius = bounds.height / 2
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

    private static func symbolButton(_ symbol: String, label: String, help: String) -> NSButton {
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

    /// Shows the zoom, and dims the buttons that can't go further.
    func update(zoom: CGFloat, canZoomIn: Bool, canZoomOut: Bool) {
        percentage.title = "\(Int((zoom * 100).rounded()))%"
        percentage.setAccessibilityValue(percentage.title)
        zoomIn.isEnabled = canZoomIn
        zoomOut.isEnabled = canZoomOut
    }

    @objc private func zoomOut(_ sender: Any?) { onZoomOut?() }
    @objc private func zoomIn(_ sender: Any?) { onZoomIn?() }
    @objc private func fit(_ sender: Any?) { onFit?() }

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
