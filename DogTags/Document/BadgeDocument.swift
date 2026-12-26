import AppKit
import DogTagsKit
import os

/// A badge window's model: the design, the pictures it keeps, and file handling.
@objc(BadgeDocument)
final class BadgeDocument: NSDocument {
    var design = BadgeDesign.blank()
    var assets = AssetStore()
    /// What's been printed. Kept beside the design, so undoing an edit doesn't unprint a badge.
    private(set) var history = PrintHistory()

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
        if fileURL == nil, design == .blank(), let sample = DebugLaunchOptions.sample { design = sample }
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
        history = file.history
        (savedDesign, savedHistory) = (file.design, file.history)
        isMissingRecords = file.isMissingRecords
        isFromNewerVersion = file.isFromNewerVersion
        undoManager?.removeAllActions()
        onReload?()
        // Revert: the window is already up.
        if !windowControllers.isEmpty { DispatchQueue.main.async { self.warnAboutDamage() } }
    }

    /// Pictures the file names but couldn't give back, told to the person once the window is up.
    private var missingAssets: Set<AssetID> = []
    /// Whether the file has records, or a history of prints, that couldn’t be read.
    private var isMissingRecords = false
    /// Whether a newer version of DogTags wrote the file, so there can be more in it than this one knows.
    private var isFromNewerVersion = false

    override func showWindows() {
        super.showWindows()
        warnAboutDamage()
    }

    /// Says once what couldn't be read of the file.
    private func warnAboutDamage() {
        guard isMissingRecords || isFromNewerVersion, let window = windowControllers.first?.window else { return warnAboutMissingPictures() }
        let isNewer = !isMissingRecords
        isMissingRecords = false
        isFromNewerVersion = false
        // Let go of the file, so saving can't write over records that might still be recovered from it, or what's new in it.
        let name = displayName ?? "Badge"
        fileURL = nil
        displayName = name
        updateChangeCount(.changeReadOtherContents)
        let alert = NSAlert()
        if isNewer {
            alert.messageText = "This badge was made with a newer version of DogTags."
            alert.informativeText = "Some of it may be missing or look different here. DogTags opened it as a new badge and left the file as it "
                + "was, so nothing in it is lost. Update DogTags to go on working on the file itself."
        } else {
            alert.messageText = "Some of this badge’s records or print history couldn’t be read."
            alert.informativeText = "The file is damaged. DogTags opened what it could as a new badge and left the file as it was, so "
                + "nothing in it is lost. Save the new badge under another name to keep it."
        }
        alert.beginSheetModal(for: window) { [weak self] _ in self?.warnAboutMissingPictures() }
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

    /// The badge as it was when a save began. With hundreds of photos a badge takes seconds to write, so that's done off the main
    /// thread, from this, while the person goes on looking around. (AppKit has an edit made meanwhile wait for the file.)
    private nonisolated struct Snapshot: Sendable {
        var design: BadgeDesign
        var assets: AssetStore
        var history: PrintHistory

        func data() throws -> Data { try BadgeFile.write(design, assets: assets.keeping(design.assetIDs), history: history) }
    }
    private var snapshot: Snapshot { Snapshot(design: design, assets: assets, history: history) }
    /// What the saves going on are to write.
    private let saving = OSAllocatedUnfairLock<Snapshot?>(initialState: nil)
    private var savesGoingOn = 0
    /// How many saves have begun. What's changed after one isn't in its file.
    private(set) var savesBegun = 0

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        // While macOS autosaves, text being typed stays in its editor until the person finishes.
        let isAutosaving = saveOperation == .autosaveInPlaceOperation || saveOperation == .autosaveElsewhereOperation
            || saveOperation == .autosaveAsOperation
        if !isAutosaving { onWillSave?() }
        savesGoingOn += 1
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            if let self {
                savesGoingOn -= 1
                if savesGoingOn == 0 { saving.withLock { $0 = nil } }
            }
            completionHandler(error)
        }
    }

    /// Asked as a save begins, which can be a moment after `save`: what's changed later counts as not saved. So what's written is the
    /// badge as it is now.
    override func changeCountToken(for saveOperation: NSDocument.SaveOperationType) -> Any {
        let snapshot = snapshot
        if savesGoingOn > 0 { saving.withLock { $0 = snapshot } }
        savesBegun += 1
        return super.changeCountToken(for: saveOperation)
    }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        saving.withLock { $0 != nil }
    }

    nonisolated override func data(ofType typeName: String) throws -> Data {
        if let snapshot = saving.withLock({ $0 }) {
            // What's being written is safe from what's done next.
            unblockUserInteraction()
            return try snapshot.data()
        }
        // Not a save: a badge being duplicated, say.
        let snapshot = MainActor.assumeIsolated {
            onWillSave?()
            return self.snapshot
        }
        return try snapshot.data()
    }

    // MARK: Unsaved changes

    /// The history as it is in the file, and the design: nil for a badge that has never been saved.
    private var savedHistory = PrintHistory()
    private var savedDesign: BadgeDesign?

    /// Undoing an edit from before the last save counts as one change less, and with a print's one more that comes to none: the badge
    /// would close without saving. So does undoing a step that began before a save and went on after it, as the numbers of a print's chips
    /// do. So while the history or the design isn't what's in the file there's always a change left.
    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        if change == .changeCleared { (savedDesign, savedHistory) = (design, history) }
        guard [.changeDone, .changeUndone, .changeRedone].contains(change), !hasUnautosavedChanges else { return }
        if history != savedHistory || savedDesign.map({ $0 != design }) ?? false { super.updateChangeCount(.changeDone) }
    }

    /// After a save. The history can have changed while the file was written.
    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {
        if let written = saving.withLock({ $0 }) { (savedDesign, savedHistory) = (written.design, written.history) }
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
    }

    // MARK: Print history

    /// Notes a print, or forgets some. Not undoable: the cards are printed either way.
    func editHistory(_ edit: (inout PrintHistory) -> Void) {
        var changed = history
        edit(&changed)
        guard changed != history else { return }
        history = changed
        updateChangeCount(.changeDone)
        for case let window as BadgeWindowController in windowControllers { window.controller.notify(.data) }
    }

    // MARK: Names

    /// New badges are "Untitled Badge", "Untitled Badge 2" and so on. (A duplicate is named after what it copies.)
    override func defaultDraftName() -> String { "Untitled Badge" }
}
