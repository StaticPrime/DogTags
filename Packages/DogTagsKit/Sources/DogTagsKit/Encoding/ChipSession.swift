import Foundation

/// Reads and writes a card that's on a reader.
///
/// It uses the commands PC/SC part 3 has for cards with no program of their own, which ordinary readers know, and a MIFARE DESFire card's own.
/// It never writes what locks a chip, its settings, a password, a sector's keys, or the block or pages with its number, and it never tries
/// keys it isn't given. On a MIFARE DESFire card it changes the keys of applications it makes, and never the card's own.
public struct ChipSession: Sendable {
    public let channel: any ChipChannel

    public init(_ channel: any ChipChannel) { self.channel = channel }

    /// What the card is. Writes nothing.
    public func identify() async throws -> ChipReading {
        let number = try await number()
        switch ChipGreeting(channel.greeting) {
        case let .sectors(kind): return ChipReading(kind: kind, number: number)
        case let .other(name): return ChipReading(kind: .other(name), number: number)
        case .program: return ChipReading(kind: try await programCard().kind, number: number)
        case let .pages(named):
            // One that can't be read any further still has its number.
            guard let card = try await ifAnswered({ try await pagedCard(named) }) else { return ChipReading(kind: .ultralight, number: number) }
            return ChipReading(kind: card.kind, number: number, room: card.room)
        }
    }

    /// Writes one person's recipe, with their details in it, and reads it back. Everything that can be checked is checked before anything's
    /// written. `key` gives the bytes of a key by its id, 6 for a sector and 16 for a file; nil when it isn't there.
    ///
    /// Messages, sectors and files with nothing in them are left as they are on the card. Cancelling stops it before it writes, and not after.
    public func write(_ recipe: ChipRecipe, key: @Sendable (UUID) -> Data?) async throws { try await write(recipe, key: key) { _ in } }

    /// The same, asking `approve` once everything's been checked and before anything's written, with what the recipe's files hold now, by their
    /// ids: the bytes before the first zero, for each that's on the card. What it throws leaves the card as it was. A card that doesn't say
    /// which one it is can be known by them. Only a MIFARE DESFire card has files, so for others it isn't asked.
    public func write(_ recipe: ChipRecipe, key: @Sendable (UUID) -> Data?, approve: @Sendable ([UUID: Data]) throws -> Void) async throws {
        let plan = try ChipPlan(recipe, key: key)
        guard !plan.isEmpty else { return }
        switch ChipGreeting(channel.greeting) {
        case let .sectors(kind):
            guard plan.files.isEmpty else { throw ChipError.needsDESFire(kind) }
            guard plan.message.isEmpty else { throw ChipError.wrongKind(kind) }
            try await write(plan.blocks, keeping: plan.places, to: kind)
        case let .pages(named):
            let card = try await pagedCard(named)
            guard plan.files.isEmpty else { throw ChipError.needsDESFire(card.kind) }
            guard plan.blocks.isEmpty, card.chip != nil else { throw ChipError.wrongKind(card.kind) }
            try await write(plan.message, to: card)
        case let .other(name): throw plan.files.isEmpty ? ChipError.wrongKind(.other(name)) : .needsDESFire(.other(name))
        case .program:
            let card = try await programCard()
            guard !plan.files.isEmpty else { throw ChipError.wrongKind(card.kind) }
            guard card.kind == .desfire else { throw ChipError.needsDESFire(card.kind) }
            try await write(plan.files, to: card, approve: approve)
        }
    }

    // MARK: The number

    /// The number the card was made with; nil when it gives none, or one that's new each time it's put down.
    func number() async throws -> Data? {
        guard let answer = try await ifAnswered({ try await exchange(ReaderCommand.number) }), answer.isDone else { return nil }
        let number = answer.data
        // Cards for short distances have 4, 7 or 10 bytes, and the ones for longer distances 8.
        guard [4, 7, 8, 10].contains(number.count), number.contains(where: { $0 != 0 }) else { return nil }
        // Four bytes starting with 8 are made up on the spot (ISO/IEC 14443-3), as phones do.
        return number.count == 4 && number[0] == 0x08 ? nil : Data(number)
    }

    // MARK: Asking the reader

    /// What came back for a command.
    struct Answer {
        var data: [UInt8]
        /// The two bytes at the end that say how it went.
        var status: UInt16

        /// Done, or done with less to give than was asked for.
        var isDone: Bool { status == 0x9000 || status == 0x6282 }
        /// Whether it's the reader that doesn't know the command, or takes no such length or place, whatever the card.
        var isUnknownCommand: Bool { [0x6700, 0x6800, 0x6A81, 0x6A86, 0x6B00, 0x6D00, 0x6E00].contains(status) }
        /// The error for one that isn't done, or doesn't have in it what it should.
        var refusal: ChipError { .refused(status == 0x9000 ? 0 : status) }
    }

    /// The longest answer to a short command.
    private static let longestAnswer = 258

    func exchange(_ command: [UInt8]) async throws -> Answer {
        func send(_ command: [UInt8]) async throws -> Answer {
            let bytes = [UInt8](try await channel.send(Data(command)).prefix(Self.longestAnswer + 1))
            guard (2...Self.longestAnswer).contains(bytes.count) else { throw ChipError.refused(0) }
            return Answer(data: Array(bytes.dropLast(2)), status: UInt16(bytes[bytes.count - 2]) << 8 | UInt16(bytes[bytes.count - 1]))
        }
        let answer = try await send(command)
        // One that was asked for another length says which it has.
        guard answer.status >> 8 == 0x6C, command.count == 5 else { return answer }
        return try await send(command.dropLast() + [UInt8(answer.status & 0xFF)])
    }

    /// What a question gets when it's answered; nil when the reader or the card refuses.
    func ifAnswered<T>(_ question: () async throws -> T) async throws -> T? {
        do { return try await question() } catch ChipError.refused { return nil }
    }
}

/// The commands readers know (PC/SC part 3), as bytes.
enum ReaderCommand {
    static let number: [UInt8] = [0xFF, 0xCA, 0, 0, 0]

    /// Reads from a page of a paged chip, or a block of a sector.
    static func read(_ place: Int, count: Int) -> [UInt8] { [0xFF, 0xB0] + address(place) + [UInt8(count)] }
    static func write(_ bytes: [UInt8], at place: Int) -> [UInt8] { [0xFF, 0xD6] + address(place) + [UInt8(bytes.count)] + bytes }
    /// Gives the reader a key, in its first place for one, where it's kept only until the reader's unplugged.
    static func hold(_ key: [UInt8]) -> [UInt8] { [0xFF, 0x82, 0, 0, UInt8(key.count)] + key }
    /// Opens the sector a block is in with the key the reader has.
    static func open(_ block: Int, isKeyB: Bool) -> [UInt8] { [0xFF, 0x86, 0, 0, 5, 1] + address(block) + [isKeyB ? 0x61 : 0x60, 0] }

    private static func address(_ place: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: place >> 8), UInt8(truncatingIfNeeded: place)] }

    // Handing a command of the card's own on to it: the way PC/SC part 3 has, between a start and an end, and the way of the readers that
    // had one before it.

    static let startHandingOn: [UInt8] = [0xFF, 0xC2, 0, 0, 2, 0x81, 0]
    static let endHandingOn: [UInt8] = [0xFF, 0xC2, 0, 0, 2, 0x82, 0]
    static func handOn(_ command: [UInt8]) -> [UInt8] { [0xFF, 0xC2, 0, 1, UInt8(command.count + 2), 0x95, UInt8(command.count)] + command + [0] }

    static func handOnDirectly(_ command: [UInt8]) -> [UInt8] { [0xFF, 0, 0, 0, UInt8(command.count + 2), 0xD4, 0x42] + command }
    /// Finds the card again. One that's asked something it doesn't know stops listening until it's found.
    static let findAgain: [UInt8] = [0xFF, 0, 0, 0, 4, 0xD4, 0x4A, 1, 0]
}
