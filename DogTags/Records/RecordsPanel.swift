import AppKit
import DogTagsKit
import SwiftUI

/// The badge's records in the sidebar: a search field, the list, the file or database they're linked to if there is one, and Add and Delete.
struct RecordsPanel: View {
    let controller: DesignController
    @State private var model: RecordsListModel

    init(controller: DesignController) {
        self.controller = controller
        _model = State(initialValue: RecordsListModel(controller: controller))
    }

    var body: some View {
        let _ = controller.state.revision
        let rows = model.rows(), total = controller.data.records.count, selected = controller.state.selectedRecordIDs
        VStack(spacing: 0) {
            if total > 0 {
                RecordSearchField(text: $model.query)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            RecordsTable(model: model, rows: rows, selected: selected)
                .overlay {
                    if total == 0 {
                        RecordsEmptyView(controller: controller)
                    } else if rows.isEmpty {
                        Text("No Results").font(.title3).foregroundStyle(.secondary)
                    }
                }
            if let source = controller.data.source {
                Divider()
                LinkedRecordsStrip(controller: controller, source: source)
            }
            Divider()
            bottomBar(shown: rows.count, total: total, canDelete: !selected.isEmpty)
        }
        .onAppear {
            model.isShown()
            model.followShownRecord()
        }
        .onChange(of: controller.state.shownRecordID) { model.followShownRecord() }
    }

    private func bottomBar(shown: Int, total: Int, canDelete: Bool) -> some View {
        HStack(spacing: 2) {
            button("plus", "Add Record", help: "Add a record (⌘K)") { controller.badgeWindow?.dtAddRecord(nil) }
            button("minus", "Delete Records", help: "Delete the selected records") {
                controller.badgeWindow?.recordsDelete(controller.state.selectedRecordIDs)
            }
            .disabled(!canDelete)
            Spacer(minLength: 4)
            if total > 0 {
                Text(model.isSearching ? "\(shown) of \(total)" : total == 1 ? "1 record" : "\(total) records")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private func button(_ symbol: String, _ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(title)
    }
}

/// What the Records tab shows for a badge with none yet.
private struct RecordsEmptyView: View {
    let controller: DesignController

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.2")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("No records yet. Add the people this badge is for, or drop a spreadsheet here.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                Button { controller.badgeWindow?.dtAddRecord(nil) } label: { Text("Add Record").frame(maxWidth: .infinity) }
                Button { controller.badgeWindow?.dtImportRecords(nil) } label: { Text("Import Records…").frame(maxWidth: .infinity) }
            }
            .fixedSize()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The file or database the records are linked to, when it was last read, and Refresh.
private struct LinkedRecordsStrip: View {
    let controller: DesignController
    let source: LinkedSource

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.fileName).lineLimit(1).truncationMode(.middle)
                Text(LinkedFiles.status(of: source)).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .help(source.sheetName.map { "\(source.fileName), \($0)" } ?? source.fileName)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button { controller.badgeWindow?.dtRefreshLinkedFile(nil) } label: {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(source.database == nil ? "Read the file again (⌥⌘R)" : "Read the database again (⌥⌘R)")
            .accessibilityLabel("Refresh Records")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Refresh Records") { controller.badgeWindow?.dtRefreshLinkedFile(nil) }
            Button("Unlink Records") { controller.badgeWindow?.dtUnlinkFile(nil) }
        }
    }
}

/// The standard search field. Down Arrow goes on to the list.
struct RecordSearchField: NSViewRepresentable {
    @Binding var text: String
    var label = "Search Records"
    /// Takes the keyboard whenever this changes to something else than 0.
    var turn = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.setAccessibilityLabel(label)
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        guard context.coordinator.turn != turn else { return }
        context.coordinator.turn = turn
        if turn != 0 { field.takeKeyboardOnceShown() }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>?
        var turn = 0

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text?.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.moveDown(_:)) else { return false }
            control.window?.selectKeyView(following: control)
            return true
        }
    }
}
