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

    /// A key's file, from the Finder, File ▸ Open or anywhere else, goes to the Signing Keys window: it isn't a badge.
    override func openDocument(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        guard KeyFiles.isKey(url) else { return super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler) }
        SigningKeysWindowController.open([url])
        // No document, and nothing to say about it.
        completionHandler(nil, false, CocoaError(.userCancelled))
    }

    #if DEBUG
    /// Files the debug checks make in the app's temporary folder stay out of File ▸ Open Recent.
    override func noteNewRecentDocumentURL(_ url: URL) {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        if url.resolvingSymlinksInPath().path.hasPrefix(temporary) { return }
        super.noteNewRecentDocumentURL(url)
    }
    #endif

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(BadgeCommands.dtNewFromTemplate(_:)), #selector(BadgeCommands.dtShowShortcuts(_:)):
            return true
        default:
            return super.validateMenuItem(menuItem)
        }
    }
}
