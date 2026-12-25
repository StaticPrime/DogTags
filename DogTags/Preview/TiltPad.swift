import AppKit

/// A small card with a dot on it where the card on the canvas is being pushed away. Dragging the dot tilts the card, as the arrow keys
/// do (further with Shift), and Space or a double-click levels it. To VoiceOver it's two sliders.
final class TiltPad: NSControl {
    /// Tilts the card this far.
    var onTilt: ((CGVector) -> Void)?
    /// How far the card is tilted, and how far it's going to be once it's there.
    private(set) var shown = CGVector.zero, wanted = CGVector.zero

    static let size = CGSize(width: 38, height: 24)
    /// An arrow key's step, and with Shift.
    static let step = 0.1, longStep = 0.5
    private static let dot: CGFloat = 7

    private lazy var axes = [TiltAxis(.across, of: self), TiltAxis(.down, of: self)]

    override init(frame frameRect: NSRect) {
        super.init(frame: CGRect(origin: frameRect.origin, size: Self.size))
        toolTip = "Tilt the card: move the pointer over it, drag here, or press the arrow keys. Space levels it."
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Tilt")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(shown: CGVector, wanted: CGVector) {
        if shown != self.shown {
            self.shown = shown
            needsDisplay = true
        }
        guard wanted != self.wanted else { return }
        let old = self.wanted
        self.wanted = wanted
        if old.dx != wanted.dx { NSAccessibility.post(element: axes[0], notification: .valueChanged) }
        if old.dy != wanted.dy { NSAccessibility.post(element: axes[1], notification: .valueChanged) }
    }

    // MARK: Drawing

    /// Where the dot's middle can be.
    private var reach: CGRect { bounds.insetBy(dx: 2 + Self.dot / 2, dy: 2 + Self.dot / 2) }

    private var outline: NSBezierPath { NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4) }

    override func draw(_ dirtyRect: NSRect) {
        let outline = outline, reach = reach
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        outline.fill()
        NSColor.labelColor.withAlphaComponent(0.45).setStroke()
        outline.stroke()
        // Level is in the middle.
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        NSBezierPath(ovalIn: CGRect(x: reach.midX - 1, y: reach.midY - 1, width: 2, height: 2)).fill()
        let middle = CGPoint(x: reach.midX + shown.dx * reach.width / 2, y: reach.midY + shown.dy * reach.height / 2)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: CGRect(x: middle.x - Self.dot / 2, y: middle.y - Self.dot / 2, width: Self.dot, height: Self.dot)).fill()
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { outline.fill() }

    // MARK: Tilting

    /// Tilts the card further, stopping at the end.
    func move(across: Double = 0, down: Double = 0) {
        // Whole steps stay whole: ten of them back from the end are level again.
        func moved(_ value: CGFloat, _ step: Double) -> CGFloat { step == 0 ? value : CardTilt.clamped(CGVector(dx: ((value + step) * 1000).rounded() / 1000, dy: 0)).dx }
        onTilt?(CGVector(dx: moved(wanted.dx, across), dy: moved(wanted.dy, down)))
    }

    /// The keys come with a click, for the arrow keys to go on from where the dot was put.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { performClick(nil) } else { tilt(with: event) }
    }

    override func mouseDragged(with event: NSEvent) { tilt(with: event) }

    private func tilt(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), reach = reach
        onTilt?(CardTilt.clamped(CGVector(dx: (point.x - reach.midX) / (reach.width / 2), dy: (point.y - reach.midY) / (reach.height / 2))))
    }

    /// Levels the card.
    override func performClick(_ sender: Any?) { onTilt?(.zero) }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), let key = event.charactersIgnoringModifiers?.unicodeScalars.first.map({ Int($0.value) }) else {
            return super.keyDown(with: event)
        }
        let step = event.modifierFlags.contains(.shift) ? Self.longStep : Self.step
        switch key {
        case NSLeftArrowFunctionKey: move(across: -step)
        case NSRightArrowFunctionKey: move(across: step)
        case NSUpArrowFunctionKey: move(down: -step)
        case NSDownArrowFunctionKey: move(down: step)
        case 32: performClick(nil)
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? { axes }
}

/// One way the card tilts, as a slider for VoiceOver. AppKit asks only on the main thread, where the pad lives.
nonisolated final class TiltAxis: NSAccessibilityElement {
    enum Direction { case across, down }

    private let direction: Direction
    private weak var pad: TiltPad?

    init(_ direction: Direction, of pad: TiltPad) {
        self.direction = direction
        self.pad = pad
        super.init()
    }

    private func read<T>(_ body: @MainActor (TiltPad) -> T) -> T? {
        let pad = pad
        nonisolated(unsafe) var result: T?
        MainActor.assumeIsolated { result = pad.map(body) }
        return result
    }

    private var value: Double { read { [direction] in Double(direction == .across ? $0.wanted.dx : $0.wanted.dy) } ?? 0 }

    private func move(_ step: Double) -> Bool {
        read { [direction] pad in
            if direction == .across { pad.move(across: step) } else { pad.move(down: step) }
            return true
        } ?? false
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { direction == .across ? "Tilt Side to Side" : "Tilt Up and Down" }
    override func accessibilityOrientation() -> NSAccessibilityOrientation { direction == .across ? .horizontal : .vertical }
    override func accessibilityMinValue() -> Any? { NSNumber(value: -100) }
    override func accessibilityMaxValue() -> Any? { NSNumber(value: 100) }
    override func accessibilityValue() -> Any? { NSNumber(value: (value * 100).rounded()) }

    override func accessibilityValueDescription() -> String? {
        let percent = Int((value * 100).rounded())
        guard percent != 0 else { return "level" }
        return "\(abs(percent)) percent " + (direction == .across ? (percent < 0 ? "left" : "right") : (percent < 0 ? "up" : "down"))
    }

    override func accessibilityParent() -> Any? { pad }

    override func accessibilityFrame() -> NSRect {
        read { pad in pad.window.map { $0.convertToScreen(pad.convert(pad.bounds, to: nil)) } ?? .zero } ?? .zero
    }

    override func accessibilityPerformIncrement() -> Bool { move(0.1) }
    override func accessibilityPerformDecrement() -> Bool { move(-0.1) }
}
