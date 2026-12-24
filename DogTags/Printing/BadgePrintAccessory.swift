import AppKit
import DogTagsKit

/// The print panel's section for badges: whose badges print, which sides, and whether the artwork runs into the bleed. The
/// panel redraws its preview as they change. The sides and the bleed are kept in the print settings (so a preset saves them).
///
/// Under the choice of badges it says how many of them would print wrong. Those looked at before the panel opened are known
/// already; others are looked at when they're chosen, off the main thread.
final class BadgePrintAccessory: NSViewController, NSPrintPanelAccessorizing {
    private let choices: BadgePrintChoices
    private let run: BadgeRun
    private let problems: ProblemCheck
    /// The choices of badges, as the pop-up lists them.
    private let offered: [BadgeChoice]
    private let problemsNote = NSTextField(wrappingLabelWithString: " ")

    /// Which of the offered badges print. The print panel observes it.
    @objc dynamic var badgesIndex: Int {
        didSet {
            choices.badges = offered[badgesIndex]
            showProblems()
        }
    }

    /// Which of `OutputSides.allCases` prints. The print panel observes it.
    @objc dynamic var sidesIndex: Int {
        didSet {
            choices.sides = OutputSides.allCases[sidesIndex]
            remember()
            showProblems()
        }
    }

    /// Whether the artwork runs past the card's edge. The print panel observes it.
    @objc dynamic var includesBleed: Bool {
        didSet {
            choices.includesBleed = includesBleed
            remember()
        }
    }

    init(choices: BadgePrintChoices, run: BadgeRun, problems: ProblemCheck) {
        self.choices = choices
        self.run = run
        self.problems = problems
        offered = run.choices
        badgesIndex = offered.firstIndex(of: choices.badges) ?? 0
        sidesIndex = OutputSides.allCases.firstIndex(of: choices.sides) ?? 0
        includesBleed = choices.includesBleed
        super.init(nibName: nil, bundle: nil)
        title = "DogTags"
        // Bars that are wide enough for one printer can be too fine for another.
        choices.printerChosen = { [weak self] dotsPerInch in
            guard let self, self.problems.printing.dotsPerInch != dotsPerInch else { return }
            self.problems.printing.dotsPerInch = dotsPerInch
            if self.isViewLoaded { self.showProblems() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let badges = NSPopUpButton()
        badges.autoenablesItems = false
        for choice in offered {
            badges.addItem(withTitle: run.title(choice))
            badges.lastItem?.isEnabled = run.isAvailable(choice)
        }
        badges.selectItem(at: badgesIndex)
        badges.target = self
        badges.action = #selector(badgesChosen(_:))
        badges.setAccessibilityLabel("Badges")

        let sides = NSPopUpButton()
        sides.autoenablesItems = false
        for choice in OutputSides.allCases {
            sides.addItem(withTitle: choice.title)
            sides.lastItem?.isEnabled = choice.isAvailable(in: run.design)
        }
        sides.selectItem(at: sidesIndex)
        sides.target = self
        sides.action = #selector(sidesChosen(_:))
        sides.setAccessibilityLabel("Sides")

        let bleed = NSButton(checkboxWithTitle: "Include Bleed", target: self, action: #selector(bleedChosen(_:)))
        bleed.state = includesBleed ? .on : .off
        let note = NSTextField(wrappingLabelWithString: "Runs the artwork \(LengthUnit.millimeters.format(run.design.margins.bleed)) past "
                               + "the card’s edge, for printers that print to the edge.")
        for label in [note, problemsNote] {
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = 260
        }

        var rows: [[NSView]] = [[NSTextField(labelWithString: "Sides:"), sides],
                                [NSGridCell.emptyContentView, bleed],
                                [NSGridCell.emptyContentView, note]]
        // Room for two lines, since the panel doesn't make more when the note changes.
        problemsNote.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        problemsNote.widthAnchor.constraint(equalToConstant: 260).isActive = true
        // A badge with nobody in it has only its design to print.
        if run.hasRecords { rows.insert(contentsOf: [[NSTextField(labelWithString: "Badges:"), badges], [NSGridCell.emptyContentView, problemsNote]], at: 0) }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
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
        showProblems()
    }

    @objc private func badgesChosen(_ sender: NSPopUpButton) {
        badgesIndex = max(sender.indexOfSelectedItem, 0)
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

    /// Says how many of the chosen badges would print wrong, once they've been looked at.
    private func showProblems() {
        let records = run.records(choices.badges)
        withObservationTracking {
            problemsNote.stringValue = Self.note(for: records, on: choices.sides.sides(of: run.design), in: problems)
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.showProblems() }
        }
        problems.check(records)
    }

    static func note(for records: [BadgeRecord], on sides: [SideKind], in problems: ProblemCheck) -> String {
        guard !records.isEmpty else { return "Prints the card as it’s designed, with no one’s details." }
        guard problems.isDone(records) else { return "Checking the badges…" }
        let count = problems.problems(of: records, on: sides).count
        return switch count {
        case 0: "Nothing’s missing from these badges."
        case 1: "1 of these badges has something missing or won’t print right."
        default: "\(count.formatted()) of these badges have something missing or won’t print right."
        }
    }

    // MARK: NSPrintPanelAccessorizing

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        let sides = OutputSides.allCases[sidesIndex]
        var items: [[NSPrintPanel.AccessorySummaryKey: String]] = [
            [.itemName: "Sides", .itemDescription: sides == .both ? "Front and Back" : sides.title],
            [.itemName: "Bleed", .itemDescription: includesBleed ? LengthUnit.millimeters.format(run.design.margins.bleed) : "None"],
        ]
        if run.hasRecords { items.insert([.itemName: "Badges", .itemDescription: run.title(offered[badgesIndex])], at: 0) }
        return items
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(BadgePrintAccessory.badgesIndex), #keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed)]
    }

    /// The print panel observes the summary too, so it changes with the choices.
    @objc class func keyPathsForValuesAffectingLocalizedSummaryItems() -> Set<String> {
        [#keyPath(BadgePrintAccessory.badgesIndex), #keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed)]
    }
}
