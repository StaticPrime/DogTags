import DogTagsKit
import SwiftUI

/// What every layer has: its name, how see-through it is, how it blends with what's under it, a shadow, and whether
/// it's hidden or locked.
struct InspectorLayerSection: View {
    let target: InspectorTarget

    var body: some View {
        let layers = target.layers
        let plural = layers.count > 1
        Section("Layer") {
            if target.isSingle, let layer = layers.first {
                InspectorTextField(title: "Name", value: layer.name, allowsEmpty: false) { name in
                    target.edit("Rename Layer") { $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
            } else {
                LabeledContent("Selected", value: "\(layers.count) layers")
            }
            opacityRow
            InspectorPopUp(title: "Blend mode", value: target.shared { $0.blendMode }, choices: DogTagsKit.BlendMode.allCases,
                           label: \.title) { mode in
                target.edit("Change Blend Mode") { $0.blendMode = mode }
            }
            InspectorToggle(title: "Shadow", values: layers.map { $0.shadow != nil }) { on in
                target.edit(on ? "Add Shadow" : "Remove Shadow") { $0.shadow = on ? $0.shadow ?? Shadow() : nil }
            }
            if layers.contains(where: { $0.shadow != nil }) {
                shadowRows
            }
            HStack(spacing: 16) {
                InspectorToggle(title: "Hidden", values: layers.map(\.isHidden)) { on in
                    target.edit(on ? (plural ? "Hide Layers" : "Hide Layer") : (plural ? "Show Layers" : "Show Layer")) {
                        $0.isHidden = on
                    }
                }
                InspectorToggle(title: "Locked", values: layers.map(\.isLocked)) { on in
                    target.edit(on ? (plural ? "Lock Layers" : "Lock Layer") : (plural ? "Unlock Layers" : "Unlock Layer")) {
                        $0.isLocked = on
                    }
                }
            }
        }
    }

    private var opacityRow: some View {
        let target = target
        let opacity = target.number("Change Opacity", key: "opacity", read: { $0.opacity }, write: { $0.opacity = $1 })
        return LabeledContent("Opacity") {
            HStack(spacing: 6) {
                // Each drag is an undo step of its own, however soon after the last one it begins and however long
                // the pointer rests on the way.
                Slider(value: Binding(get: { opacity.wrappedValue ?? target.layers.first?.opacity ?? 1 },
                                      set: { opacity.wrappedValue = InspectorNumbers.rounded($0, decimals: 2) }),
                       in: 0...1, onEditingChanged: { editing in
                           if editing {
                               target.controller.beginContinuousGesture()
                           } else {
                               target.controller.stopContinuousEdit()
                           }
                       })
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel("Opacity")
                InspectorNumberField(title: "Opacity",
                                     value: Binding(get: { opacity.wrappedValue.map { $0 * 100 } },
                                                    set: { opacity.wrappedValue = $0.map { $0 / 100 } }),
                                     suffix: "%", step: 1, range: 0...100, decimals: 0, fieldWidth: 48, showsStepper: false)
            }
        }
    }

    /// The shadow's color, offset and blur, for the layers that have one.
    @ViewBuilder private var shadowRows: some View {
        let target = target
        target.colorWell("Shadow color", actionName: "Change Shadow", key: "shadowColor", read: { $0.shadow?.color },
                         write: { layer, color in layer.shadow?.color = color })
        // A plain row rather than `LabeledContent`, which would put the fields on a line of their own.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Offset")
            Spacer(minLength: 0)
            InspectorCaptioned("X") {
                InspectorNumberField(title: "Shadow X offset",
                                     value: target.number("Change Shadow", key: "shadowX", read: { $0.shadow?.offsetX },
                                                          write: { layer, value in layer.shadow?.offsetX = value }),
                                     suffix: " pt", step: 0.5, range: -100...100, decimals: 1, fieldWidth: 50)
            }
            InspectorCaptioned("Y") {
                InspectorNumberField(title: "Shadow Y offset",
                                     value: target.number("Change Shadow", key: "shadowY", read: { $0.shadow?.offsetY },
                                                          write: { layer, value in layer.shadow?.offsetY = value }),
                                     suffix: " pt", step: 0.5, range: -100...100, decimals: 1, fieldWidth: 50)
            }
        }
        LabeledContent("Blur") {
            InspectorNumberField(title: "Shadow blur",
                                 value: target.number("Change Shadow", key: "shadowBlur", read: { $0.shadow?.blur },
                                                      write: { layer, value in layer.shadow?.blur = value }),
                                 suffix: " pt", step: 0.5, range: 0...100, decimals: 1)
        }
    }
}
