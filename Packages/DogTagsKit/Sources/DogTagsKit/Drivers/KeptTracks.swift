import Foundation

// What keeps one person's magnetic stripe off another's card, on a printer that may write a track again that it was sent for an earlier card
// (`DirectDriver.keepsTracks`).

extension MagneticStripe {
    /// The tracks with something on them.
    public var tracks: Set<StripeTrack> { Set(StripeTrack.allCases.filter { !self[$0].isEmpty }) }
}

/// Which cards of a print can go to such a printer one after another: only ones that all write the same tracks. A card that leaves out a
/// track another one writes could come out with the other person's.
public struct SharedTracks: Hashable, Sendable {
    /// A card that can't go with the others.
    public struct Gap: Hashable, Sendable {
        /// Which of the cards it is, counting from 0.
        public var place: Int
        /// The tracks it has nothing on, and another card has.
        public var tracks: [StripeTrack]
    }

    /// Every track that any of the cards writes. The ones that can go together write them all.
    public let written: Set<StripeTrack>
    /// The cards that can't, in their order. There are none when no card writes anything.
    public let gaps: [Gap]

    /// `stripes` is what each card writes, nil or empty for nothing.
    public init(_ stripes: [MagneticStripe?]) {
        let tracks = stripes.map { $0?.tracks ?? [] }, written = tracks.reduce(into: Set<StripeTrack>()) { $0.formUnion($1) }
        self.written = written
        gaps = tracks.enumerated().compactMap { place, own in
            own == written ? nil : Gap(place: place, tracks: written.subtracting(own).sorted { $0.rawValue < $1.rawValue })
        }
    }
}

/// Which tracks printers were sent, by their numbers. What was on them is never kept. A printer can stay on longer than DogTags does, so this
/// can be saved.
public struct SentTracks: Hashable, Codable, Sendable {
    private struct Printer: Hashable, Codable {
        var model: String
        /// When each track was last sent, counting what happens.
        var times: [StripeTrack: Int] = [:]
    }

    private var printers: [String: Printer] = [:]
    /// When each printer was last turned off and on.
    private var restarts: [String: Int] = [:]
    private var now = 0

    public init() {}

    /// Notes tracks that are about to go to a printer: they may be in it even if the card isn't finished. Nothing changes when they were sent
    /// since the last time any printer was turned off and on, as with every card of a print after the first.
    public mutating func note(_ tracks: Set<StripeTrack>, sentTo printer: String, model: String) {
        let start = restarts.values.max() ?? 0, known = printers[printer]
        guard tracks.contains(where: { known?.times[$0] ?? 0 <= start }) || !tracks.isEmpty && known?.model != model else { return }
        now += 1
        for track in tracks { printers[printer, default: Printer(model: model)].times[track] = now }
        printers[printer]?.model = model
    }

    /// Notes that a printer was turned off and on, so nothing's in it any more.
    public mutating func restarted(_ printer: String) {
        now += 1
        restarts[printer] = now
    }

    /// The tracks that may still be in a printer and that a print leaves out, which writes these ones. None for a print that writes nothing:
    /// the printer isn't told to write then.
    ///
    /// One printer can be found in several ways, each with an id of its own, so what any printer of the model was sent counts. `others` are
    /// the ones that can't be this one.
    public func leftOut(by tracks: Set<StripeTrack>, in printer: String, model: String, others: Set<String> = []) -> [StripeTrack] {
        guard !tracks.isEmpty else { return [] }
        let start = restarts[printer] ?? 0
        return StripeTrack.allCases.filter { track in
            !tracks.contains(track) && printers.contains { id, sent in
                // Whichever of its names it was turned off under.
                (id == printer || sent.model == model && !others.contains(id)) && sent.times[track] ?? 0 > max(start, restarts[id] ?? 0)
            }
        }
    }
}
