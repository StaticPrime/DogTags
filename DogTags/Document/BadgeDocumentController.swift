import AppKit
import DogTagsKit

/// DogTags' document controller: made first, as the app starts, so it's the shared one. The responder chain ends here,
/// after the windows and the app delegate, so the commands that work with no window open live here: New from Template
/// and Keyboard Shortcuts. (File ▸ New makes a blank CR80 card, landscape.)
final class BadgeDocumentController: NSDocumentController {
    override init() {
        super.init()
        #if DEBUG
        OutputDebug.runOnceLaunched()
        #endif
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    /// File ▸ New from Template: the template chooser.
    @objc func dtNewFromTemplate(_ sender: Any?) {
        TemplateChooserWindowController.show()
    }

    /// Help ▸ Keyboard Shortcuts.
    @objc func dtShowShortcuts(_ sender: Any?) {
        KeyboardShortcutsPanel.show()
    }

    /// Opens a new untitled badge made from a design (a template's, say), with nothing to undo.
    @discardableResult
    func openUntitledBadge(design: BadgeDesign, assets: AssetStore) -> BadgeDocument {
        let document = BadgeDocument(design: design, assets: assets)
        addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        return document
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(BadgeCommands.dtNewFromTemplate(_:)), #selector(BadgeCommands.dtShowShortcuts(_:)):
            return true
        default:
            return super.validateMenuItem(menuItem)
        }
    }
}
