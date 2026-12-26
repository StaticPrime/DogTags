import CoreGraphics
import Foundation

/// One of the pictures a side is taken apart into for a card printer, each drawn by itself.
struct RenderPanel: Equatable {
    enum Use: Equatable {
        /// What the color panels print, or one of dye black. Resin layers have a panel of their own (`resin`), or print here in
        /// pure black, their edges just as hard.
        case color(resin: Bool)
        /// What resin black prints: its own layers, cut away where a color one covers them; or for a ribbon with nothing else,
        /// `everything` on the side.
        case resin(everything: Bool)
        /// A panel for special layers alone: how much of it goes where, as shades of gray.
        case special(PrintChannel)
        /// A panel the ribbon doesn't have.
        case nothing
    }

    var use: Use
    /// The special channels whose layers have a panel of their own. The others' are printed in color or not at all, as all of them are by
    /// a maker's driver, which takes one picture a side.
    var special: Set<PrintChannel>
    /// Whether a special panel has all its ink on a dot or none, as resin has, so shades are patterns of dots and lines are never lost
    /// between two. One that hasn't comes in shades.
    var isTwoLevel = false

    static let everySpecial = Set(PrintChannel.allCases.filter(\.isSpecial))

    init(use: Use, special: Set<PrintChannel>, isTwoLevel: Bool = false) {
        self.use = use
        self.special = special
        self.isTwoLevel = isTwoLevel
    }

    init(use: Use, hasSpecial: Bool) { self.init(use: use, special: hasSpecial ? Self.everySpecial : []) }

    var isColor: Bool {
        if case .color = use { true } else { false }
    }

    /// Whether what's drawn has soft edges.
    var isSoft: Bool { !isResin && !isTwoLevel }

    var isResin: Bool {
        if case .resin = use { true } else { false }
    }

    var isResinAlone: Bool { use == .resin(everything: true) }

    /// What of a layer goes on this panel; nil for nothing.
    func part(of layer: RenderChannel) -> RenderPart? {
        let channel = layer.channel.isSpecial && layer.fallback == .printInColor && !special.contains(layer.channel) ? .color : layer.channel
        return switch (use, channel) {
        case (.color, .color): .asItLooks
        case let (.color(resin), .resinBlack): resin ? .under : .ink(isHard: true)
        case let (.resin(everything), .color): everything ? .ink(isHard: true) : .cover
        case (.resin, .resinBlack): .ink(isHard: true)
        case let (.special(own), _) where own == channel: .ink(isHard: isTwoLevel)
        default: nil
        }
    }

    /// The layers as a panel of ink has them: a group that's faded, but at least half there, is solid when it has letters or bars in
    /// it that the panel prints. Faded along with the rest of it, they'd be full of holes.
    func solid(_ layers: [Layer], in channel: RenderChannel = RenderChannel()) -> [Layer] {
        guard !isColor else { return layers }
        return layers.map { layer in
            guard var group = layer.group else { return layer }
            let own = channel.inside(layer)
            var layer = layer
            group.layers = solid(group.layers, in: own)
            if layer.opacity >= RenderInk.half, !RenderInk.isOpaque(layer.opacity), printsLetters(in: group.layers, own) {
                layer.opacity = 1
                // It still hides nothing that's under it.
                group.layers = withoutCovers(group.layers, own)
            }
            layer.content = .group(group)
            return layer
        }
    }

    private func printsLetters(in layers: [Layer], _ channel: RenderChannel) -> Bool {
        layers.contains { layer in
            guard !layer.isHidden, layer.channel != .previewOnly else { return false }
            let own = channel.inside(layer)
            if layer.group != nil { return printsLetters(in: layer.children, own) }
            guard RenderInk.isFine(layer), case .ink? = part(of: own) else { return false }
            return true
        }
    }

    private func withoutCovers(_ layers: [Layer], _ channel: RenderChannel) -> [Layer] {
        layers.compactMap { layer in
            let own = channel.inside(layer)
            guard var group = layer.group else { return part(of: own) == .cover ? nil : layer }
            var layer = layer
            group.layers = withoutCovers(group.layers, own)
            layer.content = .group(group)
            return layer
        }
    }

    /// What of the side's background goes on this panel; nil for nothing.
    func background(_ fill: Fill) -> Fill? {
        switch use {
        case .color: return fill
        case .resin(everything: true):
            if case .iridescent = fill { return nil }
            return RenderInk.fill(fill, as: .ink(isHard: true))
        case .resin, .special, .nothing: return nil
        }
    }

    /// The special panels that some layer is for, groups' layers following them.
    static func specialChannels(in layers: [Layer]) -> Set<PrintChannel> {
        var found = Set<PrintChannel>()
        func look(_ layers: [Layer], in group: RenderChannel) {
            for layer in layers where !layer.isHidden && layer.channel != .previewOnly {
                let own = group.inside(layer)
                if layer.group != nil { look(layer.children, in: own) } else if own.channel.isSpecial { found.insert(own.channel) }
            }
        }
        look(layers, in: RenderChannel())
        return found
    }
}

/// What's drawn of a layer.
enum RenderPart: Equatable {
    /// All of it, in its own colors.
    case asItLooks
    /// Its ink, black where there's most of it. `isHard` leaves no soft edges: each dot is on the inside or not.
    case ink(isHard: Bool)
    /// The white that resin can't print, for the color panels to leave bare: white letters, and what's behind a pattern of dots.
    case under
    /// White wherever it hides what's under it, with hard edges.
    case cover
}
