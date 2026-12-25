import AppKit
import DogTagsKit
import SwiftUI

/// File ▸ Signing Keys: the keys that badges' codes are signed and checked with. It opens with or without a badge.
final class SigningKeysWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    private(set) static var shared: SigningKeysWindowController?

    /// Opens the window, or brings it forward.
    @discardableResult
    static func show() -> SigningKeysWindowController {
        let controller = shared ?? SigningKeysWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
        return controller
    }

    /// Opens the window and adds key files: double-clicked in the Finder, or chosen with File ▸ Open.
    static func open(_ files: [URL]) {
        let controller = show()
        controller.add(files)
    }

    static let usualSize = NSSize(width: 640, height: 460), smallestSize = NSSize(width: 560, height: 360)

    let model: SigningKeysModel
    let sheets: KeySheets
    /// What's being asked, one thing after another: files can be opened while a sheet is up.
    private var latest: Task<Void, Never>?

    init(keys: SigningKeys = .shared, panels: KeyPanels = .system) {
        model = SigningKeysModel(keys: keys)
        sheets = KeySheets(keys: keys, panels: panels)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.usualSize), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "Signing Keys"
        window.toolbarStyle = .unified
        window.minSize = Self.smallestSize
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let host = NSHostingController(rootView: SigningKeysView(model: model))
        host.sizingOptions = []
        let frame = DropFrameView(host.view, types: [.fileURL])
        frame.accepts = { !KeyFiles.files(on: $0).isEmpty }
        frame.receive = { [weak self] pasteboard in
            let files = KeyFiles.files(on: pasteboard)
            guard let self, !files.isEmpty else { return false }
            // Once the drag is over, so the sheet isn't held up by it.
            DispatchQueue.main.async { self.add(files) }
            return true
        }
        frame.onTarget = { [model] in model.isTarget = $0 }
        let content = NSViewController()
        content.view = frame
        content.addChild(host)
        window.contentViewController = content
        window.setContentSize(Self.usualSize)

        let toolbar = NSToolbar(identifier: "SigningKeysToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        window.delegate = self
        window.autorecalculatesKeyViewLoop = true
        model.perform = { [weak self] in self?.perform($0, on: $1) }
        ask { _, _ in await keys.load() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func windowWillClose(_ notification: Notification) {
        if Self.shared === self { Self.shared = nil }
    }

    // MARK: What the buttons do

    func perform(_ action: SigningKeysAction, on id: SigningKeyID?) {
        guard let window, window.attachedSheet == nil, model.can(action, id) else { return }
        switch action {
        case .make: ask { sheets, window in await sheets.make(on: window) { [model = self.model] in model.selection = $0.id } }
        case .add: ask { [model] sheets, window in if let key = await sheets.add(on: window) { model.selection = key.id } }
        case .tryAgain: ask { [model] _, _ in await model.keys.tryAgain() }
        case .rename: ask { [model] sheets, window in if let key = id.flatMap(model.keys.key) { await sheets.rename(key, on: window) } }
        case .exportPublicKey: ask { sheets, window in if let id { await sheets.exportPublicKey(id, on: window) } }
        case .backUp: ask { sheets, window in if let id { await sheets.backUp(id, on: window) } }
        case .copyNumber: if let key = id.flatMap(model.keys.key) { copy(numberOf: key) }
        case .delete: ask { sheets, window in if let id { await sheets.delete(id, on: window) } }
        }
    }

    func add(_ files: [URL]) {
        guard !files.isEmpty else { return }
        ask { [model] sheets, window in if let key = await sheets.add(files, on: window) { model.selection = key.id } }
    }

    private func ask(_ work: @escaping (KeySheets, NSWindow) async -> Void) {
        latest = Task { [latest, sheets, weak window] in
            await latest?.value
            guard let window else { return }
            await work(sheets, window)
            window.toolbar?.validateVisibleItems()
        }
    }

    // MARK: The Edit menu

    /// The number of the key that's chosen.
    @objc func copy(_ sender: Any?) { if let key = model.chosen { copy(numberOf: key) } }
    @objc func delete(_ sender: Any?) { perform(.delete, on: model.selection) }

    private func copy(numberOf key: SigningKey) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key.id.description, forType: .string)
        AccessibilityNotification.Announcement("Key number copied").post()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): model.chosen != nil
        case #selector(delete(_:)): model.can(.delete, model.selection) && window?.attachedSheet == nil
        default: true
        }
    }

    // MARK: The toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .newKey, .addKey] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case .newKey: item(identifier, "New Key…", symbol: "plus", toolTip: "Make a key to sign codes with", #selector(newKey(_:)))
        case .addKey: item(identifier, "Add Key…", symbol: "square.and.arrow.down", toolTip: "Add a key from its file: one you were sent, or a backup", #selector(addKey(_:)))
        default: nil
        }
    }

    private func item(_ identifier: NSToolbarItem.Identifier, _ label: String, symbol: String, toolTip: String, _ action: Selector) -> NSToolbarItem {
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

    @objc func newKey(_ sender: Any?) { perform(.make, on: nil) }
    @objc func addKey(_ sender: Any?) { perform(.add, on: nil) }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { model.can(.make, nil) }
}

private extension NSToolbarItem.Identifier {
    static let newKey = NSToolbarItem.Identifier("NewKey")
    static let addKey = NSToolbarItem.Identifier("AddKey")
}
