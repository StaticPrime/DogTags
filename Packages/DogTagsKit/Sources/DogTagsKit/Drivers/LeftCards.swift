import Foundation

/// Which printers a print left off in the middle of a card with. The card can still be inside, and the next would print on it. A printer keeps
/// it longer than DogTags may be open, so this can be saved: it holds printers' ids and models, and nothing of anybody's card.
public struct LeftCards: Hashable, Codable, Sendable {
    private struct Card: Hashable, Codable {
        var model: String
        /// When it was left, counting what happens.
        var time: Int
    }

    private var cards: [String: Card] = [:]
    /// When each printer was last seen to be empty.
    private var emptied: [String: Int] = [:]
    private var now = 0

    public init() {}

    /// Notes that a card may be in a printer.
    public mutating func note(in printer: String, model: String) {
        now += 1
        cards[printer] = Card(model: model, time: now)
    }

    /// Notes that none is in it any more.
    public mutating func emptied(_ printer: String) {
        guard !cards.isEmpty else { return }
        now += 1
        cards[printer] = nil
        emptied[printer] = now
        if cards.isEmpty { emptied = [:] }
    }

    /// Whether a card may be in a printer. One printer can be found in several ways, each with an id of its own, so one that was left in any
    /// printer of the model counts until this one is empty. `others` are the ones that can't be this one.
    public func mayBeIn(_ printer: String, model: String, others: Set<String> = []) -> Bool {
        cards.contains { id, card in id == printer || card.model == model && !others.contains(id) && card.time > emptied[printer] ?? 0 }
    }
}
