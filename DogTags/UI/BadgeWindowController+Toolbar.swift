import AppKit
import DogTagsKit

// PLACEHOLDER (commands worker): the toolbar.

extension BadgeWindowController {
    func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "BadgeWindow")
        toolbar.displayMode = .iconOnly
        return toolbar
    }

    /// Brings the toolbar's controls up to date after a change.
    func toolbarDidUpdate(_ update: DesignUpdate) {
    }
}
