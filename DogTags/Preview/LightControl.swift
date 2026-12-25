import AppKit
import DogTagsKit

/// What floats beside the zoom while the card is under a black light or tilting: which preview it is, what to know about it, the tilt,
/// and Done. Where there isn't room for one row, what there is to know goes under the rest.
final class LightControl: CanvasControl {
    var onDone: (() -> Void)?

    /// What the control shows.
    struct Contents: Equatable {
        var mode: PreviewMode
        var sentence: String
    }

    private(set) var contents: Contents?

    private let board = Board()
    private let symbol = NSImageView()
    private let name = NSTextField(labelWithString: "")
    let sentence = NSTextField(wrappingLabelWithString: "")
    let pad = TiltPad()
    let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private lazy var width = board.widthAnchor.constraint(equalToConstant: 200)
    /// Whether the sentence is under the rest.
    private(set) var isTall = false

    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let sentenceFont = NSFont.systemFont(ofSize: 11)
    /// A little softer than the name, and still easy to read on glass with a card behind it.
    private static let sentenceColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.82) : NSColor(white: 0, alpha: 0.75)
    }
    private static let symbolWidth: CGFloat = 16, doneWidth: CGFloat = 46
    /// Round the glass's rounded ends, and between things in the row.
    private static let end: CGFloat = 10, gap: CGFloat = 10
    /// With the sentence under the rest there's no need to be as wide as the canvas.
    private static let widestTall: CGFloat = 440

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        symbol.contentTintColor = .labelColor
        symbol.setAccessibilityElement(false)
        name.font = Self.nameFont
        name.textColor = .labelColor
        sentence.font = Self.sentenceFont
        sentence.textColor = Self.sentenceColor
        sentence.isSelectable = false
        doneButton.isBordered = false
        doneButton.font = .systemFont(ofSize: 12, weight: .semibold)
        doneButton.contentTintColor = .controlAccentColor
        doneButton.target = self
        doneButton.action = #selector(done(_:))
        for view in [symbol, name, sentence, pad, doneButton] as [NSView] { board.addSubview(view) }
        fill(with: board)
        board.onLayout = { [weak self] in self?.arrange() }
        // It holds against the glass drawing itself in, and gives way before the window's panes do.
        width.priority = .init(400)
        width.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(_ new: Contents) {
        guard new != contents else { return }
        contents = new
        let isTilting = new.mode == .tilted
        name.stringValue = new.mode.title
        symbol.image = NSImage(systemSymbolName: isTilting ? "rotate.3d" : "flashlight.on.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        sentence.stringValue = new.sentence
        pad.isHidden = !isTilting
        doneButton.toolTip = "Go back to the design (\(isTilting ? "⌃⌘T" : "⌃⌘B"))"
        setAccessibilityLabel(isTilting ? "Preview Tilting" : "Preview in Black Light")
        board.needsLayout = true
    }

    // MARK: Layout

    /// A little over what it asks for, which cuts into the last letter.
    private var nameWidth: CGFloat { name.intrinsicContentSize.width.rounded(.up) + 2 }

    /// The row without the sentence: what's always there.
    private var rowWidth: CGFloat {
        let pad = pad.isHidden ? 0 : TiltPad.size.width + Self.gap
        return Self.end + Self.symbolWidth + 6 + nameWidth + Self.gap + pad + Self.doneWidth + 4
    }

    /// How wide the control is with everything in one row.
    var wholeWidth: CGFloat { rowWidth + sentenceSize(within: 10_000).width + Self.gap }

    private func sentenceSize(within width: CGFloat) -> CGSize {
        let size = sentence.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: max(width, 1), height: 10_000)) ?? .zero
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    /// Takes the size it needs where there's this much room across: one row, or with the sentence under the rest.
    func fit(_ room: CGFloat) {
        let whole = wholeWidth
        isTall = whole > room
        let wide = isTall ? max(min(room, Self.widestTall), rowWidth) : whole
        let high = isTall ? Self.height + sentenceSize(within: wide - Self.end * 2).height + 6 : Self.height
        if width.constant != wide { width.constant = wide }
        if paneHeight.constant != high { paneHeight.constant = high }
        board.needsLayout = true
    }

    /// How high it is, once it's been fitted.
    var fittedHeight: CGFloat { paneHeight.constant }

    private func arrange() {
        let wide = board.bounds.width, row = Self.height
        func place(_ view: NSView, x: CGFloat, width: CGFloat, height: CGFloat) {
            view.frame = CGRect(x: x, y: ((row - height) / 2).rounded(), width: width, height: height)
        }
        var left = Self.end, right = wide - 4
        place(symbol, x: left, width: Self.symbolWidth, height: 16)
        left += Self.symbolWidth + 6
        place(name, x: left, width: nameWidth, height: name.intrinsicContentSize.height)
        left += nameWidth + Self.gap
        right -= Self.doneWidth
        place(doneButton, x: right, width: Self.doneWidth, height: row)
        if !pad.isHidden {
            right -= TiltPad.size.width
            place(pad, x: right, width: TiltPad.size.width, height: TiltPad.size.height)
            right -= Self.gap
        }
        if isTall {
            let room = max(wide - Self.end * 2, 1)
            sentence.frame = CGRect(x: Self.end, y: row - 2, width: room, height: sentenceSize(within: room).height)
        } else {
            place(sentence, x: left, width: max(right - left, 1), height: sentenceSize(within: 10_000).height)
        }
    }

    @objc private func done(_ sender: Any?) { onDone?() }

    /// Its views' own coordinates run down, as rows do.
    private final class Board: NSView {
        var onLayout: (() -> Void)?
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            onLayout?()
        }
    }
}
