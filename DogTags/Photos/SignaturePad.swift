import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

/// A pad to sign on, with a mouse, a trackpad or a tablet's pen. It's paper: white with black ink, light or dark.
///
/// Signing with a finger on the trackpad itself is a mode of its own (`beginTrackpadSigning`): the trackpad stands for the pad,
/// and the pointer keeps still until a key or a click ends it.
final class SignaturePad: NSView, NSMenuItemValidation {
    let ink = SignatureInk()
    /// A signature brought in from an iPhone or iPad, shown instead of ink drawn here.
    var picture: CGImage? {
        didSet {
            needsDisplay = true
            onChange?()
        }
    }
    /// Told when there's ink to use or take back, or none.
    var onChange: (() -> Void)?
    /// Told when signing on the trackpad begins and ends.
    var onTrackpadSigning: ((Bool) -> Void)?
    /// Told of a picture that came from an iPhone or iPad.
    var onImport: ((Data) -> Void)?

    private var isDrawing = false
    /// How hard a trackpad that feels pressure is being pressed; nil for one that doesn't, and for a mouse.
    private var trackpadPressure: Double?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // A deep press is a thick line here, not a second click.
        pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryGeneric)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Signature pad")
        setAccessibilityHelp("Sign here with a mouse, trackpad or tablet. With an iPhone or iPad nearby, the pad’s shortcut menu can use it instead.")
        focusRingType = NSApp.isFullKeyboardAccessEnabled ? .default : .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isEmpty: Bool { ink.isEmpty && picture == nil }

    override func accessibilityValue() -> Any? { isEmpty ? "Empty" : "Signed" }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeKeyboard()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.white.setFill()
        dirtyRect.fill()
        let line = CGRect(x: 32, y: (bounds.height * 0.74).rounded(), width: bounds.width - 64, height: 1)
        NSColor(white: 0.75, alpha: 1).setFill()
        line.fill()
        let cross = NSAttributedString(string: "×", attributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor(white: 0.6, alpha: 1)])
        cross.draw(at: CGPoint(x: line.minX, y: line.minY - cross.size().height + 2))
        if let picture {
            let area = bounds.insetBy(dx: 32, dy: 16)
            let place = PictureFrame.rect(aspect: Double(picture.width) / Double(max(picture.height, 1)), in: area)
            context.saveGState()
            context.interpolationQuality = .high
            context.translateBy(x: place.minX, y: place.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(origin: .zero, size: place.size))
            context.restoreGState()
        } else {
            ink.draw(in: context, color: .black)
        }
    }

    override func drawFocusRingMask() { bounds.fill() }
    override var focusRingMaskBounds: NSRect { bounds }

    private func redraw(_ box: CGRect) {
        if !box.isNull { setNeedsDisplay(box.insetBy(dx: -2, dy: -2)) }
    }

    func undoStroke() {
        ink.undoStroke()
        needsDisplay = true
        onChange?()
    }

    func clear() {
        ink.clear()
        picture = nil
    }

    /// Edit ▸ Undo takes back the last stroke while the pad is up.
    @objc func undo(_ sender: Any?) { undoStroke() }

    @objc private func clearPad(_ sender: Any?) { clear() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            item.title = "Undo Stroke"
            return !ink.isEmpty && picture == nil
        case #selector(clearPad(_:)):
            return !isEmpty
        default:
            return true
        }
    }

    // MARK: Mouse, trackpad and tablet

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    /// How hard the pen is pressed, for what can feel it.
    private func pressure(of event: NSEvent) -> Double? {
        event.subtype == .tabletPoint ? Double(event.pressure) : trackpadPressure
    }

    override func pressureChange(with event: NSEvent) {
        guard event.stage > 0 else { return trackpadPressure = nil }
        trackpadPressure = event.stage > 1 ? 1 : Double(event.pressure)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard picture == nil else { return NSSound.beep() }
        // Every point the hand goes through, not just one for each redraw.
        NSEvent.isMouseCoalescingEnabled = false
        isDrawing = true
        begin(at: convert(event.locationInWindow, from: nil), pressure: pressure(of: event), time: event.timestamp)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDrawing else { return }
        redraw(ink.continueStroke(to: convert(event.locationInWindow, from: nil), pressure: pressure(of: event), time: event.timestamp))
    }

    override func mouseUp(with event: NSEvent) {
        guard isDrawing else { return }
        isDrawing = false
        NSEvent.isMouseCoalescingEnabled = true
        redraw(ink.endStroke(at: convert(event.locationInWindow, from: nil), pressure: pressure(of: event), time: event.timestamp))
        trackpadPressure = nil
        onChange?()
    }

    private func begin(at point: CGPoint, pressure: Double?, time: TimeInterval) {
        ink.beginStroke(at: point, pressure: pressure, time: time)
        redraw(CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
        onChange?()
    }

    // MARK: A finger on the trackpad

    private(set) var isTrackpadSigning = false
    private var finger: (identity: any NSObjectProtocol, last: CGPoint)?
    private var monitor: Any?
    private var endings: [any NSObjectProtocol] = []

    /// Starts signing with a finger on the trackpad: where it touches the trackpad is where it writes on the pad. A key, a click,
    /// or anything else coming to the front ends it.
    func beginTrackpadSigning() {
        guard !isTrackpadSigning, picture == nil, let window, let screen = window.screen ?? NSScreen.main, let main = NSScreen.screens.first else { return }
        isTrackpadSigning = true
        window.makeFirstResponder(self)
        allowedTouchTypes = [.indirect]
        // Touches go to the view under the pointer, so it waits, hidden, in the middle of the pad.
        let middle = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        if screen.frame.contains(middle) { CGWarpMouseCursorPosition(CGPoint(x: middle.x, y: main.frame.maxY - middle.y)) }
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.endTrackpadSigning()
            return nil
        }
        let center = NotificationCenter.default
        endings = [(NSWindow.didResignKeyNotification, window as AnyObject), (NSApplication.didResignActiveNotification, NSApp as AnyObject)].map { name, object in
            center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.endTrackpadSigning() }
            }
        }
        onTrackpadSigning?(true)
    }

    func endTrackpadSigning() {
        guard isTrackpadSigning else { return }
        isTrackpadSigning = false
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        allowedTouchTypes = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        endings.forEach(NotificationCenter.default.removeObserver)
        endings = []
        if let finger { redraw(ink.endStroke(at: finger.last, time: ProcessInfo.processInfo.systemUptime)) }
        finger = nil
        onTrackpadSigning?(false)
        onChange?()
    }

    /// The pointer is never left hidden or stuck.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endTrackpadSigning()
            if isDrawing { NSEvent.isMouseCoalescingEnabled = true }
            isDrawing = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func point(of touch: NSTouch) -> CGPoint {
        CGPoint(x: touch.normalizedPosition.x * bounds.width, y: (1 - touch.normalizedPosition.y) * bounds.height)
    }

    override func touchesBegan(with event: NSEvent) {
        // One finger writes; a palm or a second finger doesn't.
        guard isTrackpadSigning, finger == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        let point = point(of: touch)
        finger = (touch.identity, point)
        begin(at: point, pressure: nil, time: event.timestamp)
    }

    override func touchesMoved(with event: NSEvent) {
        guard isTrackpadSigning, let finger,
              let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(finger.identity) }) else { return }
        let point = point(of: touch)
        self.finger?.last = point
        redraw(ink.continueStroke(to: point, time: event.timestamp))
    }

    override func touchesEnded(with event: NSEvent) { liftFinger(event, .ended) }
    override func touchesCancelled(with event: NSEvent) { liftFinger(event, .cancelled) }

    private func liftFinger(_ event: NSEvent, _ phase: NSTouch.Phase) {
        guard isTrackpadSigning, let finger, event.touches(matching: phase, in: self).contains(where: { $0.identity.isEqual(finger.identity) }) else { return }
        redraw(ink.endStroke(at: finger.last, time: event.timestamp))
        self.finger = nil
        onChange?()
    }

    // MARK: iPhone and iPad

    /// Says the pad takes pictures, so AppKit offers Import from iPhone or iPad (Continuity Sketch and Camera) in its menus.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        guard sendType == nil, let returnType, let type = UTType(returnType.rawValue), type.conforms(to: .image) else {
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }
        return self
    }

    /// The pad's own commands. AppKit adds the nearby devices' to a view's context menu by itself, as long as the menu has none
    /// with `NSMenuItem.importFromDeviceIdentifier`: it takes a menu that has for one that's been seen to, and only ever fills
    /// that item in the menu bar.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Undo Stroke", #selector(undo(_:))), ("Clear", #selector(clearPad(_:)))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }
}

extension SignaturePad: @preconcurrency NSServicesMenuRequestor {
    /// The sketch or photo has arrived.
    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        let types = (pasteboard.types ?? []).filter { UTType($0.rawValue)?.conforms(to: .image) == true }
        guard let data = types.lazy.compactMap({ pasteboard.data(forType: $0) }).first else { return false }
        onImport?(data)
        return true
    }

    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
}
