import AppKit

/// Which record the card shows, floating over the canvas beside the zoom: back, the person's name and place in the list (click
/// it to switch between the record and the design), and on.
final class RecordNavigator: CanvasControl {
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onToggle: (() -> Void)?

    /// How much narrower than it would be it can get, in points, and still show most names whole.
    static let give: CGFloat = 40

    private let previous = CanvasControl.symbolButton("chevron.left", label: "Previous Record", help: "Show the previous record (⌥⌘←)")
    private let next = CanvasControl.symbolButton("chevron.right", label: "Next Record", help: "Show the next record (⌥⌘→)")
    private let name = NSButton(title: "Design", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        name.isBordered = false
        name.lineBreakMode = .byTruncatingTail
        name.contentTintColor = .labelColor
        name.target = self
        name.action = #selector(toggle(_:))
        name.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        name.setContentHuggingPriority(.init(1), for: .horizontal)
        previous.target = self
        previous.action = #selector(previous(_:))
        next.target = self
        next.action = #selector(next(_:))
        hold([previous, name, next])
        // The same width whoever is shown, so the arrows stay under the pointer. It holds against the glass drawing
        // itself in, and gives way before the window or its panes do.
        let width = name.widthAnchor.constraint(equalToConstant: 170)
        width.priority = .init(255)
        NSLayoutConstraint.activate([
            previous.widthAnchor.constraint(equalToConstant: 26),
            next.widthAnchor.constraint(equalToConstant: 26),
            previous.heightAnchor.constraint(equalToConstant: Self.height),
            next.heightAnchor.constraint(equalToConstant: Self.height),
            name.widthAnchor.constraint(greaterThanOrEqualToConstant: 70),
            width,
        ])
    }

    /// Shows a record's title and its place among `count` records, or with no title, that the design itself is shown.
    func update(title: String?, index: Int?, count: Int) {
        let place = index.map { "\($0 + 1) of \(count)" } ?? (count == 1 ? "1 record" : "\(count) records")
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        // The place comes first, so a long name is what's cut short.
        let text = NSMutableAttributedString(string: "\(place)  ", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        text.append(NSAttributedString(string: title ?? "Design", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor,
        ]))
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        name.attributedTitle = text
        name.toolTip = title == nil ? "Show a record on the card (⌥⌘D)" : "Show the design (⌥⌘D)"
        name.setAccessibilityLabel(title == nil ? "Design, \(place)" : "\(title ?? ""), \(place)")
        previous.isEnabled = index != 0
        next.isEnabled = index.map { $0 < count - 1 } ?? true
    }

    @objc private func previous(_ sender: Any?) { onPrevious?() }
    @objc private func next(_ sender: Any?) { onNext?() }
    @objc private func toggle(_ sender: Any?) { onToggle?() }
}
