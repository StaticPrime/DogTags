import AppKit
import DogTagsKit

/// What the canvas previews the card as, floating beside the zoom while the preview as printed is on: the printer, the panel shown,
/// the ribbon, what there is to say about the badge on that printer, and Done.
final class PreviewControl: CanvasControl {
    var onChoosePrinter: ((String) -> Void)?
    var onShowPanel: ((Panel?) -> Void)?
    var onChooseRibbon: ((String) -> Void)?
    /// The details button was pressed: what they show opens from it.
    var onShowDetails: ((NSView) -> Void)?
    var onDone: (() -> Void)?

    /// What the control shows.
    struct Contents: Equatable {
        var printer: String
        /// Read out, and shown when the pointer rests on the name.
        var printerHelp: String
        /// The card printers to choose from, by queue; with fewer than two there's no choice to make.
        var printers: [Choice] = []
        var queue: String?
        var panels: [Panel]
        var panel: Panel?
        var ribbons: [Choice] = []
        var ribbon: String?
        /// The ribbon in a word.
        var ribbonTitle: String
        var adviceCount: Int

        struct Choice: Equatable {
            var id: String
            var title: String
        }
    }

    private(set) var contents: Contents?

    private let name = NSTextField(labelWithString: "")
    let printerButton = PreviewControl.popUp("Printer", help: "Choose the printer to preview")
    let panelButton = PreviewControl.popUp("Panel", help: "Choose what to show: the whole card, or what one panel of the ribbon prints")
    let ribbonButton = PreviewControl.popUp("Ribbon", help: "Choose the ribbon that’s in the printer")
    let detailsButton = CanvasControl.symbolButton("checkmark.circle", label: "Advice", help: "")
    let doneButton = NSButton(title: "Done", target: nil, action: nil)
    /// After the printer's name, when it's only words: a pop-up has its arrows to set it apart.
    private let nameSpace = PreviewControl.space(7)
    /// What the ribbon's button shows, short of the whole name in its menu.
    private let ribbonTitle = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Preview as Printed")
        name.font = Self.font
        name.textColor = .labelColor
        name.lineBreakMode = .byTruncatingTail
        printerButton.target = self
        printerButton.action = #selector(choosePrinter(_:))
        panelButton.target = self
        panelButton.action = #selector(choosePanel(_:))
        ribbonButton.target = self
        ribbonButton.action = #selector(chooseRibbon(_:))
        if let cell = ribbonButton.cell as? NSPopUpButtonCell {
            cell.usesItemFromMenu = false
            cell.menuItem = ribbonTitle
        }
        detailsButton.imagePosition = .imageLeading
        detailsButton.imageHugsTitle = true
        detailsButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        detailsButton.target = self
        detailsButton.action = #selector(showDetails(_:))
        doneButton.isBordered = false
        doneButton.font = .systemFont(ofSize: 12, weight: .semibold)
        doneButton.contentTintColor = .controlAccentColor
        doneButton.toolTip = "Go back to the design (⌃⌘P)"
        doneButton.target = self
        doneButton.action = #selector(done(_:))

        hold([Self.space(6), name, nameSpace, printerButton, panelButton, ribbonButton, detailsButton, doneButton])
        // In a narrow window the printer's name gives way first, then the others: after the record's name beside it, and before the
        // window's panes do. It holds against the glass drawing itself in.
        for (view, least, strength) in [(name, 40, 257), (printerButton, 52, 257), (panelButton, 64, 420), (ribbonButton, 58, 400)] as [(NSView, CGFloat, Float)] {
            view.setContentCompressionResistancePriority(.init(strength), for: .horizontal)
            view.setContentHuggingPriority(.init(600), for: .horizontal)
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: least).isActive = true
        }
        for view in [name, printerButton] as [NSView] { view.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true }
        NSLayoutConstraint.activate([
            detailsButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 34),
            detailsButton.heightAnchor.constraint(equalToConstant: Self.height),
            doneButton.widthAnchor.constraint(equalToConstant: 46),
            doneButton.heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    private static func space(_ width: CGFloat) -> NSView {
        let space = NSView()
        space.widthAnchor.constraint(equalToConstant: width).isActive = true
        return space
    }

    private static func popUp(_ label: String, help: String) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.font = font
        button.cell?.lineBreakMode = .byTruncatingTail
        button.toolTip = help
        button.setAccessibilityLabel(label)
        return button
    }

    // MARK: What it shows

    func update(_ new: Contents) {
        guard new != contents else { return }
        let old = contents
        contents = new

        name.stringValue = new.printer
        name.toolTip = new.printerHelp
        name.setAccessibilityLabel("Printer: \(new.printer)")
        name.setAccessibilityHelp(new.printerHelp)
        name.isHidden = new.printers.count > 1
        nameSpace.isHidden = name.isHidden
        printerButton.isHidden = new.printers.count < 2
        if new.printers != old?.printers { Self.fill(printerButton, with: new.printers) }
        Self.select(new.queue, in: printerButton)

        if new.panels != old?.panels {
            Self.fill(panelButton, with: [Contents.Choice(id: "", title: "Whole Card")] + new.panels.map { Contents.Choice(id: $0.rawValue, title: $0.title) })
            panelButton.menu?.insertItem(.separator(), at: 1)
        }
        Self.select(new.panel?.rawValue ?? "", in: panelButton)

        ribbonButton.isHidden = new.ribbons.count < 2
        if new.ribbons != old?.ribbons { Self.fill(ribbonButton, with: new.ribbons) }
        Self.select(new.ribbon, in: ribbonButton)
        ribbonTitle.title = new.ribbonTitle
        ribbonButton.setAccessibilityValue(new.ribbons.first { $0.id == new.ribbon }?.title ?? new.ribbonTitle)
        ribbonButton.invalidateIntrinsicContentSize()
        ribbonButton.needsDisplay = true

        let count = new.adviceCount
        detailsButton.title = count > 0 ? "\(count)" : ""
        detailsButton.image = NSImage(systemSymbolName: count > 0 ? "exclamationmark.triangle" : "checkmark.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        detailsButton.toolTip = count == 0 ? "About this preview" : count == 1 ? "Something will print differently: show what" : "\(count) things will print differently: show what"
        detailsButton.setAccessibilityLabel(count == 0 ? "No advice" : count == 1 ? "1 piece of advice" : "\(count) pieces of advice")
    }

    private static func fill(_ button: NSPopUpButton, with choices: [Contents.Choice]) {
        // Two printers can have one name: `addItem(withTitle:)` would keep only the last.
        button.menu?.removeAllItems()
        for choice in choices {
            let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
            item.representedObject = choice.id
            button.menu?.addItem(item)
        }
    }

    private static func select(_ id: String?, in button: NSPopUpButton) {
        let index = button.itemArray.firstIndex { $0.representedObject as? String == id }
        button.selectItem(at: index ?? -1)
    }

    // MARK: Choosing

    private func chosen(_ button: NSPopUpButton) -> String? { button.selectedItem?.representedObject as? String }

    @objc private func choosePrinter(_ sender: Any?) {
        if let queue = chosen(printerButton) { onChoosePrinter?(queue) }
    }

    @objc private func choosePanel(_ sender: Any?) {
        if let raw = chosen(panelButton) { onShowPanel?(Panel(rawValue: raw)) }
    }

    @objc private func chooseRibbon(_ sender: Any?) {
        if let id = chosen(ribbonButton) { onChooseRibbon?(id) }
    }

    @objc private func showDetails(_ sender: Any?) { onShowDetails?(detailsButton) }
    @objc private func done(_ sender: Any?) { onDone?() }
}

extension PrintedPreview {
    /// What the floating control shows of all this.
    var controlContents: PreviewControl.Contents {
        let printer = printer, all = PreviewPrinter.all(in: source), isLooking = printer.isStandard && source.isLooking
        return PreviewControl.Contents(
            printer: isLooking ? "Looking for printers…" : printer.name, printerHelp: isLooking || !printer.isStandard ? printer.name : printer.notes(unready: unready).first ?? printer.name,
            printers: all.map { .init(id: $0.id, title: $0.name) }, queue: printer.queue, panels: panels, panel: panel,
            ribbons: printer.ribbons.map { .init(id: $0.id, title: $0.title) }, ribbon: printer.ribbon?.id,
            ribbonTitle: printer.ribbon.map(PreviewPrinter.shortTitle) ?? "Ribbon", adviceCount: advice.count)
    }
}
