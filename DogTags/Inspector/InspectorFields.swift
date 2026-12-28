import AppKit
import DogTagsKit
import SwiftUI

// The fields, toggles and pop-ups the inspector's sections are built from. Each shows what the selected layers share;
// when they differ it shows that ("Mixed", an empty field, a switch with a dash) until a value is chosen for all.

/// Where text typed into a field goes once it's applied (the binding, or the action, in place when the typing began),
/// kept with how many times the badge had been reverted then: text typed before a Revert is dropped, not applied to
/// the badge read back.
struct InspectorTyping<Target> {
    let target: Target
    private weak var state: EditorState?
    private let reloads: Int

    init(_ target: Target, state: EditorState?) {
        self.target = target
        self.state = state
        reloads = state?.reloads ?? 0
    }

    /// Whether the badge has been reverted since the typing began.
    var isOutdated: Bool { (state?.reloads ?? reloads) != reloads }
}

/// A number typed into a field with its unit after it ("12 pt", "50%"), and a stepper beside it.
///
/// A typed value is applied on Return or when the field loses focus, through the binding the typing started with, so
/// it reaches the layers it was typed for even if the selection has changed since. A value typed and not applied yet
/// when the badge is reverted is dropped. The stepper applies each step at once, so callers record changes as one
/// continuous edit. When the value is mixed the stepper is off.
struct InspectorNumberField: View {
    let title: String
    @Binding var value: Double?
    var suffix = ""
    var step = 1.0
    var range: ClosedRange<Double> = -100_000...100_000
    var decimals = 1
    var fieldWidth: CGFloat = 64
    var showsStepper = true
    /// Reads what was typed; by default a plain number, anything after it ignored.
    var parse: (@MainActor (String) -> Double?)?

    @State private var text = ""
    /// The binding a typed value goes to: the one in place when typing began.
    @State private var pending: InspectorTyping<Binding<Double?>>?
    @FocusState private var isFocused: Bool
    /// The window's state, which counts the times the badge has been reverted.
    @Environment(EditorState.self) private var editorState: EditorState?

    var body: some View {
        HStack(spacing: 3) {
            TextField(title, text: $text, prompt: value == nil ? Text("Mixed") : nil)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: fieldWidth)
                .focused($isFocused)
                .onSubmit(commit)
            if showsStepper {
                Stepper(title, onIncrement: { stepBy(1) }, onDecrement: { stepBy(-1) })
                    .labelsHidden()
                    .disabled(value == nil)
            }
        }
        .onAppear { text = display(value) }
        .onChange(of: value) { _, new in
            if pending == nil { text = display(new) }
        }
        .onChange(of: text) { _, new in
            if isFocused, pending == nil, new != display(value) { pending = InspectorTyping($value, state: editorState) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        // Reverted: what was typed is dropped, and the field shows what the badge has.
        .onChange(of: editorState?.reloads) {
            pending = nil
            text = display(value)
        }
        .onDisappear(perform: commit)
    }

    private func display(_ value: Double?) -> String {
        value.map { InspectorNumbers.format($0, decimals: decimals) + suffix } ?? ""
    }

    private func clamped(_ number: Double) -> Double {
        min(max(number, range.lowerBound), range.upperBound)
    }

    private func commit() {
        guard let typing = pending else { return }
        pending = nil
        // A field with a reader of its own takes only what that reads: a length field turns down "10+5". What was
        // typed before the badge was reverted is dropped.
        let typed: Double? = if let parse { parse(text) } else { InspectorNumbers.number(from: text) }
        guard !typing.isOutdated, let typed else {
            text = display(value)
            return
        }
        let number = clamped(typed)
        typing.target.wrappedValue = number
        text = display(value ?? number)
    }

    /// Moves to the next whole step up or down, so 12.3 steps to 12.5 and then 13 in half steps.
    private func stepBy(_ direction: Double) {
        guard let current = value else { return }
        let steps = current / step
        let next = direction > 0 ? (floor(steps + 1e-9) + 1) * step : (ceil(steps - 1e-9) - 1) * step
        let number = clamped(InspectorNumbers.rounded(next, decimals: max(decimals, 3)))
        pending = nil
        value = number
        text = display(value ?? number)
    }
}

/// Text applied when Return is pressed or the field loses focus, to the layers selected when the typing began. Text
/// not applied yet when the badge is reverted is dropped.
///
/// With `fields`, a menu under it puts one of them in the text, at the insertion point while it's being typed in and
/// otherwise at the end, and applies it at once.
struct InspectorTextField: View {
    let title: String
    /// What the layers share; nil when it differs between them.
    let value: String?
    var isMultiline = false
    /// When false, an empty entry puts the old text back.
    var allowsEmpty = true
    /// The badge's fields, for text that can name them; nil for text that can't.
    var fields: [DataField]?
    /// Whether that menu is a small one beside the text, for a list of them.
    var hasMenuBeside = false
    let commit: @MainActor (String) -> Void

    @State private var text = ""
    @State private var pending: InspectorTyping<@MainActor (String) -> Void>?
    @FocusState private var isFocused: Bool
    @State private var typing = FieldTyping()
    /// The window's state, which counts the times the badge has been reverted.
    @Environment(EditorState.self) private var editorState: EditorState?

    var body: some View {
        if let fields {
            let layout = hasMenuBeside ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            layout {
                if hasMenuBeside {
                    // One under another, the texts begin at the same place.
                    Text(title).frame(width: 62, alignment: .leading).accessibilityHidden(true)
                    textField.labelsHidden().multilineTextAlignment(.leading)
                } else {
                    textField
                }
                InsertFieldMenu(choices: InsertFieldChoice.choices(for: fields), beside: hasMenuBeside ? title : nil, insert: insert)
                    // Layers with different texts have no one place for it.
                    .disabled(value == nil && pending == nil)
            }
            .background(WindowReader { typing.window = $0 })
            .onChange(of: isFocused) { _, focused in typing.setActive(focused) }
            .onDisappear { typing.setActive(false) }
        } else {
            textField
        }
    }

    private var textField: some View {
        TextField(title, text: $text, prompt: value == nil ? Text("Mixed") : nil,
                  axis: isMultiline ? .vertical : .horizontal)
            .lineLimit(isMultiline ? 2...6 : 1...1)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onSubmit(save)
            .onAppear { text = value ?? "" }
            .onChange(of: value) { _, new in
                if pending == nil { text = new ?? "" }
            }
            .onChange(of: text) { _, new in
                if isFocused, pending == nil, new != (value ?? "") { pending = InspectorTyping(commit, state: editorState) }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { save() }
            }
            // Reverted: what was typed is dropped, and the field shows what the badge has.
            .onChange(of: editorState?.reloads) {
                pending = nil
                text = value ?? ""
            }
            .onDisappear(perform: save)
    }

    private func insert(_ words: String) {
        if isFocused, typing.insert(words) {
            // Once the text has it. What's typed goes on from there.
            DispatchQueue.main.async { save() }
        } else {
            commit(FieldTyping.appending(words, to: text))
        }
    }

    private func save() {
        guard let typing = pending else { return }
        pending = nil
        if typing.isOutdated || (!allowsEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            text = value ?? ""
            return
        }
        typing.target(text)
    }
}

/// A switch for a setting each selected layer has on or off: it shows a dash when they differ, and clicking it turns
/// the setting on (or off) for all of them in one step.
struct InspectorToggle: View {
    let title: String
    /// One for each selected layer.
    let values: [Bool]
    let set: @MainActor (Bool) -> Void

    var body: some View {
        let set = set
        // Toggling sets every source in turn: the first applies the change to all the layers, which leaves nothing
        // for the rest to change, so it's one undo step.
        let sources = values.map { value in Binding(get: { value }, set: { set($0) }) }
        Toggle(title, sources: sources, isOn: \.self)
    }
}

/// A pop-up of choices that shows "Mixed" when the selected layers differ.
struct InspectorPopUp<Value: Hashable & Sendable>: View {
    let title: String
    let value: Value?
    let choices: [Value]
    let label: (Value) -> String
    let set: @MainActor (Value) -> Void

    var body: some View {
        let value = value, set = set
        Picker(title, selection: Binding(get: { value }, set: { if let new = $0, new != value { set(new) } })) {
            if value == nil { Text("Mixed").tag(Value?.none) }
            ForEach(choices, id: \.self) { choice in
                Text(label(choice)).tag(Value?.some(choice))
            }
        }
    }
}

/// A control with a small caption under it, for fields side by side ("X" and "Y").
struct InspectorCaptioned<Content: View>: View {
    let caption: String
    let content: Content

    init(_ caption: String, @ViewBuilder content: () -> Content) {
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 2) {
            content
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Reading and showing the numbers typed into the inspector.
enum InspectorNumbers {
    /// "12.5", "-3", "0.031": no more decimals than needed, with a point whatever the language, as the rulers show.
    static func format(_ value: Double, decimals: Int) -> String {
        var text = String(format: "%.\(decimals)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }

    /// A whole number as text ("300"), or a dash for a value that isn't a number or is too large to show as one, as a
    /// damaged file can hold.
    static func whole(_ value: Double) -> String {
        Int(exactly: value.rounded()).map(String.init) ?? "—"
    }

    static func rounded(_ value: Double, decimals: Int) -> Double {
        let scale = pow(10, Double(decimals))
        return (value * scale).rounded() / scale
    }

    /// The number at the start of `text` ("12.5 pt" is 12.5), with a comma taken as a decimal point; nil if there's
    /// none.
    static func number(from text: String) -> Double? {
        split(text)?.number
    }

    /// A length typed in `unit`, or in a unit named after it: "1 in", "1\"", "25.4 mm", "2.5 cm", "72 pt". In `unit`.
    /// Nil when anything else follows the number, as in "10 px" or "10+5", rather than reading just the 10.
    static func length(from text: String, in unit: LengthUnit) -> Double? {
        guard let (number, rest) = split(text) else { return nil }
        let millimetersPerUnit: Double
        switch rest.lowercased() {
        case "": return number
        case "mm", "millimeter", "millimeters": millimetersPerUnit = 1
        case "cm", "centimeter", "centimeters": millimetersPerUnit = 10
        case "in", "inch", "inches", "\"", "”", "″": millimetersPerUnit = Units.millimetersPerInch
        case "pt", "point", "points": millimetersPerUnit = Units.millimeters(fromPoints: 1)
        default: return nil
        }
        return unit.value(fromMillimeters: number * millimetersPerUnit)
    }

    /// The number at the start of `text`, and what follows it with spaces trimmed.
    private static func split(_ text: String) -> (number: Double, rest: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var digits = ""
        var rest = Substring(trimmed)
        for character in trimmed {
            let isSign = (character == "-" || character == "+" || character == "−") && digits.isEmpty
            // A period, a comma or the Arabic decimal separator.
            let isPoint = (character == "." || character == "," || character == "٫") && !digits.contains(".")
            if let digit = decimalDigit(character) {
                digits.append(String(digit))
            } else if isSign || isPoint {
                digits.append(isPoint ? "." : character == "−" ? "-" : character)
            } else {
                break
            }
            rest = rest.dropFirst()
        }
        guard let number = Double(digits), number.isFinite else { return nil }
        return (number, rest.trimmingCharacters(in: .whitespaces))
    }

    /// A decimal digit's value in any script (0–9, ٠–٩, ०–९ and the rest); nil for anything else, numerals that
    /// aren't decimal digits included.
    private static func decimalDigit(_ character: Character) -> Int? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
              scalar.properties.numericType == .decimal else { return nil }
        return character.wholeNumberValue
    }
}
