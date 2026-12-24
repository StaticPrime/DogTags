import AppKit
import SwiftUI

/// File ▸ Printer Doctor: how each printer is, and what to do about it. It opens with or without a badge.
final class PrinterDoctorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    private(set) static var shared: PrinterDoctorWindowController?

    /// Opens the window, or brings it forward, and has it look.
    static func show() {
        let controller = shared ?? PrinterDoctorWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
        controller.check()
    }

    static let usualSize = NSSize(width: 860, height: 620), smallestSize = NSSize(width: 640, height: 420)

    let model: DoctorModel

    init(model: DoctorModel = DoctorModel()) {
        self.model = model
        let window = DoctorWindow(contentRect: NSRect(origin: .zero, size: Self.usualSize),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = "Printer Doctor"
        window.toolbarStyle = .unified
        window.minSize = Self.smallestSize
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.onCheck = { [weak self] in self?.checkAgain(nil) }

        let sidebarHost = NSHostingController(rootView: DoctorSidebar(model: model)), contentHost = NSHostingController(rootView: DoctorContent(model: model) { [weak self] in self?.window })
        sidebarHost.sizingOptions = []
        contentHost.sizingOptions = []
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebar.minimumThickness = 210
        sidebar.maximumThickness = 320
        // The list is half of what the window is for, so it stays.
        sidebar.canCollapse = false
        let content = NSSplitViewItem(viewController: contentHost)
        content.minimumThickness = 380
        let split = NSSplitViewController()
        split.splitViewItems = [sidebar, content]
        window.contentViewController = split
        window.setContentSize(Self.usualSize)

        let toolbar = NSToolbar(identifier: "PrinterDoctorToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.delegate = self
        window.autorecalculatesKeyViewLoop = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Looking

    private func check() { Task { await model.check() } }

    /// Something may have been plugged in, or put right in System Settings, since the window was last in front.
    func windowDidBecomeKey(_ notification: Notification) { check() }

    /// The button and ⌘R. What it found is read out: the window may look just the same.
    @objc func checkAgain(_ sender: Any?) {
        Task {
            await model.check()
            AccessibilityNotification.Announcement(model.summary).post()
        }
    }

    // MARK: The report

    /// Copy Report, and Edit ▸ Copy when no words are selected.
    @objc func copy(_ sender: Any?) {
        guard model.lastLooked != nil else { return }
        model.actions.copy(model.report)
        AccessibilityNotification.Announcement("Report copied").post()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action != #selector(copy(_:)) || model.lastLooked != nil }

    // MARK: The toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator, .flexibleSpace, .copyReport, .checkAgain] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case .copyReport:
            button(identifier, "Copy Report", symbol: "doc.on.doc", toolTip: "Copy a summary to send for help, without names, addresses or serial numbers (⌘C)", #selector(copy(_:)))
        case .checkAgain:
            button(identifier, "Check Again", symbol: "arrow.clockwise", toolTip: "Look at the printers again (⌘R)", #selector(checkAgain(_:)))
        default: nil
        }
    }

    private func button(_ identifier: NSToolbarItem.Identifier, _ label: String, symbol: String, toolTip: String, _ action: Selector) -> NSToolbarItem {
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

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { item.itemIdentifier == .copyReport ? model.lastLooked != nil : true }
}

private extension NSToolbarItem.Identifier {
    static let copyReport = NSToolbarItem.Identifier("CopyReport")
    static let checkAgain = NSToolbarItem.Identifier("CheckAgain")
}

/// ⌘R looks again. (View ▸ Show Rulers has it in a badge's window.)
private final class DoctorWindow: NSWindow {
    var onCheck: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "r", attachedSheet == nil {
            onCheck()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
