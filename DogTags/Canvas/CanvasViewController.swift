import AppKit
import DogTagsKit

/// The middle of the window: the canvas in its scroll view, and the controls floating over it.
///
/// PLACEHOLDER (canvas chrome worker): zoom controls, rulers, the floating zoom control.
final class CanvasViewController: NSViewController {
    let controller: DesignController
    private(set) var scrollView: CanvasScrollView!
    private(set) var canvas: CardCanvasView!

    init(controller: DesignController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        canvas = CardCanvasView(controller: controller)
        let scrollView = CanvasScrollView()
        scrollView.documentView = canvas
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = .underPageBackgroundColor
        self.scrollView = scrollView
        view = scrollView
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if controller.state.zoomIsFit { zoomToFit() } else { sizeCanvas() }
    }

    /// The zoom that shows the whole card with its margin.
    func zoomToFit() {
        let visible = scrollView.contentSize
        let size = controller.design.size
        guard size.width > 0, size.height > 0, visible.width > 0 else { return }
        let margin = CardCanvasView.margin * 2
        let points = min((visible.width - margin) / size.width, (visible.height - margin) / size.height)
        setZoom(max(points / Units.pointsPerMillimeter, 0.25), fit: true)
    }

    func setZoom(_ zoom: CGFloat, fit: Bool = false) {
        controller.state.zoom = zoom
        controller.state.zoomIsFit = fit
        canvas.scale = zoom * Units.pointsPerMillimeter
        sizeCanvas()
    }

    /// Makes the canvas the size its card needs, and at least as big as what's visible.
    func sizeCanvas() {
        let visible = scrollView.contentSize, preferred = canvas.preferredSize
        canvas.setFrameSize(NSSize(width: max(visible.width, preferred.width), height: max(visible.height, preferred.height)))
        canvas.needsDisplay = true
    }

    /// Called by the window after every change to the design.
    func designDidUpdate(_ update: DesignUpdate) {
        guard isViewLoaded, update.contains(.card) else { return }
        if controller.state.zoomIsFit { zoomToFit() } else { sizeCanvas() }
    }
}
