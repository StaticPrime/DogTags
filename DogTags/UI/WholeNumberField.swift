import SwiftUI

/// A whole number typed into a form, applied as it's typed. Something that isn't one leaves the number as it was, and the
/// field shows it again when the typing ends.
struct WholeNumberField: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let width: CGFloat
    let hasStepper: Bool
    let isLabeled: Bool
    let set: (Int) -> Void

    init(title: String, value: Int, range: ClosedRange<Int>, width: CGFloat = 60, hasStepper: Bool = false, isLabeled: Bool = true,
         set: @escaping (Int) -> Void) {
        self.title = title
        self.value = value
        self.range = range
        self.width = width
        self.hasStepper = hasStepper
        self.isLabeled = isLabeled
        self.set = set
    }

    /// A field and its stepper, with its label beside it left to the caller.
    init(title: String, value: Binding<Int>, range: ClosedRange<Int>, width: CGFloat = 52) {
        self.init(title: title, value: value.wrappedValue, range: range, width: width, hasStepper: true, isLabeled: false) { value.wrappedValue = $0 }
    }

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

    /// The number typed, kept to the range; nil when it isn't a whole one. Digits of any script do, and separators between
    /// thousands are passed over.
    static func number(from text: String, in range: ClosedRange<Int>, locale: Locale = .current) -> Int? {
        guard !text.contains(locale.decimalSeparator ?? ".") else { return nil }
        var digits = ""
        for character in text.trimmingCharacters(in: .whitespaces) {
            if let digit = character.wholeNumberValue, digit < 10 { digits.append(String(digit)) } else if !",. '’\u{A0}\u{202F}".contains(character) { return nil }
        }
        guard !digits.isEmpty else { return nil }
        // More digits than a number holds is more than the range does.
        return min(max(Int(digits) ?? range.upperBound, range.lowerBound), range.upperBound)
    }
}
