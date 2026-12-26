import Foundation

// MIFARE Classic cards.

extension ChipSession {
    /// Writes blocks and reads them back. Every sector is opened with its key first, and asked whether that key may write there, so a
    /// wrong key is found before anything's written. `places` is where each of the badge's entries starts, those with nothing in them too.
    func write(_ blocks: [ChipPlan.Blocks], keeping places: Set<Int>, to kind: ChipKind) async throws {
        if let missing = blocks.first(where: { $0.sector >= kind.sectorCount }) { throw ChipError.badSector(missing.sector) }
        do {
            try await writeEach(blocks, keeping: places)
        } catch {
            await forgetKeys(of: blocks)
            throw error
        }
        await forgetKeys(of: blocks)
    }

    /// Has the reader hold the key everybody knows. It keeps the last one it was given until it's unplugged, for whoever uses it next to open
    /// sectors with. The cards are done by then, so it's no matter when it can't.
    private func forgetKeys(of blocks: [ChipPlan.Blocks]) async {
        guard blocks.contains(where: { $0.key != ChipPlan.factoryKey }) else { return }
        _ = try? await exchange(ReaderCommand.hold(ChipPlan.factoryKey))
    }

    private func writeEach(_ blocks: [ChipPlan.Blocks], keeping places: Set<Int>) async throws {
        var left: [Range<Int>] = []
        for blocks in blocks {
            try await open(blocks)
            left.append(try await whatsLeft(after: blocks, keeping: places, access: try await checkAccess(to: blocks)))
        }
        try Task.checkCancellation()
        for (blocks, left) in zip(blocks, left) {
            try await open(blocks)
            // From its end, so that what's still there if the card's taken away is always found next to the words before it.
            for block in left.reversed() {
                let answer = try await exchange(ReaderCommand.write([UInt8](repeating: 0, count: ClassicSectors.blockSize), at: block))
                guard answer.status == 0x9000 else { throw answer.refusal }
            }
            for (index, block) in blocks.range.enumerated() {
                let bytes = Array(blocks.bytes[index * ClassicSectors.blockSize..<(index + 1) * ClassicSectors.blockSize])
                let answer = try await exchange(ReaderCommand.write(bytes, at: block))
                guard answer.status == 0x9000 else { throw answer.refusal }
            }
            for (index, block) in blocks.range.enumerated() {
                let kept = try await self.block(block)
                guard kept.elementsEqual(blocks.bytes[index * ClassicSectors.blockSize..<(index + 1) * ClassicSectors.blockSize]) else { throw ChipError.notKept }
            }
            for block in left where try await self.block(block).contains(where: { $0 != 0 }) { throw ChipError.notKept }
        }
    }

    /// Opens a sector with its one key. No other is tried.
    private func open(_ blocks: ChipPlan.Blocks) async throws {
        let held = try await exchange(ReaderCommand.hold(blocks.key))
        guard held.status == 0x9000 else { throw held.refusal }
        let opened = try await exchange(ReaderCommand.open(blocks.first, isKeyB: blocks.isKeyB))
        switch opened.status {
        case 0x9000: return
        // Refused without a reason, not secure enough, and blocked: what readers say for a key that isn't the sector's.
        case 0x6300, 0x6982, 0x6983: throw ChipError.wrongKey(sector: blocks.sector)
        default: throw opened.refusal
        }
    }

    /// Reads what the sector lets its keys do, which is with the keys themselves in its last block. That block is never written.
    private func checkAccess(to blocks: ChipPlan.Blocks) async throws -> SectorAccess {
        let keyBlock = ClassicSectors.keyBlock(of: blocks.sector)
        // A second key that can be read by whoever has the first opens the sector, and then nothing in it.
        guard let last = try await ifAnswered({ try await block(keyBlock) }) else { throw ChipError.wrongKey(sector: blocks.sector) }
        guard let access = SectorAccess(last[6..<9]) else { throw ChipError.isLocked }
        for block in blocks.range {
            let writers = access.writers(ofBlock: block - ClassicSectors.firstBlock(of: blocks.sector), in: blocks.sector)
            guard writers != .nobody else { throw ChipError.isLocked }
            guard writers == .either || blocks.isKeyB else { throw ChipError.wrongKey(sector: blocks.sector) }
        }
        return access
    }

    /// The blocks after some that have the rest of longer words from before, which may be about somebody else whose card this was: a door would
    /// read on into them. Words are text that goes on from the first block, with zeros after it to the end of its last. Anything else is
    /// another's, and isn't touched, and neither is what the key can't write or another of the badge's entries.
    private func whatsLeft(after blocks: ChipPlan.Blocks, keeping places: Set<Int>, access: SectorAccess) async throws -> Range<Int> {
        let none = blocks.range.upperBound..<blocks.range.upperBound, firstOfSector = ClassicSectors.firstBlock(of: blocks.sector)
        var old: [UInt8] = []
        for block in blocks.first..<ClassicSectors.keyBlock(of: blocks.sector) where !old.contains(0) {
            if block > blocks.first, places.contains(block) { break }
            guard let bytes = try await ifAnswered({ try await self.block(block) }) else { return none }
            old += bytes
        }
        let words = old.prefix { $0 != 0 }, end = blocks.first + (words.count + ClassicSectors.blockSize - 1) / ClassicSectors.blockSize
        guard end > none.lowerBound, old.dropFirst(words.count).allSatisfy({ $0 == 0 }), String(bytes: words, encoding: .utf8) != nil else { return none }
        let left = none.lowerBound..<end
        return left.allSatisfy { block in
            let writers = access.writers(ofBlock: block - firstOfSector, in: blocks.sector)
            return writers == .either || (writers == .secondKey && blocks.isKeyB)
        } ? left : none
    }

    private func block(_ block: Int) async throws -> [UInt8] {
        let answer = try await exchange(ReaderCommand.read(block, count: ClassicSectors.blockSize))
        guard answer.isDone, answer.data.count >= ClassicSectors.blockSize else { throw answer.refusal }
        return Array(answer.data.prefix(ClassicSectors.blockSize))
    }
}

/// What a sector of a MIFARE Classic card lets its keys do: three bits for each quarter of it, kept twice, once turned round.
struct SectorAccess: Hashable, Sendable {
    enum Writers { case either, secondKey, nobody }

    /// The three bits for each quarter, the first the highest.
    private var quarters: [UInt8]

    /// Nil when the two copies don't match: the card has closed such a sector for good.
    init?(_ bytes: some Collection<UInt8>) {
        let bytes = Array(bytes)
        guard bytes.count == 3 else { return nil }
        let first = bytes[1] >> 4, second = bytes[2] & 0xF, third = bytes[2] >> 4
        guard bytes[0] & 0xF == ~first & 0xF, bytes[0] >> 4 == ~second & 0xF, bytes[1] & 0xF == ~third & 0xF else { return nil }
        quarters = (0..<4).map { (first >> $0 & 1) << 2 | (second >> $0 & 1) << 1 | third >> $0 & 1 }
    }

    /// Who may write a block that isn't the one with the keys. In the longer sectors a quarter is five blocks.
    func writers(ofBlock block: Int, in sector: Int) -> Writers {
        let quarter = ClassicSectors.blocks(in: sector) == 4 ? block : block / 5
        guard (0..<3).contains(quarter) else { return .nobody }
        return switch quarters[quarter] {
        case 0b000: .either
        case 0b100, 0b110, 0b011: .secondKey
        default: .nobody
        }
    }
}
