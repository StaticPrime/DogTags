import AppKit
import DogTagsKit
import Observation

/// Where a database is: on a server, or in a file on this Mac.
nonisolated enum DatabasePlace: Hashable, Codable, Sendable {
    case server(DatabaseAddress)
    case file(DatabaseFile)

    var kind: DatabaseKind {
        switch self {
        case let .server(address): address.kind
        case .file: .sqlite
        }
    }

    /// Whether it's the same database, reached as the same person: only how that's kept private can differ.
    func isSame(as other: DatabasePlace) -> Bool {
        switch (self, other) {
        case let (.server(one), .server(two)): one.isSameSignIn(as: two) && one.database == two.database
        case let (.file(one), .file(two)): one.path == two.path
        default: false
        }
    }
}

nonisolated extension DatabaseAddress {
    /// Whether the same person signs in to the same server: what a password that's kept is for.
    func isSameSignIn(as other: DatabaseAddress) -> Bool {
        kind == other.kind && host.caseInsensitiveCompare(other.host) == .orderedSame && port == other.port && user == other.user
    }
}

/// A database that's a file, and DogTags' leave to read it.
nonisolated struct DatabaseFile: Hashable, Codable, Sendable {
    /// Where it was when it was last opened.
    private(set) var path: String
    /// What leads to it, or to the folder it's in, wherever that has been moved.
    let bookmark: Data
    /// Whether it's the folder DogTags is let in to. A database that another app has open has its latest changes in files next to it.
    let isByFolder: Bool

    /// A file somebody has just chosen.
    init(_ file: URL) throws {
        path = file.path
        bookmark = try Self.bookmark(of: file)
        isByFolder = false
    }

    /// A file in a folder somebody has just chosen.
    init(_ name: String, in folder: URL) throws {
        path = folder.appendingPathComponent(name).path
        bookmark = try Self.bookmark(of: folder)
        isByFolder = true
    }

    private static func bookmark(of place: URL) throws -> Data {
        let isScoped = place.startAccessingSecurityScopedResource()
        defer { if isScoped { place.stopAccessingSecurityScopedResource() } }
        return try place.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    var name: String { URL(fileURLWithPath: path).lastPathComponent }

    /// Where the file is now, what DogTags is let in to, and the same with a fresh bookmark if it has been moved. Nil when it's gone. It can wait on
    /// a disk: call it off the main thread.
    func found() -> (file: URL, scope: URL, now: DatabaseFile)? {
        guard let found = LinkedFiles.file(from: bookmark) else { return nil }
        let file = isByFolder ? found.url.appendingPathComponent(name) : found.url
        let isScoped = found.url.startAccessingSecurityScopedResource()
        defer { if isScoped { found.url.stopAccessingSecurityScopedResource() } }
        guard !isByFolder || FileManager.default.isReadableFile(atPath: file.path) else { return nil }
        guard found.isStale || file.path != path else { return (file, found.url, self) }
        return (file, found.url, (try? isByFolder ? DatabaseFile(name, in: found.url) : DatabaseFile(file)) ?? self)
    }
}

/// A database that has been connected to from this Mac, to connect to again without typing it all.
nonisolated struct KeptConnection: Identifiable, Hashable, Codable, Sendable {
    enum Password: String, Codable, Sendable {
        /// It let DogTags in without one.
        case none
        /// It's in the Keychain.
        case kept
        /// It's asked for each time.
        case asked
    }

    let id: UUID
    var place: DatabasePlace
    var password: Password
    /// When it was last connected to.
    var used: Date
}

/// What a badge's link to a database leads to, on this Mac.
nonisolated struct KeptDatabaseLink: Hashable, Codable, Sendable {
    var connection: UUID
    /// The table or the query.
    var content: DatabaseContent
    /// The columns that are left out for what's in them, once that has been said.
    var skippedColumns: [String] = []
}

/// Where preferences are written: this Mac's, or nowhere for checks.
struct PreferenceBox {
    let read: (_ key: String) -> [String: Data]
    let write: (_ key: String, [String: Data]) -> Void

    static let standard = PreferenceBox(read: { UserDefaults.standard.dictionary(forKey: $0) as? [String: Data] ?? [:] },
                                        write: { UserDefaults.standard.set($1.isEmpty ? nil : $1, forKey: $0) })

    static func memory() -> PreferenceBox {
        let contents = Locked([String: [String: Data]]())
        return PreferenceBox(read: { key in contents.withLock { $0[key] ?? [:] } }, write: { key, value in contents.withLock { $0[key] = value } })
    }
}

/// The databases this Mac's badges are linked to, and how to reach them. A badge says only that it's linked to one, of what kind, and what that's
/// called. The address, who signs in and what's read are in the app's preferences, by the link's id as linked files are, and passwords only in the
/// Keychain. Nothing here connects to anything.
@Observable
final class DatabaseConnections {
    static let shared = KeyStores.isDebugLaunch ? DatabaseConnections(preferences: .memory(), passwords: MemoryDatabasePasswords())
        : DatabaseConnections(preferences: .standard, passwords: KeychainDatabasePasswords())

    static let connectionsKey = "DatabaseConnections", linksKey = "LinkedDatabases"

    /// The last used first.
    private(set) var connections: [KeptConnection] = []

    @ObservationIgnored let passwords: any DatabasePasswords
    @ObservationIgnored private let preferences: PreferenceBox
    @ObservationIgnored private var links: [UUID: KeptDatabaseLink] = [:]
    /// The Keychain can wait on a question to the person, so it has a thread of its own, and is asked one thing after another.
    @ObservationIgnored private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.database-passwords", qos: .userInitiated)

    /// Of links taken away since DogTags opened, in case Undo brings one back.
    private struct Removed {
        var link: KeptDatabaseLink
        /// The connection that went with it, if it did.
        var connection: KeptConnection?
        var password: Task<String?, Never>?
    }
    @ObservationIgnored private var removed: [UUID: Removed] = [:]
    /// Passwords on their way back into the Keychain, by connection.
    @ObservationIgnored private var returning: [UUID: Task<Void, Never>] = [:]
    /// Taking passwords away that may be left over.
    @ObservationIgnored private var cleaning: Task<Void, Never>?
    @ObservationIgnored private var undoing: [any NSObjectProtocol] = []
    /// What the open badges were linked to just before Undo or Redo.
    @ObservationIgnored private var linked: Set<UUID> = []

    init(preferences: PreferenceBox, passwords: any DatabasePasswords) {
        self.preferences = preferences
        self.passwords = passwords
        // Anything that can't be read (damaged, or a newer version's) is passed over, and stays where it is.
        func read<Value: Decodable>(_ key: String, as type: Value.Type) -> [UUID: Value] {
            preferences.read(key).reduce(into: [:]) { result, entry in
                if let id = UUID(uuidString: entry.key), let value = try? JSONDecoder().decode(Value.self, from: entry.value) { result[id] = value }
            }
        }
        connections = read(Self.connectionsKey, as: KeptConnection.self).filter { $0.key == $0.value.id }.values.sorted { $0.used > $1.used }
        links = read(Self.linksKey, as: KeptDatabaseLink.self)
    }

    private func write(_ value: (some Encodable)?, for id: UUID, in key: String) {
        var all = preferences.read(key)
        all[id.uuidString] = value.flatMap { try? JSONEncoder().encode($0) }
        preferences.write(key, all)
    }

    func connection(_ id: UUID) -> KeptConnection? { connections.first { $0.id == id } }

    /// How many badges' links use a connection.
    func linkCount(of connection: UUID) -> Int { links.values.count { $0.connection == connection } }

    // MARK: Connections

    /// What was done about a password when connecting.
    enum PasswordChange: Equatable {
        /// There isn't one.
        case none
        /// It's the one that's kept, or asked for, already.
        case same
        /// It's this one, to keep.
        case keep(String)
        /// It's to be asked for each time.
        case ask
    }

    /// Remembers a database that has just been connected to, in place of `id`, or of the same one. What's wrong with keeping its password, if
    /// anything is, comes back too: the connection is remembered regardless, and the password asked for the next time.
    func remember(_ place: DatabasePlace, as id: UUID? = nil, password change: PasswordChange) async -> (connection: KeptConnection, problem: String?) {
        let known = id.flatMap(connection) ?? connections.first { $0.place.isSame(as: place) }
        var connection = KeptConnection(id: known?.id ?? UUID(), place: place, password: known?.password ?? .none, used: Date()), problem: String?
        await returning[connection.id]?.value
        do {
            switch change {
            case .same: break
            case .none, .ask:
                if connection.password == .kept { try await run { [passwords, connection] in try passwords.remove(connection.id) } }
                connection.password = change == .none ? .none : .asked
            case let .keep(password):
                connection.password = .asked
                let name = DatabaseNames.name(of: place)
                try await run { [passwords, connection] in try passwords.keep(password, for: connection.id, name: name) }
                connection.password = .kept
            }
        } catch {
            if case .keep = change { problem = "The password couldn’t be kept, so DogTags will ask for it. \(DatabasePasswordProblem(error).localizedDescription)" }
            if change != .same { connection.password = .asked }
        }
        put(connection)
        return (connection, problem)
    }

    /// Notes that a connection has just been used, and where a file has been moved to. One that has been forgotten meanwhile stays forgotten, and
    /// a server is reached the way somebody has chosen meanwhile.
    func wasUsed(_ id: UUID, at place: DatabasePlace) {
        guard var connection = connection(id) else { return }
        if case .file = place { connection.place = place }
        connection.used = Date()
        put(connection)
    }

    private func put(_ connection: KeptConnection) {
        connections.removeAll { $0.id == connection.id }
        connections.append(connection)
        connections.sort { $0.used > $1.used }
        write(connection, for: connection.id, in: Self.connectionsKey)
    }

    /// The password that's kept for a connection. Throws `DatabasePasswordProblem` when it can't be had.
    func password(for connection: KeptConnection) async throws -> String {
        guard connection.password == .kept else { return "" }
        await returning[connection.id]?.value
        do {
            guard let password = try await run({ [passwords] in try passwords.password(for: connection.id) }) else { throw DatabasePasswordProblem.gone }
            return password
        } catch {
            throw DatabasePasswordProblem(error)
        }
    }

    /// Forgets a connection and its password. Badges that use it ask for the connection the next time they're refreshed.
    func forget(connection id: UUID) {
        guard let connection = connection(id) else { return }
        take(connection)
        for (link, removed) in removed where removed.link.connection == id { self.removed[link]?.connection = nil }
    }

    /// Takes a connection away, and its password out of the Keychain. The password comes back, for as long as Undo may want it.
    @discardableResult
    private func take(_ connection: KeptConnection) -> Task<String?, Never>? {
        connections.removeAll { $0.id == connection.id }
        write(KeptConnection?.none, for: connection.id, in: Self.connectionsKey)
        guard connection.password != .none else { return nil }
        let before = returning.removeValue(forKey: connection.id)
        guard connection.password == .kept else {
            // One that couldn't be replaced by a new one may be there still.
            cleaning = Task { [passwords, last = cleaning] in
                await last?.value
                await before?.value
                try? await run { try passwords.remove(connection.id) }
            }
            return nil
        }
        return Task { [passwords] in
            await before?.value
            return try? await run {
                let password = try? passwords.password(for: connection.id)
                try passwords.remove(connection.id)
                return password
            }
        }
    }

    // MARK: Links

    /// What a badge's link leads to; nil when it was linked on another Mac.
    func link(_ id: UUID) -> KeptDatabaseLink? {
        restore(id)
        return links[id]
    }

    func remember(_ link: KeptDatabaseLink, for id: UUID) {
        let old = links[id]?.connection
        links[id] = link
        removed[id] = nil
        write(link, for: id, in: Self.linksKey)
        // Another badge can have been the last to use it, and have let go of it while this one's columns were chosen.
        if let gone = removed.values.first(where: { $0.connection?.id == link.connection }) { bringBack(gone) }
        watchForUndo()
        // One that was replaced, when nothing else uses it.
        if let old, old != link.connection, linkCount(of: old) == 0, let connection = connection(old) { take(connection) }
    }

    /// Lets go of a link, and of its connection when nothing else uses that, unless it's to stay to choose from.
    func forget(link id: UUID, keepsConnection: Bool = false) {
        guard let link = links.removeValue(forKey: id) else { return }
        write(KeptDatabaseLink?.none, for: id, in: Self.linksKey)
        var gone = Removed(link: link)
        if !keepsConnection, linkCount(of: link.connection) == 0, let connection = connection(link.connection) {
            gone.connection = connection
            gone.password = take(connection)
        }
        removed[id] = gone
        watchForUndo()
    }

    /// Puts a link back that was let go of, with its connection and password.
    private func restore(_ id: UUID) {
        guard links[id] == nil, let gone = removed.removeValue(forKey: id) else { return }
        links[id] = gone.link
        write(gone.link, for: id, in: Self.linksKey)
        bringBack(gone)
    }

    /// Puts back the connection that went with a link, and its password.
    private func bringBack(_ gone: Removed) {
        guard let connection = gone.connection, self.connection(connection.id) == nil else { return }
        put(connection)
        guard let password = gone.password else { return }
        let name = DatabaseNames.name(of: connection.place)
        returning[connection.id] = Task { [passwords] in
            guard let password = await password.value else { return }
            try? await run { try passwords.keep(password, for: connection.id, name: name) }
        }
    }

    /// Undo and Redo change what badges are linked to without a word to anybody: links come back, and others are let go of.
    private func watchForUndo() {
        guard undoing.isEmpty else { return }
        func watch(_ name: Notification.Name, _ work: @escaping @MainActor (DatabaseConnections) -> Void) {
            undoing.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if let self { work(self) } } })
        }
        for name in [Notification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] { watch(name) { $0.linked = $0.openLinks } }
        // How an undone link was connected to stays to choose from, as after an import. Redo does again what was done at first, an Unlink too.
        watch(.NSUndoManagerDidUndoChange) { $0.follow(keepsConnections: true) }
        watch(.NSUndoManagerDidRedoChange) { $0.follow(keepsConnections: false) }
    }

    private var openLinks: Set<UUID> { Set(BadgeWindowController.all.compactMap(\.controller.data.source?.id)) }

    private func follow(keepsConnections: Bool) {
        let now = openLinks
        // First those that come back, which may use the same connection.
        for id in now { restore(id) }
        for id in linked.subtracting(now) { forget(link: id, keepsConnection: keepsConnections) }
        linked = []
    }

    /// Waits until everything that was begun with passwords is done.
    func settle() async {
        for task in returning.values { await task.value }
        await cleaning?.value
        for gone in removed.values { _ = await gone.password?.value }
        try? await run {}
    }

    private func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }
}

/// Why a database's password can't be had or kept, in words.
nonisolated enum DatabasePasswordProblem: Error, LocalizedError, Hashable {
    case gone
    case refused(KeyStoreError)

    init(_ error: any Error) { self = error as? DatabasePasswordProblem ?? .refused(error as? KeyStoreError ?? .damaged) }

    var errorDescription: String? {
        switch self {
        case .gone, .refused(.damaged), .refused(.newerVersion): "The password isn’t in the Keychain any more. Type it to go on."
        case .refused(.locked): "The Keychain, where the password is, is locked. Unlock it, or type the password."
        case .refused(.denied): "macOS didn’t let DogTags use the Keychain, where the password is. Type it to go on."
        case let .refused(.other(status)): "The Keychain, where the password is, couldn’t be used. (\(status)) Type it to go on."
        }
    }
}
