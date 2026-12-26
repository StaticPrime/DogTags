import CryptoTokenKit
import DogTagsKit
import Foundation

/// A place for a card, as it is now. Most readers have one; one for cards with contacts and cards without has two, each with a name of its own.
nonisolated struct CardSlot: Hashable, Sendable {
    enum State: Hashable, Sendable {
        case empty
        /// There's a card, which hasn't answered yet.
        case asking
        /// There's something on it that doesn't answer.
        case unreadable
        case card
    }

    var name: String
    var state: State
    /// Counts up each time a card's put down, so that another card in the last one's place isn't taken for it.
    var arrivals: Int
}

/// What knows the readers, and the cards on them: macOS, or a check's own.
nonisolated protocol CardSlots: AnyObject, Sendable {
    /// Tells how the readers are now, and again with every change, from any thread, until `stop()`.
    func start(_ changed: @escaping @Sendable ([CardSlot]) -> Void)
    func stop()
    /// The card on a reader, not opened yet; nil when there's none.
    func card(on name: String) async -> (any SlotCard)?
}

/// A card that a reader has. Nothing's sent to it before `begin`, which keeps everybody else off it until `end`.
nonisolated protocol SlotCard: Sendable {
    /// What the card said as it was put down (its ATR).
    var greeting: Data { get }
    func begin() async throws
    func transmit(_ command: Data) async throws -> Data
    func end()
}

// MARK: - The Mac's own

/// The readers macOS knows, through CryptoTokenKit. It's there for any app that says it uses smart cards.
nonisolated final class MacCardSlots: CardSlots, @unchecked Sendable {
    /// Whether macOS lets DogTags use card readers at all. Opens nothing.
    static var isAllowed: Bool { TKSmartCardSlotManager.default != nil }

    /// More readers than anybody has.
    private static let most = 32

    private final class Watched {
        let slot: TKSmartCardSlot
        var watching: NSKeyValueObservation?
        /// The card that's there, not opened: it knows when it's been taken away, however quickly another took its place.
        var card: TKSmartCard?
        var arrivals = 0

        init(_ slot: TKSmartCardSlot) { self.slot = slot }
    }

    /// Everything here happens on it, since macOS tells of changes on threads of its own.
    private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.card-readers", qos: .userInitiated)
    private var changed: (@Sendable ([CardSlot]) -> Void)?
    private var manager: TKSmartCardSlotManager?
    private var watching: NSKeyValueObservation?
    private var watched: [String: Watched] = [:]
    private var names: [String] = []

    func start(_ changed: @escaping @Sendable ([CardSlot]) -> Void) {
        queue.async { [self] in
            self.changed = changed
            manager = TKSmartCardSlotManager.default
            watching = manager?.observe(\.slotNames) { [weak self] _, _ in self?.lookAgain() }
            look()
        }
    }

    func stop() {
        queue.async { [self] in
            changed = nil
            watching = nil
            watched = [:]
            names = []
            manager = nil
        }
    }

    private func lookAgain() { queue.async { self.look() } }
    private func tellAgain() { queue.async { self.tell() } }

    /// Finds out which readers there are.
    private func look() {
        guard changed != nil else { return }
        names = Array((manager?.slotNames ?? []).prefix(Self.most))
        for name in Set(watched.keys).subtracting(names) { watched[name] = nil }
        for name in names where watched[name] == nil {
            guard let slot = manager?.slotNamed(name) else { continue }
            let one = Watched(slot)
            one.watching = slot.observe(\.state) { [weak self] _, _ in self?.tellAgain() }
            watched[name] = one
        }
        tell()
    }

    /// Finds out what's on them, and says so.
    private func tell() {
        changed?(names.compactMap { name in
            guard let one = watched[name] else { return nil }
            var state = CardSlot.State.empty
            switch one.slot.state {
            case .missing: return nil
            case .empty: break
            case .probing: state = .asking
            case .muteCard: state = .unreadable
            case .validCard:
                if one.card?.isValid != true {
                    one.card = one.slot.makeSmartCard()
                    if one.card != nil { one.arrivals += 1 }
                }
                // It can be gone again already, which macOS is about to say.
                state = one.card == nil ? .asking : .card
            @unknown default: break
            }
            if state != .card { one.card = nil }
            return CardSlot(name: name, state: state, arrivals: one.arrivals)
        })
    }

    func card(on name: String) async -> (any SlotCard)? {
        await withCheckedContinuation { found in
            queue.async { [self] in
                let slot = watched[name]?.slot
                found.resume(returning: slot?.makeSmartCard().map { MacCard($0, greeting: slot?.atr?.bytes ?? Data()) })
            }
        }
    }
}

/// A card on one of the Mac's readers.
private nonisolated final class MacCard: SlotCard, @unchecked Sendable {
    let greeting: Data
    /// It can be used from any thread: macOS runs what it's asked on one of its own.
    private let card: TKSmartCard

    init(_ card: TKSmartCard, greeting: Data) {
        self.card = card
        self.greeting = greeting
    }

    func begin() async throws {
        try await withCheckedThrowingContinuation { (begun: CheckedContinuation<Void, any Error>) in
            card.beginSession { isOpen, error in
                if isOpen { begun.resume() } else { begun.resume(throwing: error ?? ChipError.cardGone) }
            }
        }
    }

    func transmit(_ command: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { answered in
            card.transmit(command) { answer, error in
                if let answer { answered.resume(returning: answer) } else { answered.resume(throwing: error ?? ChipError.cardGone) }
            }
        }
    }

    func end() { card.endSession() }
}

/// No readers at all: for a launch that's checked or pictured, which never looks at the person's own.
nonisolated final class NoCardSlots: CardSlots {
    func start(_ changed: @escaping @Sendable ([CardSlot]) -> Void) { changed([]) }
    func stop() {}
    func card(on name: String) async -> (any SlotCard)? { nil }
}
