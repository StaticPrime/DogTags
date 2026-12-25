#if DEBUG
import AppKit
import DogTagsKit

// The part of `-DTCommandsCheck` for Insert ▸ Pattern, Microtext, Ghost Image and Hologram Look: each on every card size, both ways round, undone, done again and kept
// in a file. The badge is as it was afterward.

extension BadgeWindowController {
    /// `step` runs a command as an undo step of its own.
    func securityRunCheck(check: (Bool, String) -> Void, step: (() -> Void) -> Void) {
        guard let undo = controller.undoManager else { return check(false, "the security commands need an undo manager") }
        func item(_ action: Selector, _ value: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            item.representedObject = value
            return item
        }
        let start = controller.design, startSide = controller.currentSide, ghost = item(#selector(BadgeCommands.dtInsertGhostImage(_:)))
        let commands: [(title: String, undoName: String, run: () -> Void)] = PatternKind.allCases.map { kind in
            (kind.title, "Insert \(kind.title)", { self.dtInsertPattern(item(#selector(BadgeCommands.dtInsertPattern(_:)), kind.rawValue)) })
        } + [("Microtext", "Insert Microtext", { self.dtInsertMicrotext(nil) }), ("Hologram Look", "Insert Hologram Look", { self.dtInsertHologram(nil) })]

        for kind in PatternKind.allCases {
            check(validateMenuItem(item(#selector(BadgeCommands.dtInsertPattern(_:)), kind.rawValue)), "Pattern ▸ \(kind.title) is on")
        }
        check(!validateMenuItem(item(#selector(BadgeCommands.dtInsertPattern(_:)), "plaid")), "a pattern there isn't is off")
        check(validateMenuItem(item(#selector(BadgeCommands.dtInsertMicrotext(_:)))) && validateMenuItem(item(#selector(BadgeCommands.dtInsertHologram(_:)))), "Microtext and Hologram Look are on")

        for stock in CardStock.standard {
            for orientation in [Orientation.landscape, .portrait] {
                let card = "\(stock.name), \(orientation.rawValue)"
                step { controller.perform("Card", update: .all, showing: .front, selecting: []) { $0 = .blank(stock: stock, orientation: orientation) } }
                let blank = controller.design, area = blank.bounds.insetBy(dx: -blank.margins.bleed - 0.01, dy: -blank.margins.bleed - 0.01)
                for command in commands {
                    step(command.run)
                    let layers = controller.side.layers, added = layers.first
                    check(layers.count == 1 && added?.name == command.title && controller.selectedLayerIDs == layers.map(\.id), "Insert \(command.title) adds it and selects it: \(card)")
                    check(added.map { area.contains($0.placement.boundingBox) && $0.placement.width > 3 && $0.placement.height > 3 } == true, "\(command.title) is on the card: \(card)")
                    check(undo.undoActionName == command.undoName, "\(command.title)'s undo name: \(undo.undoActionName)")
                    let made = controller.design
                    if let data = try? BadgeFile.write(made, assets: controller.assets) {
                        check((try? BadgeFile.read(data))?.design == made, "\(command.title) is the same from a file: \(card)")
                    } else {
                        check(false, "\(command.title) can be saved")
                    }
                    undo.undo()
                    check(controller.design == blank, "undo takes \(command.title) away: \(card)")
                    undo.redo()
                    check(controller.design == made, "redo puts \(command.title) back: \(card)")
                    undo.undo()
                }
                // With no picture there's nothing to make a ghost of, and the item says what to do.
                check(!validateMenuItem(ghost) && ghost.toolTip == Self.securityNoPicture, "Ghost Image is off with no picture, and says why: \(card)")
                step { dtInsertPlaceholder(item(#selector(BadgeCommands.dtInsertPlaceholder(_:)), PlaceholderKind.photo.rawValue)) }
                let photo = controller.side.layers.last
                controller.select([])
                check(validateMenuItem(ghost) && ghost.toolTip == nil, "Ghost Image is on with a photo placeholder: \(card)")
                let before = controller.design
                step { dtInsertGhostImage(nil) }
                let made = controller.selectedLayers.first
                check(made?.name == "Ghost Image" && made?.placeholder?.field == photo?.placeholder?.field && made?.look?.isPlain == false && undo.undoActionName == "Insert Ghost Image",
                      "Insert Ghost Image: \(card)")
                check(made.map { controller.design.bounds.contains($0.placement.boundingBox) && $0.placement.height < photo?.placement.height ?? 0 } == true, "a ghost is smaller, and on the card: \(card)")
                undo.undo()
                check(controller.design == before, "undo takes the ghost away: \(card)")
            }
        }

        // Several at once: each goes over the background and the patterns there are, and under the words.
        step { controller.perform("Card", update: .all, showing: .front, selecting: []) { $0 = .blank() } }
        step { dtInsertText(nil); commandsFinishTyping() }
        step { commands[0].run() }
        step { dtInsertPattern(PatternKind.rosette.rawValue) }
        check(controller.side.layers.map(\.name) == ["Fine Lines", "Rosette", "Text"], "patterns go behind the words: \(controller.side.layers.map(\.name))")
        step { dtInsertHologram(nil) }
        check(controller.side.layers.last?.name == "Hologram Look", "a hologram's look goes on top")

        // A ghost of a picture that's selected, when there's no photo.
        if var picture = InspectorDebugOptions.picture(width: 60, height: 40).flatMap({ ImageImport.makeLayer(from: $0, fileExtension: "png", name: "Logo.png", in: controller) }) {
            picture.name = "Logo"
            step { controller.insert([picture], actionName: "Insert Image") }
            controller.select([])
            check(!validateMenuItem(ghost), "a picture has to be selected for a ghost of it")
            controller.select([picture.id])
            check(validateMenuItem(ghost), "then Ghost Image is on")
            step { dtInsertGhostImage(nil) }
            let made = controller.selectedLayers.first
            check(made?.image?.asset == picture.image?.asset && made?.id != picture.id && made?.look?.isPlain == false && controller.side.layer(id: picture.id) == picture, "a ghost of a picture leaves the picture alone")
        } else {
            check(false, "a picture to make a ghost of")
        }

        // The back, where the front's photo will do, and a command with nothing to go on.
        step { controller.perform("Card", update: .all, showing: .front, selecting: []) { $0 = start } }
        if start.isDoubleSided, start.front.allLayers.contains(where: { $0.placeholder?.kind == .photo }) {
            controller.showSide(.back)
            let count = controller.side.layers.count
            step { dtInsertGhostImage(nil) }
            check(controller.side.layers.count == count + 1 && controller.selectedLayers.first?.placeholder != nil, "a ghost on the back is of the front's photo")
            undo.undo()
        }
        let unchanged = controller.design
        step { dtInsertPattern("plaid"); dtInsertPattern(nil) }
        check(controller.design == unchanged, "a pattern there isn't inserts nothing")

        step { controller.perform("Card", update: .all, showing: startSide, selecting: []) { $0 = start } }
        controller.showSide(startSide)
        check(controller.design == start, "the security commands leave the badge as it was")
    }
}
#endif
