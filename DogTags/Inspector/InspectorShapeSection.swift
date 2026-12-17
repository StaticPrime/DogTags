import DogTagsKit
import SwiftUI

/// Shapes: their kind and its corners or points, the fill, and the outline.
struct InspectorShapeSection: View {
    let target: InspectorTarget
    let shapes: [ShapeContent]
    let units: LengthUnit

    var body: some View {
        let target = target
        let kinds = Set(shapes.map(\.kind))
        Section("Shape") {
            InspectorPopUp(title: "Shape", value: target.shared { $0.shape?.kind }, choices: ShapeKind.allCases,
                           label: \.title) { kind in
                target.edit("Change Shape") { layer in
                    guard var shape = layer.shape else { return }
                    shape.kind = kind
                    // A line is all outline: give it one, or it can't be seen.
                    if kind == .line, shape.stroke == nil {
                        shape.stroke = Stroke(color: shape.fill.representativeColor ?? .black, width: 1)
                    }
                    layer.shape = shape
                }
            }
            if kinds.contains(.roundedRectangle) {
                LengthField(title: "Corner radius", commonMillimeters: cornerRadius, unit: units, range: 0...500)
            }
            if kinds.contains(.star) {
                LabeledContent("Points") { sidesField(of: .star, title: "Points") }
            }
            if kinds.contains(.polygon) {
                LabeledContent("Sides") { sidesField(of: .polygon, title: "Sides") }
            }
            if kinds != [.line] {
                FillEditor(title: "Fill", commonFill: fillBinding, endEdit: { [controller = target.controller] in controller.stopContinuousEdit() },
                           beginDrag: { [controller = target.controller] in controller.beginContinuousGesture() })
            }
            strokeRows
        }
    }

    /// The corner radius of the rounded rectangles; other shapes keep theirs.
    private var cornerRadius: Binding<Double?> {
        target.number("Change Corner Radius", key: "cornerRadius",
                      read: { layer in layer.shape.flatMap { $0.kind == .roundedRectangle ? $0.cornerRadius : nil } },
                      write: { layer, radius in
                          guard var shape = layer.shape, shape.kind == .roundedRectangle else { return }
                          shape.cornerRadius = radius
                          layer.shape = shape
                      })
    }

    private func sidesField(of kind: ShapeKind, title: String) -> some View {
        InspectorNumberField(title: title,
                             value: target.number(kind == .star ? "Change Points" : "Change Sides", key: kind.rawValue, read: { layer in
                                 layer.shape.flatMap { $0.kind == kind ? Double($0.sides) : nil }
                             }, write: { layer, value in
                                 guard var shape = layer.shape, shape.kind == kind else { return }
                                 shape.sides = Int(value.rounded())
                                 layer.shape = shape
                             }),
                             step: 1, range: 3...64, decimals: 0, fieldWidth: 48)
    }

    private var fillBinding: Binding<Fill?> {
        let target = target
        return Binding(get: { target.shared { $0.shape?.fill } },
                       set: { fill in
                           guard let fill else { return }
                           target.editContinuously("Change Fill", key: "fill") { $0.shape?.fill = fill }
                       })
    }

    @ViewBuilder private var strokeRows: some View {
        let target = target
        InspectorToggle(title: "Stroke", values: shapes.map { $0.stroke != nil }) { on in
            target.edit(on ? "Add Stroke" : "Remove Stroke") { layer in
                guard var shape = layer.shape else { return }
                shape.stroke = on ? shape.stroke ?? Stroke(color: .black, width: 1) : nil
                layer.shape = shape
            }
        }
        if shapes.contains(where: { $0.stroke != nil }) {
            target.colorWell("Stroke color", actionName: "Change Stroke", key: "strokeColor", read: { $0.shape?.stroke?.color },
                             write: { layer, color in layer.shape?.stroke?.color = color })
            LabeledContent("Stroke width") {
                InspectorNumberField(title: "Stroke width",
                                     value: target.number("Change Stroke", key: "strokeWidth", read: { $0.shape?.stroke?.width },
                                                          write: { layer, width in layer.shape?.stroke?.width = width }),
                                     suffix: " pt", step: 0.25, range: 0...100, decimals: 2)
            }
            InspectorPopUp(title: "Dash", value: target.shared { $0.shape?.stroke?.dash }, choices: DashStyle.allCases,
                           label: \.title) { dash in
                target.edit("Change Stroke") { $0.shape?.stroke?.dash = dash }
            }
        }
    }
}
