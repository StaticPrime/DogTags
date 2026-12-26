import DogTagsKit
import Foundation

/// What on a side answers to a black light or to being tilted, as far as the previews' control has something to say about it.
nonisolated struct LitLayers: Equatable, Sendable {
    /// Something's on the UV panel.
    var glows = false
    /// Something has the look of a hologram.
    var hasHologram = false
    /// Something's for the clear coat or a metallic panel.
    var gleams = false

    /// - Parameter side: The side as it's shown: what's hidden for the person on the card isn't there.
    init(_ side: CardSide) {
        if case .iridescent = side.background { hasHologram = true }
        look(through: side.layers, in: .color)
    }

    private mutating func look(through layers: [Layer], in group: PrintChannel) {
        for layer in layers where !layer.isHidden && layer.opacity > 0 {
            let channel = layer.channel.inGroup(group)
            if let inner = layer.group {
                look(through: inner.layers, in: channel)
                continue
            }
            switch channel {
            case .uv: glows = true
            case .overlayMask, .metallic: gleams = true
            case .color, .resinBlack, .previewOnly: break
            }
            if layer.content.hasHologramFill { hasHologram = true }
        }
    }

    /// What there is to say about a preview: what's true of a printed card, or how to have something to see.
    /// - Parameters:
    ///   - isTyping: Whether text is being typed on the card, which is done with the light on.
    ///   - coats: The makers whose printers take clear coat layers from Print Directly.
    func sentence(for mode: PreviewMode, isTyping: Bool = false, coats: [String] = DirectPanels.makers(for: .overlayMask)) -> String {
        let direct = coats.isEmpty ? "" : " Print Directly can print the clear coat ones on \(coats.formatted(.list(type: .or).locale(Locale(identifier: "en_US")))) printers."
        return switch mode {
        case .design, .printed: ""
        case .blackLight where isTyping: "The light is on while you type."
        case .blackLight where glows: "What’s on the UV panel glows. No printer maker’s Mac driver can print UV layers yet."
        case .blackLight: "Nothing on this side is on the UV panel: select a layer and choose UV for “Printed with” in the inspector."
        case .tilted:
            switch (hasHologram, gleams) {
            case (true, false): "Looks like a hologram on screen. A printed one is ink and stays still."
            case (true, true): "Looks like a hologram on screen. A printed one is ink and stays still, and no printer maker’s Mac driver can print clear coat or metallic layers yet.\(direct)"
            case (false, true): "Clear coat and metallic layers catch the light. No printer maker’s Mac driver can print them yet.\(direct)"
            case (false, false): "Nothing on this side changes with the light: choose Insert ▸ Hologram Look to add something that does."
            }
        }
    }
}

private nonisolated extension LayerContent {
    /// Whether it's painted with the look of a hologram.
    var hasHologramFill: Bool {
        switch self {
        case let .shape(shape): if case .iridescent = shape.fill { true } else { false }
        case let .pattern(pattern): if case .iridescent = pattern.ink { true } else { false }
        case .text, .image, .barcode, .placeholder, .microtext, .group: false
        }
    }
}
