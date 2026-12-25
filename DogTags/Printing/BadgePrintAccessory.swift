import AppKit
import DogTagsKit

/// The print panel's section for badges: whose badges print, which sides, whether the artwork runs into the bleed, and for a printer
/// that isn't a card printer, which of its papers a card can go on. The panel redraws its preview as they change. The sides and the
/// bleed are kept in the print settings (so a preset saves them).
///
/// Under the choice of badges it says how many of them would print wrong. Those looked at before the panel opened are known
/// already; others are looked at when they're chosen, off the main thread.
final class BadgePrintAccessory: NSViewController, NSPrintPanelAccessorizing {
    private let choices: BadgePrintChoices
    private var run: BadgeRun
    private let problems: ProblemCheck
    /// The choices of badges, as the pop-up lists them.
    private let offered: [BadgeChoice]
    private let problemsNote = NSTextField(wrappingLabelWithString: " ")
    private let paper: CardPaperChoice?
    private let sidesPopup = NSPopUpButton()
    private let bleed = NSButton(checkboxWithTitle: "Include Bleed", target: nil, action: nil)
    private let paperPopup = NSPopUpButton()
    private let paperNote = NSTextField(wrappingLabelWithString: " ")
    private var paperRows: [NSGridRow] = []
    /// The papers the pop-up lists; nil for a custom one the size of the card.
    private var papersShown: [CardPaperOption?] = []
    /// Goes up when another paper is chosen. The print panel observes it.
    @objc dynamic private(set) var paperRevision = 0

    /// Which of the offered badges print. The print panel observes it.
    @objc dynamic var badgesIndex: Int {
        didSet {
            choices.badges = offered[badgesIndex]
            choices.pagesChanged?()
            showProblems()
        }
    }

    /// Which of `OutputSides.allCases` prints. The print panel observes it.
    @objc dynamic var sidesIndex: Int {
        didSet {
            choices.sides = OutputSides.allCases[sidesIndex]
            remember()
            choices.pagesChanged?()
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

    init(choices: BadgePrintChoices, run: BadgeRun, problems: ProblemCheck, paper: CardPaperChoice? = nil) {
        self.choices = choices
        self.run = run
        self.problems = problems
        self.paper = paper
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
        choices.designChanged = { [weak self] run in
            guard let self else { return }
            self.run = run
            self.sidesIndex = OutputSides.allCases.firstIndex(of: self.choices.sides) ?? 0
            self.showSides()
        }
        choices.paperChanged = { [weak self] in
            guard let self, self.isViewLoaded else { return }
            self.showPapers()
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

        sidesPopup.autoenablesItems = false
        sidesPopup.addItems(withTitles: OutputSides.allCases.map(\.title))
        sidesPopup.target = self
        sidesPopup.action = #selector(sidesChosen(_:))
        sidesPopup.setAccessibilityLabel("Sides")
        showSides()

        bleed.target = self
        bleed.action = #selector(bleedChosen(_:))
        paperPopup.target = self
        paperPopup.action = #selector(paperChosen(_:))
        paperPopup.setAccessibilityLabel("Paper")
        let note = NSTextField(wrappingLabelWithString: "Runs the artwork \(LengthUnit.millimeters.format(run.design.margins.bleed)) past "
                               + "the card’s edge, for printers that print to the edge.")
        for label in [note, problemsNote, paperNote] {
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = 260
        }

        var rows: [[NSView]] = [[NSTextField(labelWithString: "Sides:"), sidesPopup],
                                [NSGridCell.emptyContentView, bleed],
                                [NSGridCell.emptyContentView, note]]
        // Room for two lines, since the panel doesn't make more when the note changes.
        problemsNote.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        problemsNote.widthAnchor.constraint(equalToConstant: 260).isActive = true
        // A badge with nobody in it has only its design to print.
        if run.hasRecords { rows.insert(contentsOf: [[NSTextField(labelWithString: "Badges:"), badges], [NSGridCell.emptyContentView, problemsNote]], at: 0) }
        if paper != nil { rows += [[NSTextField(labelWithString: "Paper:"), paperPopup], [NSGridCell.emptyContentView, paperNote]] }
        paperNote.widthAnchor.constraint(equalToConstant: 260).isActive = true
        paperPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        let grid = NSGridView(views: rows)
        if paper != nil { paperRows = [grid.row(at: rows.count - 2), grid.row(at: rows.count - 1)] }
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(grid)
        // The paper's rows come and go with the printer: should the panel not make room for them, they're cut off, not everything.
        let bottom = grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            bottom,
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -20),
        ])
        view = container
        showPapers()
        showProblems()
    }

    private func showSides() {
        for (item, choice) in zip(sidesPopup.itemArray, OutputSides.allCases) { item.isEnabled = choice.isAvailable(in: run.design) }
        sidesPopup.selectItem(at: sidesIndex)
    }

    // MARK: Paper

    /// Lists what the printer has for a card, or says what it does have.
    private func showPapers() {
        guard let paper else { return fit() }
        let isBorderless = paper.isBorderless
        bleed.state = includesBleed || isBorderless ? .on : .off
        bleed.isEnabled = !isBorderless
        paperRows.forEach { $0.isHidden = paper.isCardPrinter }
        papersShown = (paper.papers.cards.isEmpty ? [nil] : []) + paper.papers.offered.map { $0 }
        if paper.current == nil, !papersShown.contains(nil) { papersShown.insert(nil, at: 0) }
        paperPopup.removeAllItems()
        for option in papersShown {
            // Titles can be the same, which a pop-up's own way of adding them doesn't allow.
            paperPopup.menu?.addItem(withTitle: option.map(paper.papers.title) ?? customTitle, action: nil, keyEquivalent: "")
        }
        paperPopup.selectItem(at: papersShown.firstIndex(of: paper.current) ?? 0)
        paperPopup.isEnabled = papersShown.count > 1
        let note = isBorderless ? "This paper has no borders, so the artwork runs into the bleed. Measure the first card: some printers make borderless pages a little larger."
            : paper.papers.note(printer: paper.printerName)
        paperNote.stringValue = note
        if !paperRows.isEmpty { paperRows[1].isHidden = paper.isCardPrinter || note.isEmpty }
        fit()
    }

    /// The paper when it's none of those listed: a custom one made for the card, or whichever was picked in the panel itself.
    private var customTitle: String {
        guard let info = representedObject as? NSPrintInfo, !CardPaper.fits(info.paperSize, card: run.design.size) else { return "Custom, the size of the card" }
        return info.localizedPaperName ?? "Another paper"
    }

    private func fit() {
        view.setFrameSize(view.fittingSize)
        preferredContentSize = view.frame.size
    }

    @objc private func paperChosen(_ sender: NSPopUpButton) {
        guard let paper, let info = representedObject as? NSPrintInfo, papersShown.indices.contains(sender.indexOfSelectedItem) else { return }
        if let option = papersShown[sender.indexOfSelectedItem] {
            paper.choose(option, for: info)
        } else {
            CardPaper.apply(cardSize: run.design.size, to: info)
            paper.refresh(info, isCardPrinter: paper.isCardPrinter)
        }
        showPapers()
        paperRevision += 1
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
        guard !records.isEmpty else {
            return "Prints the card as it’s designed, with no one’s details."
                + (problems.run.design.unsignedCodes(on: sides).isEmpty ? "" : " A signed code on it can’t be made, so its place is left empty.")
        }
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
            [.itemName: "Bleed", .itemDescription: includesBleed || paper?.isBorderless == true ? LengthUnit.millimeters.format(run.design.margins.bleed) : "None"],
        ]
        if run.hasRecords { items.insert([.itemName: "Badges", .itemDescription: run.title(offered[badgesIndex])], at: 0) }
        return items
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(BadgePrintAccessory.badgesIndex), #keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed),
         #keyPath(BadgePrintAccessory.paperRevision)]
    }

    /// The print panel observes the summary too, so it changes with the choices.
    @objc class func keyPathsForValuesAffectingLocalizedSummaryItems() -> Set<String> {
        [#keyPath(BadgePrintAccessory.badgesIndex), #keyPath(BadgePrintAccessory.sidesIndex), #keyPath(BadgePrintAccessory.includesBleed),
         #keyPath(BadgePrintAccessory.paperRevision)]
    }
}
