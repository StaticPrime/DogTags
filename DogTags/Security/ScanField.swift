import AppKit
import SwiftUI

/// The field a handheld scanner types in: one line that takes every key just as it's pressed, and Return, or the Tab some scanners send, to
/// check it.
struct ScanField: NSViewRepresentable {
    let view: ScanFieldView

    func makeNSView(context: Context) -> ScanFieldView { view }
    func updateNSView(_ view: ScanFieldView, context: Context) {}
}

final class ScanFieldView: NSView {
    let text = ScanTextView()
    private let scroll = NSScrollView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 26))
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.documentView = text
        addSubview(scroll)
        wantsLayer = true
        layer?.cornerRadius = 6
        text.onFocus = { [weak self] in self?.needsDisplay = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 26) }

    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx: 6, dy: 4)
        text.minSize = scroll.contentSize
        text.frame.size.height = scroll.contentSize.height
    }

    override func draw(_ dirtyRect: NSRect) {
        let isFocused = window?.firstResponder === text && window?.isKeyWindow == true
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        NSColor.textBackgroundColor.setFill()
        edge.fill()
        (isFocused ? NSColor.keyboardFocusIndicatorColor : NSColor.separatorColor).setStroke()
        edge.lineWidth = isFocused ? 2 : 1
        edge.stroke()
        if text.string.isEmpty {
            let words = NSAttributedString(string: "Scan a badge, or type its code", attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.placeholderTextColor])
            words.draw(at: NSPoint(x: 7, y: (bounds.height - words.size().height) / 2))
        }
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(text) }
}

final class ScanTextView: NSTextView {
    /// More than any signed code is long.
    static let longest = 8000

    var submit: (String) -> Void = { _ in }
    /// Pastes something that isn't text; false when there's nothing of the sort on the pasteboard.
    var pastePicture: (NSPasteboard) -> Bool = { _ in false }
    var canPastePicture: (NSPasteboard) -> Bool = { _ in false }
    var onFocus: () -> Void = {}
    /// What Paste pastes from. A check has its own, and leaves the person's alone.
    var pasteboard = NSPasteboard.general

    /// A text view made with a container of its own doesn't hold on to its text.
    private let storage = NSTextStorage()

    init() {
        let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 1
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 18), textContainer: container)
        font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textColor = .textColor
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        allowsUndo = false
        usesFindBar = false
        isVerticallyResizable = false
        isHorizontallyResizable = true
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = .zero
        // What's scanned stays as it is: two spaces don't become a period, nor two dashes one.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        inlinePredictionType = .no
        smartInsertDeleteEnabled = false
        setAccessibilityLabel("Scanned code")
        setAccessibilityHelp("Scan a badge with a handheld scanner, or type its code, then press Return.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Keys

    /// Takes keys as they come, past input methods and the accents that holding a key down offers: a scanner is far quicker than fingers.
    override func keyDown(with event: NSEvent) {
        if let characters = Self.typed(event) { return add(characters) }
        switch event.keyCode {
        case 36, 76: check()
        case 48 where !string.isEmpty && !event.modifierFlags.contains(.shift): check()
        default: super.keyDown(with: event)
        }
    }

    /// The characters a key types; nil for one that does something else.
    static func typed(_ event: NSEvent) -> String? {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control]), let characters = event.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) else { return nil }
        return characters
    }

    private func add(_ characters: String) {
        let range = selectedRange()
        guard string.utf16.count - range.length + characters.utf16.count <= Self.longest else { return NSSound.beep() }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: characters, attributes: typingAttributes))
        setSelectedRange(NSRange(location: range.location + characters.utf16.count, length: 0))
        didChangeText()
        scrollRangeToVisible(selectedRange())
    }

    func check() {
        let text = string
        string = ""
        didChangeText()
        submit(text)
    }

    override func didChangeText() {
        super.didChangeText()
        onFocus()
    }

    // MARK: Pasting

    override func paste(_ sender: Any?) {
        if pastePicture(pasteboard) { return }
        guard let text = pasteboard.string(forType: .string) else { return }
        // On one line, as it would have been typed.
        let line = text.prefix(Self.longest).trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).joined(separator: " ")
        if !line.isEmpty { add(line) }
    }

    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), canPastePicture(pasteboard) { return true }
        return super.validateUserInterfaceItem(item)
    }

    /// Drops go to the window, which takes more than text.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
    override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    // MARK: The keyboard

    override func becomeFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { self.onFocus() } }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { self.onFocus() } }
        return super.resignFirstResponder()
    }
}
