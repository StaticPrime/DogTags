import AppKit
import DogTagsKit

// The Edit, Insert, Arrange and Card menus' commands live beside this file (`+Edit`, `+Insert`, `+Arrange`, `+Card`); this
// file checks their menu items and holds what they share.
//
// Each command changes the badge through `DesignController`, as one undo step. While text is being typed on the card,
// the text view is the first responder: Cut, Copy, Paste, Delete and Select All reach it before this window controller,
// so they work on the text. The other commands come here, and finish the typing first.

extension BadgeWindowController {
    /// Checks the Edit, Insert, Arrange and Card menus' items, setting the titles that change and the checkmarks; nil for
    /// items that aren't theirs.
    func validateCommandItem(_ item: NSMenuItem) -> Bool? {
        guard let action = item.action else { return nil }
        let design = controller.design, side = controller.side, ids = controller.selectedLayerIDs
        switch action {
        // Edit
        case #selector(cut(_:)), #selector(copy(_:)), #selector(delete(_:)), #selector(BadgeCommands.dtDeselectAll(_:)),
             #selector(BadgeCommands.dtDuplicate(_:)):
            return !ids.isEmpty
        case #selector(paste(_:)):
            return Clipboard.canPaste()
        case #selector(selectAll(_:)):
            return controller.sideAsShown.layers.contains { !$0.isHidden && !$0.isLocked }
        // Insert
        case #selector(BadgeCommands.dtInsertText(_:)), #selector(BadgeCommands.dtInsertImage(_:)),
             #selector(BadgeCommands.dtInsertShape(_:)), #selector(BadgeCommands.dtInsertGradient(_:)):
            return true
        // Arrange
        case #selector(BadgeCommands.dtBringToFront(_:)):
            return side.canRestackLayers(ids, .bringToFront)
        case #selector(BadgeCommands.dtBringForward(_:)):
            return side.canRestackLayers(ids, .bringForward)
        case #selector(BadgeCommands.dtSendBackward(_:)):
            return side.canRestackLayers(ids, .sendBackward)
        case #selector(BadgeCommands.dtSendToBack(_:)):
            return side.canRestackLayers(ids, .sendToBack)
        case #selector(BadgeCommands.dtAlign(_:)), #selector(BadgeCommands.dtFlipHorizontally(_:)),
             #selector(BadgeCommands.dtFlipVertically(_:)), #selector(BadgeCommands.dtRotateLeft(_:)),
             #selector(BadgeCommands.dtRotateRight(_:)):
            return !side.movableLayerIDs(ids).isEmpty
        case #selector(BadgeCommands.dtDistribute(_:)):
            return side.canDistributeLayers(ids)
        case #selector(BadgeCommands.dtGroup(_:)):
            return side.canGroupLayers(ids)
        case #selector(BadgeCommands.dtUngroup(_:)):
            return side.canUngroupLayers(ids)
        case #selector(BadgeCommands.dtLock(_:)):
            let layers = controller.selectedLayers
            item.title = !layers.isEmpty && layers.allSatisfy(\.isLocked) ? "Unlock" : "Lock"
            return !layers.isEmpty
        case #selector(BadgeCommands.dtUnlockAll(_:)):
            return side.allLayers.contains(where: \.isLocked)
        case #selector(BadgeCommands.dtHide(_:)):
            let layers = controller.selectedLayers
            item.title = !layers.isEmpty && layers.allSatisfy(\.isHidden) ? "Show" : "Hide"
            return !layers.isEmpty
        case #selector(BadgeCommands.dtShowAllLayers(_:)):
            return side.allLayers.contains(where: \.isHidden)
        // Card
        case #selector(BadgeCommands.dtShowFront(_:)):
            item.state = controller.currentSide == .front ? .on : .off
            return true
        case #selector(BadgeCommands.dtShowBack(_:)):
            item.state = controller.currentSide == .back ? .on : .off
            return design.isDoubleSided
        case #selector(BadgeCommands.dtToggleBackSide(_:)):
            item.title = design.isDoubleSided ? "Remove Back Side" : "Add Back Side"
            return true
        case #selector(BadgeCommands.dtSetCardStock(_:)):
            item.state = commandsValue(of: item) == design.stock.id ? .on : .off
            return true
        case #selector(BadgeCommands.dtCustomCardSize(_:)):
            item.state = design.stock.isCustom ? .on : .off
            return true
        case #selector(BadgeCommands.dtSetOrientation(_:)):
            item.state = commandsValue(of: item) == design.orientation.rawValue ? .on : .off
            return true
        case #selector(BadgeCommands.dtToggleZone(_:)):
            let kind = commandsValue(of: item).flatMap(ZoneKind.init(rawValue:))
            item.state = kind.map(controller.hasZone) == true ? .on : .off
            return kind != nil
        case #selector(BadgeCommands.dtEditStripe(_:)), #selector(BadgeCommands.dtEditChip(_:)), #selector(BadgeCommands.dtEncodeChips(_:)),
             #selector(BadgeCommands.dtEditPass(_:)), #selector(BadgeCommands.dtExportPasses(_:)):
            return window?.attachedSheet == nil
        default:
            return nil
        }
    }

    // MARK: Shared by the commands

    /// Finishes any typing on the card, keeping the text as an undo step of its own, before a command changes the badge.
    func commandsFinishTyping() {
        if canvas.editingTextLayerID != nil { canvas.endTextEditing(commit: true, closingStep: true) }
    }

    /// The string a command's sender carries: a menu item's `representedObject`, or the sender itself when it's a string.
    func commandsValue(of sender: Any?) -> String? {
        if let item = sender as? NSMenuItem { return item.representedObject as? String }
        return sender as? String
    }

    /// A command's sender's tag: a menu item's, a control's or a toolbar item's.
    func commandsTag(of sender: Any?) -> Int? {
        switch sender {
        case let item as NSMenuItem: item.tag
        case let control as NSControl: control.tag
        case let item as NSToolbarItem: item.tag
        default: nil
        }
    }

    /// Tells about a problem in an alert on the window.
    func commandsShowProblem(_ message: String, detail: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }
}
