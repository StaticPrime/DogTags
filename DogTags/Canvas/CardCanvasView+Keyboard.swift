import AppKit
import DogTagsKit

/// Nudging with the arrow keys, Delete, Tab through the layers, Return to type and Escape.
extension CardCanvasView {
    /// How far an arrow key nudges, in millimeters; with Shift, ten times as far.
    static let nudgeStep: Double = 0.5

    override func keyDown(with event: NSEvent) {
        guard let key = event.charactersIgnoringModifiers?.unicodeScalars.first.map({ Int($0.value) }) else {
            super.keyDown(with: event)
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let drag = interaction.drag {
            switch drag {
            case .moving, .resizing, .rotating, .marquee:
                // Mid-drag, Escape cancels it; other keys wait.
                if key == 27 { cancelMouseDrag() }
                return
            case .pending, .cancelled:
                // A press whose release never came (a sheet took it, say) is over.
                if NSEvent.pressedMouseButtons == 0 { interaction.drag = nil }
            }
        }
        // Key equivalents are the menus' business.
        guard modifiers.isDisjoint(with: [.command, .control]) else {
            super.keyDown(with: event)
            return
        }
        switch key {
        case NSLeftArrowFunctionKey, NSRightArrowFunctionKey, NSUpArrowFunctionKey, NSDownArrowFunctionKey:
            guard controller.hasSelection, !modifiers.contains(.option) else { return super.keyDown(with: event) }
            let step = modifiers.contains(.shift) ? Self.nudgeStep * 10 : Self.nudgeStep
            switch key {
            case NSLeftArrowFunctionKey: nudgeSelection(dx: -step, dy: 0)
            case NSRightArrowFunctionKey: nudgeSelection(dx: step, dy: 0)
            case NSUpArrowFunctionKey: nudgeSelection(dx: 0, dy: -step)
            default: nudgeSelection(dx: 0, dy: step)
            }
        case 127, 8, NSDeleteFunctionKey:
            guard controller.hasSelection else { return super.keyDown(with: event) }
            controller.deleteSelection()
        case 27:
            // Escape leaves a group's layer for the group, then deselects.
            if let group = selectionContextGroup {
                controller.select([group.id])
            } else if controller.hasSelection {
                controller.select([])
            } else {
                super.keyDown(with: event)
            }
        case 9, 25:
            // Tab and Shift-Tab (which arrives as back-tab). With Option they go on to the floating controls (`CanvasViewController`).
            if modifiers.contains(.option) || !selectNeighborLayer(forward: key == 9 && !modifiers.contains(.shift)) { super.keyDown(with: event) }
        case 13, 3:
            if let layer = controller.singleSelectedLayer, layer.kind == .text, !isLockedOnCard(layer.id, in: controller.side),
               !isHiddenOnCard(layer.id, in: controller.side) {
                beginTextEditing(layer.id)
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }

    /// Moves the selected layers that can move. Nudges in quick succession are one undo step.
    func nudgeSelection(dx: Double, dy: Double) {
        let movable = Set(changeableSelectionIDs())
        guard !movable.isEmpty else {
            NSSound.beep()
            return
        }
        controller.editSelectedLayersContinuously("Move", key: "canvas.nudge") { layer in
            guard movable.contains(layer.id) else { return }
            layer = layer.translated(dx: dx, dy: dy)
        }
    }

    /// Selects the next layer up (or down) the side, or in the group the selection is inside, skipping locked ones and those
    /// hidden by hand or for the person on the card, and going round at the end. From a layer it would skip, it goes on from
    /// where that is. Returns false when there's nothing to select.
    @discardableResult
    func selectNeighborLayer(forward: Bool) -> Bool {
        let side = controller.sideAsShown
        let group = selectionContextGroup.flatMap { isHiddenOnCard($0.id, in: side) ? nil : side.layer(id: $0.id) }
        let layers = group?.children ?? side.layers
        let reachable = layers.indices.filter { !layers[$0].isHidden && !layers[$0].isLocked }
        guard let first = reachable.first, let last = reachable.last else { return false }
        let current = controller.selectedLayerIDs.last.flatMap { id in layers.firstIndex { $0.id == id } }
        let next: Int
        if forward {
            next = current.flatMap { current in reachable.first { $0 > current } } ?? first
        } else {
            next = current.flatMap { current in reachable.last { $0 < current } } ?? last
        }
        controller.select([layers[next].id])
        return true
    }
}
