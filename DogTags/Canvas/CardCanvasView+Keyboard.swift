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
            // Tab and Shift-Tab (which arrives as back-tab).
            if !selectNeighborLayer(forward: key == 9 && !modifiers.contains(.shift)) { super.keyDown(with: event) }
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

    /// Selects the next layer up (or down) the side, or in the group the selection is inside, skipping hidden and
    /// locked ones and going round at the end. Returns false when there's nothing to select.
    @discardableResult
    func selectNeighborLayer(forward: Bool) -> Bool {
        let layers = (selectionContextGroup?.children ?? controller.side.layers).filter { !$0.isHidden && !$0.isLocked }
        guard !layers.isEmpty else { return false }
        let current = controller.selectedLayerIDs.last.flatMap { id in layers.firstIndex { $0.id == id } }
        let next: Int
        if let current {
            next = (current + (forward ? 1 : layers.count - 1)) % layers.count
        } else {
            next = forward ? 0 : layers.count - 1
        }
        controller.select([layers[next].id])
        return true
    }
}
