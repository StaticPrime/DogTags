import DogTagsKit
import Foundation
import Observation

/// The smart card readers plugged into the Mac, and the card on each.
///
/// Nothing is asked of macOS until somebody watches, and no card is opened but in `withCard`. A launch that's checked or pictured never looks
/// at the Mac's readers: it has the ones in `standIn`, or none.
@Observable
final class ChipReaders {
    static let shared = ChipReaders()

    struct Reader: Identifiable, Hashable {
        var id: String { name }
        /// What the reader calls itself.
        var name: String
        var hasCard = false
        /// Whether there's something on it that doesn't answer: a card that isn't lying flat, or no smart card at all.
        var isUnreadable = false
    }

    private(set) var readers: [Reader] = []
    /// Whether it's too soon to say there are none: macOS takes a moment to find them.
    private(set) var isLooking = false
    /// How many cards have been put down on each reader since somebody began to watch.
    private(set) var arrivals: [String: Int] = [:]
    /// The same, as each reader that's there has counted them: one that's unplugged and plugged in again begins at none.
    @ObservationIgnored private var counts: [String: Int] = [:]

    @ObservationIgnored private let slots: any CardSlots
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var watchers = 0
    /// Counts the times watching began, so nothing said to an earlier one is taken for now.
    @ObservationIgnored private var round = 0

    init(slots: any CardSlots = KeyStores.isDebugLaunch ? NoCardSlots() : MacCardSlots(), patience: Duration = ReaderChannel.usualPatience) {
        self.slots = slots
        self.patience = patience
    }

    func reader(named name: String?) -> Reader? { readers.first { $0.name == name } }

    // MARK: Watching

    /// Starts keeping `readers` up to date, until `stop()` has been called as many times.
    func watch() {
        watchers += 1
        guard watchers == 1 else { return }
        round += 1
        isLooking = true
        let round = round
        #if DEBUG
        if usesStandIn { return standInChanged() }
        #endif
        slots.start { [weak self] slots in
            DispatchQueue.main.async { self?.changed(slots, in: round) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if self?.round == round { self?.isLooking = false }
        }
    }

    func stop() {
        guard watchers > 0 else { return }
        watchers -= 1
        guard watchers == 0 else { return }
        round += 1
        slots.stop()
        readers = []
        (arrivals, counts) = ([:], [:])
        isLooking = false
    }

    private func changed(_ slots: [CardSlot], in round: Int) {
        guard round == self.round, watchers > 0 else { return }
        if !slots.isEmpty { isLooking = false }
        let counts = Dictionary(slots.map { ($0.name, $0.arrivals) }) { first, _ in first }
        var all = arrivals
        for (name, count) in counts {
            let before = self.counts[name] ?? 0
            all[name, default: 0] += count < before ? count : count - before
        }
        self.counts = counts
        if arrivals != all { arrivals = all }
        let found = slots.map { Reader(name: $0.name, hasCard: $0.state == .card, isUnreadable: $0.state == .unreadable) }
        if readers != found { readers = found }
    }

    // MARK: Opening a card

    /// Waits for a card on a reader and opens it; it's let go of when `body` ends. Throws `ChipError.cardGone` when none comes in time, and
    /// `ChipReaderError` when there's no such reader or another app has the card.
    func withCard<T>(on reader: Reader, within patience: Duration, _ body: (any ChipChannel) async throws -> T) async throws -> T {
        watch()
        defer { stop() }
        guard try await Watching.until(within: patience, { self.reader(named: reader.name)?.hasCard == true }) else {
            throw self.reader(named: reader.name) == nil ? ChipReaderError.noReader : ChipError.cardGone
        }
        let channel = try await ReaderChannel(opening: card(on: reader), patience: self.patience)
        defer { channel.close() }
        return try await body(channel)
    }

    private func card(on reader: Reader) async throws -> any SlotCard {
        #if DEBUG
        if usesStandIn, let standIn = Self.standIn { return StandInCard(channel: try await standIn.card(reader)) }
        #endif
        guard let card = await slots.card(on: reader.name) else { throw ChipError.cardGone }
        return card
    }

    #if DEBUG
    /// Readers for checks, in place of real ones. Set again with other `readers`, it's as if they'd changed.
    static var standIn: (readers: [Reader], card: (Reader) async throws -> any ChipChannel)? {
        didSet { shared.standInChanged() }
    }

    private var usesStandIn: Bool { self === Self.shared && Self.standIn != nil }

    private func standInChanged() {
        guard watchers > 0, self === Self.shared else { return }
        let new = Self.standIn?.readers ?? []
        for reader in new where reader.hasCard && self.reader(named: reader.name)?.hasCard != true { arrivals[reader.name, default: 0] += 1 }
        isLooking = false
        if readers != new { readers = new }
    }

    /// A stand-in's card, as one a reader has.
    private nonisolated struct StandInCard: SlotCard {
        let channel: any ChipChannel
        var greeting: Data { channel.greeting }
        func begin() async throws {}
        func transmit(_ command: Data) async throws -> Data { try await channel.send(command) }
        func end() {}
    }
    #endif
}
