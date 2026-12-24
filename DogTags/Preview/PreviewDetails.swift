import DogTagsKit
import SwiftUI

/// What opens from the preview's floating control: how the badge will print differently from the design, whether the printer turns
/// cards over when only its owner can say, and what the preview doesn't know or show.
struct PreviewDetails: View {
    let preview: PrintedPreview

    static let width: CGFloat = 340
    private static let tallestList: CGFloat = 300

    var body: some View {
        let _ = preview.controller.state.revision
        let printer = preview.printer, design = preview.controller.design
        VStack(alignment: .leading, spacing: 12) {
            Text(printer.isStandard ? "On a Standard Card Printer" : "On \(printer.name)")
                .font(.headline)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if preview.advice.isEmpty {
                Label("Nothing to point out about this badge.", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .vertical) {
                    lines
                    ScrollView { lines }
                }
                .frame(maxHeight: Self.tallestList)
                .fixedSize(horizontal: false, vertical: true)
            }
            if printer.profile.mayPrintBothSides, design.isDoubleSided {
                Toggle("This printer turns cards over by itself", isOn: Binding {
                    preview.printer.choices.turnsCards == true
                } set: { turns in
                    preview.choose { $0.turnsCards = turns }
                })
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(printer.notes(unready: preview.unready, isLooking: preview.source.isLooking), id: \.self) { note in
                    Text(note).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
    }

    private var lines: some View {
        let sides = preview.controller.design.sides
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(preview.advice) { advice in
                PreviewAdviceLine(advice: advice, side: sides.count > 1 ? advice.side : nil) { preview.select(advice) }
            }
        }
    }
}

/// One thing that will print differently. Clicking it selects the layer it's about.
private struct PreviewAdviceLine: View {
    let advice: PrintAdvice
    /// The side it's on, for a card that has two.
    let side: SideKind?
    let select: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        if advice.layer == nil {
            label.accessibilityElement(children: .combine)
        } else {
            Button(action: select) { label.contentShape(.rect(cornerRadius: 6)) }
                .buttonStyle(.plain)
                .background(.quaternary.opacity(isPointedAt ? 1 : 0), in: .rect(cornerRadius: 6))
                .onHover { isPointedAt = $0 }
                .help("Select the layer")
                .accessibilityHint("Selects the layer")
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: advice.kind.symbolName)
                .foregroundStyle(advice.kind.isLoss ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if let side { Text(side.title).font(.caption).foregroundStyle(.secondary) }
                Text(advice.message).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
    }
}

private extension PrintAdvice.Kind {
    var symbolName: String {
        switch self {
        case .blackInColor: "lightbulb"
        case .needsTurning: "arrow.triangle.2.circlepath"
        default: "exclamationmark.triangle"
        }
    }

    /// Whether something will be missing or wrong on the card, and not only be a tip or one more step.
    var isLoss: Bool {
        switch self {
        case .blackInColor, .needsTurning: false
        default: true
        }
    }
}
