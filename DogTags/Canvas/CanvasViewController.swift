import AppKit
import DogTagsKit
import SwiftUI

/// The middle of the window: the canvas in its scroll view, with rulers along the top and left, and the zoom, the record shown and
/// a preview's controls floating over the bottom.
final class CanvasViewController: NSViewController {
    let controller: DesignController
    private(set) var scrollView: CanvasScrollView!
    private(set) var canvas: CardCanvasView!
    private(set) var zoomControl: ZoomControl!
    private(set) var recordNavigator: RecordNavigator!
    private(set) var previewControl: PreviewControl!
    private(set) var lightControl: LightControl!
    /// The control of the preview that's on, and the record's and the zoom in a row: beside each other, or one above the other where there's no room.
    private var controls: NSStackView!
    private var controlsRow: NSStackView!
    /// What the preview has to say, while it's open.
    private(set) var previewDetails: NSPopover?
    private var controlsCenter: NSLayoutConstraint!
    /// The size of what's visible when the canvas was last sized to it.
    private var sizedForVisible = NSSize.zero
    /// How high the controls were then.
    private var sizedForControls = CanvasControl.height

    /// The zooms Zoom In and Zoom Out step through, from 25% to 1600%.
    static let zoomSteps: [CGFloat] = [0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16]
    static let minimumZoom: CGFloat = 0.25
    static let maximumZoom: CGFloat = 16
    /// Room kept under the zoom control, in points: the control's inset from the bottom.
    private static let zoomControlInset: CGFloat = 12
    /// Between the floating controls.
    private static let controlSpacing: CGFloat = 10

    init(controller: DesignController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var state: EditorState { controller.state }

    override func loadView() {
        canvas = CardCanvasView(controller: controller)
        let scrollView = CanvasScrollView()
        scrollView.documentView = canvas
        scrollView.horizontalRulerView = CanvasRulerView(scrollView: scrollView, orientation: .horizontalRuler, canvas: canvas)
        scrollView.verticalRulerView = CanvasRulerView(scrollView: scrollView, orientation: .verticalRuler, canvas: canvas)
        scrollView.hasHorizontalRuler = true
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = state.overlays.showsRulers
        scrollView.onZoom = { [weak self] factor, point in self?.zoom(by: factor, keeping: point) }
        scrollView.onZoomIn = { [weak self] in self?.zoomIn() }
        scrollView.onTile = { [weak self] in self?.visibleAreaDidChange() }
        scrollView.onScroll = { [weak self] in self?.followPointerAfterScrolling() }
        canvas.onPointerMove = { [weak self] point in self?.showPointer(at: point) }
        self.scrollView = scrollView

        let zoomControl = ZoomControl()
        zoomControl.scrollTarget = scrollView
        zoomControl.dropTarget = canvas
        zoomControl.onZoomOut = { [weak self] in self?.zoomOut() }
        zoomControl.onZoomIn = { [weak self] in self?.zoomIn() }
        zoomControl.onFit = { [weak self] in self?.zoomToFit() }
        self.zoomControl = zoomControl

        let recordNavigator = RecordNavigator()
        recordNavigator.scrollTarget = scrollView
        recordNavigator.dropTarget = canvas
        recordNavigator.onPrevious = { [weak self] in self?.controller.stepRecord(by: -1) }
        recordNavigator.onNext = { [weak self] in self?.controller.stepRecord(by: 1) }
        recordNavigator.onToggle = { [weak self] in self?.controller.toggleShownRecord() }
        self.recordNavigator = recordNavigator
        let previewControl = makePreviewControl(), lightControl = makeLightControl()
        // Side by side in the middle; the record's control goes away for a badge with no records, and a preview's when it's off.
        let row = NSStackView(views: [recordNavigator, zoomControl]), controls = NSStackView(views: [previewControl, lightControl, row])
        for stack in [row, controls] {
            stack.orientation = .horizontal
            stack.spacing = Self.controlSpacing
            // Weaker than the width the record's name asks for, so the name is only cut short when there's no room.
            stack.setHuggingPriority(.init(1), for: .horizontal)
        }
        controls.translatesAutoresizingMaskIntoConstraints = false
        (self.controls, controlsRow) = (controls, row)

        let area = CanvasAreaView()
        area.onKeyEquivalent = { [weak self] in self?.goesToControls($0) ?? false }
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(scrollView)
        area.addSubview(controls)
        controlsCenter = controls.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor)
        NSLayoutConstraint.activate([
            // Below the toolbar, so the rulers are too.
            scrollView.topAnchor.constraint(equalTo: area.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: area.bottomAnchor),
            controlsCenter,
            controls.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -Self.zoomControlInset),
            // In a narrow window the record's name gives way.
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: CanvasRulerView.thickness + Self.zoomControlInset),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -Self.zoomControlInset),
        ])
        view = area
        updateRulers()
        updateZoomControl()
        updateRecordNavigator()
        updatePreviewControls()
        #if DEBUG
        Self.applyDebugLaunchOptions(to: self)
        #endif
    }

    /// The window closes: a popover left open would keep all of it, and nothing goes on moving.
    override func viewWillDisappear() {
        super.viewWillDisappear()
        previewDetails?.close()
        canvas.light.stop()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        arrangeControls()
        visibleAreaDidChange()
    }

    /// Refits or resizes the canvas when the visible area changes size: the window, the split, the rulers or the
    /// scrollers.
    private func visibleAreaDidChange() {
        guard canvas != nil, visibleSize != sizedForVisible else { return }
        if state.zoomIsFit { zoomToFit() } else { sizeCanvas() }
    }

    // MARK: Zoom

    /// The size of the canvas area that shows: the clip view less the rulers, which float over its edges.
    private var visibleSize: NSSize {
        let clip = scrollView.contentView, insets = clip.contentInsets
        return NSSize(width: max(clip.frame.width - insets.left - insets.right, 0),
                      height: max(clip.frame.height - insets.top - insets.bottom, 0))
    }

    /// The zoom that shows the whole card with its margin, kept clear of the zoom control.
    func zoomToFit() {
        let visible = visibleSize
        let size = controller.design.size
        guard size.width > 0, size.height > 0, visible.width > 0, visible.height > 0 else { return }
        let across = CardCanvasView.margin * 2
        // The card is centered, so the room under it is half what's left: at least the controls and their inset.
        let down = max(CardCanvasView.margin, controlsHeight + Self.zoomControlInset + 8) * 2
        let points = min((visible.width - across) / size.width, (visible.height - down) / size.height)
        applyZoom(min(max(points / Units.pointsPerMillimeter, Self.minimumZoom), Self.maximumZoom), fit: true, keeping: nil)
    }

    /// Zooms to `zoom` (1 is the card's real size), keeping the middle of what's visible where it is.
    func setZoom(_ zoom: CGFloat, fit: Bool = false) {
        applyZoom(zoom, fit: fit, keeping: nil)
    }

    /// Zooms by a factor about a point on the canvas (pinching, ⌘-scrolling), which stays under the pointer.
    func zoom(by factor: CGFloat, keeping point: NSPoint) {
        guard factor.isFinite, factor > 0 else { return }
        applyZoom(state.zoom * factor, fit: false, keeping: point)
    }

    func zoomIn() {
        guard canZoomIn else { return }
        setZoom(Self.zoomSteps.first { $0 > state.zoom * 1.01 } ?? Self.maximumZoom)
    }

    func zoomOut() {
        guard canZoomOut else { return }
        setZoom(Self.zoomSteps.last { $0 < state.zoom / 1.01 } ?? Self.minimumZoom)
    }

    var canZoomIn: Bool { state.zoom < Self.maximumZoom * 0.999 }
    var canZoomOut: Bool { state.zoom > Self.minimumZoom * 1.001 }

    /// Sets the zoom and resizes the canvas, then scrolls so that `point` (on the canvas, before the zoom; nil for the
    /// middle of what's visible) is where it was on screen.
    private func applyZoom(_ zoom: CGFloat, fit: Bool, keeping point: NSPoint?) {
        guard canvas != nil, zoom.isFinite else { return }
        let clip = scrollView.contentView
        let visible = clip.bounds, insets = clip.contentInsets
        let anchor = point ?? NSPoint(x: visible.minX + insets.left + (visible.width - insets.left - insets.right) / 2,
                                      y: visible.minY + insets.top + (visible.height - insets.top - insets.bottom) / 2)
        let onCard = canvas.cardPoint(fromView: anchor)
        let onScreen = NSPoint(x: anchor.x - visible.minX, y: anchor.y - visible.minY)
        let zoom = min(max(zoom, Self.minimumZoom), Self.maximumZoom)
        if state.zoom != zoom { state.zoom = zoom }
        if state.zoomIsFit != fit { state.zoomIsFit = fit }
        canvas.scale = zoom * Units.pointsPerMillimeter
        sizeCanvas()
        let moved = canvas.viewPoint(fromCard: onCard)
        let scale = view.window?.backingScaleFactor ?? 2
        let origin = NSPoint(x: ((moved.x - onScreen.x) * scale).rounded() / scale, y: ((moved.y - onScreen.y) * scale).rounded() / scale)
        // Scrolling to a point doesn't keep it in range by itself.
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
        updateZoomControl()
    }

    /// Makes the canvas the size its card needs, and at least as big as what's visible.
    func sizeCanvas() {
        let visible = visibleSize, preferred = canvas.preferredSize
        sizedForVisible = visible
        // A card that's zoomed to fit is as big as what's visible give or take a rounding, which mustn't bring the scrollers out.
        func fitting(_ preferred: CGFloat, in visible: CGFloat) -> CGFloat { preferred > visible + 0.01 ? preferred : visible }
        let size = NSSize(width: fitting(preferred.width, in: visible.width), height: fitting(preferred.height, in: visible.height))
        if canvas.frame.size != size { canvas.setFrameSize(size) }
        canvas.needsDisplay = true
        canvas.layoutTextEditor()
        scrollView.horizontalRulerView?.needsDisplay = true
        scrollView.verticalRulerView?.needsDisplay = true
    }

    private func updateZoomControl() {
        zoomControl?.update(zoom: state.zoom, canZoomIn: canZoomIn, canZoomOut: canZoomOut)
    }

    /// Shows which record is on the card, if the badge has any.
    private func updateRecordNavigator() {
        let data = controller.data
        recordNavigator?.isHidden = data.records.isEmpty
        guard !data.records.isEmpty else { return }
        let shown = controller.shownRecord
        recordNavigator?.update(title: shown.map { data.title(of: $0) }, index: shown.flatMap { data.index(ofRecord: $0.id) },
                                count: data.records.count)
    }

    // MARK: The previews

    private func makePreviewControl() -> PreviewControl {
        let control = PreviewControl(), preview = canvas.preview
        control.scrollTarget = scrollView
        control.dropTarget = canvas
        control.onChoosePrinter = { [weak preview] in preview?.choosePrinter($0) }
        control.onShowPanel = { [weak preview] in preview?.show($0) }
        control.onChooseRibbon = { [weak preview] id in preview?.choose { $0[.ribbon] = id } }
        control.onShowDetails = { [weak self] in self?.showPreviewDetails(from: $0) }
        control.onDone = { [weak self] in self?.setPreview(.design) }
        control.isHidden = true
        preview.onPicture = { [weak canvas] in canvas?.previewPictureDidChange() }
        preview.onChange = { [weak self] in self?.updatePreviewControls() }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive(_:)), name: NSApplication.didBecomeActiveNotification, object: nil)
        previewControl = control
        return control
    }

    private func makeLightControl() -> LightControl {
        let control = LightControl(), light = canvas.light
        control.scrollTarget = scrollView
        control.dropTarget = canvas
        control.pad.onTilt = { [weak light] in light?.tilt(to: $0) }
        control.onDone = { [weak self] in self?.setPreview(.design) }
        control.isHidden = true
        light.onChange = { [weak self] in self?.updatePreviewControls() }
        light.onTilt = { [weak self] in self?.updateTiltPad() }
        light.isOnControls = { [weak self] in self?.isOnControls($0) ?? false }
        lightControl = control
        return control
    }

    /// Shows one of the View menu's previews in place of any that's on, or with `.design`, the design again.
    func setPreview(_ mode: PreviewMode) {
        guard mode != state.previewMode else { return }
        let shown = shownPreviewControl
        let hadKeys = shown.map { (view.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } ?? false
        if mode == .printed || (mode == .design && canvas.preview.isOn) { canvas.preview.setOn(mode == .printed) } else { canvas.light.show(mode) }
        updatePreviewControls()
        // The keyboard goes back to the card with the control that had it.
        if hadKeys, shown?.isHidden == true || shown === lightControl { view.window?.makeFirstResponder(canvas) }
    }

    /// Turns View ▸ Preview as Printed on or off.
    func setPreviewOn(_ isOn: Bool) {
        if isOn != canvas.preview.isOn { setPreview(isOn ? .printed : .design) }
    }

    /// The control of the preview that's on, once it's up.
    private var shownPreviewControl: CanvasControl? {
        if previewControl?.isHidden == false { return previewControl }
        return lightControl?.isHidden == false ? lightControl : nil
    }

    /// Has the controls, and the room round the card, follow what's previewed.
    private func updatePreviewControls() {
        guard let previewControl, let lightControl, let controls else { return }
        let preview = canvas.preview, light = canvas.light, before = shownPreviewControl
        if preview.isOn { previewControl.update(preview.controlContents) } else { previewDetails?.close() }
        if let mode = light.mode { lightControl.update(LightControl.Contents(mode: mode, sentence: light.sentence)) }
        if previewControl.isHidden == preview.isOn { previewControl.isHidden = !preview.isOn }
        if lightControl.isHidden == (light.mode != nil) { lightControl.isHidden = light.mode == nil }
        if before !== shownPreviewControl { canvas.needsDisplay = true }
        updateTiltPad()
        // In a dark room everything over the canvas is dark too, rulers and all. The toolbar isn't: the window's title has to be read on it.
        let look = light.isDark ? NSAppearance(named: .darkAqua) : nil
        if scrollView.appearance?.name != look?.name {
            (scrollView.appearance, controls.appearance) = (look, look)
            scrollView.backgroundColor = light.isDark ? DarkRoom.wall : .underPageBackgroundColor
            canvas.needsDisplay = true
        }
        arrangeControls()
    }

    /// Whether a place in the window is on one of the floating controls.
    private func isOnControls(_ place: NSPoint) -> Bool {
        [lightControl, recordNavigator, zoomControl].contains { (control: NSView?) in
            control.map { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(place, from: nil)) } ?? false
        }
    }

    private func updateTiltPad() { lightControl?.pad.update(shown: state.tilt, wanted: canvas.light.target) }

    /// How high the floating controls are together.
    private var controlsHeight: CGFloat {
        guard let shown = shownPreviewControl else { return CanvasControl.height }
        let height = shown === lightControl ? lightControl.fittedHeight : CanvasControl.height
        return controls.orientation == .vertical ? height + Self.controlSpacing + CanvasControl.height : max(height, CanvasControl.height)
    }

    /// Puts the preview's control beside the others, or above them where they don't fit in one row.
    private func arrangeControls() {
        guard let controls, scrollView != nil else { return }
        if let shown = shownPreviewControl {
            let room = scrollView.frame.width - CanvasRulerView.thickness - Self.zoomControlInset * 2
            let others = Self.controlSpacing + controlsRow.fittingSize.width - (recordNavigator.isHidden ? 0 : RecordNavigator.give)
            let wanted = (shown === lightControl ? lightControl.wholeWidth : shown.fittingSize.width) + others
            let orientation: NSUserInterfaceLayoutOrientation = wanted <= room ? .horizontal : .vertical
            if controls.orientation != orientation { controls.orientation = orientation }
            if shown === lightControl { lightControl.fit(orientation == .horizontal ? room - others : room) }
        }
        if controlsHeight != sizedForControls { refitForControls() }
    }

    /// More rows of controls need more room under a card that's zoomed to fit.
    private func refitForControls() {
        sizedForControls = controlsHeight
        if state.zoomIsFit { zoomToFit() }
    }

    /// Opens what the preview has to say about the badge, or closes it.
    private func showPreviewDetails(from button: NSView) {
        if let previewDetails, previewDetails.isShown { return previewDetails.close() }
        let popover = NSPopover()
        popover.delegate = self
        let host = NSHostingController(rootView: PreviewDetails(preview: canvas.preview))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: button.isFlipped ? .minY : .maxY)
        previewDetails = popover
    }

    /// A printer can have been set up, or plugged in, meanwhile.
    @objc private func applicationDidBecomeActive(_ notification: Notification) { canvas.preview.lookForPrinters() }

    // MARK: The keyboard

    /// The buttons of the floating controls that can be pressed now, and the tilt while that shows, in order.
    var floatingButtons: [NSControl] {
        func buttons(in view: NSView) -> [NSControl] {
            if view.isHidden { return [] }
            if let button = view as? NSControl, button is NSButton || button is TiltPad { return button.isEnabled ? [button] : [] }
            return view.subviews.flatMap(buttons)
        }
        return buttons(in: controls)
    }

    /// Whether a key goes from the card to the floating controls, and goes there: ⌥Tab, and ⌃Tab in a window with no tabs for macOS to
    /// go through with it. macOS sees ⌃Tab before the card does, and would go on to the inspector's fields.
    private func goesToControls(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value ?? 0, buttons = floatingButtons
        guard event.type == .keyDown, key == 9 || key == 25, let window = view.window, window.firstResponder === canvas,
              canvas.interaction.drag?.isEditing != true, !buttons.isEmpty else { return false }
        switch event.modifierFlags.intersection([.command, .option, .control]) {
        case .option: break
        case .control where (window.tabbedWindows?.count ?? 1) < 2: break
        default: return false
        }
        let isBack = key == 25 || event.modifierFlags.contains(.shift)
        window.makeFirstResponder(isBack ? buttons[buttons.count - 1] : buttons[0])
        return true
    }

    /// On the card, Tab goes through its layers: ⌥Tab goes on to the floating controls, whether or not this Mac has the keyboard go to
    /// buttons. From there Tab goes through them and then on, Space presses one, and Escape goes back to the card, as ⇧Tab does from
    /// the first.
    override func keyDown(with event: NSEvent) {
        if goesToControls(event) { return }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control]), buttons = floatingButtons
        let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value ?? 0, isTab = key == 9 || key == 25
        let isBack = key == 25 || event.modifierFlags.contains(.shift)
        // The keys stay with the window while the preview's details are open: Escape closes those first.
        if key == 27, modifiers.isEmpty, let previewDetails, previewDetails.isShown { return previewDetails.close() }
        guard isTab || key == 27 || key == 32, let window = view.window, !buttons.isEmpty else { return super.keyDown(with: event) }
        if let index = buttons.firstIndex(where: { $0 === window.firstResponder }), modifiers.isEmpty {
            let next = isBack ? index - 1 : index + 1
            if key == 32 {
                // A button sees to this itself only where the keyboard goes to buttons.
                buttons[index].performClick(nil)
            } else if key == 27 || next < 0 {
                window.makeFirstResponder(canvas)
            } else if next < buttons.count {
                window.makeFirstResponder(buttons[next])
            } else {
                super.keyDown(with: event)
            }
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: Rulers

    /// Shows or hides the rulers as View ▸ Show Rulers says, and redraws them (after the units change, say).
    func updateRulers() {
        let shows = state.overlays.showsRulers
        if scrollView.rulersVisible != shows { scrollView.rulersVisible = shows }
        // The controls sit in the middle of the canvas, not of the canvas and the left ruler.
        controlsCenter?.constant = shows ? CanvasRulerView.thickness / 2 : 0
        scrollView.horizontalRulerView?.needsDisplay = true
        scrollView.verticalRulerView?.needsDisplay = true
    }

    /// The rulers along the top and left.
    var rulers: [CanvasRulerView] {
        [scrollView?.horizontalRulerView, scrollView?.verticalRulerView].compactMap { $0 as? CanvasRulerView }
    }

    /// Marks where the pointer is on the card, in millimeters, on both rulers; nil takes the marks away.
    private func showPointer(at point: CGPoint?) {
        for ruler in rulers { ruler.pointer = point }
    }

    /// Moves the marks after scrolling or zooming, while they're showing: the pointer stays still as the card moves
    /// under it.
    private func followPointerAfterScrolling() {
        guard let canvas, let window = view.window, rulers.contains(where: { $0.pointer != nil }) else { return }
        let location = canvas.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        showPointer(at: canvas.visibleRect.contains(location) ? canvas.cardPoint(fromView: location) : nil)
    }

    // MARK: Changes

    /// Called by the window after every change to the design.
    func designDidUpdate(_ update: DesignUpdate) {
        guard isViewLoaded else { return }
        if update.contains(.card) {
            if state.zoomIsFit { zoomToFit() } else { sizeCanvas() }
            updateRulers()
        }
        if !update.isDisjoint(with: [.data, .record]) { updateRecordNavigator() }
        if !update.isDisjoint(with: [.side, .card, .data, .record]) { updatePreviewControls() }
        canvas.textEditingDidUpdate(update)
    }

    // MARK: Checking by eye

    #if DEBUG
    /// Launch arguments for snapshots of the canvas's own parts, read as the window is made (`DebugLaunchOptions`
    /// documents the others):
    ///
    /// - `-DTOverlays all` turns every overlay on (the bleed is off by default); `-DTOverlays none` turns them off. Only
    ///   for this run: the choices made in the app stay saved as they were.
    /// - `-DTUnits inches` shows the rulers in inches for this run, leaving the saved choice alone.
    /// - `-DTEditText 4` starts typing into the fourth layer from the back, if it's text.
    /// - `-DTDropHighlight YES` lights the card up as if pictures were dragged over it.
    /// - `-DTPreview badger` shows the preview as printed for an invented printer, and `-DTPreview blackLight` or `tilted` the card
    ///   in that light (`PreviewSamples`).
    static func applyDebugLaunchOptions(to canvasController: CanvasViewController) {
        let defaults = UserDefaults.standard
        let state = canvasController.state
        let overlays: CanvasOverlayOptions? = switch defaults.string(forKey: "DTOverlays") {
        case "all":
            CanvasOverlayOptions(showsRulers: true, showsGuides: true, snapsToGuides: true, showsSafeArea: true, showsBleed: true,
                                 showsZones: true)
        case "none":
            CanvasOverlayOptions(showsRulers: false, showsGuides: false, snapsToGuides: true, showsSafeArea: false, showsBleed: false,
                                 showsZones: false)
        default:
            nil
        }
        if let overlays {
            // Only for this run, as with the units.
            let saved = defaults.object(forKey: CanvasOverlayOptions.defaultsKey)
            state.overlays = overlays
            defaults.set(saved, forKey: CanvasOverlayOptions.defaultsKey)
        }
        if let units = defaults.string(forKey: "DTUnits").flatMap(LengthUnit.init(rawValue:)) {
            // Only for this run: the units chosen in the app stay saved as they were.
            let saved = defaults.string(forKey: "Units")
            state.units = units
            defaults.set(saved, forKey: "Units")
        }
        canvasController.updateRulers()
        // After `DebugLaunchOptions` has sized, zoomed and selected.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak canvasController] in
            guard let canvasController, let canvas = canvasController.canvas else { return }
            let index = defaults.integer(forKey: "DTEditText")
            let layers = canvasController.controller.side.layers
            if index > 0, layers.indices.contains(index - 1) { canvas.beginTextEditing(layers[index - 1].id) }
            canvasController.previewForPictureIfRequested()
            if defaults.bool(forKey: "DTDropHighlight") {
                canvas.chrome.dropTarget = .card
                canvas.needsDisplay = true
            }
        }
    }
    #endif
}

extension CanvasViewController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === previewDetails { previewDetails = nil }
    }
}

/// What the canvas area is drawn on: the color around the card, also under the toolbar.
private final class CanvasAreaView: NSView {
    /// Asked about ⌘ and ⌃ keys before the menus and macOS are; true when it's seen to one.
    var onKeyEquivalent: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKeyEquivalent?(event) == true || super.performKeyEquivalent(with: event)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
    }
}
