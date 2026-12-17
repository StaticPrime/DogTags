import AppKit
import DogTagsKit

/// Typing a text layer's text right on the card: a text view over the layer, in its font at its fitted size, color,
/// alignment, letter and line spacing, turned with it, and following the zoom and scrolling. The canvas starts and
/// ends it (see `CardCanvasView+TextEditing`); while it shows, the renderer leaves the layer out. Once the text has
/// changed, it's registered with the document as an editor: the badge shows as edited, and the document has typing
/// finish before it saves, closes (quitting too), duplicates or prints.
final class InlineTextEditor: NSObject, NSTextViewDelegate, NSEditor {
    let layerID: LayerID
    /// The side the layer is on, which stays put if another side is shown before typing ends.
    let side: SideKind
    /// The text when typing started.
    let originalString: String
    let textView = InlineTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    private let box = InlineTextBox()
    private weak var canvas: CardCanvasView?
    /// The layer's text and place, as last seen.
    private var content: TextContent
    private var placement: Placement
    /// The type size the text is drawn at, in points, after shrinking to fit; and the view scale it was set for.
    private var styledFor: (fontSize: Double, scale: CGFloat)?
    private var clickMonitor: Any?
    /// The document the editor is registered with, while the text differs from what it was.
    private weak var registeredWith: NSDocument?

    init?(layer: Layer, side: SideKind, canvas: CardCanvasView) {
        guard let text = layer.text else { return nil }
        layerID = layer.id
        self.side = side
        self.canvas = canvas
        content = text
        placement = layer.placement
        originalString = text.string
        super.init()
        textView.editor = self
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.usesFontPanel = false
        // Leaves the canvas rulers alone: a text view would otherwise swap in its own tab and margin ruler.
        textView.usesRuler = false
        textView.isRulerVisible = false
        textView.usesFindBar = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.string = text.string
        box.textView = textView
        box.addSubview(textView)
    }

    /// The text as typed so far.
    var string: String { textView.string }

    // MARK: Showing

    /// Puts the editor over its layer, with the layer's text selected, ready to type.
    func begin() {
        guard let canvas else { return }
        canvas.addSubview(box)
        refresh()
        canvas.window?.makeFirstResponder(textView)
        textView.selectAll(nil)
        // A click anywhere else in the window finishes typing before the click does what it does.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.clicked(event)
            return event
        }
    }

    /// Takes the editor off the canvas.
    func remove() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let document = registeredWith {
            registeredWith = nil
            document.objectDidEndEditing(self)
            Self.showEditedState(of: document)
        }
        textView.delegate = nil
        textView.editor = nil
        box.removeFromSuperview()
    }

    /// Takes in the layer as it is now (it may have moved, turned or changed style), keeping what's typed.
    func update(from layer: Layer) {
        guard let text = layer.text else { return }
        if text != content || layer.placement != placement { styledFor = nil }
        content = text
        placement = layer.placement
        refresh()
    }

    /// Restyles the text if its size on screen has changed (a zoom, or shrinking to fit as it's typed), and puts the
    /// editor over the layer.
    func refresh() {
        restyle()
        layout()
    }

    /// Finishes typing, keeping the text.
    func finish() {
        end(commit: true)
    }

    private func end(commit: Bool) {
        if let canvas, canvas.chrome.textEditor === self {
            canvas.endTextEditing(commit: commit)
        } else {
            remove()
        }
    }

    /// A click in the window, before it goes where it's going: anywhere but the editor, the zoom control and the
    /// scroll bars, it finishes typing, as an undo step of its own (the click may go on to change the badge).
    func clicked(_ event: NSEvent) {
        guard let canvas, let window = canvas.window, event.window === window, window.attachedSheet == nil, box.superview != nil else {
            return
        }
        let point = box.convert(event.locationInWindow, from: nil)
        guard !box.bounds.contains(point) else { return }
        // The zoom control and the scroll bars only change the view.
        if let hit = event.window?.contentView?.superview?.hitTest(event.locationInWindow) ?? event.window?.contentView?.hitTest(event.locationInWindow),
           hit is NSScroller || hit.isInside(ZoomControl.self) {
            return
        }
        canvas.endTextEditing(commit: true, closingStep: true)
    }

    // MARK: Editor

    func commitEditing() -> Bool {
        finish()
        return true
    }

    func commitEditingWithoutPresentingError() throws {
        finish()
    }

    func commitEditing(withDelegate delegate: Any?, didCommit didCommitSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        finish()
        // Answers `editor:didCommit:contextInfo:`.
        guard let object = delegate as? NSObject, let didCommitSelector, let method = object.method(for: didCommitSelector) else { return }
        typealias DidCommit = @convention(c) (NSObject, Selector, AnyObject, Bool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(method, to: DidCommit.self)(object, didCommitSelector, self, true, contextInfo)
    }

    /// Reverting to the saved badge drops what's typed.
    func discardEditing() {
        end(commit: false)
    }

    // MARK: Style

    /// The text's attributes on screen: the layer's font at its fitted size, scaled to the canvas, and its color,
    /// alignment, letter and line spacing, underline and outline.
    private func restyle() {
        guard let canvas, !textView.hasMarkedText() else { return }
        var text = content
        text.string = textView.string
        let fitted = CardRenderer.fittedFontSize(for: text, width: placement.width, height: placement.height)
        guard styledFor?.fontSize != fitted || styledFor?.scale != canvas.scale else { return }
        styledFor = (fitted, canvas.scale)
        // Type sizes are points on the card: a point is 1/72 inch, and the canvas shows `scale` view points a millimeter.
        let viewPointsPerPoint = canvas.scale / Units.pointsPerMillimeter
        let size = max(CGFloat(fitted) * viewPointsPerPoint, 1)
        let font = NSFont(name: text.font.name, size: size)
            ?? NSFontManager.shared.font(withFamily: text.font.family, traits: [], weight: 5, size: size)
            ?? NSFont.systemFont(ofSize: size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch text.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        if text.lineSpacing > 0 { paragraph.lineHeightMultiple = text.lineSpacing }
        let color = NSColor(srgbRed: text.color.red, green: text.color.green, blue: text.color.blue, alpha: text.color.alpha)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .kern: text.letterSpacing * viewPointsPerPoint,
        ]
        if text.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let outline = text.outline, outline.width > 0, fitted > 0 {
            attributes[.strokeColor] = NSColor(srgbRed: outline.color.red, green: outline.color.green, blue: outline.color.blue,
                                               alpha: outline.color.alpha)
            // A percentage of the type size; negative fills the letters as well as outlining them.
            attributes[.strokeWidth] = -outline.width / fitted * 100
        }
        if let storage = textView.textStorage {
            storage.beginEditing()
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
        textView.typingAttributes = attributes
        textView.defaultParagraphStyle = paragraph
        // The insertion point in the text's own color, unless that's too faint to see.
        textView.insertionPointColor = color.alphaComponent > 0.3 ? color.withAlphaComponent(1) : .textColor
    }

    // MARK: Layout

    /// Puts the editor over the layer: its frame on the canvas, turned with it, and the text placed in it as the
    /// layer's vertical alignment says. Text that overflows runs past the bottom.
    func layout() {
        guard let canvas, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let frame = canvas.viewRect(fromCard: placement.frame)
        box.frameCenterRotation = 0
        box.frame = frame
        box.frameCenterRotation = CGFloat(placement.rotation)
        let width = max(frame.width, 1)
        textView.minSize = NSSize(width: width, height: 1)
        textView.maxSize = NSSize(width: width, height: 1_000_000)
        textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        layoutManager.ensureLayout(for: container)
        var used = layoutManager.usedRect(for: container).height
        if textView.string.isEmpty || textView.string.hasSuffix("\n") {
            used = max(used, layoutManager.extraLineFragmentRect.maxY)
        }
        used = max(used.rounded(.up), 1)
        let spare = frame.height - used
        let offset: CGFloat = switch content.verticalAlignment {
        case .top: 0
        case .middle: spare / 2
        case .bottom: spare
        }
        textView.frame = NSRect(x: 0, y: max(offset, 0), width: width, height: used)
    }

    // MARK: Text view delegate

    func textDidChange(_ notification: Notification) {
        // Shrinking to fit may change the size as the text grows or shrinks.
        refresh()
        // Registered while there's something to keep, so the badge shows as edited only then.
        let changed = textView.string != originalString
        if changed, registeredWith == nil, let document = canvas?.controller.document {
            registeredWith = document
            document.objectDidBeginEditing(self)
            Self.showEditedState(of: document)
        } else if !changed, let document = registeredWith {
            registeredWith = nil
            document.objectDidEndEditing(self)
            Self.showEditedState(of: document)
        }
    }

    /// Shows in the document's windows whether it's edited, which an editor starting or stopping doesn't by itself.
    private static func showEditedState(of document: NSDocument) {
        for controller in document.windowControllers { controller.setDocumentEdited(document.isDocumentEdited) }
    }

    func textDidEndEditing(_ notification: Notification) {
        // The text view stopped taking keys, by some way other than a click (which the monitor handles): finish
        // once it has let go.
        DispatchQueue.main.async { [weak self] in
            guard let self, let canvas = self.canvas, canvas.chrome.textEditor === self,
                  canvas.window?.firstResponder !== self.textView else { return }
            canvas.endTextEditing(commit: true)
        }
    }
}

/// The text view of an inline editor. It keeps its own undo while typing (the finished text is one undo step in the
/// badge), finishes on Escape or ⌘Return, and takes only text dropped on it.
final class InlineTextView: NSTextView {
    weak var editor: InlineTextEditor?
    private let typingUndoManager = UndoManager()

    override var undoManager: UndoManager? { typingUndoManager }

    @objc func undo(_ sender: Any?) { typingUndoManager.undo() }
    @objc func redo(_ sender: Any?) { typingUndoManager.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) {
            (item as? NSMenuItem)?.title = typingUndoManager.undoMenuItemTitle
            return typingUndoManager.canUndo
        }
        if item.action == #selector(redo(_:)) {
            (item as? NSMenuItem)?.title = typingUndoManager.redoMenuItemTitle
            return typingUndoManager.canRedo
        }
        return super.validateUserInterfaceItem(item)
    }

    // The Edit menu's Undo and Redo name the typing they'd take back, not the badge's last change.
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) || item.action == #selector(redo(_:)) { return validateUserInterfaceItem(item) }
        return super.validateMenuItem(item)
    }

    /// Escape keeps the text.
    override func cancelOperation(_ sender: Any?) {
        finish()
    }

    override func keyDown(with event: NSEvent) {
        let returnKeys: Set<UInt16> = [36, 76]
        if returnKeys.contains(event.keyCode), event.modifierFlags.contains(.command) {
            finish()
            return
        }
        super.keyDown(with: event)
    }

    private func finish() {
        editor?.finish()
    }

    // Pictures dragged over the editor are for the canvas under it.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
}

/// The box an inline editor's text view sits in: the layer's frame, turned with it. A click anywhere in it goes to the
/// text.
final class InlineTextBox: NSView {
    weak var textView: NSTextView?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? textView : hit
    }
}

private extension NSView {
    /// Whether this view is, or is inside, a view of the given kind.
    func isInside(_ kind: NSView.Type) -> Bool {
        var view: NSView? = self
        while let current = view {
            if type(of: current) == kind { return true }
            view = current.superview
        }
        return false
    }
}
