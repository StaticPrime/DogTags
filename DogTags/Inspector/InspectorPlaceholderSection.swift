import DogTagsKit
import SwiftUI

/// Places for people's pictures: which field's they show, how a picture fills the frame, and its shape.
struct InspectorPlaceholderSection: View {
    let target: InspectorTarget
    let placeholders: [PlaceholderContent]
    let fields: [DataField]
    let units: LengthUnit

    /// What the Field pop-up offers.
    private enum Choice: Hashable {
        case field(FieldID), none, new, mixed
    }

    var body: some View {
        let target = target
        Section("Placeholder") {
            InspectorPopUp(title: "For a", value: target.shared { $0.placeholder?.kind }, choices: PlaceholderKind.allCases, label: \.title) { kind in
                target.edit("Change Placeholder") { layer in
                    guard var placeholder = layer.placeholder, placeholder.kind != kind else { return }
                    // The usual fit goes with the kind: a photo fills its place, and a signature is shown whole.
                    if placeholder.scaling == PlaceholderContent(kind: placeholder.kind).scaling { placeholder.scaling = PlaceholderContent(kind: kind).scaling }
                    placeholder.kind = kind
                    layer.placeholder = placeholder
                }
            }
            fieldPicker
            if placeholders.contains(where: { !isPicture($0.field) }) {
                FieldNote("Choose the field whose pictures go here.", isProblem: true)
            }
            InspectorPopUp(title: "Scaling", value: target.shared { $0.placeholder?.scaling }, choices: ImageScaling.allCases, label: \.title) { scaling in
                target.edit("Change Scaling") { $0.placeholder?.scaling = scaling }
            }
            InspectorPopUp(title: "Mask", value: target.shared { $0.placeholder?.mask }, choices: MaskShape.allCases, label: \.title) { mask in
                target.edit("Change Mask") { $0.placeholder?.mask = mask }
            }
            if placeholders.contains(where: { $0.mask == .roundedRectangle }) {
                LengthField(title: "Corner radius", commonMillimeters: cornerRadius, unit: units, range: 0...500)
            }
        }
    }

    private func isPicture(_ id: FieldID?) -> Bool { id.map { id in fields.contains { $0.id == id && $0.kind == .picture } } ?? false }

    private var fieldPicker: some View {
        let target = target, pictures = fields.filter { $0.kind == .picture }
        let shown = Set(target.current.compactMap(\.placeholder).map(\.field))
        let choice: Choice = shown.count > 1 ? .mixed : shown.first.flatMap { $0 }.flatMap { isPicture($0) ? .field($0) : nil } ?? .none
        return Picker("Field", selection: Binding(get: { choice }, set: { if $0 != choice { choose($0) } })) {
            if choice == .mixed { Text("Mixed").tag(Choice.mixed) }
            if choice == .none { Text("None").tag(Choice.none) }
            ForEach(pictures) { Text($0.name).tag(Choice.field($0.id)) }
            Divider()
            Text("New Field").tag(Choice.new)
        }
        .help("The field of each record that keeps the picture shown here")
    }

    private func choose(_ choice: Choice) {
        switch choice {
        case let .field(id): target.edit("Change Placeholder Field") { $0.placeholder?.field = id }
        case .new: InspectorPlaceholders.addField(for: target)
        case .none, .mixed: break
        }
    }

    private var cornerRadius: Binding<Double?> {
        target.number("Change Corner Radius", key: "placeholderCornerRadius",
                      read: { layer in layer.placeholder.flatMap { $0.mask == .roundedRectangle ? $0.maskCornerRadius : nil } },
                      write: { layer, radius in
                          guard var placeholder = layer.placeholder, placeholder.mask == .roundedRectangle else { return }
                          placeholder.maskCornerRadius = radius
                          layer.placeholder = placeholder
                      })
    }
}

enum InspectorPlaceholders {
    /// Adds a picture field to the badge and shows it in the target's placeholders, in one undo step.
    static func addField(for target: InspectorTarget) {
        let controller = target.controller, side = target.side, ids = target.ids
        guard controller.currentSide == side, let kind = target.current.first?.placeholder?.kind else { return }
        controller.perform("Add \(kind.title) Field", update: [.data, .content]) { design in
            let field = DataField(name: design.pictureFieldName(of: .newField(kind)), kind: .picture)
            design.data.fields.append(field)
            for id in ids { design[side].updateLayer(id: id) { $0.placeholder?.field = field.id } }
        }
    }
}
