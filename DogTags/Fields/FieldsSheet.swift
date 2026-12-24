import AppKit
import DogTagsKit
import SwiftUI

/// Data ▸ Edit Fields…: the badge's fields in order, and the chosen one's name, kind and settings.
struct FieldsSheet: View {
    @Bindable var model: FieldsSheetModel
    let done: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Edit Fields").font(.headline).accessibilityAddTraits(.isHeader)
                Text("What the badge keeps about each person. Text on the card shows a field by its name in braces, like {Full Name}.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 12) {
                FieldsList(model: model)
                    .frame(width: 210)
                Group {
                    if let field = model.field {
                        FieldDetails(model: model, field: field)
                            // A field's controls start fresh: nothing half typed for the last one carries over.
                            .id(field.id)
                    } else {
                        noField
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                if let id = model.draft.firstProblem, id != model.selection {
                    Button("Show the Field with a Problem") { model.selection = id }
                        .buttonStyle(.link)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.draft.canApply)
            }
        }
        .padding(20)
        .frame(width: 660, height: 424)
        .alert(questionTitle, isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.question = nil } }), presenting: model.question) { question in
            Button(Self.verb(for: question), role: .destructive) { model.answer(true) }
            Button("Cancel", role: .cancel) { model.answer(false) }
        } message: { question in
            switch question {
            case let .delete(_, detail), let .change(_, _, detail): Text(detail)
            }
        }
    }

    private var noField: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.text.rectangle").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("This badge has no fields").font(.headline)
            Text("Add one for everything that’s different on each person’s badge: a name, a title, a photo.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add the Usual Fields") { model.addUsualFields() }
                .help("Full Name, Job Title, ID Number and Photo")
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var questionTitle: String {
        func name(_ id: FieldID) -> String { model.draft.field(id)?.name.trimmingCharacters(in: .whitespaces) ?? "" }
        switch model.question {
        case let .delete(id, _)?: return "Delete the field “\(name(id))”?"
        case let .change(id, kind, _)?: return "Change “\(name(id))” to \(kind.title)?"
        case nil: return ""
        }
    }

    private static func verb(for question: FieldsSheetModel.Question) -> String {
        if case .delete = question { "Delete" } else { "Change" }
    }
}

extension FieldsSheet {
    /// Shows the sheet on `window`. `apply` gets the edited fields once the person is done, after the sheet has gone.
    @discardableResult
    static func present(on window: NSWindow, model: FieldsSheetModel, apply: @escaping (FieldDraft) -> Void) -> PhotoSheet {
        PhotoSheet.present(on: window, title: "Edit Fields") { close in
            FieldsSheet(model: model, done: {
                guard model.draft.canApply else { return }
                close()
                apply(model.draft)
            }, cancel: close)
        }
    }
}

/// The fields in order, with buttons to add, delete and move them. Rows can be dragged too.
private struct FieldsList: View {
    @Bindable var model: FieldsSheetModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $model.selection) {
                ForEach(model.draft.fields) { field in
                    row(field).tag(field.id)
                }
                .onMove { model.move(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .onDeleteCommand { model.deleteSelection() }
            .contextMenu(forSelectionType: FieldID.self) { ids in
                if let id = ids.first {
                    Button("Delete") {
                        model.selection = id
                        model.deleteSelection()
                    }
                    Divider()
                    Button("Move Up") { move(id, by: -1) }.disabled(id == model.draft.fields.first?.id)
                    Button("Move Down") { move(id, by: 1) }.disabled(id == model.draft.fields.last?.id)
                }
            }
            .accessibilityLabel("Fields")
            Divider()
            HStack(spacing: 2) {
                Menu {
                    ForEach(FieldKind.allCases, id: \.self) { kind in
                        Button { model.add(kind) } label: { Label(kind.title, systemImage: kind.symbolName) }
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 20, height: 18)
                } primaryAction: {
                    model.add()
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add a field. Hold for other kinds.")
                .accessibilityLabel("Add Field")
                button("minus", "Delete Field") { model.deleteSelection() }
                    .disabled(model.field == nil)
                Spacer()
                button("chevron.up", "Move Up") { model.moveSelection(by: -1) }
                    .disabled(!model.canMoveSelection(by: -1))
                button("chevron.down", "Move Down") { model.moveSelection(by: 1) }
                    .disabled(!model.canMoveSelection(by: 1))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
    }

    private func row(_ field: DataField) -> some View {
        let problem = model.draft.nameProblems[field.id], name = field.name.trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 4) {
            Label(name.isEmpty ? "No Name" : name, systemImage: field.kind.symbolName)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(name.isEmpty ? .secondary : .primary)
            Spacer(minLength: 0)
            if let problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(problem).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name.isEmpty ? "No name" : name, field.kind.title, problem].compactMap(\.self).joined(separator: ", "))
    }

    private func move(_ id: FieldID, by offset: Int) {
        model.selection = id
        model.moveSelection(by: offset)
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 20, height: 18).contentShape(Rectangle()) }
            .help(title)
            .accessibilityLabel(title)
    }
}
