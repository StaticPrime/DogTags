import DogTagsKit
import Foundation

/// How to reach the files badges are linked to. The badge keeps only a file's name; where it is stays on this Mac, in the app's
/// preferences, under the link's id: a badge sent to someone else says nothing about where the file was.
enum LinkedFiles {
    private static let key = "LinkedFiles"
    /// Of links taken away since DogTags opened, in case Undo brings one back.
    private static var removed: [UUID: Data] = [:]

    private static var bookmarks: [String: Data] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: key) }
    }

    /// Remembers where a link's file is, and that DogTags may read it.
    static func remember(_ file: URL, for link: UUID) throws {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        bookmarks[link.uuidString] = try file.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    static func forget(_ link: UUID) {
        guard let bookmark = bookmarks[link.uuidString] else { return }
        removed[link] = bookmark
        bookmarks[link.uuidString] = nil
    }

    /// What leads to a link's file; nil when it was linked on another Mac.
    static func bookmark(for link: UUID) -> Data? {
        if let bookmark = bookmarks[link.uuidString] { return bookmark }
        // Undo brought the link back.
        guard let bookmark = removed.removeValue(forKey: link) else { return nil }
        bookmarks[link.uuidString] = bookmark
        return bookmark
    }

    /// The file a bookmark leads to, wherever it has been moved, or nil when it's gone. It can wait on a disk or a server: call it
    /// off the main thread.
    nonisolated static func file(from bookmark: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        // One in the Trash was meant to be gone.
        guard FileManager.default.isReadableFile(atPath: url.path), !url.pathComponents.contains(".Trash") else { return nil }
        return (url, isStale)
    }

    // MARK: Saying so

    /// What the last refresh did, by link, until DogTags quits.
    private static var outcomes: [UUID: (date: Date?, text: String)] = [:]

    static func note(_ outcome: String, for source: LinkedSource) { outcomes[source.id] = (source.refreshed, outcome) }

    /// "Read today at 9:41 AM", and under it "2 added, 3 updated".
    static func status(of source: LinkedSource, now: Date = Date()) -> String {
        guard let date = source.refreshed else { return "Not read yet" }
        let time = date.formatted(date: .omitted, time: .shortened), calendar = Calendar.current
        let read = calendar.isDate(date, inSameDayAs: now) ? "Read today at \(time)" : "Read \(date.formatted(date: .abbreviated, time: .omitted)) at \(time)"
        // Undo can take the link back to before.
        guard let outcome = outcomes[source.id], outcome.date == source.refreshed else { return read }
        return "\(read)\n\(outcome.text)"
    }
}
