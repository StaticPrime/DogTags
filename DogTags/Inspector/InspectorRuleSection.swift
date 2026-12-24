import DogTagsKit
import SwiftUI

/// Show When: whether layers are on everyone's badge, or only when a person's record says so ("Type is Visitor").
struct InspectorRuleSection: View {
    let target: InspectorTarget
    let fields: [DataField]

    /// When the layers show. Rules that differ only in how they're kept count as the same.
    private enum Mode: Hashable {
        case always, all, any, mixed

        var title: String {
            switch self {
            case .always: "Always"
            case .all: "When all of these are true"
            case .any: "When any of these is true"
            case .mixed: "Mixed"
            }
        }
    }

    var body: some View {
        let shared = InspectorRules.shared(by: target.current)
        Section("Show When") {
            if fields.isEmpty, shared == .some(nil) {
                Text("With fields, a layer can show for some people and not for others.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Edit Fields…") { NSApp.sendAction(#selector(BadgeCommands.dtEditFields(_:)), to: nil, from: nil) }
            } else {
                picker(shared)
                if case let .some(rule?) = shared {
                    ForEach(rule.conditions) { InspectorConditionRow(target: target, fields: fields, condition: $0) }
                    if rule.hasUnknownParts {
                        FieldNote("Part of this was made with a newer version of DogTags. This version can’t tell whose badge it’s for, so it’s left off whenever that part would decide. Choosing Always replaces it.",
                                  isProblem: true)
                    }
                    Button("Add Condition") { InspectorRules.addCondition(to: target, fields: fields) }
                        .disabled(fields.isEmpty)
                    if target.isSingle || !target.layers.isEmpty { InspectorRuleStatus(controller: target.controller, rule: rule) }
                }
            }
        }
    }

    private func picker(_ shared: VisibilityRule??) -> some View {
        let target = target, fields = fields
        let mode: Mode = switch shared {
        case nil: .mixed
        case .some(nil): .always
        case let .some(rule?): rule.match == .all ? .all : .any
        }
        return Picker("Show", selection: Binding(get: { mode }, set: { new in
            guard new != mode else { return }
            InspectorRules.setMatch(new == .all ? .all : new == .any ? .any : nil, of: target, fields: fields)
        })) {
            if mode == .mixed { Text(Mode.mixed.title).tag(Mode.mixed) }
            ForEach([Mode.always, .all, .any], id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
    }
}

/// One condition: a field, how it's compared and with what, and a button that takes it away.
private struct InspectorConditionRow: View {
    let target: InspectorTarget
    let fields: [DataField]
    let condition: RuleCondition

    var body: some View {
        let target = target, fields = fields, condition = condition, id = condition.id
        let field = fields.first { $0.id == condition.field }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("Field", selection: Binding(get: { condition.field }, set: { chosen in
                    if let field = fields.first(where: { $0.id == chosen }), chosen != condition.field, let index = InspectorRules.place(of: id, in: target) {
                        InspectorRules.setField(field, at: index, of: target)
                    }
                })) {
                    if field == nil { Text("Missing Field").tag(condition.field) }
                    ForEach(fields) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
                .accessibilityLabel("Field")
                Spacer(minLength: 0)
                Button { if let index = InspectorRules.place(of: id, in: target) { InspectorRules.removeCondition(at: index, from: target) } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove this condition")
                    .accessibilityLabel("Remove Condition")
            }
            Picker("Test", selection: Binding(get: { condition.test }, set: { test in InspectorRules.edit(target, id) { $0.test = test } })) {
                ForEach(InspectorRules.tests(for: field?.kind, including: condition.test), id: \.self) { test in
                    Text(InspectorRules.title(of: test, for: field)).tag(test)
                }
            }
            .labelsHidden()
            .accessibilityLabel("Test")
            // On a line of its own: names and dates need the width.
            if condition.test.needsValue {
                HStack(spacing: 6) {
                    InspectorTextField(title: "Value", value: InspectorRules.shownValue(condition.value, for: field, test: condition.test)) { typed in
                        InspectorRules.edit(target, id) { condition in
                            condition.value = InspectorRules.keptValue(typed, for: fields.first { $0.id == condition.field }, test: condition.test)
                        }
                    }
                    .labelsHidden()
                    if field?.kind != .picture {
                        InspectorRuleValues(controller: target.controller, field: condition.field) { value in
                            InspectorRules.edit(target, id) { $0.value = value }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A small menu of the values people have for a field, to choose one rather than type it.
private struct InspectorRuleValues: View {
    let controller: DesignController
    let field: FieldID
    let choose: (String) -> Void

    var body: some View {
        let _ = controller.state.revision
        let values = InspectorRules.values(of: field, in: controller.data)
        if !values.isEmpty {
            let shown = controller.data.field(id: field)
            Menu {
                ForEach(values, id: \.self) { value in
                    Button(InspectorRules.shownValue(value, for: shown)) { choose(value) }
                }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose a value from the records")
            .accessibilityLabel("Values from the Records")
        }
    }
}

/// Who the layer shows for: the person on the card, or how many of everyone.
private struct InspectorRuleStatus: View {
    let controller: DesignController
    let rule: VisibilityRule

    private struct Question: Equatable {
        var rule: VisibilityRule
        var data: BadgeData
    }
    @State private var answer: (count: Int, total: Int)?

    var body: some View {
        let _ = controller.state.revision
        let data = controller.data, question = Question(rule: rule, data: data)
        let words: String? = if let record = controller.shownRecord {
            (rule.isMet(by: record, in: data) ? "Shows for " : "Hidden for ") + data.title(of: record) + "."
        } else {
            answer.map { "Shows for \($0.count.formatted()) of \($0.total.formatted()) records." }
        }
        FieldNote(words ?? (data.records.isEmpty ? "It shows here until there are records to go by." : " "))
            .task(id: question) { await count(question) }
    }

    private func count(_ question: Question) async {
        guard !question.data.records.isEmpty else {
            answer = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let work = Task.detached(priority: .userInitiated) { question.rule.count(in: question.data) { Task.isCancelled } }
        let count = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled, let count { answer = (count, question.data.records.count) }
    }
}

/// The edits the Show When section makes, each to every layer it's about and each an undo step.
enum InspectorRules {
    /// The rule the layers share: nil when they differ, and a nil rule when they always show. A rule with no conditions left
    /// always shows its layer, but is kept so its next condition can be added.
    static func shared(by layers: [Layer]) -> VisibilityRule?? {
        guard let first = layers.first else { return .some(nil) }
        return layers.dropFirst().allSatisfy { isSame($0.rule, first.rule) } ? .some(first.rule) : nil
    }

    /// Whether two rules say the same, whatever their conditions' ids.
    static func isSame(_ first: VisibilityRule?, _ second: VisibilityRule?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        if first.hasUnknownParts || second.hasUnknownParts { return first == second }
        return first.match == second.match && first.conditions.elementsEqual(second.conditions) { $0.field == $1.field && $0.test == $1.test && $0.value == $1.value }
    }

    /// Shows the layers always (nil), or when all or any of their conditions are met. The first condition comes ready made; for
    /// layers whose rules differ, the first layer's go to all of them.
    static func setMatch(_ match: VisibilityRule.Match?, of target: InspectorTarget, fields: [DataField]) {
        guard let match else { return target.edit("Always Show") { $0.rule = nil } }
        var rule = target.current.lazy.compactMap(\.rule).first ?? VisibilityRule()
        rule.match = match
        if rule.conditions.isEmpty, let condition = newCondition(for: target, fields: fields) { rule.conditions = [condition] }
        guard !rule.conditions.isEmpty else { return }
        target.edit("Change Show When") { $0.rule = rule }
    }

    static func addCondition(to target: InspectorTarget, fields: [DataField]) {
        guard let condition = newCondition(for: target, fields: fields) else { return }
        target.edit("Add Condition") { $0.rule?.conditions.append(condition) }
    }

    /// Taking the last condition away shows the layers always, unless there's more to the rule than this version knows.
    static func removeCondition(at index: Int, from target: InspectorTarget) {
        target.edit("Remove Condition") { layer in
            guard var rule = layer.rule, rule.conditions.indices.contains(index) else { return }
            rule.conditions.remove(at: index)
            layer.rule = rule.conditions.isEmpty && !rule.hasUnknownParts ? nil : rule
        }
    }

    /// Where a condition is now in the layers' rules, by its place in the first of them that has it; nil once it's gone. It may
    /// have moved since a value was typed for it, as another was taken away.
    static func place(of condition: UUID, in target: InspectorTarget) -> Int? {
        target.current.lazy.compactMap { $0.rule?.conditions.firstIndex { $0.id == condition } }.first
    }

    /// Changes a condition wherever it is by now, and nothing when it's gone.
    static func edit(_ target: InspectorTarget, _ condition: UUID, _ change: (inout RuleCondition) -> Void) {
        if let index = place(of: condition, in: target) { edit(target, at: index, change) }
    }

    static func edit(_ target: InspectorTarget, at index: Int, _ change: (inout RuleCondition) -> Void) {
        target.edit("Change Condition") { layer in
            guard var rule = layer.rule, rule.conditions.indices.contains(index) else { return }
            change(&rule.conditions[index])
            layer.rule = rule
        }
    }

    /// A condition to start from: the field most like a choice (a type, a department), with the shown or first person's value.
    private static func newCondition(for target: InspectorTarget, fields: [DataField]) -> RuleCondition? {
        let data = target.controller.data
        let used = Set(target.current.compactMap(\.rule).flatMap(\.conditions).map(\.field))
        guard let field = fields.first(where: { isChoice($0, in: data) && !used.contains($0.id) }) ?? fields.first(where: { $0.kind == .text && !used.contains($0.id) })
            ?? fields.first(where: { $0.kind == .text }) ?? fields.first else { return nil }
        let value = startingValue(of: field, for: target)
        return RuleCondition(field: field.id, test: value.isEmpty ? .isNotEmpty : .equals, value: value)
    }

    /// Makes a condition about another field. The old one's value says nothing about it, so it starts from someone's.
    static func setField(_ field: DataField, at index: Int, of target: InspectorTarget) {
        let value = startingValue(of: field, for: target)
        edit(target, at: index) { condition in
            condition.field = field.id
            if !tests(for: field.kind).contains(condition.test) { condition.test = .isNotEmpty }
            condition.value = condition.test.needsValue ? value : ""
        }
    }

    /// The value the person on the card has for a field, or the first person who has one.
    private static func startingValue(of field: DataField, for target: InspectorTarget) -> String {
        let data = target.controller.data
        return target.controller.shownRecord.map { data.value(of: field, in: $0) } ?? values(of: field.id, in: data, limit: 1).first ?? ""
    }

    /// Whether people share the field's values: a department rather than a name.
    private static func isChoice(_ field: DataField, in data: BadgeData) -> Bool {
        guard field.kind == .text else { return false }
        let some = data.records.prefix(200).map { $0[field.id] }.filter { !$0.isEmpty }
        return some.count > 2 && Set(some).count * 2 <= some.count
    }

    /// The values a field has, each once, in the order the records have them. Computed ones are worked out for the first
    /// records only.
    static func values(of id: FieldID, in data: BadgeData, limit: Int = 25) -> [String] {
        guard let field = data.field(id: id), field.kind != .picture else { return [] }
        var seen = Set<String>(), values: [String] = []
        for record in data.records.prefix(field.kind == .computed ? 100 : 2_000) {
            let value = data.value(of: field, in: record)
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            values.append(value)
            if values.count == limit { break }
        }
        return values
    }

    // MARK: Words

    /// The tests that make sense for a kind of field.
    nonisolated static func tests(for kind: FieldKind?, including test: RuleTest? = nil) -> [RuleTest] {
        let tests: [RuleTest] = switch kind {
        case .picture: [.isNotEmpty, .isEmpty]
        case .number, .date: [.equals, .doesNotEqual, .isLessThan, .isGreaterThan, .isNotEmpty, .isEmpty]
        case .text, .serial, .computed, nil: RuleTest.allCases
        }
        return tests + (test.map { tests.contains($0) ? [] : [$0] } ?? [])
    }

    nonisolated static func title(of test: RuleTest, for field: DataField?) -> String {
        switch (test, field?.kind == .date || field?.isDate == true, field?.kind) {
        case (.isLessThan, true, _): "is before"
        case (.isGreaterThan, true, _): "is after"
        case (.isNotEmpty, _, .picture): "has a picture"
        case (.isEmpty, _, .picture): "has no picture"
        default: test.title
        }
    }

    /// A value as it's typed: whole dates and numbers the way the Mac writes them.
    nonisolated static func shownValue(_ value: String, for field: DataField?, test: RuleTest = .equals) -> String {
        guard comparesWhole(test) else { return value }
        if field?.kind == .number { return BadgeData.shownNumber(from: value) ?? value }
        guard let field, field.isDate, BadgeData.storedDate(from: value) == value else { return value }
        let date = DataField(name: field.name, kind: .date)
        return BadgeData(fields: [date]).displayValue(of: date, in: BadgeRecord(values: [date.id: value]))
    }

    /// A typed value as it's kept: whole dates and numbers as records keep them, so they mean the same on every Mac.
    nonisolated static func keptValue(_ typed: String, for field: DataField?, test: RuleTest) -> String {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let field, comparesWhole(test) else { return typed }
        return BadgeData.storedValue(from: typed, kind: field.isDate ? .date : field.kind)
    }

    /// Whether a test is about a whole value rather than some of its letters, which are kept and shown as they're typed.
    private nonisolated static func comparesWhole(_ test: RuleTest) -> Bool { [.equals, .doesNotEqual, .isLessThan, .isGreaterThan].contains(test) }
}
