import AppKit
import DogTagsKit

/// A badge window's model: the design, the pictures it keeps, and file handling.
@objc(BadgeDocument)
final class BadgeDocument: NSDocument {
    var design = BadgeDesign.blank()
    var assets = AssetStore()

    /// Called after the contents were replaced from a file (Revert).
    var onReload: (() -> Void)?
    /// Asked to finish any text being typed before the badge is saved.
    var onWillSave: (() -> Void)?

    /// Content read off the main thread, applied once the main actor can take it.
    nonisolated(unsafe) private var pendingFile: BadgeFileContents?

    override init() {
        super.init()
        hasUndoManager = true
    }

    /// A new badge from a template (or a design made some other way): untitled, with nothing to undo.
    convenience init(design: BadgeDesign, assets: AssetStore = AssetStore()) {
        self.init()
        self.design = design
        self.assets = assets
        fileType = BadgeFile.typeIdentifier
    }

    nonisolated override class var autosavesInPlace: Bool { true }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { false }

    override func makeWindowControllers() {
        if let file = pendingFile {
            pendingFile = nil
            apply(file)
        }
        #if DEBUG
        if fileURL == nil, DebugLaunchOptions.wantsSample, design == .blank() { design = SampleDesign.make() }
        #endif
        addWindowController(BadgeWindowController(document: self))
    }

    // MARK: Reading and writing

    nonisolated override func read(from data: Data, ofType typeName: String) throws {
        let file: BadgeFileContents
        do {
            file = try BadgeFile.read(data)
        } catch let error as BadgeFileError {
            throw Self.openingError(error)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { apply(file) }
        } else {
            pendingFile = file
        }
    }

    /// AppKit says a file that can't be opened couldn't be ("The document “Name” could not be opened.") and adds the
    /// error's failure reason, not its description: the reason says what's wrong with the file.
    nonisolated private static func openingError(_ error: BadgeFileError) -> NSError {
        let reason = switch error {
        case let .damaged(detail): "The badge is damaged. \(detail)"
        case .notABadge, .tooLarge: error.localizedDescription
        }
        let bridged = error as NSError
        return NSError(domain: bridged.domain, code: bridged.code,
                       userInfo: [NSLocalizedDescriptionKey: error.localizedDescription, NSLocalizedFailureReasonErrorKey: reason])
    }

    private func apply(_ file: BadgeFileContents) {
        design = file.design
        assets = file.assets
        missingAssets = file.missingAssets
        undoManager?.removeAllActions()
        onReload?()
        // Revert: the window is already up.
        if !windowControllers.isEmpty { DispatchQueue.main.async { self.warnAboutMissingPictures() } }
    }

    /// Pictures the file names but couldn't give back, told to the person once the window is up.
    private var missingAssets: Set<AssetID> = []

    override func showWindows() {
        super.showWindows()
        warnAboutMissingPictures()
    }

    /// Says once that some pictures couldn't be read. The badge still opens, and their layers draw as gray
    /// placeholders until a picture is chosen again.
    private func warnAboutMissingPictures() {
        guard !missingAssets.isEmpty, let window = windowControllers.first?.window else { return }
        let count = missingAssets.count
        missingAssets = []
        let alert = NSAlert()
        alert.messageText = count == 1 ? "A picture in this badge couldn’t be read."
            : "\(count) pictures in this badge couldn’t be read."
        alert.informativeText = "The layers that use them show a gray placeholder. Select one and choose Replace Image "
            + "in the inspector to pick the picture again."
        alert.beginSheetModal(for: window)
    }

    /// True while macOS autosaves: text being typed stays in its editor until the person finishes.
    private var isAutosaving = false

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        isAutosaving = saveOperation == .autosaveInPlaceOperation || saveOperation == .autosaveElsewhereOperation
            || saveOperation == .autosaveAsOperation
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            self?.isAutosaving = false
            completionHandler(error)
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        if !isAutosaving { onWillSave?() }
        return try BadgeFile.write(design, assets: assets.keeping(design.assetIDs))
    }

    // MARK: Names

    /// New badges are "Untitled Badge", "Untitled Badge 2" and so on. (A duplicate is named after what it copies.)
    override func defaultDraftName() -> String { "Untitled Badge" }
}
