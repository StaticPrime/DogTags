import AppKit
import DogTagsKit
import SwiftUI

/// Printing people again, from Print History.
struct PrintAgainRequest {
    enum Way { case badges, directly, sheets }
    let people: Set<RecordID>
    let sides: OutputSides?
    let way: Way
}

/// File ▸ Print History: each print on the left, newest first, and the people in it on the right.
struct PrintHistorySheet: View {
    @Bindable var model: PrintHistoryModel
    let printAgain: (PrintAgainRequest) -> Void
    let close: () -> Void
    @State private var isAskingToMark = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Print History").font(.headline).accessibilityAddTraits(.isHeader)
                Text("What’s been sent to a printer from this badge. macOS can’t tell whether each card came out right.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.isEmpty {
                ContentUnavailableView("Nothing Printed Yet", systemImage: "printer",
                                       description: Text("People’s badges are listed here once they’ve been sent to a printer."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 12) {
                    prints.frame(width: 250)
                    people
                }
            }
            buttons
        }
        .padding(20)
        .frame(minWidth: 640, idealWidth: 700, maxWidth: 1000, minHeight: 360, idealHeight: 430, maxHeight: 800)
        .confirmationDialog(model.markQuestion.title, isPresented: $isAskingToMark) {
            Button("Mark as Not Printed") { model.markChosenAsNotPrinted() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.markQuestion.detail)
        }
    }

    private var prints: some View {
        // The list's own selection can be nothing at all; everyone is an item like the prints.
        List(selection: Binding(get: { PrintListItem(job: model.shownJob) }, set: { if let item = $0 { model.shownJob = item.job } })) {
            row("Everyone Printed", model.peopleCount == 1 ? "1 person" : "\(model.peopleCount.formatted()) people").tag(PrintListItem(job: nil))
            Section("Prints") {
                ForEach(model.jobs) { job in
                    row(PrintHistoryModel.title(of: job), model.detail(of: job)).tag(PrintListItem(job: job.id))
                }
            }
        }
        .listStyle(.bordered)
        .accessibilityLabel("Prints")
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(detail)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var people: some View {
        VStack(spacing: 8) {
            TextField("Search", text: $model.search, prompt: Text("Search for a name")).textFieldStyle(.roundedBorder)
            Table(model.people, selection: $model.selection) {
                TableColumn("Name") { person in
                    Text(person.name).foregroundStyle(person.isGone ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                }
                TableColumn(model.shownJob == nil ? "Last Sent to a Printer" : "Sent to the Printer") { person in
                    Text(person.isGone ? "No longer in this badge" : person.date.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary).lineLimit(1)
                        .help(person.date.formatted(date: .long, time: .shortened))
                }
                .width(min: 150, ideal: 175)
            }
            .tableStyle(.bordered(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: RecordID.self) { clicked in
                // The rows clicked needn't be the ones selected.
                let gone = clicked.isSubset(of: Set(model.people.filter(\.isGone).map(\.id)))
                Button("Print Badges…") { choose(clicked, then: .badges) }.disabled(gone)
                Button("Print Directly…") { choose(clicked, then: .directly) }.disabled(gone)
                Button("Print on Sheets…") { choose(clicked, then: .sheets) }.disabled(gone)
                Divider()
                Button("Mark as Not Printed…") {
                    model.selection = clicked
                    isAskingToMark = true
                }
                .disabled(clicked.isEmpty)
            }
            .overlay {
                if model.people.isEmpty { Text("No one with that name").foregroundStyle(.secondary) }
            }
            .accessibilityLabel("People")
        }
    }

    private var buttons: some View {
        HStack {
            if !model.isEmpty {
                Button("Mark as Not Printed…") { isAskingToMark = true }.disabled(model.chosen.isEmpty)
                    .help("For cards that jammed or came out wrong: they’ll count as Not Yet Printed again")
                Text(model.note).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer()
            if !model.isEmpty {
                Menu("Print Again") {
                    Button("Print Badges…") { ask(.badges) }
                    Button("Print Directly…") { ask(.directly) }
                    Button("Print on Sheets…") { ask(.sheets) }
                }
                .fixedSize()
                .disabled(model.printable.isEmpty)
                .help("Print the people chosen again, or everyone in the print when no one is")
            }
            Button("Done", action: close).keyboardShortcut(.defaultAction)
                // Escape closes it too: a button has only one shortcut.
                .background { Button("Done", action: close).keyboardShortcut(.cancelAction).focusable(false).opacity(0).accessibilityHidden(true) }
        }
    }

    private func choose(_ clicked: Set<RecordID>, then way: PrintAgainRequest.Way) {
        model.selection = clicked
        ask(way)
    }

    private func ask(_ way: PrintAgainRequest.Way) { printAgain(model.request(way)) }

    /// Shows the history. `printAgain` is called as the sheet goes.
    @discardableResult
    static func present(on window: NSWindow, document: BadgeDocument, printAgain: @escaping (PrintAgainRequest) -> Void) -> (sheet: PhotoSheet, model: PrintHistoryModel) {
        let model = PrintHistoryModel(document: document)
        let sheet = PhotoSheet.present(on: window, title: "Print History") { close in
            PrintHistorySheet(model: model, printAgain: { request in
                close()
                printAgain(request)
            }, close: close)
        }
        sheet.window.styleMask.insert(.resizable)
        return (sheet, model)
    }
}

/// What the list of prints has selected: a print, or everyone.
private struct PrintListItem: Hashable { let job: UUID? }
