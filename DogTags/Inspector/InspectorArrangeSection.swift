import AppKit
import DogTagsKit
import SwiftUI

/// Where the selected layers are: their position and size, their angle, and flipping them.
///
/// One layer shows its own frame (before it's turned). Several layers, or a group, show the box around them all as
/// they're drawn; changing it moves and scales each layer within it.
struct InspectorArrangeSection: View {
    let target: InspectorTarget
    let units: LengthUnit
    @Binding var constrainsProportions: Bool

    /// The layers as they were when the dial began turning, so groups turn from where they started.
    @State private var turnStart: [LayerID: Layer]?

    var body: some View {
        let isLocked = target.isLocked
        Section {
            Group {
                HStack(alignment: .top, spacing: 10) {
                    LengthField(title: "X", millimeters: box("Move", key: "x", \.origin.x), unit: units).captioned()
                    LengthField(title: "Y", millimeters: box("Move", key: "y", \.origin.y), unit: units).captioned()
                }
                .frame(maxWidth: .infinity)
                HStack(alignment: .top, spacing: 10) {
                    LengthField(title: "Width", millimeters: box("Resize", key: "width", \.size.width), unit: units).captioned()
                    LengthField(title: "Height", millimeters: box("Resize", key: "height", \.size.height), unit: units).captioned()
                }
                .frame(maxWidth: .infinity)
                Toggle("Constrain proportions", isOn: $constrainsProportions)
                rotationRow
                LabeledContent("Flip") {
                    HStack(spacing: 4) {
                        flipButton(horizontally: true)
                        flipButton(horizontally: false)
                    }
                }
            }
            .disabled(isLocked)
        } header: {
            Text("Arrange")
        } footer: {
            if isLocked {
                Text("Unlock to move, resize or turn.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Position and size

    /// One edge or measure of the box, in millimeters. With proportions constrained, the width and height change
    /// together.
    private func box(_ actionName: String, key: String, _ measure: WritableKeyPath<CGRect, CGFloat>) -> Binding<Double> {
        let target = target, constrains = constrainsProportions
        return Binding(get: { InspectorArrange.box(of: target.current)[keyPath: measure] },
                       set: { value in target.setBox(measure, to: value, constrained: constrains, actionName: actionName, key: key) })
    }

    // MARK: Rotation

    private var rotationRow: some View {
        let target = target
        let rotation = InspectorArrange.rotation(of: target.layers)
        return LabeledContent("Rotation") {
            HStack(spacing: 6) {
                InspectorAngleDial(title: "Rotation", degrees: rotation,
                                   onBegin: {
                                       // Each turn of the dial is an undo step of its own, however long the pointer
                                       // rests on the way.
                                       target.controller.beginContinuousGesture()
                                       turnStart = Dictionary(target.current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                                   },
                                   onChange: { degrees in target.turn(to: degrees, from: turnStart ?? [:]) },
                                   onEnd: {
                                       turnStart = nil
                                       target.controller.stopContinuousEdit()
                                   })
                InspectorNumberField(title: "Rotation",
                                     value: Binding(get: { InspectorArrange.rotation(of: target.current) },
                                                    set: { degrees in
                                                        guard let degrees else { return }
                                                        target.turn(to: degrees)
                                                    }),
                                     suffix: "°", step: 1, range: -360...360, decimals: 1, fieldWidth: 54)
            }
        }
    }

    // MARK: Flipping

    private func flipButton(horizontally: Bool) -> some View {
        let target = target
        let title = horizontally ? "Flip Horizontally" : "Flip Vertically"
        return Button {
            target.flip(horizontally: horizontally)
        } label: {
            Image(systemName: horizontally ? "arrow.left.and.right.righttriangle.left.righttriangle.right"
                                           : "arrow.up.and.down.righttriangle.up.righttriangle.down")
                .frame(width: 22)
        }
        .help(title)
        .accessibilityLabel(title)
    }
}

extension InspectorTarget {
    /// Whether any of the layers is locked, or inside a locked group, which keeps it where it is.
    var isLocked: Bool {
        isInLockedGroup || layers.contains(where: \.isLocked)
    }

    /// The layers a move, resize, turn or flip changes: those selected, less any inside another selected layer, which
    /// carries them along.
    var arranged: InspectorTarget {
        let carried = Set(layers.flatMap(InspectorArrange.descendants(of:)).map(\.id))
        guard !carried.isEmpty else { return self }
        return InspectorTarget(controller: controller, side: side, layers: layers.filter { !carried.contains($0.id) })
    }

    /// Sets one measure of the box the Arrange fields show (see `InspectorArrange.box(of:)`), moving and scaling the
    /// layers with it. With `constrained`, the width and height change together.
    func setBox(_ measure: WritableKeyPath<CGRect, CGFloat>, to value: Double, constrained: Bool, actionName: String, key: String) {
        let target = arranged
        let layers = target.current
        guard !layers.isEmpty else { return }
        let old = InspectorArrange.box(of: layers)
        let new = InspectorArrange.box(old, setting: measure, to: value, constrained: constrained)
        guard new != old else { return }
        target.editContinuously(actionName, key: key) { layer in
            layer = InspectorArrange.layer(layer, movedFrom: old, to: new, alone: layers.count == 1)
        }
    }

    /// Turns the layers to `degrees`, each from where `start` has it (where it was when the dial began turning), or
    /// else from where it is.
    func turn(to degrees: Double, from start: [LayerID: Layer] = [:]) {
        arranged.editContinuously("Rotate", key: "rotation") { layer in
            layer = InspectorArrange.layer(start[layer.id] ?? layer, turnedTo: degrees)
        }
    }

    /// Flips the layers, each across its own middle.
    func flip(horizontally: Bool) {
        arranged.edit(horizontally ? "Flip Horizontally" : "Flip Vertically") { $0 = $0.inspectorMirrored(horizontally: horizontally) }
    }
}

/// The inspector's arithmetic for placing and turning layers.
enum InspectorArrange {
    /// What the Arrange fields show: one layer's own frame (before it's turned), or the box around several layers, or
    /// a group's layers, as they're drawn.
    static func box(of layers: [Layer]) -> CGRect {
        if layers.count == 1, layers[0].group == nil { return layers[0].placement.frame }
        let box = layers.map(\.placement.boundingBox).reduce(CGRect.null) { $0.union($1) }
        return box.isNull ? .zero : box
    }

    /// The smallest width or height a field can set, in millimeters.
    static let minimumSize = 0.1

    /// `box` with one of its measures set. A width or height is kept to `minimumSize`; with `constrained`, the other
    /// one changes in proportion.
    static func box(_ box: CGRect, setting measure: WritableKeyPath<CGRect, CGFloat>, to value: Double,
                    constrained: Bool) -> CGRect {
        var new = box
        switch measure {
        case \CGRect.size.width:
            new.size.width = max(value, minimumSize)
            if constrained, box.width > 0 { new.size.height = box.height * new.width / box.width }
        case \CGRect.size.height:
            new.size.height = max(value, minimumSize)
            if constrained, box.height > 0 { new.size.width = box.width * new.height / box.height }
        default:
            new[keyPath: measure] = value
        }
        return new
    }

    /// A layer after the box the fields show moved or resized from `old` to `new`. A layer selected `alone` takes
    /// the new frame; layers selected together (and a group's layers) move and scale within it.
    static func layer(_ layer: Layer, movedFrom old: CGRect, to new: CGRect, alone: Bool) -> Layer {
        guard alone, layer.group == nil else { return layer.mapped(from: old, to: new) }
        var moved = layer
        moved.placement.frame = new
        return moved
    }

    /// The angle a layer shows: its rotation, or for a group the angle all its layers share (nil if they differ).
    static func rotation(of layer: Layer) -> Double? {
        guard layer.group != nil else { return layer.placement.rotation }
        let angles = leaves(of: layer).map(\.placement.rotation)
        guard let first = angles.first else { return 0 }
        return angles.allSatisfy { abs($0 - first) < 1e-6 } ? first : nil
    }

    /// The angle several layers share; nil if they differ.
    static func rotation(of layers: [Layer]) -> Double? {
        let angles = layers.map(rotation(of:))
        guard let first = angles.first ?? nil else { return nil }
        return angles.allSatisfy { $0.map { abs($0 - first) < 1e-6 } ?? false } ? first : nil
    }

    /// A layer turned to `degrees`. A layer's rotation is set; a group turns as a whole about its center, by the
    /// difference from the angle its layers share (or by `degrees` when theirs differ).
    static func layer(_ layer: Layer, turnedTo degrees: Double) -> Layer {
        guard layer.group != nil else {
            var turned = layer
            turned.placement.rotation = Layer.normalized(degrees)
            return turned
        }
        let delta = degrees - (rotation(of: layer) ?? 0)
        guard abs(delta) > 1e-9 else { return layer }
        return layer.rotated(by: delta, about: layer.placement.center)
    }

    /// The ids of the layers inside locked groups, and inside the groups those hold.
    static func idsInLockedGroups(_ layers: [Layer], inLocked: Bool = false) -> Set<LayerID> {
        layers.reduce(into: []) { found, layer in
            if inLocked { found.insert(layer.id) }
            found.formUnion(idsInLockedGroups(layer.children, inLocked: inLocked || layer.isLocked))
        }
    }

    /// The layers inside a group, and inside the groups it holds, groups too.
    static func descendants(of layer: Layer) -> [Layer] {
        layer.children.flatMap { [$0] + descendants(of: $0) }
    }

    /// The layers a group holds, and the layers in the groups it holds, without the groups; a layer that isn't a group
    /// is its own.
    static func leaves(of layer: Layer) -> [Layer] {
        layer.group == nil ? [layer] : layer.children.flatMap(leaves(of:))
    }
}

extension Layer {
    /// The layer mirrored, as flipping it in the inspector does: across the vertical line (or the horizontal one)
    /// through `axis`, by default its own center. Its flip is turned over and its angle reversed, so it reads as a
    /// mirror image on the card even when turned. A group mirrors each of its layers across its own center.
    func inspectorMirrored(horizontally: Bool, across axis: CGPoint? = nil) -> Layer {
        let axis = axis ?? placement.center
        var layer = self
        if var group = layer.group {
            group.layers = group.layers.map { $0.inspectorMirrored(horizontally: horizontally, across: axis) }
            layer.group = group
            layer.refreshGroupBounds()
            return layer
        }
        var placement = layer.placement
        var center = placement.center
        if horizontally {
            center.x = 2 * axis.x - center.x
            placement.flipsHorizontally.toggle()
        } else {
            center.y = 2 * axis.y - center.y
            placement.flipsVertically.toggle()
        }
        placement.rotation = Layer.normalized(-placement.rotation)
        placement.center = center
        layer.placement = placement
        return layer
    }
}
