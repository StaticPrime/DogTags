#if DEBUG
import DogTagsKit
import Foundation

/// A desk for the smart card check: readers that aren't there, and simulated cards. It stands in for the Mac's readers through
/// `ChipReaders.standIn`, so everything above that is the app's own.
final class CheckDesk {
    /// The readers plugged in, in order, with the card on each.
    private var places: [(name: String, card: CheckCard?)] = []

    convenience init(_ names: String...) { self.init(names) }

    init(_ names: [String]) {
        places = names.map { ($0, nil) }
        tell()
    }

    func plugIn(_ name: String, with card: CheckCard? = nil) {
        places.append((name, card))
        card?.isAway = false
        tell()
    }

    func unplug(_ name: String) {
        places.first { $0.name == name }?.card?.isAway = true
        places.removeAll { $0.name == name }
        tell()
    }

    /// Puts a card on a reader, or the only one, in place of any that's there.
    func put(_ card: CheckCard, on name: String? = nil) {
        guard let index = places.firstIndex(where: { $0.name == name ?? places.first?.name }) else { return }
        places[index].card = card
        card.isAway = false
        tell()
    }

    /// Takes the card off a reader, or off all of them.
    func takeAway(from name: String? = nil) {
        for index in places.indices where name == nil || places[index].name == name {
            places[index].card?.isAway = true
            places[index].card = nil
        }
        tell()
    }

    func putAway() {
        ChipReaders.standIn = nil
        places = []
    }

    private func tell() {
        ChipReaders.standIn = (places.map { ChipReaders.Reader(name: $0.name, hasCard: $0.card.map { !$0.isMute } ?? false, isUnreadable: $0.card?.isMute == true) }, { [weak self] reader in
            guard let card = self?.places.first(where: { $0.name == reader.name })?.card else { throw ChipError.cardGone }
            return card
        })
    }
}

/// A card for the check: a simulated one, that can be on the desk or off it, or lie on it so that the reader can't make it out.
nonisolated final class CheckCard: ChipChannel, @unchecked Sendable {
    /// What a card can be besides new.
    enum Condition { case new, locked, worn, mute }

    let greeting: Data
    let kind: ChipKind
    let condition: Condition
    let chip: SimulatedChip
    /// The keys its sectors have, when they aren't the factory's.
    private let keys: [Int: Data]
    /// How long it takes over a command.
    private let pace: Duration
    private let lock = NSLock()
    private var words: [String] = []
    private var sectors: [Int: String] = [:]
    private var count = 0
    private var writes = 0
    private var away = false
    private var commandsLeft: Int?
    /// Whether it's been made what it's to be.
    private var isReady = false
    /// Whether it's been put down since it was last asked anything.
    private var isBack = false

    convenience init(_ number: String) { self.init(.ntag215, number) }

    /// - Parameter number: Nil for one that gives another each time.
    init(_ kind: ChipKind, _ number: String?, _ condition: Condition = .new, keys: [Int: Data] = [:], pace: Duration = .milliseconds(1)) {
        let digits = number ?? "08A1B2C3"
        self.kind = kind
        self.condition = condition
        self.keys = keys
        self.pace = pace
        chip = SimulatedChip(kind, number: Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits.dropFirst($0).prefix(2), radix: 16)! }))
        greeting = chip.greeting
    }

    /// A MIFARE DESFire card, as whoever had it before left it.
    init(_ desfire: SimulatedDESFire, pace: Duration = .zero) {
        (kind, condition, keys) = (.desfire, .new, [:])
        self.pace = pace
        chip = SimulatedChip(desfire)
        greeting = chip.greeting
    }

    /// The words a door finds in a file with a key; nil when it can't read it.
    func words(inFile file: Int, of application: Int, with key: Data?) async -> String? {
        await chip.desfire?.contents(ofFile: file, in: application, with: key).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
    /// How many times it was given a wrong key.
    func refusedKeys() async -> Int { await chip.desfire?.refusedKeys ?? 0 }

    var isMute: Bool { condition == .mute }
    /// What a phone, or a door, would find on it.
    var written: [String] { lock.withLock { words } }
    var writtenSectors: [Int: String] { lock.withLock { sectors } }
    var commandCount: Int { lock.withLock { count } }
    /// How many times something's been written to it.
    var writeCount: Int { lock.withLock { writes } }
    var isAway: Bool {
        get { lock.withLock { away } }
        set {
            lock.withLock {
                if away, !newValue { isBack = true }
                away = newValue
            }
        }
    }
    /// Has somebody take it away after so many commands more.
    func leave(after count: Int?) { lock.withLock { commandsLeft = count } }

    func send(_ command: Data) async throws -> Data {
        if pace > .zero { try await Task.sleep(for: pace) }
        let (starts, returns) = try lock.withLock {
            if let left = commandsLeft {
                if left <= 0 { away = true }
                commandsLeft = left - 1
            }
            guard !away else { throw ChipError.cardGone }
            count += 1
            defer { (isReady, isBack) = (true, false) }
            return (!isReady, isBack)
        }
        if starts {
            if condition == .locked { await chip.lock() }
            for (sector, key) in keys { await chip.setKeys(key, key, inSector: sector) }
        }
        if returns { await chip.putBack() }
        let instruction = command.dropFirst().first
        // Pages and blocks; or applications, their keys, files, and what's in them.
        let isWriting = kind == .desfire ? [0xCA, 0xC4, 0xCD, 0xDF, 0x3D].contains(instruction) : instruction == 0xD6
        // One that's worn out says it's written, and isn't.
        if isWriting, condition == .worn { return Data([0x90, 0x00]) }
        let answer = try await chip.send(command)
        if isWriting { await look() }
        return answer
    }

    /// Finds out what's on it now, so it can be asked for at any time.
    private func look() async {
        let messages = await chip.messages?.map(\.words) ?? []
        var found: [Int: String] = [:]
        for sector in 1..<max(kind.sectorCount, 1) {
            let bytes = await chip.contents(ofSector: sector)?.filter { $0 != 0 } ?? Data()
            if !bytes.isEmpty { found[sector] = String(decoding: bytes, as: UTF8.self) }
        }
        lock.withLock { (words, sectors, writes) = (messages, found, writes + 1) }
    }
}

/// Readers under `ChipReaders` for the check of how it uses them: one at a time, always let go of, never waited for forever.
nonisolated final class CheckSlots: CardSlots, @unchecked Sendable {
    /// What was done with a card, in order.
    final class Card: SlotCard, @unchecked Sendable {
        enum Mood { case fine, silent, taken, slowToOpen, short, broken }
        let greeting = Data([0x3B])
        let mood: Mood
        private let events = Locked<[String]>([])

        init(_ mood: Mood = .fine) { self.mood = mood }
        var log: [String] { events.withLock { $0 } }
        private func note(_ event: String) { events.withLock { $0.append(event) } }

        func begin() async throws {
            if mood == .taken { try await Task.sleep(for: .seconds(3_600)) }
            if mood == .slowToOpen { try await Task.sleep(for: .milliseconds(400)) }
            note("begin")
        }

        func transmit(_ command: Data) async throws -> Data {
            note("command")
            switch mood {
            case .silent: try await Task.sleep(for: .seconds(3_600))
            case .short: return Data([0x90])
            case .broken: throw CocoaError(.fileReadUnknown)
            default: break
            }
            return Data([0x90, 0x00])
        }

        func end() { note("end") }
    }

    private let state = Locked<(changed: (@Sendable ([CardSlot]) -> Void)?, slots: [CardSlot], card: Card?, starts: Int, stops: Int)>((nil, [], nil, 0, 0))
    var starts: Int { state.withLock { $0.starts } }
    var stops: Int { state.withLock { $0.stops } }

    func start(_ changed: @escaping @Sendable ([CardSlot]) -> Void) {
        let slots = state.withLock { state in
            state.changed = changed
            state.starts += 1
            return state.slots
        }
        changed(slots)
    }

    func stop() {
        state.withLock { state in
            state.changed = nil
            state.stops += 1
        }
    }

    func card(on name: String) async -> (any SlotCard)? { state.withLock { $0.card } }

    func show(_ slots: [CardSlot], card: Card? = nil) {
        let changed = state.withLock { state in
            (state.slots, state.card) = (slots, card)
            return state.changed
        }
        changed?(slots)
    }
}
#endif
