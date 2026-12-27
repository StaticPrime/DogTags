import DogTagsKit
import Foundation
import Observation

/// The keys to sectors of MIFARE Classic cards and files of MIFARE DESFire cards, for the app: which there are, by name, and the way to get one
/// to write a card with.
///
/// Nobody whose badges have neither ever has the Keychain read for them.
@Observable
final class SectorKeys {
    static let shared = SectorKeys(store: KeyStores.isDebugLaunch ? MemorySectorKeyStore() : KeychainSectorKeyStore())

    enum Phase: Equatable {
        /// Nothing has needed them yet.
        case notAsked
        case loading
        case ready
        case refused(SectorKeyProblem)
    }

    private(set) var phase = Phase.notAsked
    /// The keys on this Mac, by name.
    private(set) var keys: [SectorKey] = []

    @ObservationIgnored let store: any SectorKeyStore
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// The Keychain can wait on a question to the person, so it's a thread of its own.
    @ObservationIgnored private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.sector-keys", qos: .userInitiated)

    init(store: any SectorKeyStore) { self.store = store }

    var isTemporary: Bool { store.isTemporary }
    func key(_ id: UUID) -> SectorKey? { keys.first { $0.id == id } }

    /// The keys on this Mac for one kind of card.
    func keys(_ kind: SectorKey.Kind) -> [SectorKey] { keys.filter { $0.kind == kind } }

    /// Whether a key a badge asks for is on this Mac. One that's for another kind of card isn't the one.
    func has(_ key: SectorKey) -> Bool { self.key(key.id)?.kind == key.kind }

    /// The name of a key a recipe uses that isn't on this Mac; nil when they all are, or it isn't known yet.
    func missing(for recipe: ChipRecipe) -> String? {
        guard phase == .ready else { return nil }
        return Self.kept(in: recipe).first { !has($0) }?.name
    }

    /// The same key, when it can be added here as the badge has it.
    func addable(for recipe: ChipRecipe) -> SectorKey? {
        guard phase == .ready, let missing = Self.kept(in: recipe).first(where: { !has($0) }), key(missing.id) == nil else { return nil }
        return missing
    }

    /// The keys a recipe's sectors and files are opened with, besides the factory's.
    static func kept(in recipe: ChipRecipe) -> [SectorKey] {
        func keys(_ keys: [ChipSector.Key], _ kind: SectorKey.Kind) -> [SectorKey] {
            keys.compactMap { if case let .kept(id, name) = $0 { SectorKey(id: id, name: name, kind: kind) } else { nil } }
        }
        return keys(recipe.sectors.filter { !$0.words.isEmpty }.map(\.key), .sector)
            + keys(recipe.applications.filter { $0.files.contains { !$0.words.isEmpty } }.flatMap(\.keys), .file)
    }

    // MARK: Reading them

    /// Finds out which keys there are, if that hasn't been done, or was refused. True once it's known.
    @discardableResult
    func load() async -> Bool {
        if loading == nil, phase != .ready {
            phase = .loading
            loading = Task {
                do { try await refresh() } catch { phase = .refused(SectorKeyProblem(error)) }
                loading = nil
            }
        }
        await loading?.value
        return phase == .ready
    }

    private func refresh() async throws {
        let found = try await run { [store] in try store.keys() }
        keys = found.sorted { ($0.name.localizedLowercase, $0.id.uuidString) < ($1.name.localizedLowercase, $1.id.uuidString) }
        phase = .ready
    }

    /// The keys a recipe needs. Throws `ChipError.missingKey` with the name of one that isn't here, or `SectorKeyProblem`.
    func open(for recipe: ChipRecipe) async throws -> OpenSectorKeys {
        let wanted = Self.kept(in: recipe)
        guard !wanted.isEmpty else { return OpenSectorKeys() }
        let secrets = try await run { [store] in
            try wanted.reduce(into: [UUID: SectorSecret]()) { secrets, key in
                guard secrets[key.id] == nil else { return }
                guard let secret = try store.secret(key.id), secret.kind == key.kind else { throw ChipError.missingKey(key.name) }
                secrets[key.id] = secret
            }
        }
        return OpenSectorKeys(secrets)
    }

    // MARK: Changing them

    /// A name as it's kept; nil when there's nothing in it.
    static func tidy(_ name: String) -> String? { SigningKeys.tidy(name) }

    /// Whether another key goes by a name: they're told apart by nothing else.
    func isTaken(_ name: String, besides id: UUID? = nil) -> Bool {
        guard let name = Self.tidy(name) else { return false }
        return keys.contains { $0.id != id && $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
    }

    /// Keeps a key. With `id`, it's one a badge asks for that isn't on this Mac.
    @discardableResult
    func add(_ secret: SectorSecret, named name: String, id: UUID = UUID()) async throws -> SectorKey {
        let key = SectorKey(id: id, name: Self.tidy(name) ?? "Card Key", kind: secret.kind)
        try await run { [store] in try store.keep(key, secret) }
        try await refresh()
        return key
    }

    func delete(_ id: UUID) async throws {
        try await run { [store] in try store.remove(id) }
        try await refresh()
    }

    /// Runs slow work with the keys, off the main thread.
    private func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { continuation.resume(with: Result(catching: work)) }
            }
        } catch let error as KeyStoreError {
            throw SectorKeyProblem(error)
        }
    }
}

/// Why card keys can't be read or kept, in words.
nonisolated struct SectorKeyProblem: Error, LocalizedError, Hashable {
    let error: KeyStoreError

    init(_ error: any Error) { self.error = (error as? SectorKeyProblem)?.error ?? error as? KeyStoreError ?? .damaged }

    var errorDescription: String? {
        switch error {
        case .locked: "The Keychain, where card keys are kept, is locked. Unlock it, then try again."
        case .denied: "macOS didn’t let DogTags use the Keychain, where card keys are kept. Try again, and allow it when macOS asks."
        case .damaged, .newerVersion: "The Keychain’s copy of this key is damaged. Delete the key, and type it in again."
        case let .other(status): "The Keychain, where card keys are kept, couldn’t be used. (\(status))"
        }
    }
}
