import AppKit
import DogTagsKit
import Observation

/// The card in another light, in one window: in a dark room under a black light, or tilted in the hand. The canvas draws the design as
/// ever, only in this light, so everything about editing it stays as it is.
///
/// Tilting, the card follows the pointer over it, and goes back to level as the pointer leaves. A display link carries it there, and
/// runs only while it's on its way: with the pointer still, or nobody able to see the window, nothing does. With Reduce Motion on
/// there's no link at all, and the card is at once where it's wanted.
final class LightPreview: NSObject {
    private weak var canvas: CardCanvasView?
    let controller: DesignController
    /// Called when the preview changes, or what there is to say about it: the floating control and the room round the card follow.
    var onChange: (() -> Void)?
    /// Called when the card's tilt changes, and when only where it's going does.
    var onTilt: (() -> Void)?

    /// Whether a place in the window is on one of the floating controls, which a card that's zoomed in goes under.
    var isOnControls: ((NSPoint) -> Bool)?

    /// Whether Reduce Motion is on. Checks try both.
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Whether any of the window can be seen: not when it's behind others, minimized, or in a tab at the back.
    var isSeen: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }

    private var tilt = CardTilt()
    /// Whether the card's tilt is the pointer's doing, to go back to level when that leaves. A tilt from the keyboard stays.
    private var followsPointer = false
    private var link: CADisplayLink?
    /// When the last frame was for.
    private var lastFrame: CFTimeInterval?
    private var following = 0
    private var wasTilting = false
    /// What the control was last told to say, so it's left alone at every step of a drag.
    private var said = ""

    init(canvas: CardCanvasView, controller: DesignController) {
        self.canvas = canvas
        self.controller = controller
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowDidChangeOcclusion(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.addObserver(self, selector: #selector(windowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        follow()
    }

    private var state: EditorState { controller.state }

    // MARK: What's previewed

    /// The preview in another light that's on; nil while the canvas shows the design, or the card as printed.
    var mode: PreviewMode? { state.previewMode == .blackLight || state.previewMode == .tilted ? state.previewMode : nil }

    var isTilting: Bool { state.previewMode == .tilted }

    /// Whether the room is dark. Text is typed with the light on, to be read as it's typed: its editor shows it in its own colors.
    var isDark: Bool { state.previewMode == .blackLight && !state.isEditingText }

    /// The light the canvas draws the card in.
    var renderLight: RenderLight {
        if isDark { return .blackLight }
        return isTilting ? .tilted(across: state.tilt.dx, down: state.tilt.dy) : .room
    }

    /// What there is to say about the preview for the side shown.
    var sentence: String {
        guard let mode else { return "" }
        return LitLayers(controller.sideAsShown).sentence(for: mode, isTyping: state.isEditingText)
    }

    /// Shows the card in this light, or with `.design`, the design again.
    func show(_ mode: PreviewMode) {
        guard mode != state.previewMode else { return }
        state.previewMode = mode
        settingsDidChange()
        let words = mode == .blackLight ? "Preview in black light. \(sentence)" : mode == .tilted ? "Preview tilting. \(sentence)" : "Preview off"
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: Changes

    /// Called by the canvas after every change to the badge.
    func designDidUpdate(_ update: DesignUpdate) {
        guard mode != nil, !update.isSubset(of: [.selection, .guides]), sentence != said else { return }
        changed()
    }

    private func changed() {
        said = sentence
        onChange?()
    }

    /// Watches which preview is on, whoever changes it, and typing starting and ending.
    private func follow() {
        following += 1
        let turn = following
        withObservationTracking {
            _ = (state.previewMode, state.isEditingText)
        } onChange: { [weak self] in
            // It's called just before the change.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, turn == self.following else { return }
                    self.settingsDidChange()
                }
            }
        }
    }

    private func settingsDidChange() {
        follow()
        // The card starts level each time.
        if isTilting != wasTilting {
            wasTilting = isTilting
            stop()
            (tilt, followsPointer) = (CardTilt(), false)
            if state.tilt != .zero { state.tilt = .zero }
            // Tilting, the pointer only tilts.
            if isTilting { canvas?.setHoveredLayer(nil) }
        }
        canvas?.needsDisplay = true
        changed()
    }

    // MARK: Tilting

    /// Where the card is, or is on its way to: what the control says.
    var target: CGVector { tilt.target }
    /// Whether the card is on its way there.
    var isMoving: Bool { link != nil }

    /// The pointer has moved over the canvas. On a control over the card it's there for the control, and the card stays as it is.
    func pointerMoved(with event: NSEvent) {
        guard isTilting, let canvas, isOnControls?(event.locationInWindow) != true else { return }
        pointerMoved(to: canvas.cardPoint(fromView: canvas.convert(event.locationInWindow, from: nil)))
    }

    /// The pointer is here on the card, in millimeters, or with nil has left the canvas. It isn't followed during a drag, which would
    /// have the card moving under what's dragged.
    func pointerMoved(to point: CGPoint?) {
        guard isTilting else { return }
        if let point, let tilt = CardTilt.under(point, of: controller.design.size) {
            followsPointer = true
            aim(tilt)
        } else if followsPointer {
            followsPointer = false
            aim(.zero)
        }
    }

    /// Tilts the card this far and leaves it there, until the pointer moves over it: from the control, or VoiceOver.
    func tilt(to tilt: CGVector) {
        guard isTilting else { return }
        followsPointer = false
        aim(tilt)
    }

    private func aim(_ wanted: CGVector) {
        guard tilt.aim(wanted) else { return }
        if canEase { run() } else { finish() }
        onTilt?()
    }

    /// Whether the card can go there bit by bit: somebody can see it, and wants things to move.
    private var canEase: Bool { !reducesMotion() && canvas?.window.map(isSeen) == true }

    private func run() {
        guard link == nil, !tilt.isStill, let canvas else { return }
        // The link keeps its target, which mustn't be what keeps the window.
        let link = canvas.displayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
        link.add(to: .main, forMode: .common)
        (self.link, lastFrame) = (link, nil)
    }

    /// The card stays as it is, and nothing runs.
    func stop() {
        link?.invalidate()
        (link, lastFrame) = (nil, nil)
    }

    private func finish() {
        stop()
        tilt.finish()
        show()
    }

    /// A frame of the display, the only time the card moves by itself.
    fileprivate func frame(_ link: CADisplayLink) {
        guard link === self.link else { return link.invalidate() }
        let seconds = lastFrame.map { link.targetTimestamp - $0 } ?? link.duration
        lastFrame = link.targetTimestamp
        step(seconds)
    }

    /// Carries the card on by so many seconds. Checks do without the display.
    func step(_ seconds: Double) {
        guard canEase else { return finish() }
        tilt.step(seconds)
        if tilt.isStill { stop() }
        show()
    }

    private func show() {
        guard state.tilt != tilt.shown else { return }
        state.tilt = tilt.shown
        canvas?.redrawCard()
        onTilt?()
    }

    // MARK: The window

    /// Nobody can see the window any more: the card is where it was going, and nothing runs.
    @objc private func windowDidChangeOcclusion(_ notification: Notification) {
        guard let window = canvas?.window, notification.object as? NSWindow === window, link != nil, !canEase else { return }
        finish()
    }

    /// The pointer is only followed in the window with the keys: it could be anywhere by the time that's this one again.
    @objc private func windowDidResignKey(_ notification: Notification) {
        guard let window = canvas?.window, notification.object as? NSWindow === window else { return }
        pointerMoved(to: nil)
    }

    /// Passes the display's frames on without keeping the preview.
    private final class Ticker: NSObject {
        private weak var preview: LightPreview?

        init(_ preview: LightPreview) { self.preview = preview }

        @objc func tick(_ link: CADisplayLink) {
            if let preview { preview.frame(link) } else { link.invalidate() }
        }
    }
}

/// The colors of a dark room, under a black light.
enum DarkRoom {
    /// All round the card.
    static let wall = NSColor(srgbRed: 0.035, green: 0.03, blue: 0.055, alpha: 1)
    /// A blank card, under whatever's drawn on it.
    static let stock = NSColor(srgbRed: 0.1, green: 0.085, blue: 0.16, alpha: 1)
    /// How strongly the safe area, bleed, zones and guides show, so they don't outshine what glows.
    static let overlayStrength = 0.45
}

extension LightPreview {
    /// Where the card's shadow falls: straight under it, or tilted, out from under the edge that's raised. With Reduce Motion on it stays put.
    ///
    /// It's all the depth there is. Turning the card itself in perspective would draw it through a transform, which softens small text and
    /// fine lines, and would leave the handles, guides and rulers beside what they're for.
    /// Shadows are placed in the window's own directions, with y running up, whichever way the view's runs.
    var shadowOffset: CGSize {
        let still = CGSize(width: 0, height: -2)
        guard isTilting, !reducesMotion() else { return still }
        return CGSize(width: -state.tilt.dx * 7, height: still.height + state.tilt.dy * 7)
    }
}
