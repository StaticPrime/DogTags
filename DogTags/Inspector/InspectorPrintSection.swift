import DogTagsKit
import SwiftUI

/// Print: which of a card printer's panels the layers are printed with, and for the ones few printers have, what becomes of the
/// layers on a printer that can't.
struct InspectorPrintSection: View {
    let target: InspectorTarget
    /// What the groups around each layer are printed with.
    let groupChannels: [PrintChannel]

    var body: some View {
        let target = target, layers = target.current
        Section("Print") {
            InspectorPopUp(title: "Printed with", value: target.shared { $0.channel }, choices: PrintChannel.allCases, label: \.title) { channel in
                InspectorPrinting.setChannel(channel, of: target)
            }
            if layers.contains(where: \.channel.isSpecial) {
                InspectorPopUp(title: "If the printer can’t", value: InspectorPrinting.sharedFallback(of: target), choices: ChannelFallback.allCases,
                               label: \.title) { fallback in
                    InspectorPrinting.setFallback(fallback, of: target)
                }
            }
            let notes = InspectorPrinting.notes(for: layers, in: groupChannels)
            if !notes.isEmpty { FieldNote(notes.joined(separator: " ")) }
        }
    }
}

/// The edits the Print section makes, each to every layer it's about and each an undo step, and what it says.
enum InspectorPrinting {
    /// Has the layers printed with something else. What becomes of them on a printer that can't starts afresh, for those it changes:
    /// gold and silver artwork usually still belongs on the card in color, and the others are extras a card does without.
    static func setChannel(_ channel: PrintChannel, of target: InspectorTarget) {
        target.edit("Change Printing") { layer in
            guard layer.channel != channel else { return }
            layer.channel = channel
            layer.fallback = channel == .metallic ? .printInColor : .leaveOut
        }
    }

    static func setFallback(_ fallback: ChannelFallback, of target: InspectorTarget) {
        target.edit("Change Printing") { if $0.channel.isSpecial { $0.fallback = fallback } }
    }

    /// What becomes of the layers for special panels; nil when they differ.
    static func sharedFallback(of target: InspectorTarget) -> ChannelFallback? { target.shared { $0.channel.isSpecial ? $0.fallback : nil } }

    /// What's worth knowing about how the layers print, in plain words. `groups` is what the groups around each are printed with, and `direct`
    /// gives the makers whose printers take a panel's layers from Print Directly.
    static func notes(for layers: [Layer], in groups: [PrintChannel], direct: (PrintChannel) -> [String] = DirectPanels.makers) -> [String] {
        guard let first = layers.first else { return [] }
        var notes: [String] = []
        let it = layers.count == 1
        // Nothing in a group that isn't printed is, whatever it was given itself.
        if groups.count == layers.count, groups.allSatisfy({ $0 == .previewOnly }) {
            return [it ? "Its group isn’t printed, so neither is this." : "Their group isn’t printed, so neither are these."]
        }
        let special = layers.filter(\.channel.isSpecial)
        if layers.allSatisfy({ $0.channel == first.channel }) {
            switch first.channel {
            case .color: break
            case .resinBlack where layers.allSatisfy(isDrawnFinely):
                // Lines and small letters are solid whatever they're drawn in; only shades are broken up into dots.
                notes.append("Prints solid black with sharp edges, whatever color it is here, so pale lines and letters come out much darker. White isn’t printed.")
            case .resinBlack:
                notes.append("Prints solid black with sharp edges, whatever color it is here. White isn’t printed, and light fills and pictures come out as dots. Best for text, microtext and barcodes.")
                if layers.contains(where: \.hasHologramLook) { notes.append("The look of a hologram is lost in black.") }
            case .uv: notes += ["Shows only under a black light.", seeUV]
            case .overlayMask:
                notes.append("Marks where the clear coat goes.")
                if layers.allSatisfy(isDrawnFinely) { notes.append("Left on the card in this pattern, it’s a watermark that shows when the card is tilted.") }
                notes.append(seeTilting)
            case .metallic: notes += ["For ribbons with a metallic or pearl panel.", seeTilting]
            case .previewOnly: notes.append("Shows on screen only: for notes and mock-ups.")
            }
        }
        if let one = special.first {
            let same = special.allSatisfy { $0.fallback == one.fallback }
            let they = special.count == 1 ? (it ? "it" : "that layer") : "they", verb = special.count == 1 ? "’s" : "’re"
            let own = special.allSatisfy { $0.channel == one.channel } ? DirectPanels.sentence(for: one.channel, among: direct(one.channel)) : nil
            let outcome = !same ? "each does what’s chosen here" : one.fallback == .leaveOut ? "\(they)\(verb) left out\(own == nil ? " of every print" : "")"
                : "\(they)\(special.count == 1 ? " prints" : " print") in color"
            notes.append("No printer maker’s Mac driver can be told about \(special.count == 1 ? "this" : "these") yet, so \(own == nil ? "for now" : "with one") \(outcome).")
            if let own { notes.append(own) }
        }
        // Groups pass theirs on, and what's in them can have its own.
        if let group = groups.first, group != .color, zip(layers, groups).allSatisfy({ $1 == group && $0.channel.inGroup($1) != $0.channel }) {
            let its = it ? "Its" : "Their", so = it ? "so is this" : "so are these"
            switch group {
            case .uv: notes.append("\(its) group is for a UV panel, and \(so).")
            case .metallic: notes.append("\(its) group is for a metallic panel, and \(so).")
            case .overlayMask: notes.append("\(its) group marks where the clear coat goes, and so \(it ? "does this" : "do these").")
            default: notes.append("\(its) group is printed with \(group.title.lowercased()), and \(so).")
            }
            if group.isSpecial {
                notes.append(group == .uv ? seeUV : seeTilting)
                let own = DirectPanels.sentence(for: group, among: direct(group))
                notes.append("No printer maker’s Mac driver can be told about that yet, so \(own == nil ? "for now" : "with one") \(it ? "it’s" : "they’re") left out or printed in color, as chosen for the group.")
                if let own { notes.append(own) }
            }
        }
        if layers.contains(where: { $0.channel != .previewOnly && hasOwnChoices($0) }) {
            notes.append("Layers in the group with a choice of their own keep it.")
        }
        return notes
    }

    // Where to see a panel's layers as they'd look on the card.
    private static let seeUV = "To see it, choose View ▸ Preview in Black Light.", seeTilting = "To see it catch the light, choose View ▸ Preview Tilting."

    /// Whether it's made of lines or small letters.
    private static func isDrawnFinely(_ layer: Layer) -> Bool { layer.kind == .pattern || layer.kind == .microtext }

    /// Whether anything in a group is printed with something it was given itself.
    private static func hasOwnChoices(_ group: Layer) -> Bool { group.children.contains { $0.channel != .color || hasOwnChoices($0) } }
}

nonisolated extension Layer {
    /// Whether it's painted with the look of a hologram.
    var hasHologramLook: Bool {
        if case .iridescent = shape?.fill ?? pattern?.ink ?? Fill.none { true } else { false }
    }
}
