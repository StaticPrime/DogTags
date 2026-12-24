import AppKit
import DogTagsKit

/// Typing a text layer's text right on the card: a text view over the layer, in its font at its fitted size, color,
/// alignment, letter and line spacing and case, turned with it, and following the zoom and scrolling. Its lines sit
/// where the card draws them (`CardRenderer.textLayout`), so the text doesn't move as typing starts and ends; flipped
/// text is shown unflipped while it's typed, so it can be read. The canvas starts and ends it (see
/// `CardCanvasView+TextEditing`); while it shows, the renderer leaves the layer out. Once the text has changed, it's
/// registered with the document as an editor: the badge shows as edited, and the document has typing finish before it
/// saves, closes (quitting too), duplicates or prints.
final class InlineTextEditor: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate, NSEditor {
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
    /// Where each line goes, as the card draws it, in view points down from the top of the text view (which leaves
    /// room above the first).
    private var lineSpots: [LineSpot] = []

    private struct LineSpot: Equatable {
        /// From the top of the line's tallest letters to the top of the next line's (or the bottom of this one's
        /// descenders, for the last).
        var top: CGFloat
        var height: CGFloat
        /// From `top` down to the baseline.
        var baseline: CGFloat
    }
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
        textView.textContainer?.widthTracksTextView = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.string = text.string
        textView.layoutManager?.delegate = self
        box.textView = textView
        box.addSubview(textView)
    }

    /// The text as typed so far, fields by their names in braces.
    var string: String { textView.string }

    /// The badge's fields, for the text's own menu.
    fileprivate var fieldChoices: [InsertFieldChoice] { InsertFieldChoice.choices(for: canvas?.controller.data.fields ?? []) }

    /// Types words at the insertion point, in place of what's selected.
    func insert(_ words: String) {
        textView.insertText(words, replacementRange: textView.selectedRange())
    }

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
        content = text
        placement = layer.placement
        refresh()
    }

    /// Restyles the text (its size on screen changes with the zoom, and as it shrinks to fit while it's typed), and puts
    /// the editor over the layer.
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

    /// Kept for the protocol: the document isn't offered it (see `responds(to:)`).
    func commitEditing(withDelegate delegate: Any?, didCommit didCommitSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        finish()
        // Answers `editor:didCommit:contextInfo:`.
        guard let object = delegate as? NSObject, let didCommitSelector, let method = object.method(for: didCommitSelector) else { return }
        typealias DidCommit = @convention(c) (NSObject, Selector, AnyObject, Bool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(method, to: DidCommit.self)(object, didCommitSelector, self, true, contextInfo)
    }

    /// Hides `commitEditing(withDelegate:didCommit:contextInfo:)` from the document, which then has typing finish with
    /// `commitEditing()`, as it does for editors without the method. Typing finishes at once either way, but the
    /// document never releases the context it passes to the method, and the context holds the document: a badge saved
    /// or closed while typing stayed in memory, with its undo steps, after its window closed.
    nonisolated override func responds(to selector: Selector!) -> Bool {
        selector != #selector(NSEditor.commitEditing(withDelegate:didCommit:contextInfo:)) && super.responds(to: selector)
    }

    /// Reverting to the saved badge drops what's typed.
    func discardEditing() {
        end(commit: false)
    }

    // MARK: Style

    /// The text's attributes on screen: the layer's font at its fitted size, scaled to the canvas, and its color,
    /// alignment, letter spacing, underline and outline. (Line spacing and the case come in as the lines are laid out
    /// and their glyphs made.)
    private func restyle() {
        guard let canvas, !textView.hasMarkedText(), let storage = textView.textStorage else { return }
        var text = content
        text.string = textView.string
        let fitted = CardRenderer.fittedFontSize(for: text, width: placement.width, height: placement.height)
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
        let color = NSColor(srgbRed: text.color.red, green: text.color.green, blue: text.color.blue, alpha: text.color.alpha)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        // Letters shown in another case are shown one glyph each, as the card draws them.
        if text.textCase != .asTyped { attributes[.ligature] = 0 }
        if text.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let outline = text.outline, outline.width > 0, fitted > 0 {
            attributes[.strokeColor] = NSColor(srgbRed: outline.color.red, green: outline.color.green, blue: outline.color.blue,
                                               alpha: outline.color.alpha)
            // A percentage of the type size; negative fills the letters as well as outlining them.
            attributes[.strokeWidth] = -outline.width / fitted * 100
        }
        // Letter spacing after every character but the last, as the card has it. (A kern of zero would turn the font's
        // own kerning off, so none is set when there's no spacing.)
        let spacing = text.letterSpacing.isFinite ? text.letterSpacing * viewPointsPerPoint : 0
        let length = storage.length
        storage.beginEditing()
        storage.setAttributes(attributes, range: NSRange(location: 0, length: length))
        if spacing != 0, length > 0 {
            let last = (storage.string as NSString).rangeOfComposedCharacterSequence(at: length - 1).location
            if last > 0 { storage.addAttribute(.kern, value: spacing, range: NSRange(location: 0, length: last)) }
        }
        storage.endEditing()
        if spacing != 0 { attributes[.kern] = spacing }
        textView.typingAttributes = attributes
        textView.defaultParagraphStyle = paragraph
        // The insertion point in the text's own color, unless that's too faint to see.
        textView.insertionPointColor = color.alphaComponent > 0.3 ? color.withAlphaComponent(1) : .textColor
    }

    // MARK: Layout

    /// Puts the editor over the layer: its frame on the canvas, turned with it, and the lines where the card draws
    /// them, as the layer's vertical alignment and line spacing say. Text that overflows runs past the bottom.
    func layout() {
        guard let canvas, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let frame = canvas.viewRect(fromCard: placement.frame)
        box.frameCenterRotation = 0
        box.frame = frame
        box.frameCenterRotation = CGFloat(placement.rotation)
        let width = max(frame.width, 1)
        var text = content
        text.string = textView.string
        let drawn = CardRenderer.textLayout(of: text, width: placement.width, height: placement.height)
        let scale = canvas.scale
        // Room around the lines for letters that reach past them (italics, accents, an outline), which the card draws
        // too: the text view draws only inside its text container. It's line fragment padding at the sides, and space
        // above the first line.
        let outline = content.outline.map { $0.width.isFinite ? max($0.width, 0) * 2 : 0 } ?? 0
        let wanted = ((drawn.fontSize * 0.5 + outline) * scale / Units.pointsPerMillimeter).rounded(.up)
        let room = wanted.isFinite ? min(max(wanted, 0), 10_000) : 0
        let tops = drawn.lines.map { ($0.origin.y - $0.ascent) * scale }
        let first = tops.first ?? 0
        let spots = drawn.lines.indices.map { index in
            let line = drawn.lines[index]
            let bottom = index + 1 < tops.count ? tops[index + 1] : tops[index] + (line.ascent + line.descent) * scale
            return LineSpot(top: room + tops[index] - first, height: max(bottom - tops[index], 0.5), baseline: line.ascent * scale)
        }
        if spots != lineSpots || container.lineFragmentPadding != room {
            lineSpots = spots
            container.lineFragmentPadding = room
            layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: textView.textStorage?.length ?? 0), actualCharacterRange: nil)
        }
        // The lines are as wide as the layer, whatever size the text view rounds itself to.
        let viewWidth = width + 2 * room
        if container.size.width != viewWidth { container.size = NSSize(width: viewWidth, height: 10_000_000) }
        layoutManager.ensureLayout(for: container)
        let height = max(spots.last.map { $0.top + $0.height } ?? 1, 1) + room
        let placed = NSRect(x: -room, y: max(first, 0) - room, width: viewWidth, height: height.rounded(.up))
        textView.placedOrigin = placed.origin
        textView.frame = placed
    }

    // MARK: Layout manager delegate

    /// Each line at its spot, as the card has it: TextKit's own line heights and spacing aren't the card's.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        guard let firstSpot = lineSpots.first, let last = lineSpots.last else { return false }
        // Lines follow on from each other, so a line's proposed top is where the one before it ended (the first line's is
        // the top of the text container): that says which it is. One past the card's lines (they rarely break
        // differently) follows on the same way.
        let proposed = lineFragmentRect.pointee.minY
        let spot = proposed < 0.01 ? firstSpot
            : lineSpots.first { abs($0.top - proposed) < 0.01 } ?? LineSpot(top: proposed, height: last.height, baseline: last.baseline)
        lineFragmentRect.pointee.origin.y = spot.top
        lineFragmentRect.pointee.size.height = spot.height
        lineFragmentUsedRect.pointee.origin.y = spot.top
        lineFragmentUsedRect.pointee.size.height = spot.height
        baselineOffset.pointee = spot.baseline
        return true
    }

    /// Letters in the case the layer shows them in, typed as they were: each glyph swapped for its letter's other case
    /// where that's a single letter the font has.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>, font: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard content.textCase != .asTyped, let string = layoutManager.textStorage?.string as NSString? else { return 0 }
        var swapped = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
        var changed = false
        for index in swapped.indices {
            let character = characterIndexes[index]
            guard character < string.length, string.rangeOfComposedCharacterSequence(at: character).length == 1 else { continue }
            let letter = string.substring(with: NSRange(location: character, length: 1))
            let shown = (content.textCase == .uppercase ? letter.uppercased() : letter.lowercased()) as NSString
            guard shown.length == 1, shown as String != letter else { continue }
            var unit = shown.character(at: 0)
            var glyph = CGGlyph(0)
            guard CTFontGetGlyphsForCharacters(font as CTFont, &unit, &glyph, 1) else { continue }
            swapped[index] = glyph
            changed = true
        }
        guard changed else { return 0 }
        layoutManager.setGlyphs(swapped, properties: properties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return glyphRange.length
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

    /// Where the editor put the text view. Once it's drawn in a layer, the text view moves itself to whole pixels on
    /// screen; the text is moved back by the difference, so the lines stay where the card has them.
    var placedOrigin: NSPoint? {
        didSet { followPlacement() }
    }
    private var shift = NSPoint.zero

    override var frame: NSRect {
        didSet { followPlacement() }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        followPlacement()
    }

    private func followPlacement() {
        let placed = placedOrigin ?? frame.origin
        var moved = NSPoint(x: placed.x - frame.minX, y: placed.y - frame.minY)
        // Only the rounding to pixels.
        if !(abs(moved.x) < 2 && abs(moved.y) < 2) { moved = .zero }
        guard moved != shift else { return }
        shift = moved
        invalidateTextContainerOrigin()
        needsDisplay = true
    }

    override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        return NSPoint(x: origin.x + shift.x, y: origin.y + shift.y)
    }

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

    /// The usual menu for text, with the badge's fields at the top.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let editor else { return super.menu(for: event) }
        let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
        let fields = NSMenuItem(title: "Insert Field", action: nil, keyEquivalent: "")
        fields.submenu = InsertFieldMenu.menu(for: editor.fieldChoices, target: self, action: #selector(insertField(_:)))
        menu.insertItem(fields, at: 0)
        if menu.items.count > 1 { menu.insertItem(.separator(), at: 1) }
        return menu
    }

    @objc func insertField(_ sender: NSMenuItem) {
        if let words = sender.representedObject as? String { editor?.insert(words) }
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
