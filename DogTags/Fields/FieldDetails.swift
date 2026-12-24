import DogTagsKit
import SwiftUI

/// The chosen field in the Edit Fields sheet: its name, its kind, and what that kind needs.
struct FieldDetails: View {
    let model: FieldsSheetModel
    let field: DataField
    @FocusState private var nameIsFocused: Bool

    var body: some View {
        let id = field.id
        Form {
            Section {
                TextField("Name", text: Binding(get: { model.draft.field(id)?.name ?? "" }, set: { model.rename(id, to: $0) }))
                    .focused($nameIsFocused)
                if let problem = model.draft.nameProblems[id] { FieldNote(problem, isProblem: true) }
                Picker("Kind", selection: Binding(get: { field.kind }, set: { model.setKind($0, of: id) })) {
                    ForEach(FieldKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if let note = model.unreadNote(for: field) { FieldNote(note, isProblem: true) }
            } footer: {
                Text(Self.explanation(of: field.kind))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch field.kind {
            case .text, .picture: EmptyView()
            case .number, .date: Section { FieldFormatRows(model: model, field: field) }
            case .serial: SerialRows(model: model, field: field)
            case .computed: FormulaRows(model: model, field: field)
            }
            Section {
                Text(model.summary(of: field))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .onAppear { if model.nameRequests > 0 { focusName() } }
        .onChange(of: model.nameRequests) { focusName() }
    }

    private func focusName() {
        // Once the field is there to take the keyboard.
        DispatchQueue.main.async { nameIsFocused = true }
    }

    private static func explanation(of kind: FieldKind) -> String {
        switch kind {
        case .text: "Anything typed: a name, a title, a phone number."
        case .number: "A number that’s compared by its value. For ID numbers, choose Serial Number or Text, which keep zeros in front."
        case .date: "A day, typed or imported in any of the usual ways."
        case .picture: "A photo or a signature, shown on the card by a placeholder."
        case .serial: "A number given to each record as it’s added, counting up. It can be changed by hand."
        case .computed: "Worked out for each person, never typed."
        }
    }
}

/// A line under a setting: something to know, or something to put right.
struct FieldNote: View {
    let text: String
    let isProblem: Bool

    init(_ text: String, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
    }

    var body: some View {
        if isProblem {
            Label {
                Text(text)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Problem")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How a date or a number is written on the card: one of the usual ways, or a pattern typed.
private struct FieldFormatRows: View {
    let model: FieldsSheetModel
    let field: DataField
    /// Whether the pattern itself is shown to type in.
    @State private var isCustom: Bool

    private static let custom = "custom"

    init(model: FieldsSheetModel, field: DataField) {
        self.model = model
        self.field = field
        let isUsual = field.format.map { format in field.formatChoices().contains { $0.format == format } } ?? true
        _isCustom = State(initialValue: !isUsual)
    }

    var body: some View {
        let id = field.id, choices = field.formatChoices()
        Picker("Shown on the card as", selection: Binding(get: { isCustom ? Self.custom : field.format ?? "" }, set: { choose($0) })) {
            ForEach(choices) { choice in
                Text(choice.format == nil && !field.isDate ? "As it’s typed" : choice.example).tag(choice.id)
            }
            Divider()
            Text("Custom…").tag(Self.custom)
        }
        if isCustom {
            TextField("Pattern", text: Binding(get: { model.draft.field(id)?.format ?? "" }, set: { model.setFormat($0, of: id) }))
                .autocorrectionDisabled()
            FieldNote(field.isDate ? "Type d for the day, M for the month and y for the year: “d MMMM yyyy” is \(field.example(in: "d MMMM yyyy"))."
                : "Type 0 for a digit that’s always there and # for one that may be: “#,##0.00” is \(field.example(in: "#,##0.00")).")
        }
        if let problem = field.format == nil ? nil : model.draft.settingsProblem(of: id) { FieldNote(problem, isProblem: true) }
        if field.kind != .computed { FieldExampleRow(model: model, field: field) }
    }

    private func choose(_ choice: String) {
        isCustom = choice == Self.custom
        if !isCustom {
            model.setFormat(choice, of: field.id)
        } else if field.format == nil || ["short", "long"].contains(field.format) {
            // Something to start from.
            model.setFormat(field.isDate ? "MMM d, yyyy" : "#,##0", of: field.id)
        }
    }
}

/// What the card shows for someone.
private struct FieldExampleRow: View {
    let model: FieldsSheetModel
    let field: DataField

    var body: some View {
        let value = model.example(of: field)
        LabeledContent {
            Text(value.isEmpty ? "Nothing" : value)
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
                .lineLimit(3)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        } label: {
            Text("Example")
            if let name = model.personName { Text("For \(name)").lineLimit(1).truncationMode(.tail) }
        }
    }
}

/// How serial numbers are written, and the next one.
private struct SerialRows: View {
    let model: FieldsSheetModel
    let field: DataField

    var body: some View {
        let id = field.id, serial = field.serial ?? SerialFormat()
        Section {
            TextField("Prefix", text: text(\.prefix), prompt: Text("None"))
            TextField("Suffix", text: text(\.suffix), prompt: Text("None"))
            WholeNumberField(title: "Digits", value: serial.digits, range: FieldDraft.serialDigits, hasStepper: true) { digits in
                model.setSerial(id) { $0.digits = digits }
            }
            WholeNumberField(title: "Next number", value: serial.next, range: FieldDraft.serialNumbers, width: 120) { next in
                model.setSerial(id) { $0.next = next }
            }
            WholeNumberField(title: "Count by", value: serial.step, range: FieldDraft.serialSteps, hasStepper: true) { step in
                model.setSerial(id) { $0.step = step }
            }
            LabeledContent("The next record gets") { Text(serial.text(for: serial.next)).monospacedDigit().lineLimit(1).truncationMode(.middle) }
        }
        let missing = model.unnumberedCount(of: id)
        if missing > 0 {
            Section {
                Toggle(missing == 1 ? "Number the 1 record without one" : "Number the \(missing.formatted()) records without one",
                       isOn: Binding(get: { model.draft.numbered.contains(id) }, set: { model.setNumbered($0, id) }))
            } footer: {
                Text("Records that have a number keep it.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func text(_ part: WritableKeyPath<SerialFormat, String>) -> Binding<String> {
        let id = field.id
        return Binding(get: { model.draft.field(id)?.serial?[keyPath: part] ?? "" }, set: { new in model.setSerial(id) { $0[keyPath: part] = String(new.prefix(40)) } })
    }
}

/// What a computed field works out.
private struct FormulaRows: View {
    let model: FieldsSheetModel
    let field: DataField

    private enum Kind: CaseIterable {
        case today, dateAfter, combined

        var title: String {
            switch self {
            case .today: "The day it’s printed"
            case .dateAfter: "A time after a date"
            case .combined: "Combined text"
            }
        }

        init(_ formula: FieldFormula?) {
            self = switch formula {
            case .today?, nil: .today
            case .dateAfter?: .dateAfter
            case .combined?: .combined
            }
        }
    }

    var body: some View {
        let id = field.id
        Section {
            Picker("Works out", selection: Binding(get: { Kind(field.formula) }, set: { choose($0) })) {
                ForEach(Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            switch field.formula {
            case let .dateAfter(base, years, months, days)?:
                startPicker(base) { .dateAfter(field: $0, years: years, months: months, days: days) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Time after")
                    Spacer(minLength: 0)
                    span("Years", years) { .dateAfter(field: base, years: $0, months: months, days: days) }
                    span("Months", months) { .dateAfter(field: base, years: years, months: $0, days: days) }
                    span("Days", days) { .dateAfter(field: base, years: years, months: months, days: $0) }
                }
            case .combined?:
                CombinedTextRow(model: model, id: id)
            case .today?, nil:
                EmptyView()
            }
            if let problem = field.format == nil || !field.isDate ? model.draft.settingsProblem(of: id) : nil { FieldNote(problem, isProblem: true) }
            if field.isDate { FieldFormatRows(model: model, field: field).id(Kind(field.formula)) }
            FieldExampleRow(model: model, field: field)
        }
    }

    private func choose(_ kind: Kind) {
        guard kind != Kind(field.formula) else { return }
        let formula: FieldFormula
        switch kind {
        case .today: formula = .today
        case .dateAfter: formula = .dateAfter(field: model.draft.fields.first { $0.kind == .date }?.id, years: 1, months: 0, days: 0)
        case .combined: formula = .combined("")
        }
        model.setFormula(formula, of: field.id)
    }

    /// The date it's counted from: the day the badge is printed, or a date field.
    private func startPicker(_ base: FieldID?, formula: @escaping (FieldID?) -> FieldFormula) -> some View {
        let dates = model.draft.fields.filter { $0.isDate && $0.id != field.id }
        return Picker("After", selection: Binding(get: { base }, set: { model.setFormula(formula($0), of: field.id) })) {
            Text("The day it’s printed").tag(FieldID?.none)
            ForEach(dates) { Text($0.name).tag(FieldID?.some($0.id)) }
            // One it was set to that isn't a date, or is gone.
            if let base, !dates.contains(where: { $0.id == base }) {
                Text(model.draft.field(base)?.name ?? "Missing Field").tag(FieldID?.some(base))
            }
        }
    }

    private func span(_ title: String, _ value: Int, formula: @escaping (Int) -> FieldFormula) -> some View {
        VStack(spacing: 2) {
            WholeNumberField(title: title, value: value, range: FieldDraft.spans, width: 52, isLabeled: false) { model.setFormula(formula($0), of: field.id) }
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}

/// Text with other fields in it, and the menu that puts them there.
private struct CombinedTextRow: View {
    let model: FieldsSheetModel
    let id: FieldID
    @FocusState private var isFocused: Bool
    @State private var typing = FieldTyping()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Text", text: Binding(get: { text }, set: { model.setFormula(.combined($0), of: id) }), prompt: Text("{Last Name}, {First Name}"), axis: .vertical)
                .labelsHidden()
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .accessibilityLabel("Combined text")
            InsertFieldMenu(choices: InsertFieldChoice.choices(for: model.draft.fields, leavingOut: id), offersEditing: false) { token in
                guard !isFocused || !typing.insert(token) else { return }
                model.setFormula(.combined(FieldTyping.appending(token, to: text)), of: id)
            }
        }
        .background(WindowReader { typing.window = $0 })
        .onChange(of: isFocused) { _, focused in typing.setActive(focused) }
        .onDisappear { typing.setActive(false) }
    }

    private var text: String {
        if case let .combined(text)? = model.draft.field(id)?.formula { text } else { "" }
    }
}

/// A whole number typed into a form, applied as it's typed. Something that isn't one leaves the number as it was, and the
/// field shows it again when the typing ends.
struct WholeNumberField: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 60
    var hasStepper = false
    var isLabeled = true
    let set: (Int) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isLabeled { LabeledContent(title) { field } } else { field }
    }

    private var field: some View {
        HStack(spacing: 4) {
            TextField(title, text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: width)
                .focused($isFocused)
            if hasStepper {
                Stepper(title, onIncrement: { step(1) }, onDecrement: { step(-1) }).labelsHidden()
            }
        }
        .onAppear { text = String(value) }
        .onChange(of: text) { _, new in
            guard isFocused, let number = Self.number(from: new, in: range), number != value else { return }
            set(number)
        }
        .onChange(of: value) { _, new in
            if Self.number(from: text, in: range) != new { text = String(new) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { text = String(value) }
        }
    }

    private func step(_ direction: Int) {
        let next = min(max(value + direction, range.lowerBound), range.upperBound)
        set(next)
        text = String(next)
    }

    /// The number typed, kept to the range; nil when it isn't one. Digits of any script do, and separators between them are
    /// passed over.
    static func number(from text: String, in range: ClosedRange<Int>) -> Int? {
        var digits = ""
        for character in text.trimmingCharacters(in: .whitespaces) {
            if let digit = character.wholeNumberValue, digit < 10 { digits.append(String(digit)) } else if !",. '’\u{A0}\u{202F}".contains(character) { return nil }
        }
        guard !digits.isEmpty else { return nil }
        // More digits than a number holds is more than the range does.
        return min(max(Int(digits) ?? range.upperBound, range.lowerBound), range.upperBound)
    }
}
