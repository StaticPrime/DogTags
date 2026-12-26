import DogTagsKit

/// Which cards have room for what, so that it can be said before there's a card. The card's own answer decides when it's written.
nonisolated enum ChipRoom {
    /// The cards that phones read and DogTags writes, from the smallest.
    static let phoneCards = ChipKind.writable.filter { $0.room > 0 }.sorted { $0.room < $1.room }
    /// The most any card has room for.
    static var most: Int { phoneCards.last?.room ?? 0 }

    /// The sectors the largest MIFARE Classic cards have.
    static let sectors = 0...ChipKind.classic4K.sectorCount - 1
    /// The first sector that only those have.
    static let firstLargeSector = ChipKind.classic1K.sectorCount

    /// The blocks of a MIFARE Classic sector that words can go in: all but the one with its keys, and in the first sector, the one with the
    /// card's number.
    static func blocks(in sector: Int) -> ClosedRange<Int> { sector == 0 ? 1...2 : 0...(sector < 32 ? 2 : 14) }

    /// How many bytes there are from a block to the end of what its sector holds; 0 for a block that can't be written.
    static func bytes(from block: Int, in sector: Int) -> Int {
        let blocks = blocks(in: sector)
        return blocks.contains(block) ? (blocks.upperBound - block + 1) * 16 : 0
    }
}
