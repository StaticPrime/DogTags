import AppKit
import DogTagsKit
import SwiftUI

// Controls the inspector's sections share.
//
// PLACEHOLDER (layer inspector worker): FillEditor edits only solid colors and LengthField is a plain number field.
// Keep these signatures: the card inspector uses them too.

extension RGBAColor {
    /// The color for SwiftUI.
    var swiftUIColor: Color { Color(cgColor: cgColor) }

    /// A SwiftUI color in sRGB terms, kept to 8 bits a channel as designs store it.
    init?(_ color: Color) {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self = RGBAColor(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent,
                         alpha: converted.alphaComponent).quantized
    }
}

/// Edits a fill: none, a color, or a gradient.
struct FillEditor: View {
    let title: String
    @Binding var fill: Fill
    var allowsNone = true

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { fill.representativeColor?.swiftUIColor ?? .clear },
            set: { if let color = RGBAColor($0) { fill = .solid(color) } }
        ))
    }
}

/// A length in the window's units (millimeters or inches), stored in millimeters.
struct LengthField: View {
    let title: String
    @Binding var millimeters: Double
    let unit: LengthUnit

    var body: some View {
        TextField(title, value: Binding(get: { unit.value(fromMillimeters: millimeters) },
                                        set: { millimeters = unit.millimeters(from: $0) }),
                  format: .number.precision(.fractionLength(0...2)))
    }
}
