import Foundation
@testable import DogTagsKit

/// What the smart card tests share. Every number, key and person is invented.
enum ChipSamples {
    static let number = Data([0x04, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6])
    static let shortNumber = Data([0x1A, 0x2B, 0x3C, 0x4D])
    static let firstKey = Data([1, 2, 3, 4, 5, 6]), secondKey = Data([0xA, 0xB, 0xC, 0xD, 0xE, 0xF])

    static func number(for kind: ChipKind) -> Data { kind.sectorCount > 0 ? shortNumber : number }

    static func links(_ words: String...) -> ChipRecipe { ChipRecipe(messages: words.map { ChipMessage(kind: .link, words: $0) }) }
    static func text(_ words: String) -> ChipRecipe { ChipRecipe(messages: [ChipMessage(kind: .text, words: words)]) }

    static func noKeys(_: UUID) -> Data? { nil }

    /// What a message says, without its id.
    static func words(_ messages: [ChipMessage]?) -> [String]? { messages?.map { "\($0.kind.rawValue) \($0.words)" } }
    static func words(_ recipe: ChipRecipe) -> [String] { recipe.messages.map { "\($0.kind.rawValue) \($0.address ?? $0.words)" } }

    /// The error something throws, if it's one of a chip's.
    static func error(_ work: () async throws -> Void) async -> ChipError? {
        do { try await work() } catch { return error as? ChipError }
        return nil
    }
}

/// Keeps what's sent to a card, and can change what comes back.
actor WatchedChip: ChipChannel {
    nonisolated let greeting: Data
    let card: SimulatedChip
    private(set) var commands: [[UInt8]] = []
    private let changing: @Sendable ([UInt8], Data) -> Data

    init(_ card: SimulatedChip, changing: @escaping @Sendable ([UInt8], Data) -> Data = { $1 }) {
        self.card = card
        self.changing = changing
        greeting = card.greeting
    }

    func send(_ command: Data) async throws -> Data {
        commands.append([UInt8](command))
        return changing([UInt8](command), try await card.send(command))
    }

    /// Where it was told to write, in order.
    var writes: [Int] { commands.filter { $0[1] == 0xD6 }.map { Int($0[2]) << 8 | Int($0[3]) } }
}

/// A card that answers anything at all.
actor HostileChip: ChipChannel {
    nonisolated let greeting: Data
    private(set) var count = 0
    private let answer: @Sendable ([UInt8], Int) -> [UInt8]

    init(_ greeting: Data, answer: @escaping @Sendable ([UInt8], Int) -> [UInt8]) {
        self.greeting = greeting
        self.answer = answer
    }

    func send(_ command: Data) async throws -> Data {
        count += 1
        return Data(answer([UInt8](command), count))
    }
}
