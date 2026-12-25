import DogTagsKit
import SwiftUI

/// The inspector: the selected layers' settings, or the card's when nothing is selected. While the sidebar shows records,
/// it shows the selected record's values instead of the card.
///
/// Arrange, Layer, Print and Show When show for any selection; Text, Shape, Image, Barcode, Placeholder, Pattern and Microtext show when
/// every selected layer is of that kind, and Look when each shows a picture or is a place for one.
/// Settings the selected layers don't share show as mixed (an empty field, "Mixed", a dash) until a value is chosen
/// for all of them.
///
/// It's drawn again only when what it shows changes (see `InspectorShown`), and it holds still while a layer is
/// dragged on the card: drawing it takes several times longer than a step of the drag, which would make the drag
/// stutter. It catches up when the drag ends.
struct InspectorView: View {
    let controller: DesignController
    /// Whether the width and height change together. Kept while the selection changes.
    @State private var constrainsProportions = false
    @State private var held = InspectorHeld()

    var body: some View {
        let _ = controller.state.revision
        Group {
            if controller.state.sidebarTab == .records, !controller.hasSelection, !controller.state.selectedRecordIDs.isEmpty {
                RecordInspector(controller: controller)
            } else {
                InspectorPanel(controller: controller, shown: held.shown(for: controller), constrainsProportions: $constrainsProportions)
                    .equatable()
            }
        }
            // For the fields, which drop what's typed in them when the badge is reverted.
            .environment(controller.state)
            #if DEBUG
            .onAppear {
                InspectorDebugOptions.runIfRequested(controller)
                InspectorArtPictures.runIfRequested(controller)
                FieldsCheck.runIfRequested()
                StripeCheck.runIfRequested()
            }
            #endif
    }
}

/// What the inspector shows: the selected layers, or with nothing selected, the card.
nonisolated struct InspectorShown: Equatable, Sendable {
    let side: SideKind
    /// The selected layers, as they are.
    let layers: [Layer]
    let units: LengthUnit
    /// The design less its layers, guides and records: the card's size, sides, backgrounds, zones, margins and fields.
    let card: BadgeDesign
    /// Whether a selected layer is inside a locked group, which keeps it where it is.
    let isInLockedGroup: Bool
    /// What the groups around each layer are printed with, which goes for the layer too when it's in color.
    let groupChannels: [PrintChannel]

    @MainActor init(_ controller: DesignController) {
        side = controller.currentSide
        layers = controller.selectedLayers
        units = controller.state.units
        var card = controller.design
        card.front.layers = []
        card.back?.layers = []
        card.guides = []
        card.data.records = []
        self.card = card
        let inLocked = InspectorArrange.idsInLockedGroups(controller.side.layers)
        isInLockedGroup = layers.contains { inLocked.contains($0.id) }
        groupChannels = controller.side.groupChannels(of: layers.map(\.id))
    }

    /// Whether `other` shows the same layers (wherever they are now) on the same card, in the same units.
    func isSameSelection(as other: InspectorShown) -> Bool {
        side == other.side && units == other.units && card == other.card && isInLockedGroup == other.isInLockedGroup
            && layers.map(\.id) == other.layers.map(\.id)
    }
}

/// Holds the inspector still while a layer is dragged on the card: as long as the drag goes on and the selection stays
/// the same, the inspector goes on showing the layers as they were when it began. Kept by reference, so that keeping
/// it doesn't draw the inspector again.
final class InspectorHeld {
    private var settled: InspectorShown?

    /// What the inspector is to show now.
    func shown(for controller: DesignController) -> InspectorShown {
        let now = InspectorShown(controller)
        if controller.isInteractive, let settled, settled.isSameSelection(as: now) { return settled }
        settled = now
        return now
    }
}

/// The inspector's contents, drawn again only when what they show changes.
private struct InspectorPanel: View, Equatable {
    let controller: DesignController
    let shown: InspectorShown
    @Binding var constrainsProportions: Bool

    nonisolated static func == (lhs: InspectorPanel, rhs: InspectorPanel) -> Bool {
        lhs.shown == rhs.shown
    }

    var body: some View {
        #if DEBUG
        let _ = InspectorDebugOptions.notePanelDrawn()
        #endif
        let target = InspectorTarget(controller: controller, side: shown.side, layers: shown.layers)
        if target.layers.isEmpty {
            CardInspector(controller: controller, shown: shown)
        } else {
            Form {
                InspectorArrangeSection(target: target, units: shown.units, constrainsProportions: $constrainsProportions)
                InspectorLayerSection(target: target)
                if let texts = target.all(\.text) {
                    InspectorTextSection(target: target, texts: texts, fields: shown.card.data.fields)
                }
                if let shapes = target.all(\.shape) {
                    InspectorShapeSection(target: target, shapes: shapes, units: shown.units)
                }
                if let images = target.all(\.image) {
                    InspectorImageSection(target: target, images: images, units: shown.units)
                }
                if let barcodes = target.all(\.barcode) {
                    InspectorBarcodeSection(target: target, barcodes: barcodes, fields: shown.card.data.fields, units: shown.units)
                }
                if let placeholders = target.all(\.placeholder) {
                    InspectorPlaceholderSection(target: target, placeholders: placeholders, fields: shown.card.data.fields, units: shown.units)
                }
                if let looks = target.all(\.look) {
                    InspectorLookSection(target: target, looks: looks)
                }
                if let patterns = target.all(\.pattern) {
                    InspectorPatternSection(target: target, patterns: patterns, fields: shown.card.data.fields, units: shown.units)
                }
                if let microtexts = target.all(\.microtext) {
                    InspectorMicrotextSection(target: target, microtexts: microtexts, fields: shown.card.data.fields, units: shown.units)
                }
                InspectorPrintSection(target: target, groupChannels: shown.groupChannels)
                InspectorRuleSection(target: target, fields: shown.card.data.fields)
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
    /// Whether any of the layers is inside a locked group, which keeps it where it is.
    let isInLockedGroup: Bool

    init(controller: DesignController) {
        self.init(controller: controller, side: controller.currentSide, layers: controller.selectedLayers)
    }

    init(controller: DesignController, side: SideKind, layers: [Layer]) {
        self.controller = controller
        self.side = side
        self.layers = layers
        let inLocked = InspectorArrange.idsInLockedGroups(controller.design[side].layers)
        isInLockedGroup = layers.contains { inLocked.contains($0.id) }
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

    /// Whether the layers' colors differ, passing over layers without one.
    func colorsDiffer(_ read: @MainActor (Layer) -> RGBAColor?) -> Bool {
        let colors = current.compactMap { read($0) }
        return colors.contains { $0 != colors[0] }
    }

    /// A color well for a color the layers may not share, showing "Mixed" when they differ (see `color`).
    func colorWell(_ title: String, actionName: String, key: String, read: @escaping @MainActor (Layer) -> RGBAColor?,
                   write: @escaping @MainActor (inout Layer, RGBAColor) -> Void) -> InspectorColorWell {
        InspectorColorWell(title: title, selection: color(actionName, key: key, read: read, write: write),
                           isMixed: colorsDiffer(read))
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
