import AppKit
import DogTagsKit
import SwiftUI

/// A badge's window: the layers and records lists on the left, the card in the middle, the inspector on the right, and the toolbar
/// over them. The window controller is in every menu command's responder chain; each part of the window adds its own
/// commands in an extension beside this file.
final class BadgeWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let state = EditorState()
    private(set) var controller: DesignController!
    private(set) var splitController: NSSplitViewController!
    private(set) var sidebarItem: NSSplitViewItem!
    private(set) var inspectorItem: NSSplitViewItem!
    private(set) var canvasController: CanvasViewController!

    var canvas: CardCanvasView { canvasController.canvas }
    var badgeDocument: BadgeDocument? { document as? BadgeDocument }

    init(document: BadgeDocument) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 820, height: 480)
        super.init(window: window)
        controller = DesignController(document: document, state: state)
        buildSplitView()
        window.setContentSize(NSSize(width: 1180, height: 740))
        window.toolbar = makeToolbar()
        window.delegate = self
        window.initialFirstResponder = canvas
        // The inspector's fields come and go: Tab goes on to the next of the ones there now, not back to the card.
        window.autorecalculatesKeyViewLoop = true
        window.center()
        controller.onUpdate = { [weak self] update in self?.designDidUpdate(update) }
        document.onReload = { [weak self] in self?.controller.reloadFromDocument() }
        document.onWillSave = { [weak self] in self?.canvas.endTextEditing(commit: true) }
        designDidUpdate(.all)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func buildSplitView() {
        let split = NSSplitViewController()
        let sidebarHost = NSHostingController(rootView: SidebarTabs(controller: controller))
        sidebarHost.sizingOptions = []
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebar.minimumThickness = 200
        sidebar.maximumThickness = 320

        canvasController = CanvasViewController(controller: controller)
        let content = NSSplitViewItem(viewController: canvasController)
        content.minimumThickness = 360

        let inspectorHost = NSHostingController(rootView: InspectorView(controller: controller))
        inspectorHost.sizingOptions = []
        let inspector = NSSplitViewItem(inspectorWithViewController: inspectorHost)
        inspector.minimumThickness = 250
        inspector.maximumThickness = 340
        inspector.canCollapse = true

        split.splitViewItems = [sidebar, content, inspector]
        split.splitView.autosaveName = "BadgeWindowSplit"
        splitController = split
        sidebarItem = sidebar
        inspectorItem = inspector
        window?.contentViewController = split
    }

    /// Passes a change on to the parts of the window that draw it. (SwiftUI panels follow `state.revision`.)
    func designDidUpdate(_ update: DesignUpdate) {
        canvas.designDidUpdate(update)
        canvasController.designDidUpdate(update)
        toolbarDidUpdate(update)
        readKeysIfNeeded()
    }

    // MARK: Menu items

    /// Each part of the window checks its own commands' items; anything none of them claims is enabled.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let result = validateViewItem(item) { return result }
        if let result = validateCommandItem(item) { return result }
        if let result = validateOutputItem(item) { return result }
        if let result = validateShownRecordItem(item) { return result }
        if let result = validateRecordItem(item) { return result }
        if let result = validateDataLayerItem(item) { return result }
        if let result = validateSecurityItem(item) { return result }
        if let result = validateBatchItem(item) { return result }
        if let result = validatePhotoItem(item) { return result }
        if let result = validateSignedCodeItem(item) { return result }
        return true
    }
}
