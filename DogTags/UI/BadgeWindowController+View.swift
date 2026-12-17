import AppKit
import DogTagsKit

// The View menu's canvas commands: zoom, rulers, guides, overlays and units.

extension BadgeWindowController {
    // MARK: Zoom

    @objc func dtZoomIn(_ sender: Any?) { canvasController.zoomIn() }

    @objc func dtZoomOut(_ sender: Any?) { canvasController.zoomOut() }

    /// 100%: the card at its real size.
    @objc func dtActualSize(_ sender: Any?) { canvasController.setZoom(1) }

    @objc func dtZoomToFit(_ sender: Any?) { canvasController.zoomToFit() }

    // MARK: Rulers and guides

    @objc func dtToggleRulers(_ sender: Any?) {
        state.overlays.showsRulers.toggle()
        canvasController.updateRulers()
    }

    @objc func dtToggleGuides(_ sender: Any?) {
        state.overlays.showsGuides.toggle()
        canvas.needsDisplay = true
    }

    @objc func dtToggleSnapping(_ sender: Any?) {
        state.overlays.snapsToGuides.toggle()
    }

    @objc func dtClearGuides(_ sender: Any?) {
        guard !controller.design.guides.isEmpty else { return }
        controller.perform("Clear Guides", update: .guides) { $0.guides.removeAll() }
    }

    // MARK: Overlays

    @objc func dtToggleSafeArea(_ sender: Any?) {
        state.overlays.showsSafeArea.toggle()
        canvas.needsDisplay = true
    }

    @objc func dtToggleBleed(_ sender: Any?) {
        state.overlays.showsBleed.toggle()
        canvas.needsDisplay = true
    }

    @objc func dtToggleZones(_ sender: Any?) {
        state.overlays.showsZones.toggle()
        canvas.needsDisplay = true
    }

    /// View ▸ Units: the item's `representedObject` is a `LengthUnit` raw value.
    @objc func dtSetUnits(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String, let units = LengthUnit(rawValue: raw) else { return }
        state.units = units
        canvasController.updateRulers()
        canvas.needsDisplay = true
    }

    // MARK: Menu items

    /// Checks the View menu's items; nil for items that aren't the canvas's.
    func validateViewItem(_ item: NSMenuItem) -> Bool? {
        let overlays = state.overlays
        func checked(_ on: Bool) -> Bool {
            item.state = on ? .on : .off
            return true
        }
        switch item.action {
        case #selector(BadgeCommands.dtZoomIn(_:)): return canvasController.canZoomIn
        case #selector(BadgeCommands.dtZoomOut(_:)): return canvasController.canZoomOut
        case #selector(BadgeCommands.dtActualSize(_:)), #selector(BadgeCommands.dtZoomToFit(_:)): return true
        case #selector(BadgeCommands.dtToggleRulers(_:)): return checked(overlays.showsRulers)
        case #selector(BadgeCommands.dtToggleGuides(_:)): return checked(overlays.showsGuides)
        case #selector(BadgeCommands.dtToggleSnapping(_:)): return checked(overlays.snapsToGuides)
        case #selector(BadgeCommands.dtClearGuides(_:)): return !controller.design.guides.isEmpty
        case #selector(BadgeCommands.dtToggleSafeArea(_:)): return checked(overlays.showsSafeArea)
        case #selector(BadgeCommands.dtToggleBleed(_:)): return checked(overlays.showsBleed)
        case #selector(BadgeCommands.dtToggleZones(_:)): return checked(overlays.showsZones)
        case #selector(BadgeCommands.dtSetUnits(_:)): return checked(item.representedObject as? String == state.units.rawValue)
        default: return nil
        }
    }

    // MARK: Closing

    /// Typing on the card ends with the window. (Changed text is already in the badge by now: the document has its
    /// editor finish before it decides whether to save.)
    func windowWillClose(_ notification: Notification) {
        canvas.endTextEditing(commit: true)
    }
}
