import AppKit
import DogTagsKit

// Which record the card shows, and which list the sidebar does.

extension BadgeWindowController {
    @objc func dtShowNextRecord(_ sender: Any?) {
        commandsFinishTyping()
        controller.stepRecord(by: 1)
    }

    @objc func dtShowPreviousRecord(_ sender: Any?) {
        commandsFinishTyping()
        controller.stepRecord(by: -1)
    }

    /// Switches between the design and a record.
    @objc func dtShowDesign(_ sender: Any?) {
        commandsFinishTyping()
        controller.toggleShownRecord()
    }

    /// Shows the layers or the records in the sidebar, opening it if it's closed. The sender carries the `SidebarTab` raw value.
    @objc func dtShowSidebarTab(_ sender: Any?) {
        guard let tab = commandsValue(of: sender).flatMap(SidebarTab.init(rawValue:)) else { return }
        state.sidebarTab = tab
        if sidebarItem.isCollapsed { sidebarItem.animator().isCollapsed = false }
    }

    /// Checks these commands' items; nil for items that aren't theirs.
    func validateShownRecordItem(_ item: NSMenuItem) -> Bool? {
        let records = controller.data.records
        switch item.action {
        case #selector(BadgeCommands.dtShowNextRecord(_:)):
            return !records.isEmpty && state.shownRecordID != records.last?.id
        case #selector(BadgeCommands.dtShowPreviousRecord(_:)):
            return !records.isEmpty && state.shownRecordID != records.first?.id
        case #selector(BadgeCommands.dtShowDesign(_:)):
            item.title = state.shownRecordID == nil ? "Show Record" : "Show Design"
            return !records.isEmpty
        case #selector(BadgeCommands.dtShowSidebarTab(_:)):
            item.state = !sidebarItem.isCollapsed && commandsValue(of: item) == state.sidebarTab.rawValue ? .on : .off
            return true
        default:
            return nil
        }
    }
}
