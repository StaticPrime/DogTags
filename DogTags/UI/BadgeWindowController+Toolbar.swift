import AppKit
import DogTagsKit
import Observation

// The window's toolbar: the sidebar button; Insert's Text, Image and Shape over the canvas; the Front and Back switch in
// the middle; Print and the inspector button over the inspector. Every control is a menu command too, and the toolbar
// can be customized. The window's subtitle names the card and the side shown.

private extension NSToolbarItem.Identifier {
    static let insertText = NSToolbarItem.Identifier("InsertText")
    static let insertImage = NSToolbarItem.Identifier("InsertImage")
    static let insertShape = NSToolbarItem.Identifier("InsertShape")
    static let cardSide = NSToolbarItem.Identifier("CardSide")
    static let printBadges = NSToolbarItem.Identifier("PrintBadges")
}

extension BadgeWindowController: NSToolbarDelegate {
    func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "BadgeWindowToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        // Insert's controls sit in the middle and the side switch right after them. With the switch centered too, the
        // group is wide enough to cut the end off the subtitle at the window's usual size.
        toolbar.centeredItemIdentifiers = [.insertText, .insertImage, .insertShape]
        commandsFollowUnits()
        #if DEBUG
        commandsCheckIfRequested()
        #endif
        return toolbar
    }

    /// Brings the toolbar's controls up to date after a change.
    func toolbarDidUpdate(_ update: DesignUpdate) {
        guard let window else { return }
        let design = controller.design, side = controller.currentSide
        if let switcher = window.toolbar?.items.first(where: { $0.itemIdentifier == .cardSide }) as? NSToolbarItemGroup {
            let index = side == .back ? 1 : 0
            if switcher.selectedIndex != index { switcher.selectedIndex = index }
            switcher.subitems.last?.toolTip = design.isDoubleSided ? "Show the back of the card (⌘2)" : "Add a back to the card"
        }
        var parts = [design.stock.isCustom ? "Custom (\(state.units.format(design.size.width, withSymbol: false)) × "
                     + "\(state.units.format(design.size.height)))" : design.stock.name]
        if design.orientation == .portrait, !design.stock.isCustom { parts.append(design.orientation.title) }
        parts.append(side.title)
        let subtitle = parts.joined(separator: " · ")
        if window.subtitle != subtitle { window.subtitle = subtitle }
    }

    /// Keeps a custom card size in the subtitle in the window's units, when they change.
    private func commandsFollowUnits() {
        withObservationTracking {
            _ = state.units
        } onChange: { [weak self] in
            // Called as the units are about to change: the subtitle is brought up to date once they have.
            Task { @MainActor in
                guard let self else { return }
                self.toolbarDidUpdate([])
                self.commandsFollowUnits()
            }
        }
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .insertText, .insertImage, .insertShape, .cardSide,
         .flexibleSpace, .inspectorTrackingSeparator, .flexibleSpace, .printBadges, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case .insertText:
            return commandsToolbarButton(identifier, "Text", symbol: "textformat", toolTip: "Insert a text box (⇧⌘T)",
                                         action: #selector(BadgeCommands.dtInsertText(_:)))
        case .insertImage:
            return commandsToolbarButton(identifier, "Image", symbol: "photo", toolTip: "Insert a picture from a file (⇧⌘I)",
                                         action: #selector(BadgeCommands.dtInsertImage(_:)))
        case .insertShape:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "Shape"
            item.paletteLabel = "Shape"
            item.toolTip = "Insert a shape"
            item.image = NSImage(systemSymbolName: "square.on.circle", accessibilityDescription: "Shape")
            item.showsIndicator = true
            item.menu = commandsShapeMenu()
            return item
        case .cardSide:
            let group = NSToolbarItemGroup(itemIdentifier: identifier, titles: [SideKind.front.title, SideKind.back.title],
                                           selectionMode: .selectOne, labels: [SideKind.front.title, SideKind.back.title],
                                           target: self, action: #selector(commandsSideChosen(_:)))
            group.label = "Side"
            group.paletteLabel = "Card Side"
            group.toolTip = "Show the front or the back of the card"
            group.visibilityPriority = .high
            group.subitems.first?.toolTip = "Show the front of the card (⌘1)"
            group.selectedIndex = controller.currentSide == .back ? 1 : 0
            if #available(macOS 27.0, *) { group.role = .tabs }
            return group
        case .printBadges:
            let item = commandsToolbarButton(identifier, "Print", symbol: "printer", toolTip: "Print badges (⌘P)",
                                             action: #selector(NSDocument.printDocument(_:)))
            // Sent along the responder chain, to the badge's document.
            item.target = nil
            item.visibilityPriority = .high
            if #available(macOS 26.0, *) { item.style = .prominent }
            return item
        default:
            return nil
        }
    }

    // MARK: Items

    /// A toolbar button for a menu command.
    private func commandsToolbarButton(_ identifier: NSToolbarItem.Identifier, _ label: String, symbol: String, toolTip: String,
                                       action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = toolTip
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    /// The Shape button's menu: the same shapes as Insert ▸ Shape.
    private func commandsShapeMenu() -> NSMenu {
        let menu = NSMenu(title: "Shape")
        for kind in ShapeKind.allCases {
            let item = NSMenuItem(title: kind.title, action: #selector(BadgeCommands.dtInsertShape(_:)), keyEquivalent: "")
            item.representedObject = kind.rawValue
            item.image = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil)
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    /// The Front and Back switch. Choosing Back on a card with no back gives it one.
    @objc private func commandsSideChosen(_ sender: NSToolbarItemGroup) {
        commandsFinishTyping()
        let back = sender.selectedIndex == 1
        if back, !controller.design.isDoubleSided {
            controller.setDoubleSided(true)
        } else {
            controller.showSide(back ? .back : .front)
        }
        toolbarDidUpdate([.side])
    }
}
