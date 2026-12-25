import AppKit
import DogTagsKit
import SwiftUI

// Form rows that several sections use: a percentage with a slider, an angle with a dial, which variation something is, and a font.

/// A fraction shown as a percentage, with a slider and a field to type in. A drag of the slider is one undo step, when `beginDrag` and
/// `endEdit` keep it together. A form row.
struct InspectorPercentRow: View {
    let title: String
    /// Nil when the selected layers differ: the field shows "Mixed".
    let value: Binding<Double?>
    /// Where the slider stands while they differ.
    let start: Double
    var range: ClosedRange<Double> = 0...1
    var beginDrag: @MainActor () -> Void = {}
    var endEdit: @MainActor () -> Void = {}

    var body: some View {
        let value = value, start = min(max(start, range.lowerBound), range.upperBound), beginDrag = beginDrag, endEdit = endEdit
        LabeledContent(title) {
            HStack(spacing: 6) {
                // Each drag is an undo step of its own, however soon after the last one it begins and however long
                // the pointer rests on the way.
                Slider(value: Binding(get: { value.wrappedValue ?? start }, set: { value.wrappedValue = InspectorNumbers.rounded($0, decimals: 2) }),
                       in: range, onEditingChanged: { editing in if editing { beginDrag() } else { endEdit() } })
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(title)
                    .accessibilityValue(value.wrappedValue.map { "\(InspectorNumbers.whole($0 * 100))%" } ?? "Mixed")
                InspectorNumberField(title: title,
                                     value: Binding(get: { value.wrappedValue.map { $0 * 100 } }, set: { value.wrappedValue = $0.map { $0 / 100 } }),
                                     suffix: "%", step: 1, range: range.lowerBound * 100...range.upperBound * 100, decimals: 0, fieldWidth: 48, showsStepper: false)
            }
        }
    }
}

/// An angle in degrees, clockwise from pointing right: a dial, and a field to type in. A form row.
struct InspectorAngleRow: View {
    let title: String
    /// What the dial is called for VoiceOver, where the title alone doesn't say what turns.
    var dialTitle: String?
    /// Nil when the selected layers differ.
    let degrees: Binding<Double?>
    var beginDrag: @MainActor () -> Void = {}
    var endEdit: @MainActor () -> Void = {}

    var body: some View {
        let degrees = degrees
        LabeledContent(title) {
            HStack(spacing: 6) {
                InspectorAngleDial(title: dialTitle ?? title, degrees: degrees.wrappedValue, onBegin: beginDrag, onChange: { degrees.wrappedValue = $0 }, onEnd: endEdit)
                InspectorNumberField(title: title, value: Binding(get: { degrees.wrappedValue }, set: { degrees.wrappedValue = $0.map(Layer.normalized) }),
                                     suffix: "°", step: 15, range: -360...360, decimals: 1, fieldWidth: 54)
            }
        }
    }
}

/// Which of its many variations a pattern or a texture is: a button for the next one, and its number, which makes the same one again on any badge.
/// A form row.
struct InspectorVariationRow: View {
    /// Nil when the selected layers differ.
    let number: Binding<Double?>
    let another: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button("Another Variation", action: another)
            Spacer(minLength: 0)
            InspectorNumberField(title: "Variation number", value: number, step: 1, range: InspectorVariations.range, decimals: 0, fieldWidth: 72, showsStepper: false)
        }
        .help("Each number is a variation of its own. The same number always makes the same one.")
    }
}

enum InspectorVariations {
    /// What may be typed. A file can hold any whole number.
    static let range: ClosedRange<Double> = 0...999_999_999

    static func next(after seed: Int) -> Int { seed &+ 1 }

    /// A number typed, or nil for one that isn't whole enough to be one.
    static func seed(_ number: Double) -> Int? { Int(exactly: min(max(number, range.lowerBound), range.upperBound).rounded()) }
}

/// The font family and typeface of layers with type in them: form rows.
struct InspectorFontRows: View {
    let target: InspectorTarget
    let read: @MainActor (Layer) -> FontSpec?
    let write: @MainActor (inout Layer, FontSpec) -> Void

    var body: some View {
        let target = target, read = read, write = write, family = target.shared { read($0)?.family }
        InspectorFontFamilyPicker(family: family, ids: target.ids) { family in
            target.edit("Change Font") { layer in
                guard let font = read(layer) else { return }
                write(&layer, FontSpec(name: InspectorFonts.member(of: family, like: font.name) ?? font.name, family: family, size: font.size))
            }
        }
        .equatable()
        if let family {
            typefacePicker(family)
        }
    }

    private func typefacePicker(_ family: String) -> some View {
        let target = target, read = read, write = write
        let members = InspectorFonts.members(of: family)
        let name = target.shared { read($0)?.name }
        var names = members.map(\.name)
        if let name, !names.contains(name) { names.insert(name, at: 0) }
        return InspectorPopUp(title: "Typeface", value: name, choices: names, label: { name in members.first { $0.name == name }?.face ?? name }) { name in
            target.edit("Change Font") { layer in
                guard var font = read(layer) else { return }
                font.name = name
                write(&layer, font)
            }
        }
    }
}

extension InspectorTarget {
    /// For `endEdit` in the controls that are dragged.
    var endEdit: @MainActor () -> Void { { [controller] in controller.stopContinuousEdit() } }
    /// For `beginDrag` in them.
    var beginDrag: @MainActor () -> Void { { [controller] in controller.beginContinuousGesture() } }

    /// A fill the layers share, for a `FillEditor`. Nil when they differ.
    func fill(_ actionName: String, key: String, read: @escaping @MainActor (Layer) -> Fill?, write: @escaping @MainActor (inout Layer, Fill) -> Void) -> Binding<Fill?> {
        let target = self
        return Binding(get: { target.shared { read($0) } },
                       set: { fill in
                           guard let fill else { return }
                           target.editContinuously(actionName, key: key) { write(&$0, fill) }
                       })
    }
}
