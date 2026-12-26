import AppKit
import DogTagsKit
import SwiftUI

/// Printer Doctor's right side: the chosen printer, or what to do when there isn't one.
struct DoctorContent: View {
    let model: DoctorModel
    /// The window its sheets go on.
    let window: () -> NSWindow?

    var body: some View {
        Group {
            if model.lastLooked == nil {
                ProgressView("Looking at this Mac’s printers…")
            } else if let printer = model.shown {
                // Starts from the top, with its details closed, for each printer.
                DoctorDetail(printer: printer, host: model.host, actions: model.actions, window: window).id(printer.id)
            } else if model.printers.isEmpty {
                nothing("No Printers", "printer", "This Mac has no printers yet. Plug one in or add it in System Settings, then check again. "
                    + "Until then, badges can still be designed, and saved with File ▸ Export as PDF…")
            } else {
                nothing("No Card Printer", "person.text.rectangle", "Badges still print on the printers you have: File ▸ Print on Sheets… lays them out at their real size on "
                    + "paper, labels or badge stock, on any printer.\n\nTo print on plastic cards, plug a card printer in by USB and switch it on. If DogTags knows its maker, it’s "
                    + "listed here even before its driver is installed.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func nothing(_ title: String, _ symbol: String, _ detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(detail)
        } actions: {
            Button("Open Printers & Scanners") { model.actions.carryOut(.openPrinterSettings) }.help(PrinterFinding.Remedy.openPrinterSettings.help)
        }
    }
}

/// A printer: how it is, what was found and what to do about it, what it can do, a test card, and its driver.
private struct DoctorDetail: View {
    let printer: DoctorPrinter
    let host: PrinterHost
    let actions: DoctorActions
    let window: () -> NSWindow?
    @State private var showsDetails = false

    var body: some View {
        Form {
            Section { DoctorHeading(printer: printer) }
            Section("What DogTags Found") {
                ForEach(printer.findings) { finding in
                    DoctorFindingRow(finding: finding, maker: printer.profile.match?.maker.name) { actions.carryOut($0) }
                }
            }
            let abilities = printer.abilities(with: printer.choices)
            if !abilities.isEmpty {
                Section {
                    ForEach(abilities) { DoctorFactRow(fact: $0) }
                } header: {
                    Text("What It Can Do")
                } footer: {
                    if let evidence = printer.evidence { footnote(evidence) }
                }
            }
            if let direct = printer.direct { printDirectly(direct) }
            if !printer.isScanner { testCard }
            let details = printer.driverDetails(on: host)
            if !details.isEmpty {
                Section {
                    DoctorDisclosure(title: "Details", isExpanded: $showsDetails)
                    if showsDetails { ForEach(details) { DoctorFactRow(fact: $0) } }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// With DogTags' own driver, on whichever badge was in front, or a test card.
    private func printDirectly(_ direct: DirectPrinter) -> some View {
        let hasBadge = actions.hasBadge()
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("DogTags prints badges to it with a driver of its own, card by card, and nothing from its maker is needed.").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Print Directly…") { actions.printDirectly(direct) }.disabled(!hasBadge)
                        .help(hasBadge ? "Print the badge that’s open" : "Open a badge first")
                    Button("Print Test Card Directly…") { actions.printTestCardDirectly(direct, window()) }
                        .help("Choose how it prints, then print one card. It uses a card and some ribbon")
                }
                if !hasBadge { Text("Open a badge to print it.").font(.callout).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 2)
        } header: {
            Text("Print Directly")
        }
    }

    private var testCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(printer.isCardPrinter || printer.group == .notAdded || printer.model != nil
                    ? "A test card shows how the printer does with edges, colors, black, fine lines and small type. Printing it uses a card and some ribbon or ink."
                    : "If this printer takes cards, a test card shows how it does with edges, colors, black, fine lines and small type.")
                    .fixedSize(horizontal: false, vertical: true)
                // One that macOS doesn't have prints its test card directly.
                let isPrintedHere = printer.report.queue != nil || printer.direct == nil
                HStack {
                    if isPrintedHere {
                        Button("Print Test Card…") { actions.printTestCard(printer.printer, window()) }.disabled(printer.noTestCard != nil)
                            .help(printer.noTestCard ?? "Choose how it prints, then print one card")
                    }
                    Button("Save Test Card…") { actions.saveTestCard(printer, window()) }
                        .help("Save the card as a badge or a PDF")
                }
                if isPrintedHere, let reason = printer.noTestCard { Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 2)
        } header: {
            Text("Test Card")
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shows and hides the rows under it. A form's own disclosure group doesn't answer VoiceOver's press; a button does, and takes the keyboard.
private struct DoctorDisclosure: View {
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                Text(title)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

private struct DoctorHeading: View {
    let printer: DoctorPrinter

    var body: some View {
        let status = printer.status
        HStack(spacing: 14) {
            Image(systemName: printer.symbolName).font(.system(size: 30)).foregroundStyle(.secondary).frame(width: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(printer.name).font(.title2.weight(.semibold)).lineLimit(2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                if let kind = printer.kind { Text(kind).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Label {
                Text(status.words)
            } icon: {
                Image(systemName: status.severity.symbolName).foregroundStyle(status.severity.color)
            }
            .fontWeight(.medium)
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 4)
    }
}

/// Something that was found: what it is, why it matters, and a button for what to do.
private struct DoctorFindingRow: View {
    let finding: PrinterFinding
    let maker: String?
    let carryOut: (PrinterFinding.Remedy) -> Void
    @State private var wasCopied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: finding.severity.symbolName).foregroundStyle(finding.severity.color).font(.title3)
                .accessibilityLabel(finding.severity.title)
            VStack(alignment: .leading, spacing: 4) {
                // A note from the catalog is all title.
                Text(finding.title).fontWeight(finding.detail.isEmpty ? .regular : .semibold)
                if !finding.detail.isEmpty { Text(finding.detail).foregroundStyle(.secondary) }
                if case let .copyCommand(command) = finding.remedy { DoctorCommandText(command: command) }
                if let remedy = finding.remedy {
                    HStack {
                        Button(remedy.title(maker: maker)) {
                            carryOut(remedy)
                            if case .copyCommand = remedy { showCopied() }
                        }
                        .help(remedy.help)
                        if wasCopied { Label("Copied", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary).transition(.opacity) }
                    }
                    .padding(.top, 4)
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func showCopied() {
        AccessibilityNotification.Announcement("Command copied").post()
        withAnimation { wasCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { wasCopied = false }
        }
    }
}

/// A command in full, and what it does.
private struct DoctorCommandText: View {
    let command: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(command)
                .font(.callout.monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Command: \(command)")
            Text(DoctorCommand.explanation(of: command)).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

/// Something known about a printer, with each of several things on a line of its own.
private struct DoctorFactRow: View {
    let fact: DoctorFact

    var body: some View {
        LabeledContent(fact.title) {
            VStack(alignment: .trailing, spacing: 3) {
                ForEach(Array(fact.lines.enumerated()), id: \.offset) { Text($0.element).multilineTextAlignment(.trailing) }
            }
            .textSelection(.enabled)
        }
    }
}
