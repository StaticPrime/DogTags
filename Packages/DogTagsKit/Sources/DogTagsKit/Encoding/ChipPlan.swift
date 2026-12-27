import Foundation

extension ChipRecipe {
    /// Everything wrong with a person's recipe that can be told without a card, the fields in its words filled in: links no phone could
    /// open, messages longer than any card takes, sectors and files that no card has, that are too long, or that share a place, and files without
    /// the organization's own keys.
    public var problems: [ChipError] {
        var problems: [ChipError] = []
        let messages = messages.filter { !$0.isBlank }, sectors = sectors.filter { !$0.words.isEmpty }
        for message in messages where message.kind == .link {
            do { _ = try ChipLinks.address(for: message.words) } catch let error as ChipError { problems.append(error) } catch {}
        }
        let most = ChipKind.writable.map(\.room).max() ?? 0
        if messageSize > most { problems.append(.tooLong(count: messageSize, most: most)) }
        var taken = Set<Int>()
        for sector in sectors {
            guard let room = ClassicSectors.room(in: sector.sector, from: sector.block) else {
                problems.append(.badSector(sector.sector))
                continue
            }
            let count = sector.words.utf8.count
            guard count <= room else {
                problems.append(.sectorTooLong(sector: sector.sector, count: count, most: room))
                continue
            }
            let blocks = sector.blocks
            if taken.isDisjoint(with: blocks) { taken.formUnion(blocks) } else { problems.append(.sectorsOverlap(sector.sector)) }
        }
        if !messages.isEmpty, !sectors.isEmpty { problems.append(.messagesAndSectors) }
        problems += fileProblems
        if files.contains(where: { !$0.words.isEmpty }), !messages.isEmpty || !sectors.isEmpty { problems.append(.filesAndOthers) }
        return problems
    }

    /// How many bytes its messages take of a card's room. Links no phone could open aren't counted.
    public var messageSize: Int {
        let messages = messages.filter { $0.kind != .link || $0.address != nil }
        return (try? ChipMessageFormat.bytes(messages).count) ?? 0
    }

    /// The kinds of card a person's recipe can be written to, going by what new ones have room for. All that DogTags writes to, when it
    /// only reads their number; none when something's wrong with it.
    public var kinds: [ChipKind] {
        guard problems.isEmpty else { return [] }
        if files.contains(where: { !$0.words.isEmpty }) { return [.desfire] }
        let size = messageSize, highest = sectors.filter { !$0.words.isEmpty }.map(\.sector).max()
        return ChipKind.writable.filter { kind in
            if size > 0 { return size <= kind.room }
            return highest.map { $0 < kind.sectorCount } ?? true
        }
    }
}

extension BadgeData {
    /// What's wrong with a recipe for one record, the fields in its words filled in, in the kinds `BadgeDesign.problems` has.
    public func chipProblems(_ recipe: ChipRecipe, for record: BadgeRecord, context: ValueContext = ValueContext()) -> [RecordProblem.Kind] {
        var finder = ProblemFinder(data: self, record: record, context: context)
        finder.check(recipe, on: .front)
        return finder.problems.map(\.kind)
    }
}

extension ChipSector {
    /// The blocks its words go in, counted from the card's first. They have to fit (see `ClassicSectors.room`).
    fileprivate var blocks: Range<Int> {
        let start = ClassicSectors.firstBlock(of: sector) + block
        return start..<start + (words.utf8.count + ClassicSectors.blockSize - 1) / ClassicSectors.blockSize
    }
}

/// What's written to one person's card, everything about it checked that doesn't take the card.
struct ChipPlan: Sendable {
    /// Some blocks of a sector.
    struct Blocks: Sendable {
        var sector: Int
        /// The first of them, counted from the card's first.
        var first: Int
        /// What goes in them, to the end of the last.
        var bytes: [UInt8]
        var key: [UInt8]
        var isKeyB: Bool

        var range: Range<Int> { first..<first + bytes.count / ClassicSectors.blockSize }
    }

    /// The key new cards' sectors come with.
    static let factoryKey = [UInt8](repeating: 0xFF, count: 6)

    /// The messages as phones read them; empty when there are none.
    let message: [UInt8]
    let blocks: [Blocks]
    /// Where each entry of the badge's starts, counted from the card's first block, those with nothing to write for this person too.
    let places: Set<Int>
    /// What goes in the applications of a MIFARE DESFire card, those with something in them for this person.
    let files: [ChipFilePlan]

    var isEmpty: Bool { message.isEmpty && blocks.isEmpty && files.isEmpty }

    init(_ recipe: ChipRecipe, key: (UUID) -> Data?) throws {
        if let problem = recipe.problems.first { throw problem }
        message = try ChipMessageFormat.bytes(recipe.messages)
        places = Set(recipe.sectors.filter { ClassicSectors.room(in: $0.sector, from: $0.block) != nil }.map { ClassicSectors.firstBlock(of: $0.sector) + $0.block })
        files = try recipe.applications.filter { $0.files.contains { !$0.words.isEmpty } }.map { try ChipFilePlan($0, key: key) }
        blocks = try recipe.sectors.filter { !$0.words.isEmpty }.map { sector in
            var bytes = Array(sector.words.utf8)
            bytes += [UInt8](repeating: 0, count: sector.blocks.count * ClassicSectors.blockSize - bytes.count)
            var opening = Self.factoryKey
            if case let .kept(id, name) = sector.key {
                guard let kept = key(id), kept.count == 6 else { throw ChipError.missingKey(name) }
                opening = [UInt8](kept)
            }
            return Blocks(sector: sector.sector, first: sector.blocks.lowerBound, bytes: bytes, key: opening, isKeyB: sector.isKeyB)
        }
    }
}
