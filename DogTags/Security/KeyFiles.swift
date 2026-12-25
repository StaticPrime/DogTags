import AppKit
import DogTagsKit
import UniformTypeIdentifiers

extension UTType {
    /// A key's public half, for whoever checks badges.
    nonisolated static let dogTagsKey = UTType(exportedAs: "com.pugglesoft.dogtags.signing-key")
    /// A whole key, locked with a password.
    nonisolated static let dogTagsKeyBackup = UTType(exportedAs: "com.pugglesoft.dogtags.signing-key-backup")
}

/// The files that keys come and go in.
enum KeyFiles {
    /// The most files added at once: each asks a question.
    static let most = 20

    static func isKey(_ url: URL) -> Bool { url.isFileURL && [KeyFile.publicExtension, KeyFile.backupExtension].contains(url.pathExtension.lowercased()) }

    /// The key files on a pasteboard.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return Array(files.lazy.filter(isKey).prefix(most))
    }

    /// What a key's file is called: "Front Desk.dogtagskey".
    static func name(for key: SigningKey, isBackup: Bool) -> String {
        "\(ExportFileNames.safe(key.name)).\(isBackup ? KeyFile.backupExtension : KeyFile.publicExtension)"
    }
}

/// Asks for files, and for places to put them. A check answers in its own way, without a panel.
struct KeyPanels {
    /// The key files to add; none when it's canceled.
    var open: (_ window: NSWindow) async -> [URL]
    /// Where a file goes; nil when it's canceled.
    var save: (_ name: String, _ type: UTType, _ message: String, _ window: NSWindow) async -> URL?

    static let system = KeyPanels(
        open: { window in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.dogTagsKey, .dogTagsKeyBackup]
            panel.allowsMultipleSelection = true
            panel.message = "Choose a key’s file: one you were sent to check badges with, or a backup."
            panel.prompt = "Add"
            return await panel.beginSheetModal(for: window) == .OK ? Array(panel.urls.prefix(KeyFiles.most)) : []
        },
        save: { name, type, message, window in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [type]
            panel.nameFieldStringValue = name
            panel.message = message
            return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
        })
}

/// A view that takes what's dropped anywhere on it, and passes the rest of what happens to the view it holds.
final class DropFrameView: NSView {
    /// Whether it can take what's on the pasteboard. It's asked once for each drag.
    var accepts: (NSPasteboard) -> Bool = { _ in false }
    var receive: (NSPasteboard) -> Bool = { _ in false }
    /// Told as a drag that it can take comes over it, and leaves.
    var onTarget: (Bool) -> Void = { _ in }
    private var isTarget = false { didSet { if isTarget != oldValue { onTarget(isTarget) } } }

    init(_ content: NSView, types: [NSPasteboard.PasteboardType]) {
        super.init(frame: content.frame)
        content.autoresizingMask = [.width, .height]
        content.frame = bounds
        addSubview(content)
        registerForDraggedTypes(types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isTarget = window?.attachedSheet == nil && accepts(sender.draggingPasteboard)
        return isTarget ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isTarget ? .copy : [] }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTarget = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isTarget = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { isTarget = false }
        return window?.attachedSheet == nil && receive(sender.draggingPasteboard)
    }
}
