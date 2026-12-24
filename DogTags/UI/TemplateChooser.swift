import AppKit
import DogTagsKit
import SwiftUI

/// File ▸ New from Template: blank cards in a few sizes, then DogTags' templates by category, each pictured front and
/// back. Choose (or a double-click) opens a new untitled badge made from it; Cancel or Escape closes the window.
final class TemplateChooserWindowController: NSWindowController, NSWindowDelegate {
    /// One thing a badge can start from: a blank card, or a template.
    struct Choice: Identifiable {
        let id: String
        let name: String
        /// The card in a few words: "CR80 · Portrait", or a blank card's size.
        let detail: String
        let design: BadgeDesign
        let assets: AssetStore
        let front: NSImage?
        /// Nil for a card with no back.
        let back: NSImage?
    }

    /// A heading in the chooser, and what's under it.
    struct Section: Identifiable {
        let title: String
        let choices: [Choice]
        var id: String { title }
    }

    /// The chooser that's open, if one is.
    private(set) static var shared: TemplateChooserWindowController?

    /// Opens the chooser, or brings it forward if it's open already.
    static func show() {
        if let shared {
            shared.showWindow(nil)
            return
        }
        let controller = TemplateChooserWindowController()
        shared = controller
        controller.window?.center()
        controller.showWindow(nil)
    }

    /// What the chooser offers.
    let sections: [Section]

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable],
                              backing: .buffered, defer: true)
        window.title = "New from Template"
        window.isReleasedWhenClosed = false
        sections = Self.sections(templates: Self.offeredTemplates)
        super.init(window: window)
        window.delegate = self
        let view = TemplateChooserView(sections: sections, choose: { [weak self] in self?.open($0) },
                                       cancel: { [weak self] in self?.close() })
        window.contentViewController = NSHostingController(rootView: view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func windowWillClose(_ notification: Notification) {
        if Self.shared === self { Self.shared = nil }
    }

    @discardableResult
    private func open(_ choice: Choice) -> BadgeDocument? {
        close()
        return (NSDocumentController.shared as? BadgeDocumentController)?.openUntitledBadge(design: choice.design, assets: choice.assets)
    }

    #if DEBUG
    /// Opens a choice, counting from the first, as Choose does: for the debug options and the self-test.
    func debugChoose(at index: Int) -> BadgeDocument? {
        let choices = sections.flatMap(\.choices)
        return choices.indices.contains(index) ? open(choices[index]) : nil
    }
    #endif

    // MARK: What's offered

    /// The blank cards offered first.
    static let blanks: [(id: String, name: String, stock: CardStock, orientation: Orientation)] = [
        ("blank-cr80-landscape", "CR80 Landscape", .cr80, .landscape),
        ("blank-cr80-portrait", "CR80 Portrait", .cr80, .portrait),
        ("blank-event-landscape", "Event Badge Landscape", .eventBadge, .landscape),
        ("blank-event-portrait", "Event Badge Portrait", .eventBadge, .portrait),
    ]

    /// The templates offered: DogTags' own. In debug builds `-DTTemplateSamples YES` adds the sample badge under two
    /// categories, to check the chooser by eye before there are many templates.
    private static var offeredTemplates: [BadgeTemplate] {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "DTTemplateSamples") {
            var portrait = SampleDesign.make()
            portrait.orientation = .portrait
            portrait.back = nil
            return BadgeTemplates.all + [
                BadgeTemplate(id: "debug-sample", name: "Sample Staff Badge", category: "Workplace", design: SampleDesign.make()),
                BadgeTemplate(id: "debug-sample-portrait", name: "Sample Portrait", category: "Workplace", design: portrait),
                BadgeTemplate(id: "debug-sample-event", name: "Sample Event Badge", category: "Events",
                              design: BadgeDesign(stock: .eventBadge, front: SampleDesign.make().front, back: SampleDesign.make().back)),
            ]
        }
        #endif
        return BadgeTemplates.all
    }

    /// Blank cards, then the templates under their categories, in the order the categories first come. A template
    /// that's just one of the blank cards isn't offered twice.
    static func sections(templates: [BadgeTemplate] = BadgeTemplates.all) -> [Section] {
        let units = LengthUnit(rawValue: UserDefaults.standard.string(forKey: "Units") ?? "") ?? .millimeters
        let blankChoices = blanks.map { blank -> Choice in
            let design = BadgeDesign.blank(stock: blank.stock, orientation: blank.orientation)
            let size = "\(units.format(design.size.width, withSymbol: false)) × \(units.format(design.size.height))"
            return choice(id: blank.id, name: blank.name, detail: size, design: design, assets: AssetStore())
        }
        var categories: [String] = []
        var byCategory: [String: [Choice]] = [:]
        for template in templates where !isBlankCard(template.design) {
            if byCategory[template.category] == nil { categories.append(template.category) }
            let detail = "\(shortName(of: template.design.stock)) · \(template.design.orientation.title)"
            byCategory[template.category, default: []].append(choice(id: "template-" + template.id, name: template.name, detail: detail,
                                                                      design: template.design, assets: template.assets, shown: template.preview))
        }
        return [Section(title: "Blank", choices: blankChoices)] + categories.map { Section(title: $0, choices: byCategory[$0] ?? []) }
    }

    private static func isBlankCard(_ design: BadgeDesign) -> Bool {
        design.back == nil && design.front == CardSide()
            && blanks.contains { $0.stock == design.stock && $0.orientation == design.orientation }
    }

    /// A stock's name without the words in brackets: "CR80", "Event Badge".
    private static func shortName(of stock: CardStock) -> String {
        stock.name.components(separatedBy: " (").first ?? stock.name
    }

    /// `shown` is the badge its pictures show, when that isn't the badge itself: a template with someone's name on it.
    private static func choice(id: String, name: String, detail: String, design: BadgeDesign, assets: AssetStore, shown: BadgeDesign? = nil) -> Choice {
        let shown = shown ?? design
        return Choice(id: id, name: name, detail: detail, design: design, assets: assets, front: picture(.front, of: shown, assets: assets),
                      back: design.isDoubleSided ? picture(.back, of: shown, assets: assets) : nil)
    }

    /// A side at twice the size it's shown, for Retina screens.
    private static func picture(_ side: SideKind, of design: BadgeDesign, assets: AssetStore) -> NSImage? {
        let maxPixelSize = TemplateChooserView.pictureSize.width * 2
        guard let image = CardRenderer.thumbnail(of: side, in: design, assets: assets, maxPixelSize: maxPixelSize) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))
    }
}

/// The chooser's grid, with Cancel and Choose under it. Arrow keys move the selection.
struct TemplateChooserView: View {
    typealias Section = TemplateChooserWindowController.Section
    typealias Choice = TemplateChooserWindowController.Choice

    let sections: [Section]
    let choose: (Choice) -> Void
    let cancel: () -> Void
    @State private var selection: String?
    @FocusState private var gridIsFocused: Bool

    static let columns = 4
    static let cellWidth: CGFloat = 200
    /// The room a choice's pictures have.
    static let pictureSize = CGSize(width: 184, height: 120)
    private static let spacing: CGFloat = 18
    private static let padding: CGFloat = 24

    private var chosen: Choice? {
        sections.lazy.flatMap(\.choices).first { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(section.title).font(.headline)
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cellWidth), spacing: Self.spacing, alignment: .top),
                                                         count: Self.columns),
                                          alignment: .leading, spacing: 16) {
                                    ForEach(section.choices) { choice in
                                        TemplateChoiceCell(choice: choice, isSelected: choice.id == selection)
                                            .id(choice.id)
                                            .onTapGesture(count: 2) { choose(choice) }
                                            .simultaneousGesture(TapGesture().onEnded { selection = choice.id })
                                            // The taps aren't actions VoiceOver can press: pressing selects, and
                                            // Choose opens.
                                            .accessibilityAction { selection = choice.id }
                                            .accessibilityAction(named: "Choose") { choose(choice) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(Self.padding)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($gridIsFocused)
                .onMoveCommand { direction in
                    guard let next = choice(after: selection, moving: direction) else { return }
                    selection = next
                    proxy.scrollTo(next)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Choose") { if let chosen { choose(chosen) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen == nil)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: CGFloat(Self.columns) * Self.cellWidth + CGFloat(Self.columns - 1) * Self.spacing + Self.padding * 2, height: 600)
        .onAppear {
            selection = selection ?? sections.first?.choices.first?.id
            gridIsFocused = true
        }
    }

    /// The choice an arrow key leads to: left and right step through them all in order; up and down keep to the column
    /// (or the nearest one), crossing from section to section.
    private func choice(after id: String?, moving direction: MoveCommandDirection) -> String? {
        let rows = sections.flatMap { section in
            stride(from: 0, to: section.choices.count, by: Self.columns).map { start in
                section.choices[start..<min(start + Self.columns, section.choices.count)].map(\.id)
            }
        }
        let all = rows.flatMap { $0 }
        guard let id, let row = rows.firstIndex(where: { $0.contains(id) }), let column = rows[row].firstIndex(of: id),
              let index = all.firstIndex(of: id) else { return all.first }
        switch direction {
        case .left: return all[max(index - 1, 0)]
        case .right: return all[min(index + 1, all.count - 1)]
        case .up: return row > 0 ? rows[row - 1][min(column, rows[row - 1].count - 1)] : id
        case .down: return row < rows.count - 1 ? rows[row + 1][min(column, rows[row + 1].count - 1)] : id
        @unknown default: return id
        }
    }
}

/// A choice in the grid: its pictures (front and back side by side), its name and a line about it.
private struct TemplateChoiceCell: View {
    let choice: TemplateChooserWindowController.Choice
    let isSelected: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                card(choice.front)
                if choice.back != nil { card(choice.back) }
            }
            .frame(width: TemplateChooserView.pictureSize.width, height: TemplateChooserView.pictureSize.height)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Color.accentColor.opacity(0.16) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
            Text(choice.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(Capsule().fill(isSelected ? Color.accentColor : .clear))
            Text(choice.detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: TemplateChooserView.cellWidth)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(choice.name), \(choice.detail)\(choice.back != nil ? ", front and back" : "")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// A side of the card, fitted to its room, with a soft shadow so a white card shows on a light window.
    @ViewBuilder private func card(_ picture: NSImage?) -> some View {
        if let picture {
            Image(nsImage: picture)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .overlay(edge)
                .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.white)
                .aspectRatio(CGSize(width: choice.design.size.width, height: choice.design.size.height), contentMode: .fit)
                .overlay(edge)
                .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
        }
    }

    /// A hairline around the card in Dark Mode, where the shadow can't show where a dark card ends.
    @ViewBuilder private var edge: some View {
        if colorScheme == .dark {
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: geometry.size.width * choice.design.stock.cornerRadius / max(choice.design.size.width, 1))
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
            }
        }
    }
}
