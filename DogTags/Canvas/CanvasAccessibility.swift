import AppKit
import DogTagsKit

/// What VoiceOver says about a layer on the card.
enum CanvasLayerDescription {
    struct Description {
        var role: NSAccessibility.Role
        var roleDescription: String
        var label: String
        var value: String?
    }

    /// A layer as VoiceOver reads it: its name and kind, its text for a text layer, and whether it's locked.
    static func describe(_ layer: Layer) -> Description {
        let name = layer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = layer.isLocked ? "\(name.isEmpty ? layer.kind.title : name), locked" : (name.isEmpty ? layer.kind.title : name)
        switch layer.content {
        case let .text(text):
            return Description(role: .staticText, roleDescription: "text", label: label, value: text.displayString)
        case let .image(image):
            return Description(role: .image, roleDescription: "image", label: label, value: words(for: image.look))
        case let .shape(shape):
            let shine: String? = if case let .iridescent(shine) = shape.fill, shape.kind != .line { words(for: shine) } else { nil }
            return Description(role: .image, roleDescription: shape.kind == .line ? "line" : "shape", label: label, value: shine)
        case let .barcode(barcode):
            return Description(role: .image, roleDescription: "\(barcode.symbology.title) barcode", label: label, value: barcode.contact.map { "Contact card for \($0[.name])" } ?? barcode.value)
        case let .placeholder(placeholder):
            return Description(role: .image, roleDescription: "\(placeholder.kind.title.lowercased()) placeholder", label: label, value: words(for: placeholder.look))
        case let .pattern(pattern):
            let shine: String? = if case let .iridescent(shine) = pattern.ink { words(for: shine) } else { nil }
            let said = [layer.content.words, shine].compactMap(\.self).joined(separator: ", ")
            return Description(role: .image, roleDescription: roleDescription(of: pattern.kind), label: label, value: said.isEmpty ? nil : said)
        case let .microtext(microtext):
            return Description(role: .staticText, roleDescription: "microtext \(path(of: microtext.path))", label: label, value: microtext.string)
        case let .group(group):
            let count = group.layers.count
            return Description(role: .group, roleDescription: "group", label: label, value: count == 1 ? "1 layer" : "\(count) layers")
        }
    }
}

private extension CanvasLayerDescription {
    static func roleDescription(of kind: PatternKind) -> String {
        switch kind {
        case .words: "repeated words"
        case .copyMark: "copy mark"
        case .fineLines, .rosette, .ribbon, .frame, .rays: "\(kind.title.lowercased()) pattern"
        }
    }

    static func path(of path: MicrotextPath) -> String {
        switch path {
        case .lines: "in lines"
        case .frame: "around its frame"
        case .oval: "around an oval"
        case .wave: "along a wave"
        }
    }

    /// "Rainbow hologram look".
    static func words(for shine: Iridescence) -> String { "\(shine.palette.title) hologram look" }

    /// How a picture is toned, for one that isn't shown as it is.
    static func words(for look: PictureLook) -> String? {
        guard !look.isPlain else { return nil }
        let tone: String? = switch look.tone {
        case .original: nil
        case .gray: "in gray"
        case .tinted: "in one color"
        }
        let words = [tone, look.edgeFade > 0 ? "faded at the edges" : nil].compactMap(\.self).joined(separator: ", ")
        return words.isEmpty ? nil : words
    }
}

/// One layer on the canvas for VoiceOver: placed where it's drawn, selected by pressing it, and for a group holding
/// elements for its own layers. AppKit asks only on the main thread, where the canvas lives; each answer reads the
/// canvas there.
nonisolated final class CanvasLayerAccessibility: NSAccessibilityElement {
    let layerID: LayerID
    private weak var canvas: CardCanvasView?

    init(layerID: LayerID, canvas: CardCanvasView) {
        self.layerID = layerID
        self.canvas = canvas
        super.init()
    }

    private func read<T>(_ body: @MainActor (CardCanvasView, Layer) -> T?) -> T? {
        let canvas = canvas, id = layerID
        nonisolated(unsafe) var result: T?
        MainActor.assumeIsolated {
            guard let canvas, let layer = canvas.controller.side.layer(id: id) else { return }
            result = body(canvas, layer)
        }
        return result
    }

    /// The layer as the card shows it: with the words and the picture of the person on it, if anyone is.
    private var asShown: CanvasLayerDescription.Description? {
        read { canvas, layer in CanvasLayerDescription.describe(canvas.controller.sideAsShown.layer(id: layer.id) ?? layer) }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { asShown?.role }
    override func accessibilityRoleDescription() -> String? { asShown?.roleDescription }
    override func accessibilityLabel() -> String? { asShown?.label }
    override func accessibilityValue() -> Any? { asShown?.value }
    override func accessibilityFrame() -> NSRect { read { canvas, layer in canvas.accessibilityScreenFrame(of: layer) } ?? .zero }
    override func isAccessibilitySelected() -> Bool { read { canvas, layer in canvas.controller.selectedLayerIDs.contains(layer.id) } ?? false }

    override func accessibilityParent() -> Any? {
        read { canvas, layer -> Any? in
            guard let parent = canvas.controller.side.parent(of: layer.id) else { return canvas }
            return canvas.accessibilityElement(for: parent.id)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        read { canvas, layer in layer.group.map { canvas.accessibilityElements(for: $0.layers) } }
    }

    override func accessibilityPerformPress() -> Bool {
        read { canvas, layer in
            canvas.controller.select([layer.id])
            return true
        } ?? false
    }
}

extension CardCanvasView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityRoleDescription() -> String? { "card" }
    override func accessibilityLabel() -> String? {
        let light = switch controller.state.previewMode {
        case .design: ""
        case .printed: ", as printed"
        case .blackLight: ", under a black light"
        case .tilted: ", tilting"
        }
        return "\(controller.currentSide.title) of the card\(light)"
    }

    /// The side's visible layers, back to front (the order Tab moves through them), and the text being typed on the
    /// card, if any.
    override func accessibilityChildren() -> [Any]? {
        let side = controller.side
        let kept = Set(side.allLayers.map(\.id))
        interaction.accessibilityElements = interaction.accessibilityElements.filter { kept.contains($0.key) }
        var children = accessibilityElements(for: side.layers)
        if let textView = chrome.textEditor?.textView { children.append(textView) }
        return children
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        controller.selectedLayerIDs.map(accessibilityElement(for:))
    }

    /// The elements for some layers, leaving out those hidden by hand or for the person on the card. The same layer stays the same element, so VoiceOver
    /// keeps its place.
    func accessibilityElements(for layers: [Layer]) -> [Any] {
        let hidden = Set(controller.sideAsShown.allLayers.lazy.filter(\.isHidden).map(\.id))
        return layers.filter { !hidden.contains($0.id) }.map { accessibilityElement(for: $0.id) }
    }

    func accessibilityElement(for id: LayerID) -> CanvasLayerAccessibility {
        if let element = interaction.accessibilityElements[id] { return element }
        let element = CanvasLayerAccessibility(layerID: id, canvas: self)
        interaction.accessibilityElements[id] = element
        return element
    }

    /// A layer's frame on screen: the box around it as it's turned.
    func accessibilityScreenFrame(of layer: Layer) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(viewRect(fromCard: layer.placement.boundingBox), to: nil))
    }

    /// Tells VoiceOver what changed: the selection (except mid-drag; the marquee tells it once it's done), or the side.
    func announceAccessibilityChanges(for update: DesignUpdate) {
        if update.contains(.side) {
            interaction.accessibilityElements.removeAll()
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        let dragging = interaction.drag.map { if case .pending = $0 { false } else { true } } ?? false
        if update.contains(.selection), !dragging {
            NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
        }
    }
}
