import DogTagsKit
import SwiftUI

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
