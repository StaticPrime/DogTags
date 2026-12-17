import DogTagsKit
import SwiftUI

/// The inspector: the selected layers' settings, or the card's when nothing is selected.
///
/// Arrange and Layer show for any selection; Text, Shape and Image show when every selected layer is of that kind.
/// Settings the selected layers don't share show as mixed (an empty field, "Mixed", a dash) until a value is chosen
/// for all of them.
struct InspectorView: View {
    let controller: DesignController
    /// Whether the width and height change together. Kept while the selection changes.
    @State private var constrainsProportions = false

    var body: some View {
        content
            #if DEBUG
            .onAppear { InspectorDebugOptions.runIfRequested(controller) }
            #endif
    }

    @ViewBuilder private var content: some View {
        let _ = controller.state.revision
        let target = InspectorTarget(controller: controller)
        if target.layers.isEmpty {
            CardInspector(controller: controller)
        } else {
            Form {
                InspectorArrangeSection(target: target, units: controller.state.units,
                                        constrainsProportions: $constrainsProportions)
                InspectorLayerSection(target: target)
                if let texts = target.all(\.text) {
                    InspectorTextSection(target: target, texts: texts)
                }
                if let shapes = target.all(\.shape) {
                    InspectorShapeSection(target: target, shapes: shapes, units: controller.state.units)
                }
                if let images = target.all(\.image) {
                    InspectorImageSection(target: target, images: images, units: controller.state.units)
                }
            }
            .formStyle(.grouped)
            // A new selection starts with fresh fields: nothing typed for the last one carries over.
            .id(target.ids)
        }
    }
}

/// The layers the inspector shows and edits: the selection as it was when the inspector was drawn, on the side shown
/// then. Edits go to these layers, so a value typed for one selection and committed after the selection changed still
/// reaches the layers it was typed for.
struct InspectorTarget {
    let controller: DesignController
    let side: SideKind
    let layers: [Layer]

    init(controller: DesignController) {
        self.controller = controller
        side = controller.currentSide
        layers = controller.selectedLayers
    }

    var ids: [LayerID] { layers.map(\.id) }
    var isSingle: Bool { layers.count == 1 }

    /// The content of every layer, when all of them have content of one kind (`\.text`, say); otherwise nil.
    func all<Content>(_ read: (Layer) -> Content?) -> [Content]? {
        let contents = layers.compactMap(read)
        return !contents.isEmpty && contents.count == layers.count ? contents : nil
    }

    /// The layers as they are now. Bindings read these, so a stepper held down steps on from the latest value.
    var current: [Layer] {
        guard controller.currentSide == side else { return layers }
        let card = controller.side
        return ids.compactMap { card.layer(id: $0) }
    }

    /// The value the layers share, passing over layers it doesn't apply to (nil); nil if they differ.
    func shared<Value: Equatable>(_ read: (Layer) -> Value?) -> Value? {
        var result: Value?
        for layer in current {
            guard let value = read(layer) else { continue }
            if let result, result != value { return nil }
            result = value
        }
        return result
    }

    /// Like `shared`, for numbers, which count as the same when they differ only by rounding.
    func sharedNumber(_ read: (Layer) -> Double?) -> Double? {
        var result: Double?
        for layer in current {
            guard let value = read(layer) else { continue }
            if let result, abs(result - value) > 1e-6 { return nil }
            result = result ?? value
        }
        return result
    }

    // MARK: Edits

    /// A change made at once (a pop-up, a switch, a typed name), as one undo step.
    func edit(_ actionName: String, _ change: (inout Layer) -> Void) {
        guard controller.currentSide == side else { return }
        controller.editLayers(ids, actionName, change)
    }

    /// A change made many times in a row (a slider, a color well, a stepper held down), as one undo step. The step is
    /// kept apart from other layers' and other settings' steps by `key`.
    func editContinuously(_ actionName: String, key: String, _ change: (inout Layer) -> Void) {
        guard controller.currentSide == side, !layers.isEmpty else { return }
        let ids = ids, side = side
        let key = "inspector.\(key).\(ids.map(\.uuidString).joined(separator: ","))"
        controller.editContinuously(actionName, key: key) { design in
            var card = design[side]
            for id in ids { card.updateLayer(id: id, change) }
            design[side] = card
        }
    }

    /// A number the layers share, changed continuously (see `editContinuously`). Nil shows as mixed.
    func number(_ actionName: String, key: String, read: @escaping @MainActor (Layer) -> Double?,
                write: @escaping @MainActor (inout Layer, Double) -> Void) -> Binding<Double?> {
        let target = self
        return Binding(get: { target.sharedNumber { read($0) } },
                       set: { value in
                           guard let value else { return }
                           target.editContinuously(actionName, key: key) { write(&$0, value) }
                       })
    }

    /// A color the layers share (the first one's when they differ), changed continuously from a color well.
    func color(_ actionName: String, key: String, read: @escaping @MainActor (Layer) -> RGBAColor?,
               write: @escaping @MainActor (inout Layer, RGBAColor) -> Void) -> Binding<Color> {
        let target = self
        return Binding(get: { (target.shared { read($0) } ?? target.current.compactMap { read($0) }.first ?? .black).swiftUIColor },
                       set: { color in
                           guard let color = RGBAColor(color) else { return }
                           target.editContinuously(actionName, key: key) { write(&$0, color) }
                       })
    }
}
