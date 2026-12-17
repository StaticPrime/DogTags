import AppKit
import DogTagsKit

// The Arrange menu: stacking order, lining up, spacing out, flipping, turning, groups, locking and hiding. The work is
// done by `CardSide`'s arranging in DogTagsKit; each command is one undo step named after it.

extension BadgeWindowController {
    // MARK: Stacking order

    @objc func dtBringToFront(_ sender: Any?) { commandsRestack(.bringToFront) }
    @objc func dtBringForward(_ sender: Any?) { commandsRestack(.bringForward) }
    @objc func dtSendBackward(_ sender: Any?) { commandsRestack(.sendBackward) }
    @objc func dtSendToBack(_ sender: Any?) { commandsRestack(.sendToBack) }

    private func commandsRestack(_ change: StackingChange) {
        commandsFinishTyping()
        let ids = controller.selectedLayerIDs
        guard controller.side.canRestackLayers(ids, change) else { return }
        controller.editCurrentSide(change.title) { $0.restackLayers(ids, change) }
    }

    // MARK: Lining up and spacing out

    /// Lines the selection up on the edge or center in the sender's tag (an `AlignEdge`): several layers on the box
    /// around them, one layer on the card.
    @objc func dtAlign(_ sender: Any?) {
        guard let edge = commandsTag(of: sender).flatMap(AlignEdge.init(rawValue:)) else { return }
        commandsFinishTyping()
        let alignment: LayerAlignment = switch edge {
        case .left: .left
        case .center: .center
        case .right: .right
        case .top: .top
        case .middle: .middle
        case .bottom: .bottom
        }
        let ids = controller.selectedLayerIDs, card = controller.design.bounds
        controller.editCurrentSide("Align \(edge.title)") { $0.alignLayers(ids, alignment, card: card) }
    }

    /// Spaces three or more layers out evenly: across for tag 0, down for tag 1.
    @objc func dtDistribute(_ sender: Any?) {
        commandsFinishTyping()
        let across = commandsTag(of: sender) != 1
        let ids = controller.selectedLayerIDs
        guard controller.side.canDistributeLayers(ids) else { return }
        controller.editCurrentSide(across ? "Distribute Horizontally" : "Distribute Vertically") {
            $0.distributeLayers(ids, across ? .horizontal : .vertical)
        }
    }

    // MARK: Flipping and turning

    @objc func dtFlipHorizontally(_ sender: Any?) { commandsFlip(horizontally: true) }
    @objc func dtFlipVertically(_ sender: Any?) { commandsFlip(horizontally: false) }
    @objc func dtRotateLeft(_ sender: Any?) { commandsRotate(by: -90, actionName: "Rotate Left") }
    @objc func dtRotateRight(_ sender: Any?) { commandsRotate(by: 90, actionName: "Rotate Right") }

    private func commandsFlip(horizontally: Bool) {
        commandsFinishTyping()
        let ids = controller.selectedLayerIDs
        controller.editCurrentSide(horizontally ? "Flip Horizontally" : "Flip Vertically") {
            $0.flipLayers(ids, horizontally: horizontally)
        }
    }

    private func commandsRotate(by degrees: Double, actionName: String) {
        commandsFinishTyping()
        let ids = controller.selectedLayerIDs
        controller.editCurrentSide(actionName) { $0.rotateLayers(ids, by: degrees) }
    }

    // MARK: Groups

    /// Groups the selected layers where the frontmost of them was, and selects the group.
    @objc func dtGroup(_ sender: Any?) {
        commandsFinishTyping()
        var side = controller.side
        guard let group = side.groupLayers(controller.selectedLayerIDs) else { return }
        controller.editCurrentSide("Group", selecting: [group]) { $0 = side }
    }

    /// Takes the selected groups apart, selecting what was in them along with the rest of the selection.
    @objc func dtUngroup(_ sender: Any?) {
        commandsFinishTyping()
        let ids = controller.selectedLayerIDs
        var side = controller.side
        guard side.canUngroupLayers(ids) else { return }
        let released = side.ungroupLayers(ids)
        var seen = Set<LayerID>()
        let selection = (ids + released).filter { side.layer(id: $0) != nil && seen.insert($0).inserted }
        controller.editCurrentSide("Ungroup", selecting: selection) { $0 = side }
    }

    // MARK: Locking and hiding

    /// Locks the selected layers, or unlocks them when they're all locked.
    @objc func dtLock(_ sender: Any?) {
        commandsFinishTyping()
        let layers = controller.selectedLayers
        guard !layers.isEmpty else { return }
        let lock = !layers.allSatisfy(\.isLocked)
        controller.editSelectedLayers(lock ? "Lock" : "Unlock") { $0.isLocked = lock }
    }

    @objc func dtUnlockAll(_ sender: Any?) {
        commandsFinishTyping()
        controller.editCurrentSide("Unlock All") { side in side.updateEveryLayer { $0.isLocked = false } }
    }

    /// Hides the selected layers, or shows them when they're all hidden. Hidden layers stay selected, so this shows them
    /// again.
    @objc func dtHide(_ sender: Any?) {
        commandsFinishTyping()
        let layers = controller.selectedLayers
        guard !layers.isEmpty else { return }
        let hide = !layers.allSatisfy(\.isHidden)
        controller.editSelectedLayers(hide ? "Hide" : "Show") { $0.isHidden = hide }
    }

    @objc func dtShowAllLayers(_ sender: Any?) {
        commandsFinishTyping()
        controller.editCurrentSide("Show All Layers") { side in side.updateEveryLayer { $0.isHidden = false } }
    }
}
