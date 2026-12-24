import AppKit

/// The zoom control floating over the bottom of the canvas, on a pane of glass: zoom out, the zoom (click it to fit)
/// and zoom in.
final class ZoomControl: CanvasControl {
    var onZoomOut: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onFit: (() -> Void)?
    private let zoomOut = CanvasControl.symbolButton("minus", label: "Zoom Out", help: "Zoom out")
    private let zoomIn = CanvasControl.symbolButton("plus", label: "Zoom In", help: "Zoom in")
    private let percentage = NSButton(title: "100%", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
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

        hold([zoomOut, percentage, zoomIn])
        NSLayoutConstraint.activate([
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
}
