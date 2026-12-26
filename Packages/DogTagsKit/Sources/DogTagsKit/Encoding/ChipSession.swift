import Foundation

/// Reads and writes a card that's on a reader. PLACEHOLDER (chips worker)
public struct ChipSession: Sendable {
    public let channel: any ChipChannel

    public init(_ channel: any ChipChannel) { self.channel = channel }

    /// What the card is. Writes nothing.
    public func identify() async throws -> ChipReading { throw ChipError.cardGone }

    /// Writes one person's recipe, with their details in it, and reads it back. Everything that can be checked is checked before anything's
    /// written. `key` gives the six bytes of a key by its id; nil when it isn't there.
    public func write(_ recipe: ChipRecipe, key: @Sendable (UUID) -> Data?) async throws { throw ChipError.cardGone }
}

extension ChipNumberFormat {
    /// PLACEHOLDER (chips worker)
    public func text(for number: Data) -> String { "" }
}

/// A card that isn't there, for tests and checks: it answers as a real one would. PLACEHOLDER (chips worker)
public actor SimulatedChip: ChipChannel {
    public nonisolated let greeting: Data
    public nonisolated let kind: ChipKind

    public init(_ kind: ChipKind, number: Data) {
        self.kind = kind
        greeting = Data()
    }

    public func send(_ command: Data) async throws -> Data { throw ChipError.cardGone }
}
