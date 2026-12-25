import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

/// File ▸ Verify Badge: checks badges at a door, with the camera, a picture or a handheld scanner. It opens with or without a badge.
final class VerifyWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var shared: VerifyWindowController?

    /// Opens the window, or brings it forward.
    static func show() {
        let controller = shared ?? VerifyWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
    }

    static let usualSize = NSSize(width: 980, height: 640), smallestSize = NSSize(width: 720, height: 480)

    let model: VerifyModel
    let scanField = ScanFieldView()
    private let sheets: KeySheets
    /// Asks which picture to check. A check has its own answer.
    private let choosePicture: (NSWindow) async -> URL?
    private var observers: [any NSObjectProtocol] = []

    init(model: VerifyModel = VerifyModel(keys: .shared) { SystemCamera() }, panels: KeyPanels = .system, choosePicture: @escaping (NSWindow) async -> URL? = VerifyWindowController.askForPicture) {
        self.model = model
        self.choosePicture = choosePicture
        sheets = KeySheets(keys: model.keys, panels: panels)
        let window = VerifyWindow(contentRect: NSRect(origin: .zero, size: Self.usualSize), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "Verify Badge"
        window.minSize = Self.smallestSize
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.scanText = scanField.text

        let actions = VerifyActions(choosePicture: { [weak self] in self?.pickPicture() }, addKey: { [weak self] in self?.addKey() },
                                    openCameraSettings: {
                                        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
                                        NSWorkspace.shared.open(url)
                                    })
        let host = NSHostingController(rootView: VerifyView(model: model, scanField: scanField, actions: actions))
        host.sizingOptions = []
        let frame = DropFrameView(host.view, types: CanvasDrop.types + [.string])
        frame.accepts = { Self.canTake($0) }
        frame.receive = { [weak self] in self?.take($0) ?? false }
        frame.onTarget = { [model] in model.isTarget = $0 }
        let content = NSViewController()
        content.view = frame
        content.addChild(host)
        window.contentViewController = content
        window.setContentSize(Self.usualSize)
        window.initialFirstResponder = scanField.text
        window.autorecalculatesKeyViewLoop = true
        window.delegate = self

        scanField.text.submit = { [weak self] text in
            guard let self else { return }
            Task { await self.model.check(typed: text) }
        }
        scanField.text.canPastePicture = { Self.picture(on: $0) }
        scanField.text.pastePicture = { [weak self] in Self.picture(on: $0) && self?.take($0) == true }
        model.announce = { [weak window] words in
            guard let window else { return }
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateInFront() }
            })
        }
        model.open()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: In front or not

    /// The camera is only on while the person can see that it is.
    private func updateInFront() {
        guard let window else { return }
        model.setInFront(NSApp.isActive && window.isVisible && !window.isMiniaturized && window.isKeyWindow && window.attachedSheet == nil
            && window.occlusionState.contains(.visible))
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if window?.attachedSheet == nil { window?.makeFirstResponder(scanField.text) }
        updateInFront()
        scanField.needsDisplay = true
    }

    func windowDidResignKey(_ notification: Notification) {
        updateInFront()
        scanField.needsDisplay = true
    }

    /// The window can be the key one again before its sheet has quite gone.
    func windowDidEndSheet(_ notification: Notification) { updateInFront() }

    func windowDidMiniaturize(_ notification: Notification) { updateInFront() }
    func windowDidDeminiaturize(_ notification: Notification) { updateInFront() }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateInFront() }

    func windowWillClose(_ notification: Notification) {
        model.close()
        if Self.shared === self { Self.shared = nil }
    }

    // MARK: Pictures

    private static func files(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Whether there's a picture on it: a file, or the picture itself.
    private static func picture(on pasteboard: NSPasteboard) -> Bool { CanvasDrop.pictureCount(pasteboard) > 0 }

    static func canTake(_ pasteboard: NSPasteboard) -> Bool {
        picture(on: pasteboard) || !KeyFiles.files(on: pasteboard).isEmpty || (files(on: pasteboard).isEmpty && pasteboard.string(forType: .string)?.isEmpty == false)
    }

    /// Checks what's dropped or pasted: a picture, a code's text, or a key's file to add.
    @discardableResult
    func take(_ pasteboard: NSPasteboard) -> Bool {
        let model = model, keyFiles = KeyFiles.files(on: pasteboard)
        if !keyFiles.isEmpty {
            // Once the drag is over, so the sheet isn't held up by it.
            DispatchQueue.main.async { self.addKeys(keyFiles) }
            return true
        }
        if let file = Self.files(on: pasteboard).first(where: PictureFiles.isPicture) {
            Task { await model.check(file: file) }
            return true
        }
        if Self.picture(on: pasteboard) {
            CanvasDrop.receive(pasteboard) { pictures in
                guard let picture = pictures.first else { return }
                Task { await model.check(picture: picture.data) }
            }
            return true
        }
        guard Self.files(on: pasteboard).isEmpty, let text = pasteboard.string(forType: .string), !text.isEmpty else { return false }
        let start = String(text.prefix(ScanTextView.longest))
        Task { await model.check(typed: start) }
        return true
    }

    func pickPicture() {
        guard let window, window.attachedSheet == nil else { return }
        Task { [model, choosePicture] in
            if let url = await choosePicture(window) { await model.check(file: url) }
        }
    }

    static func askForPicture(on window: NSWindow) async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = RecordPhotoImport.readableTypes
        panel.message = "Choose a picture of a badge’s code."
        panel.prompt = "Check"
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    // MARK: Keys

    func addKey() {
        guard let window, window.attachedSheet == nil else { return }
        Task { [sheets] in await sheets.add(on: window) }
    }

    private func addKeys(_ files: [URL]) {
        guard let window, window.isVisible, window.attachedSheet == nil else { return }
        Task { [sheets] in await sheets.add(files, on: window) }
    }
}

/// Sends whatever a scanner types to its field, wherever the keyboard was.
private final class VerifyWindow: NSWindow {
    weak var scanText: ScanTextView?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, let scanText, firstResponder !== scanText, let characters = ScanTextView.typed(event),
           // Space presses the button that has the keyboard. No code starts with one.
           characters != " " {
            makeFirstResponder(scanText)
        }
        super.sendEvent(event)
    }
}
