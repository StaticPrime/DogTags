import Foundation

// MIFARE Classic cards.

extension ChipSession {
    /// Writes blocks and reads them back. Every sector is opened with its key first, and asked whether that key may write there, so a
    /// wrong key is found before anything's written.
    func write(_ blocks: [ChipPlan.Blocks], to kind: ChipKind) async throws {
        if let missing = blocks.first(where: { $0.sector >= kind.sectorCount }) { throw ChipError.badSector(missing.sector) }
        for blocks in blocks {
            try await open(blocks)
            try await checkAccess(to: blocks)
        }
        try Task.checkCancellation()
        for blocks in blocks {
            try await open(blocks)
            for (index, block) in blocks.range.enumerated() {
                let bytes = Array(blocks.bytes[index * ClassicSectors.blockSize..<(index + 1) * ClassicSectors.blockSize])
                let answer = try await exchange(ReaderCommand.write(bytes, at: block))
                guard answer.status == 0x9000 else { throw answer.refusal }
            }
            for (index, block) in blocks.range.enumerated() {
                let kept = try await self.block(block)
                guard kept.elementsEqual(blocks.bytes[index * ClassicSectors.blockSize..<(index + 1) * ClassicSectors.blockSize]) else { throw ChipError.notKept }
            }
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
    private func checkAccess(to blocks: ChipPlan.Blocks) async throws {
        let keyBlock = ClassicSectors.keyBlock(of: blocks.sector)
        // A second key that can be read by whoever has the first opens the sector, and then nothing in it.
        guard let last = try await ifAnswered({ try await block(keyBlock) }) else { throw ChipError.wrongKey(sector: blocks.sector) }
        guard let access = SectorAccess(last[6..<9]) else { throw ChipError.isLocked }
        for block in blocks.range {
            let writers = access.writers(ofBlock: block - ClassicSectors.firstBlock(of: blocks.sector), in: blocks.sector)
            guard writers != .nobody else { throw ChipError.isLocked }
            guard writers == .either || blocks.isKeyB else { throw ChipError.wrongKey(sector: blocks.sector) }
        }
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
