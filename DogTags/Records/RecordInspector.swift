import AppKit
import DogTagsKit
import SwiftUI

/// The inspector while records are selected in the sidebar: their values, each with a control for its kind. With several records
/// it shows what they share, and changes go to all of them.
struct RecordInspector: View {
    let controller: DesignController
    @State private var typing: RecordTyping
    @FocusState private var focused: FieldID?

    init(controller: DesignController) {
        self.controller = controller
        _typing = State(initialValue: RecordTyping(controller: controller))
    }

    var body: some View {
        let _ = controller.state.revision
        let shown = RecordInspectorShown(controller)
        Form {
            Section {
                RecordInspectorHeading(shown: shown)
            }
            if shown.fields.isEmpty {
                noFields
            } else {
                Section("Fields") {
                    ForEach(shown.fields) { field in
                        RecordFieldRow(controller: controller, shown: shown, field: field, typing: typing, focused: $focused)
                    }
                }
            }
            if !shown.problems.isEmpty {
                Section("Problems") {
                    ForEach(shown.problems, id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Going on to other records keeps the same fields, so the keyboard stays where it is.
        .onChange(of: shown.ids) { _, _ in
            typing.finish()
            focusIfAsked(shown)
            // Typing replaces what's there, as it does on coming to a field with Tab.
            if focused != nil { DispatchQueue.main.async { (controller.badgeWindow?.window?.firstResponder as? NSTextView)?.selectAll(nil) } }
        }
        // The first key can come before SwiftUI says where the keyboard is.
        .onChange(of: focused) { if focused != typing.field { typing.finish() } }
        .onChange(of: RecordFocusRequest.shared.record, initial: true) { focusIfAsked(shown) }
        .onChange(of: controller.state.reloads) { typing.finish() }
        .onDisappear { typing.finish() }
    }

    private func focusIfAsked(_ shown: RecordInspectorShown) {
        guard shown.records.count == 1, let first = shown.fields.first(where: { $0.kind.isTyped && $0.kind != .serial }) ?? shown.fields.first(where: \.kind.isTyped),
              RecordFocusRequest.shared.take(for: shown.records[0].id) else { return }
        // Once the field is there.
        DispatchQueue.main.async { DispatchQueue.main.async { focused = first.id } }
    }

    private var noFields: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("This badge has no fields yet. Fields are what it keeps about each person, such as a name, a photo or an ID number.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Edit Fields…") { controller.badgeWindow?.tryToPerform(#selector(BadgeCommands.dtEditFields(_:)), with: nil) }
            }
        }
    }
}

/// What the inspector shows of the records selected.
struct RecordInspectorShown {
    let fields: [DataField]
    let records: [BadgeRecord]
    let ids: Set<RecordID>
    let data: BadgeData
    /// Who it is, or how many.
    let title: String
    let subtitle: String
    /// What would print wrong for the one record.
    let problems: [String]

    init(_ controller: DesignController) {
        data = controller.data
        fields = data.fields
        records = controller.selectedRecords
        ids = controller.state.selectedRecordIDs
        let history = controller.document?.history ?? PrintHistory()
        if records.count == 1 {
            title = data.title(of: records[0])
            let place = (data.index(ofRecord: records[0].id) ?? 0) + 1
            let printed = history.lastPrinted(records[0].id).map { "Printed \($0.formatted(date: .abbreviated, time: .shortened))" }
            subtitle = ["\(place) of \(data.records.count)", printed].compactMap(\.self).joined(separator: " · ")
            problems = Self.withoutRepeats(controller.design.problems(for: records[0], assets: controller.assets).map(\.message))
        } else {
            title = "\(records.count) Records"
            subtitle = "Changes go to all of them."
            problems = []
        }
    }

    private static func withoutRepeats(_ messages: [String]) -> [String] {
        var seen = Set<String>()
        return messages.filter { seen.insert($0).inserted }
    }

    /// The value the records share; nil when they differ.
    func shared(_ field: DataField) -> String? {
        guard let first = records.first else { return "" }
        guard field.kind == .computed else {
            let value = first[field.id]
            return records.allSatisfy { $0[field.id] == value } ? value : nil
        }
        // Working a value out takes longer: past a few hundred records, they're taken to differ.
        guard records.count <= 300 else { return nil }
        let value = data.displayValue(of: field, in: first)
        return records.allSatisfy { data.displayValue(of: field, in: $0) == value } ? value : nil
    }
}

private struct RecordInspectorHeading: View {
    let shown: RecordInspectorShown

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(shown.title).font(.headline).lineLimit(2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            Text(shown.subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// One field of the records selected: its name, and a control for its kind under it.
private struct RecordFieldRow: View {
    let controller: DesignController
    let shown: RecordInspectorShown
    let field: DataField
    let typing: RecordTyping
    @FocusState.Binding var focused: FieldID?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).accessibilityHidden(field.kind.isTyped)
            switch field.kind {
            case .text, .number, .date: typedField
            case .serial: serialField
            case .computed: computedValue
            case .picture: RecordPictureControl(controller: controller, shown: shown, field: field)
            }
        }
        .padding(.vertical, 1)
    }

    private var typedField: some View {
        RecordTextField(field: field, value: shown.shared(field), ids: shown.ids, typing: typing, focused: $focused)
    }

    /// Several people never get one number.
    @ViewBuilder private var serialField: some View {
        if shown.records.count == 1 {
            typedField
            if let serial = field.serial {
                Text("Next: \(serial.text(for: serial.next))").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Multiple Values").foregroundStyle(.secondary)
        }
    }

    private var computedValue: some View {
        let value = shown.shared(field)
        return Text(value.map { $0.isEmpty ? "Empty" : $0 } ?? "Multiple Values")
            .foregroundStyle(value?.isEmpty == false ? .primary : .secondary)
            .textSelection(.enabled)
            .help("Worked out from the other fields")
            .accessibilityLabel(field.name)
            .accessibilityValue(value ?? "Multiple Values")
    }
}

/// A value typed in a field: text, a number, or a date, which also has a calendar. What's typed is kept as it is, and marked when it
/// isn't the number or date it should be.
struct RecordTextField: View {
    let field: DataField
    /// What the records share; nil when they differ.
    let value: String?
    let ids: Set<RecordID>
    let typing: RecordTyping
    @FocusState.Binding var focused: FieldID?
    @State private var text = ""
    @State private var showsCalendar = false

    var body: some View {
        HStack(spacing: 4) {
            TextField(field.name, text: Binding(get: { text }, set: take), prompt: value == nil ? Text("Multiple Values") : nil, axis: .vertical)
                .lineLimit(1...5)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: field.id)
                .onSubmit { typing.finish() }
            if field.kind == .date { calendarButton }
        }
        .onAppear { text = RecordValues.shown(value ?? "", kind: field.kind) }
        // Other records' value, even while it's typed in.
        .onChange(of: ids) { text = RecordValues.shown(value ?? "", kind: field.kind) }
        .onChange(of: value) { _, new in
            // While it's typed in, only a change from elsewhere (Undo, say) shows: "12/24/26" isn't made "Dec 24, 2026" yet.
            // Undo can also give several records back the values of their own.
            guard focused != field.id || new == nil || RecordValues.stored(text, kind: field.kind) != new else { return }
            text = RecordValues.shown(new ?? "", kind: field.kind)
        }
        .onChange(of: focused) { old, _ in
            if old == field.id { text = RecordValues.shown(value ?? (text.isEmpty ? "" : RecordValues.stored(text, kind: field.kind)), kind: field.kind) }
        }
        if let problem = focused == field.id ? nil : RecordValues.problem(with: value ?? "", kind: field.kind) {
            Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
    }

    /// Takes in what's typed, with each key.
    private func take(_ new: String) {
        guard new != text else { return }
        text = new
        typing.type(RecordValues.stored(new, kind: field.kind), in: field, of: ids)
    }

    private var calendarButton: some View {
        Button { showsCalendar = true } label: { Image(systemName: "calendar") }
            .buttonStyle(.borderless)
            .help("Choose a date")
            .accessibilityLabel("Choose \(field.name)")
            .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
                RecordCalendar(value: value ?? "") { day in
                    text = RecordValues.shown(day, kind: .date)
                    typing.type(day, in: field, of: ids)
                    typing.finish()
                    showsCalendar = false
                }
            }
    }
}

/// A month to pick a day from, with Today and No Date.
struct RecordCalendar: View {
    let value: String
    let choose: (String) -> Void

    var body: some View {
        let day = BadgeData.storedDate(from: value).flatMap(RecordValues.date)
        VStack(spacing: 10) {
            DatePicker("Date", selection: Binding(get: { day ?? Date() }, set: { choose(RecordValues.day($0)) }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            HStack {
                Button("No Date") { choose("") }.disabled(value.isEmpty)
                Spacer()
                Button("Today") { choose(RecordValues.day(Date())) }
            }
        }
        .padding(12)
        .fixedSize()
    }
}

/// Values as the inspector shows them, and as records keep them.
enum RecordValues {
    static func shown(_ value: String, kind: FieldKind) -> String {
        if kind == .number { return BadgeData.shownNumber(from: value) ?? value }
        guard kind == .date, let date = BadgeData.storedDate(from: value).flatMap(date) else { return value }
        // As the card shows a date with no format of its own.
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .current
        let text = date.formatted(style)
        // A calendar whose dates don't read back the same shows the date as it's kept.
        return BadgeData.storedDate(from: text) == BadgeData.storedDate(from: value) ? text : value
    }

    /// What's typed as it's kept: a date as "2026-12-24", a number as "1250.5", and anything else, or one that can't be read,
    /// as it is.
    static func stored(_ typed: String, kind: FieldKind) -> String { BadgeData.storedValue(from: typed, kind: kind) }

    /// What's wrong with a value as it's kept, if anything is.
    static func problem(with value: String, kind: FieldKind) -> String? {
        guard value.contains(where: { !$0.isWhitespace }) else { return nil }
        switch kind {
        case .number: return BadgeData.shownNumber(from: value) == nil ? "This isn’t a number." : nil
        case .date: return BadgeData.storedDate(from: value) == nil ? "This isn’t a date." : nil
        case .text, .serial, .picture, .computed: return nil
        }
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Noon on a day kept as "2026-12-24".
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// The day a date is here, as "2026-12-24".
    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }
}
