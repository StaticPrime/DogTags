import AppKit
import DogTagsKit

/// The print panel's section for badges: which sides print, and whether the artwork runs into the bleed. The choice is
/// kept in the print settings (so a preset saves it), and the panel redraws its preview as it changes.
final class BadgePrintAccessory: NSViewController, NSPrintPanelAccessorizing {
    private let choices: BadgePrintChoices
    private let design: BadgeDesign

    /// Which of `OutputSides.allCases` prints. The print panel observes it.
    @objc dynamic var sidesIndex: Int {
        didSet {
            choices.sides = OutputSides.allCases[sidesIndex]
            remember()
        }
    }

    /// Whether the artwork runs past the card's edge. The print panel observes it.
    @objc dynamic var includesBleed: Bool {
        didSet {
            choices.includesBleed = includesBleed
            remember()
        }
    }

    init(choices: BadgePrintChoices, design: BadgeDesign) {
        self.choices = choices
        self.design = design
        sidesIndex = OutputSides.allCases.firstIndex(of: choices.sides) ?? 0
        includesBleed = choices.includesBleed
        super.init(nibName: nil, bundle: nil)
        title = "DogTags"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let sides = NSPopUpButton()
        sides.autoenablesItems = false
        for choice in OutputSides.allCases {
            sides.addItem(withTitle: choice.title)
            sides.lastItem?.isEnabled = choice.isAvailable(in: design)
        }
        sides.selectItem(at: sidesIndex)
        sides.target = self
        sides.action = #selector(sidesChosen(_:))

        let bleed = NSButton(checkboxWithTitle: "Include Bleed", target: self, action: #selector(bleedChosen(_:)))
        bleed.state = includesBleed ? .on : .off
        let note = NSTextField(wrappingLabelWithString: "Runs the artwork \(LengthUnit.millimeters.format(design.margins.bleed)) past "
                               + "the card’s edge, for printers that print to the edge.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 260

        let grid = NSGridView(views: [[NSTextField(labelWithString: "Sides:"), sides],
                                      [NSGridCell.emptyContentView, bleed],
                                      [NSGridCell.emptyContentView, note]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 0).yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -20),
        ])
        container.setFrameSize(container.fittingSize)
        view = container
    }

    @objc private func sidesChosen(_ sender: NSPopUpButton) {
        sidesIndex = max(sender.indexOfSelectedItem, 0)
    }

    @objc private func bleedChosen(_ sender: NSButton) {
        includesBleed = sender.state == .on
    }

    private func remember() {
        if let info = representedObject as? NSPrintInfo { choices.store(in: info) }
        choices.onChange?(choices)
    }

    // MARK: NSPrintPanelAccessorizing

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        let sides = OutputSides.allCases[sidesIndex]
        return [
            [.itemName: "Sides", .itemDescription: sides == .both ? "Front and Back" : sides.title],
            [.itemName: "Bleed", .itemDescription: includesBleed ? LengthUnit.millimeters.format(design.margins.bleed) : "None"],
        ]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed)]
    }

    /// The print panel observes the summary too, so it changes with the choices.
    @objc class func keyPathsForValuesAffectingLocalizedSummaryItems() -> Set<String> {
        [#keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed)]
    }
}
