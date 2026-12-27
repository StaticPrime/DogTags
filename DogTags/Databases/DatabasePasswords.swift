import Foundation

/// Where databases' passwords are kept between launches, by the connection's id. Every call may wait, on the disk or on the person answering a
/// question from macOS, so none is made on the main thread. They throw `KeyStoreError`.
nonisolated protocol DatabasePasswords: Sendable {
    /// Nil when it isn't there.
    func password(for connection: UUID) throws -> String?
    /// Keeps a password, in place of the one there was. `name` is what the connection's called.
    func keep(_ password: String, for connection: UUID, name: String) throws
    /// Lets one go. One that isn't there is no error.
    func remove(_ connection: UUID) throws
}

/// The login Keychain: a generic password for each connection, under a service of their own. Never synced.
nonisolated struct KeychainDatabasePasswords: DatabasePasswords {
    static let usualService = "com.pugglesoft.DogTags.database-passwords"

    private let items: KeychainItems

    init(service: String = usualService, calls: KeychainCalls = .system) { items = KeychainItems(service: service, calls: calls) }

    func password(for connection: UUID) throws -> String? {
        guard let data = try items.read(connection.uuidString) else { return nil }
        guard let password = String(data: data, encoding: .utf8) else { throw KeyStoreError.damaged }
        return password
    }

    func keep(_ password: String, for connection: UUID, name: String) throws { try items.keep(Data(password.utf8), as: connection.uuidString, label: Self.label(for: name)) }

    func remove(_ connection: UUID) throws { try items.remove(connection.uuidString) }

    /// What Keychain Access lists it as.
    static func label(for name: String) -> String { "DogTags database password “\(name)”" }
}

/// Passwords kept only until DogTags quits, for checks.
nonisolated final class MemoryDatabasePasswords: DatabasePasswords {
    private struct Contents {
        var items: [UUID: String] = [:]
        var refusal: KeyStoreError?
        var reads = 0
    }
    private let contents = Locked(Contents())

    private func use<Value>(_ work: (inout Contents) throws -> Value) throws -> Value {
        try contents.withLock { contents in
            if let refusal = contents.refusal { throw refusal }
            return try work(&contents)
        }
    }

    func password(for connection: UUID) throws -> String? {
        try use { contents in
            contents.reads += 1
            return contents.items[connection]
        }
    }

    func keep(_ password: String, for connection: UUID, name: String) throws { try use { $0.items[connection] = password } }
    func remove(_ connection: UUID) throws { try use { $0.items[connection] = nil } }

    // MARK: For checks

    /// Has it refuse everything, or nothing more.
    func refuse(_ error: KeyStoreError?) { contents.withLock { $0.refusal = error } }
    var count: Int { contents.withLock { $0.items.count } }
    /// How many times it was asked for one.
    var readCount: Int { contents.withLock { $0.reads } }
}
