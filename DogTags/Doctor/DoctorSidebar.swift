import DogTagsKit
import SwiftUI

/// Printer Doctor's list: card printers, then the others, then ones that are only plugged in, each with how it is.
struct DoctorSidebar: View {
    @Bindable var model: DoctorModel

    var body: some View {
        // A click below the list chooses nothing: what was chosen stays.
        List(selection: Binding(get: { model.choice }, set: { if let choice = $0 { model.choice = choice } })) {
            ForEach(DoctorPrinter.Group.allCases, id: \.self) { group in
                let printers = model.printers(in: group)
                if !printers.isEmpty {
                    Section(group.title) {
                        ForEach(printers) { DoctorRow(printer: $0).tag(DoctorModel.Choice.printer($0.id)) }
                    }
                } else if group == .cards, model.hasNoCardPrinter {
                    Section(group.title) {
                        Label("None found", systemImage: "person.text.rectangle").foregroundStyle(.secondary).tag(DoctorModel.Choice.noCardPrinter)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Printers")
        .safeAreaInset(edge: .bottom, spacing: 0) { DoctorLookingBar(model: model) }
    }
}

private struct DoctorRow: View {
    let printer: DoctorPrinter

    var body: some View {
        let status = printer.status
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(printer.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Image(systemName: status.severity.symbolName).foregroundStyle(status.severity.color).imageScale(.small).accessibilityHidden(true)
                    Text(status.words).foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.caption)
            }
        } icon: {
            Image(systemName: printer.symbolName).accessibilityHidden(true)
        }
        .padding(.vertical, 3)
        .help(printer.name)
        .accessibilityElement(children: .combine)
    }
}

/// Under the list: a spinner while it looks, and otherwise when it last did.
private struct DoctorLookingBar: View {
    let model: DoctorModel

    var body: some View {
        HStack(spacing: 6) {
            if model.isLooking {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Checking…")
            } else if let date = model.lastLooked {
                Text("Checked at \(date.formatted(date: .omitted, time: .shortened))")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(height: 20)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

extension PrinterFinding.Severity {
    var color: Color {
        switch self {
        case .good: .green
        case .note: .blue
        case .warning: .orange
        case .problem: .red
        }
    }
}
