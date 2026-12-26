import AppKit
import DogTagsKit
import SwiftUI

/// The print panel's Card Printer section: what a card printer's ribbon is and how it's used, how two sides get onto one card, and
/// what will come out differently from the screen. It's in the panel on a Mac with a card printer, since macOS doesn't let a section
/// come and go while the panel's up; for another printer it says there's nothing to choose.
final class CardPrinterAccessory: NSViewController, NSPrintPanelAccessorizing {
    let model: CardPrinterModel
    /// Goes up with each change here. The print panel observes it, to draw its preview again.
    @objc dynamic private(set) var revision = 0

    init(model: CardPrinterModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        title = "Card Printer"
        model.changed = { [weak self] in self?.revision += 1 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let host = NSHostingView(rootView: CardPrinterSection(model: model))
        host.setFrameSize(host.fittingSize)
        view = host
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        followSize()
    }

    /// Makes room as notes come and go.
    private func followSize() {
        withObservationTracking {
            _ = (model.advice, model.conflicts, model.settings, model.way, model.printer, model.evidence)
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.followSize() }
        }
        view.setFrameSize(view.fittingSize)
        preferredContentSize = view.frame.size
    }

    // MARK: NSPrintPanelAccessorizing

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        model.settings.compactMap { setting in
            let title = model.choice(setting).flatMap { id in setting.choices.first { $0.id == id }?.title } ?? model.setElsewhere[setting.role]
            return title.map { [.itemName: setting.role.title, .itemDescription: $0] }
        }
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> { [#keyPath(CardPrinterAccessory.revision)] }

    @objc class func keyPathsForValuesAffectingLocalizedSummaryItems() -> Set<String> { [#keyPath(CardPrinterAccessory.revision)] }
}

/// The Card Printer section's controls and notes.
struct CardPrinterSection: View {
    let model: CardPrinterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let profile = model.printer?.profile {
                controls(profile)
                notes(profile)
            } else {
                note("“\(model.printerName)” isn’t a card printer DogTags knows, so there’s nothing to choose here. Its own settings are in the other sections.")
            }
        }
        .frame(width: 400, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Controls

    private func controls(_ profile: PrinterProfile) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(model.settings) { setting in
                GridRow {
                    Text("\(setting.role.title):").gridColumnAlignment(.trailing)
                    CardSettingPicker(model: model, setting: setting)
                    .labelsHidden()
                    // All the room beside the labels, so the longest choice isn't cut short.
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            sides(profile)
        }
    }

    @ViewBuilder private func sides(_ profile: PrinterProfile) -> some View {
        if model.asksAboutTurning {
            GridRow {
                Text("Two sides:").gridColumnAlignment(.trailing)
                CardTurningToggle(model: model)
            }
        }
        if model.sides.count > 1, profile.isCardPrinter {
            if model.way == .backsAfter || model.way == .apart {
                GridRow {
                    Text(model.asksAboutTurning ? "" : "Two sides:").gridColumnAlignment(.trailing)
                    Toggle("Fronts, Then Backs", isOn: Binding(get: { model.printsBacksAfter }, set: { model.setPrintsBacksAfter($0) }))
                }
            }
            if let words = sidesNote {
                GridRow {
                    Text("").accessibilityHidden(true)
                    note(words).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var sidesNote: String? {
        switch model.way {
        case .one, .atOnce: nil
        case .backsAfter: CardTurningToggle.backsAfter
        case .apart: "This printer doesn’t turn cards over, so each front and each back comes out on a card of its own."
        case .unknown: "How the two sides print is up to the driver’s own settings."
        }
    }

    // MARK: Notes

    @ViewBuilder private func notes(_ profile: PrinterProfile) -> some View {
        if model.settings.isEmpty, model.sides.count < 2 || !profile.isCardPrinter { note("DogTags has nothing to set for this printer. Its own settings are in the other sections.") }
        CardPrinterAdvice(model: model)
        if model.writesStripe {
            note("Each card is a print job of its own, with what goes on its magnetic stripe. It’s written if there’s a stripe encoder in the printer.")
        } else if let reason = model.noStripeReason {
            note(reason)
        }
        // An inkjet's card tray takes some knowing about.
        if !profile.isCardPrinter, let tips = profile.match?.model?.notes { ForEach(tips, id: \.self) { note($0) } }
        if let evidence = model.evidence { note(evidence) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// One of a card printer's settings, with its choices in plain words. Print Directly shows the same ones.
struct CardSettingPicker: View {
    let model: CardPrinterModel
    let setting: PrinterProfile.Setting

    var body: some View {
        Picker(setting.role.title, selection: Binding(get: { model.choice(setting) }, set: { model.choose($0, for: setting.role) })) {
            if model.choice(setting) == nil { Text(model.setElsewhere[setting.role].map { "\($0) (from the driver’s settings)" } ?? "As the driver’s set").tag(String?.none) }
            ForEach(setting.choices) { Text($0.title).tag(String?.some($0.id)) }
        }
    }
}

/// Whether the printer turns cards over, asked of someone who has it.
struct CardTurningToggle: View {
    let model: CardPrinterModel

    static let backsAfter = "This printer doesn’t turn cards over. All the fronts print first. Then DogTags says how to put the cards back in, and prints their backs."

    var body: some View {
        Toggle("This printer turns cards over", isOn: Binding(get: { model.turnsCards }, set: { model.turnsCards = $0 }))
            .help("This model is sold with and without the part that turns cards over")
    }
}

/// What will come out differently from the screen, and what the driver says can't go together.
struct CardPrinterAdvice: View {
    let model: CardPrinterModel

    /// The most notes on the design shown at once.
    static let most = 3

    var body: some View {
        ForEach(model.conflicts, id: \.self) { warning($0) }
        ForEach(model.advice.prefix(Self.most), id: \.self) { warning($0) }
        if model.advice.count > Self.most {
            let more = model.advice.dropFirst(Self.most)
            Text("And \(more.count.formatted()) more.").font(.callout).foregroundStyle(.secondary).help(more.joined(separator: "\n"))
        }
    }

    private func warning(_ text: String) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
            .font(.callout)
    }
}
