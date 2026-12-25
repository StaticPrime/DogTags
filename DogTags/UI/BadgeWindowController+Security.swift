import AppKit
import DogTagsKit

// The Insert menu's patterns, microtext, ghost image and hologram look: layers that make a badge harder to copy or fake. `SecurityLayers`
// works out where each goes and what it's drawn in; each is one undo step, and selected.

extension BadgeWindowController {
    /// A pattern of lines, words or dots, over the card's background and under what's read. The sender carries the `PatternKind` raw value.
    @objc func dtInsertPattern(_ sender: Any?) {
        guard let kind = commandsValue(of: sender).flatMap(PatternKind.init(rawValue:)) else { return }
        securityInsert("Insert \(kind.title)") { $0.pattern(kind) }
    }

    /// Tiny type around the card, around the photo or in a line across, wherever it's clear of what's there.
    @objc func dtInsertMicrotext(_ sender: Any?) {
        securityInsert("Insert Microtext") { $0.microtext() }
    }

    /// A second, small and faint copy of each person's photo, or of the picture that's selected.
    @objc func dtInsertGhostImage(_ sender: Any?) {
        let selected = controller.selectedLayerIDs
        securityInsert("Insert Ghost Image") { $0.ghost(selected: selected) }
    }

    /// A small shape with a hologram's look.
    @objc func dtInsertHologram(_ sender: Any?) {
        securityInsert("Insert Hologram Look") { $0.hologram() }
    }

    private func securityInsert(_ actionName: String, _ make: (SecurityLayers) -> SecurityLayers.Addition?) {
        commandsFinishTyping()
        guard let added = make(securityLayers) else { return NSSound.beep() }
        controller.editCurrentSide(actionName, selecting: [added.layer.id]) { side in
            side.layers.insert(added.layer, at: min(max(added.index, 0), side.layers.count))
        }
    }

    private var securityLayers: SecurityLayers {
        SecurityLayers(design: controller.design, side: controller.currentSide, assets: controller.assets)
    }

    /// Checks these commands' items; nil for items that aren't theirs. A ghost image needs a picture to be made of, and its item says so.
    func validateSecurityItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(BadgeCommands.dtInsertPattern(_:)):
            return commandsValue(of: item).flatMap(PatternKind.init(rawValue:)) != nil
        case #selector(BadgeCommands.dtInsertMicrotext(_:)), #selector(BadgeCommands.dtInsertHologram(_:)):
            return true
        case #selector(BadgeCommands.dtInsertGhostImage(_:)):
            let hasPicture = securityLayers.ghostSource(selected: controller.selectedLayerIDs) != nil
            item.toolTip = hasPicture ? nil : Self.securityNoPicture
            return hasPicture
        default:
            return nil
        }
    }

    static let securityNoPicture = "A ghost image is a faint second copy of the badge’s photo. Insert a photo placeholder first, or select a picture."
}
