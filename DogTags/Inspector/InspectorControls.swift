import AppKit
import DogTagsKit
import SwiftUI

// Controls the inspector's sections share, the card inspector's too: colors for SwiftUI, `FillEditor` and
// `LengthField`. The fields and pop-ups they're built from are in `InspectorFields.swift`, the gradient editor in
// `InspectorGradientEditor.swift`.

extension RGBAColor {
    /// The color for SwiftUI.
    var swiftUIColor: Color { Color(cgColor: cgColor) }

    /// A SwiftUI color in sRGB terms, kept to 8 bits a channel as designs store it.
    init?(_ color: Color) {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self = RGBAColor(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent,
                         alpha: converted.alphaComponent)
    }
}

/// Edits a fill: none, a color, a linear or radial gradient, or a hologram's look, chosen from a pop-up. A color has a color well. A
/// gradient has a bar of its stops (drag one to move it, click the bar to add one), buttons to add and remove stops,
/// ready-made blends, the chosen stop's color and place, and the gradient's angle (linear) or center (radial). A hologram's look has
/// its colors and its texture. Rows of a form.
///
/// The binding is set continuously while a color, stop, angle or center is dragged, so callers decide how to record
/// undo (`editContinuously`, say). `beginDrag` is called as each drag of a stop, angle or center begins, and `endEdit`
/// as each ends and around each change made at once (a kind chosen, a stop added or taken away), so a caller can keep
/// a drag's changes together in undo and separate changes apart. (Without `beginDrag`, `endEdit` is called as a drag
/// begins too.)
struct FillEditor: View {
    let title: String
    /// Nil when the selected layers' fills differ: shown as "Mixed" until a kind is chosen for all of them.
    private let fill: Binding<Fill?>
    var allowsNone = true
    private let endEdit: @MainActor () -> Void
    private let beginDrag: (@MainActor () -> Void)?

    /// The gradient stop being edited.
    @State private var selectedStop = 0

    init(title: String, fill: Binding<Fill>, allowsNone: Bool = true, endEdit: @escaping @MainActor () -> Void = {},
         beginDrag: (@MainActor () -> Void)? = nil) {
        self.init(title: title, commonFill: Binding(get: { fill.wrappedValue },
                                                    set: { if let new = $0 { fill.wrappedValue = new } }),
                  allowsNone: allowsNone, endEdit: endEdit, beginDrag: beginDrag)
    }

    /// For a fill the selected layers may not share: nil shows as "Mixed".
    init(title: String, commonFill: Binding<Fill?>, allowsNone: Bool = true, endEdit: @escaping @MainActor () -> Void = {},
         beginDrag: (@MainActor () -> Void)? = nil) {
        self.title = title
        fill = commonFill
        self.allowsNone = allowsNone
        self.endEdit = endEdit
        self.beginDrag = beginDrag
    }

    var body: some View {
        let current = fill.wrappedValue
        LabeledContent(title) {
            HStack(spacing: 6) {
                kindPicker(current)
                if case .solid? = current {
                    ColorPicker(title, selection: colorBinding, supportsOpacity: true)
                        .labelsHidden()
                }
            }
        }
        if let current, let gradient = current.gradient {
            let fill = fill, isRadial = InspectorFillKind(current) == .radial
            InspectorGradientEditor(gradient: Binding(get: { fill.wrappedValue?.gradient ?? gradient },
                                                      set: { fill.wrappedValue = isRadial ? .radialGradient($0) : .linearGradient($0) }),
                                    isRadial: isRadial, selection: $selectedStop, endEdit: endEdit, beginDrag: beginDrag)
        }
        if case let .iridescent(shine)? = current {
            let fill = fill
            InspectorHologramEditor(shine: Binding(get: { if case let .iridescent(now)? = fill.wrappedValue { now } else { shine } },
                                                   set: { fill.wrappedValue = .iridescent($0) }),
                                    endEdit: endEdit, beginDrag: beginDrag)
        }
    }

    private func kindPicker(_ current: Fill?) -> some View {
        let fill = fill, endEdit = endEdit
        let kinds: [InspectorFillKind] = (allowsNone || current == Fill.none ? [.noFill] : []) + [.color, .linear, .radial, .hologram]
        return Picker(title, selection: Binding(get: { fill.wrappedValue.map(InspectorFillKind.init) },
                                                set: { kind in
                                                    guard let kind, kind != fill.wrappedValue.map(InspectorFillKind.init) else { return }
                                                    endEdit()
                                                    fill.wrappedValue = InspectorGradients.fill(fill.wrappedValue, as: kind)
                                                    endEdit()
                                                })) {
            if current == nil { Text("Mixed").tag(InspectorFillKind?.none) }
            ForEach(kinds, id: \.self) { kind in
                Text(kind.title).tag(InspectorFillKind?.some(kind))
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private var colorBinding: Binding<Color> {
        let fill = fill
        return Binding(get: { (fill.wrappedValue?.representativeColor ?? .black).swiftUIColor },
                       set: { if let color = RGBAColor($0) { fill.wrappedValue = .solid(color) } })
    }
}

/// A color well for a color the selected layers may not share. When they differ, "Mixed" shows beside it and the well
/// shows the first layer's color as a place to start from; a color chosen in it goes to all of them. A form row.
struct InspectorColorWell: View {
    let title: String
    let selection: Binding<Color>
    let isMixed: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if isMixed {
                    Text("Mixed")
                        .foregroundStyle(.secondary)
                }
                // In the same place whether "Mixed" shows or not, so the color panel it opened stays tied to it once
                // the colors match.
                ColorPicker(title, selection: selection, supportsOpacity: true)
                    .labelsHidden()
            }
        }
    }
}

/// A length in the window's units (millimeters or inches), stored in millimeters: a number field showing the unit's
/// symbol, with a stepper that moves to the next half millimeter or thirty-second of an inch (or less: `isFine`). A typed length is
/// applied on Return or when the field loses focus, and may name its own unit ("1 in", "25 mm", "2 cm", "72 pt"); the
/// stepper applies each step at once. A form row, with its title beside it, or `captioned()`.
struct LengthField: View {
    let title: String
    /// Nil when the selected layers differ: shown empty ("Mixed").
    private let millimeters: Binding<Double?>
    let unit: LengthUnit
    /// What may be typed, in millimeters.
    private var range: ClosedRange<Double> = -10_000...10_000
    /// For small lengths, which half millimeters are too much for: the stepper moves by a tenth, or by five thousandths of an inch.
    private var isFine = false
    private var isCaptioned = false

    init(title: String, millimeters: Binding<Double>, unit: LengthUnit) {
        self.init(title: title, commonMillimeters: Binding(get: { millimeters.wrappedValue },
                                                           set: { if let value = $0 { millimeters.wrappedValue = value } }),
                  unit: unit)
    }

    /// For a length the selected layers may not share (nil shows as "Mixed"), kept within `range` millimeters.
    init(title: String, commonMillimeters: Binding<Double?>, unit: LengthUnit, range: ClosedRange<Double> = -10_000...10_000, isFine: Bool = false) {
        self.title = title
        millimeters = commonMillimeters
        self.unit = unit
        self.range = range
        self.isFine = isFine
    }

    /// The field with its title as a small caption under it, for fields side by side.
    func captioned() -> LengthField {
        var field = self
        field.isCaptioned = true
        return field
    }

    var body: some View {
        let millimeters = millimeters, unit = unit
        let field = InspectorNumberField(
            title: title,
            value: Binding(get: { millimeters.wrappedValue.map(unit.value(fromMillimeters:)) },
                           set: { millimeters.wrappedValue = $0.map(unit.millimeters(from:)) }),
            suffix: " " + unit.symbol,
            step: isFine ? (unit == .millimeters ? 0.1 : 0.005) : unit == .millimeters ? 0.5 : 1.0 / 32,
            range: unit.value(fromMillimeters: range.lowerBound)...unit.value(fromMillimeters: range.upperBound),
            decimals: unit == .millimeters ? 2 : 3,
            fieldWidth: isCaptioned ? 76 : 80,
            parse: { InspectorNumbers.length(from: $0, in: unit) })
        if isCaptioned {
            InspectorCaptioned(title) { field }
        } else {
            LabeledContent(title) { field }
        }
    }
}
