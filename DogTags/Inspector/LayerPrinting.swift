import DogTagsKit

// What prints a layer once the groups it's in are counted, and how that's said.

nonisolated extension PrintChannel {
    /// What a layer with this choice is printed with in a group printed with `group`: its own choice, or the group's when its own
    /// is color. Nothing in a group that isn't printed is printed.
    func inGroup(_ group: PrintChannel) -> PrintChannel {
        group == .previewOnly || self == .color ? group : self
    }
}

nonisolated extension CardSide {
    /// What the groups around each of these layers are printed with: color for one that's in none. The side is gone through once,
    /// however many layers are asked about: the inspector asks at every step of a drag.
    func groupChannels(of ids: [LayerID]) -> [PrintChannel] {
        var found: [LayerID: PrintChannel] = [:]
        func look(through layers: [Layer], in group: PrintChannel) {
            for layer in layers {
                if group != .color { found[layer.id] = group }
                if let inner = layer.group { look(through: inner.layers, in: layer.channel.inGroup(group)) }
            }
        }
        look(through: layers, in: .color)
        return ids.map { found[$0] ?? .color }
    }
}

/// What the layers list says of a layer that isn't printed in color.
nonisolated struct PrintMark: Equatable, Sendable {
    var symbolName: String
    /// "Printed with resin black".
    var sentence: String

    /// `group` is what the groups around the layer are printed with. Nil for a layer printed in color.
    init?(_ layer: Layer, in group: PrintChannel = .color) {
        let channel = layer.channel.inGroup(group), isGroups = channel != layer.channel
        switch channel {
        case .color: return nil
        case .resinBlack: (symbolName, sentence) = ("drop.fill", "Printed with resin black")
        case .uv: (symbolName, sentence) = ("sun.max", "For a UV panel")
        case .overlayMask: (symbolName, sentence) = ("square.2.layers.3d.top.filled", "Marks where the clear coat goes")
        case .metallic: (symbolName, sentence) = ("sparkle", "For a metallic panel")
        case .previewOnly: (symbolName, sentence) = ("nosign", "Not printed")
        }
        if isGroups {
            sentence += ", like its group"
        } else if channel.isSpecial {
            sentence += layer.fallback == .leaveOut ? ", left out on printers that can’t print it" : ", in color on printers that can’t print it"
        }
    }
}
