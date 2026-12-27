import DogTagsKit
import SwiftUI

/// Where each column of a file or a database goes: a row for each with a few of its values, how rows find their records, and what importing
/// will do.
struct ImportSheet: View {
    let model: ImportSheetModel
    /// How tall the list of columns is.
    var listHeight = 220.0
    let done: () -> Void
    let cancel: () -> Void

    static let width = 640.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            tableChoice
            if let plan = model.plan {
                columnList(plan)
                rowChoice(plan)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: listHeight)
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                status.frame(maxWidth: .infinity, alignment: .leading)
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(model.buttonTitle, action: done).keyboardShortcut(.defaultAction).disabled(model.outcome == nil)
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }

    private var explanation: String {
        switch model.purpose {
        case .importing: "Choose the field each column goes into."
        case .linking: "Choose the field each column goes into. The \(model.file.database == nil ? "file" : "database") is read again only when you choose Refresh Records."
        case .remapping: "Check the field each column goes into, then refresh."
        }
    }

    // MARK: The table

    @ViewBuilder private var tableChoice: some View {
        HStack(spacing: 16) {
            if model.file.tables.count > 1 {
                Picker("Sheet:", selection: Binding(get: { model.tableIndex }, set: { model.choose(table: $0) })) {
                    ForEach(model.file.tables.indices, id: \.self) { index in
                        Text(model.file.tables[index].name.isEmpty ? "Sheet \(index + 1)" : model.file.tables[index].name).tag(index)
                    }
                }
                .frame(maxWidth: 280, alignment: .leading)
            }
            if model.file.asksForEncoding {
                Picker("Text:", selection: Binding(get: { model.encoding }, set: { if let encoding = $0 { model.choose(encoding: encoding) } })) {
                    ForEach(TableEncoding.allCases, id: \.self) { Text($0.title).tag(TableEncoding?.some($0)) }
                }
                .frame(maxWidth: 280, alignment: .leading)
                .help("How the file’s letters are stored. Choose another if names look wrong.")
                .accessibilityLabel("Text Encoding")
            }
            if model.asksAboutHeader {
                Toggle("First row is headings", isOn: Binding(get: { model.plan?.hasHeader ?? true }, set: { model.setHasHeader($0) }))
                    .disabled(model.plan == nil)
            }
            if let left = DatabaseNames.note(leftOut: model.file.skippedColumns) { FieldNote(left).lineLimit(2).help(left) }
            Spacer(minLength: 0)
            if let plan = model.plan { Text(ImportSummary.count(plan.rowCount, "row")).foregroundStyle(.secondary).monospacedDigit() }
        }
    }

    // MARK: Columns

    private func columnList(_ plan: ImportPlan) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(plan.columns) { column in
                    ImportColumnRow(column: column, fields: plan.data.fields, model: model)
                    if column.id != plan.columns.last?.id { Divider().padding(.leading, 10) }
                }
            }
        }
        .frame(height: listHeight)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
        .overlay {
            if plan.columns.isEmpty { Text("Nothing to Import").foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Columns")
    }

    // MARK: Rows

    @ViewBuilder private func rowChoice(_ plan: ImportPlan) -> some View {
        let key = Binding(get: { plan.key }, set: { key in model.edit { $0.key = key } })
        let removes = Binding(get: { plan.removesMissing }, set: { removes in model.edit { $0.removesMissing = removes } })
        VStack(alignment: .leading, spacing: 8) {
            if !model.purpose.isLink, !plan.data.records.isEmpty {
                Picker("Rows", selection: Binding(get: { plan.updates }, set: { updates in model.edit { $0.updates = updates } })) {
                    Text("Add every row as a new record").tag(false)
                    Text("Update the records there are, and add the rest").tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            if model.purpose.isLink || !plan.data.records.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Find each row’s record by:")
                        keyPicker(plan, key)
                    }
                    Toggle("Delete records that aren’t in the \(model.file.database == nil ? "file" : "database")", isOn: removes)
                }
                // Under the choice they're part of.
                .padding(.leading, model.purpose.isLink ? 0 : 20)
                .disabled(!plan.updates)
            }
        }
    }

    private func keyPicker(_ plan: ImportPlan, _ key: Binding<FieldID?>) -> some View {
        Picker("Match by", selection: key) {
            if plan.key == nil { Text("Choose a Field").tag(FieldID?.none) }
            ForEach(plan.keyChoices) { Text($0.name).tag(FieldID?.some($0.id)) }
        }
        .labelsHidden()
        .frame(maxWidth: 220)
        .fixedSize()
    }

    // MARK: What will happen

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let problem = model.problem {
                Text(problem)
            } else if let result = model.outcome?.result {
                Text(ImportSummary.forecast(result))
                if let first = result.warnings.first {
                    Label(result.warnings.count == 1 ? first : "\(first) And more like it.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(result.warnings.joined(separator: "\n"))
                }
            } else {
                Text("Working out what changes…").foregroundStyle(.secondary)
            }
            if let shared = model.plan?.sharedFields, !shared.isEmpty {
                Text("More than one column goes into \(shared.map { "“\($0.name)”" }.formatted(.list(type: .and))). The first with a value is used.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A column: its heading, a few of its values, and the field it goes into.
private struct ImportColumnRow: View {
    let column: ImportPlan.Column
    let fields: [DataField]
    let model: ImportSheetModel

    /// What the pop-up is set to.
    private enum Choice: Hashable {
        case nowhere
        case field(FieldID)
        case new(FieldKind)
    }

    private var choice: Choice {
        switch column.destination {
        case .nowhere: .nowhere
        case let .field(id): .field(id)
        case let .newField(field): .new(field.kind)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(column.title).lineLimit(1).truncationMode(.tail)
                Text(column.samples.isEmpty ? "Empty" : column.samples.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            .opacity(column.destination == .nowhere ? 0.55 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Picker("Field for \(column.title)", selection: Binding(get: { choice }, set: choose)) {
                    Text("Don’t Import").tag(Choice.nowhere)
                    let typed = fields.filter(\.kind.isTyped)
                    if !typed.isEmpty {
                        Section("Fields") {
                            ForEach(typed) { Text($0.name).tag(Choice.field($0.id)) }
                        }
                    }
                    Section("New Field") {
                        ForEach(ImportPlan.newKinds, id: \.self) { Text("New \($0.title) Field").tag(Choice.new($0)) }
                    }
                }
                .labelsHidden()
                .fillsWidth()
                if case let .newField(field) = column.destination {
                    TextField("Name of the New Field", text: Binding(get: { field.name }, set: { name in model.edit { $0.rename(column: column.id, to: name) } }))
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                }
            }
            .frame(width: 230, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func choose(_ choice: Choice) {
        model.edit { plan in
            switch choice {
            case .nowhere: plan.leaveOut(column: column.id)
            case let .field(id): plan.send(column: column.id, to: id)
            case let .new(kind): plan.send(column: column.id, toNewFieldOf: kind)
            }
        }
    }
}

private extension View {
    /// Makes a pop-up as wide as there's room for, where macOS can.
    @ViewBuilder func fillsWidth() -> some View {
        if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
    }
}
