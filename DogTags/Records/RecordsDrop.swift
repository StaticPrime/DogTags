import AppKit
import DogTagsKit
import UniformTypeIdentifiers

/// What's dragged onto the records: a table to import, or pictures of people.
enum RecordsDrop {
    enum Contents: Equatable {
        case table(URL)
        /// Pictures, or folders of them.
        case pictures([URL])
        /// One picture that isn't a file: from a web page, or from an app that writes it out once it's dropped.
        case loosePicture
    }

    static let types = CanvasDrop.types

    static func contents(of pasteboard: NSPasteboard) -> Contents? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !files.isEmpty else { return CanvasDrop.pictureCount(pasteboard) == 1 ? .loosePicture : nil }
        if files.count == 1, TableFormat(fileExtension: files[0].pathExtension) != nil { return .table(files[0]) }
        let pictures = files.filter { PictureFiles.isPicture($0) || $0.hasDirectoryPath }
        return pictures.isEmpty ? nil : .pictures(pictures)
    }

    /// What a drag holds, looked at once however often it moves.
    private static var latest: (drag: Int, change: Int, contents: Contents?)?

    static func contents(of info: NSDraggingInfo) -> Contents? {
        let drag = info.draggingSequenceNumber, change = info.draggingPasteboard.changeCount
        if let latest, latest.drag == drag, latest.change == change { return latest.contents }
        let contents = contents(of: info.draggingPasteboard)
        latest = (drag, change, contents)
        return contents
    }

    /// Whether one person's picture is dragged.
    static func isOnePicture(_ contents: Contents?) -> Bool {
        switch contents {
        case let .pictures(files)?: files.count == 1 && !files[0].hasDirectoryPath
        case .loosePicture?: true
        case .table?, nil: false
        }
    }
}

/// The picture files among the ones chosen, those in folders too.
nonisolated struct PictureFiles: Sendable {
    /// In the order the Finder lists names in.
    var pictures: [URL] = []
    /// How many files were passed over because they aren't pictures.
    var others = 0
    /// Whether there were more files than are looked at.
    var isCut = false

    /// The most files gone through: past any badge's people.
    static let limit = 50_000

    static func isPicture(_ file: URL) -> Bool {
        guard let type = UTType(filenameExtension: file.pathExtension) else { return false }
        return RecordPhotoImport.readableTypes.contains { type.conforms(to: $0) }
    }

    /// Goes through files and folders. It can take a while for a large folder: call it off the main thread.
    static func find(in urls: [URL]) -> PictureFiles {
        var found = PictureFiles(), seen = Set<URL>(), count = 0
        func add(_ file: URL) {
            guard seen.insert(file.standardizedFileURL).inserted else { return }
            if isPicture(file) { found.pictures.append(file) } else { found.others += 1 }
        }
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
                add(url)
                continue
            }
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let file = files?.nextObject() as? URL {
                count += 1
                guard count <= limit else { found.isCut = true; break }
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { add(file) }
            }
        }
        found.pictures.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return found
    }
}
