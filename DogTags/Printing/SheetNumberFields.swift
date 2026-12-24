import DogTagsKit
import SwiftUI

/// A whole number, typed or stepped. It counts as it's typed, so a button clicked right after uses it; text that isn't a number
/// in range changes nothing, and goes back to the number when the field is left.
struct WholeNumberField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 52
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField(title, text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: width)
                .focused($isFocused)
            Stepper(title, value: $value, in: range).labelsHidden()
        }
        .onAppear { text = String(value) }
        .onChange(of: text) { _, typed in
            if let number = Self.number(from: typed, in: range), number != value { value = number }
        }
        .onChange(of: value) { _, new in
            if Self.number(from: text, in: range) != new { text = String(new) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { text = String(value) }
        }
    }

    static func number(from text: String, in range: ClosedRange<Int>) -> Int? {
        guard let number = InspectorNumbers.number(from: text), let whole = Int(exactly: number), range.contains(whole) else { return nil }
        return whole
    }
}

/// A short field for a number kept as it's typed, with its unit after it.
struct MeasurementField: View {
    let title: String
    @Binding var text: String
    let unit: String
    /// What VoiceOver reads, when the title needs its row to make sense.
    var spokenTitle: String?

    var body: some View {
        HStack(spacing: 4) {
            TextField(title, text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 58)
                .accessibilityLabel(spokenTitle ?? title)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }
}
