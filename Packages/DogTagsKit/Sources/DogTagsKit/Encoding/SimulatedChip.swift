import Foundation

/// A card that isn't there, for tests and checks: it answers as a real one on a reader would. It can be taken away partway, be locked, have
/// other keys, and lie on a reader that knows fewer commands than others.
public actor SimulatedChip: ChipChannel {
    /// How the reader hands a card's own commands on to it.
    public enum Reader: CaseIterable, Sendable {
        /// It doesn't: it knows how to read, write and open sectors, and nothing else.
        case simple
        /// The way PC/SC part 3 has.
        case standard
        /// The way of the readers that had one before it.
        case direct
    }

    public nonisolated let greeting: Data
    public nonisolated let kind: ChipKind
    /// Everything on the card, from its first byte. It's as if it could all be read, keys too.
    public private(set) var memory: Data
    /// The card itself, when it's a MIFARE DESFire: one of those has no blocks or pages, and speaks for itself.
    public private(set) var desfire: SimulatedDESFire? { didSet { memory = desfire?.image ?? memory } }
    /// How many commands it's been given, while it was there.
    public private(set) var commandCount = 0

    private let number: Data
    private let reader: Reader
    /// Nil for a card with sectors, or one that only gives its number.
    private let chip: PagedChip?
    /// How many more commands it answers before it's gone; nil when it stays.
    private var commandsLeft: Int?
    private var refusals: [UInt8: UInt16] = [:]
    private var heldKeys: [UInt8: [UInt8]] = [:]
    private var openSector: (sector: Int, isKeyB: Bool)?
    /// Whether it was asked something it doesn't know, and waits to be found again.
    private var isAsleep = false
    private var isHandingOn = false

    /// A new card, with the number it was made with. `.other` cards only give theirs.
    public init(_ kind: ChipKind, number: Data, reader: Reader = .simple) {
        let chip: PagedChip? = switch kind {
        case .ntag213: .ntag213
        case .ntag215: .ntag215
        case .ntag216: .ntag216
        case .ultralight: .ultralight
        case .classic1K, .classic4K, .desfire, .other: nil
        }
        self.init(kind, chip: chip, number: number, reader: reader, desfire: kind == .desfire ? SimulatedDESFire(number: number) : nil)
    }

    /// A MIFARE DESFire card.
    public init(_ desfire: SimulatedDESFire, reader: Reader = .simple) {
        self.init(.desfire, chip: nil, number: Data(desfire.number), reader: reader, desfire: desfire)
    }

    init(_ kind: ChipKind, chip: PagedChip?, number: Data, reader: Reader = .simple, greeting: Data? = nil, desfire: SimulatedDESFire? = nil) {
        self.kind = kind
        self.chip = chip
        self.number = number
        self.reader = reader
        self.desfire = desfire
        self.greeting = greeting ?? {
            switch kind {
            case .classic1K: ChipGreeting.bytes(named: 1)
            case .classic4K: ChipGreeting.bytes(named: 2)
            // The greeting of any card with a program of its own that says nothing about itself.
            case .desfire, .other: Data([0x3B, 0x81, 0x80, 0x01, 0x80, 0x80])
            default: ChipGreeting.bytes(named: 3)
            }
        }()
        if let desfire {
            memory = desfire.image
        } else if let chip {
            memory = Data(Self.pages(of: chip, number: [UInt8](number)))
        } else {
            memory = Data((0..<kind.sectorCount).flatMap { sector in
                let blocks = ClassicSectors.blocks(in: sector)
                return [UInt8](repeating: 0, count: (blocks - 1) * 16) + ChipPlan.factoryKey + [0xFF, 0x07, 0x80, 0x69] + ChipPlan.factoryKey
            })
            if !memory.isEmpty { memory.replaceSubrange(0..<min(number.count, 16), with: number.prefix(16)) }
        }
    }

    /// The memory of a paged chip as it's sold.
    private static func pages(of chip: PagedChip, number: [UInt8]) -> [UInt8] {
        let serial = Array((number + [UInt8](repeating: 0, count: 7)).prefix(7))
        var bytes = [UInt8](repeating: 0, count: chip.pageCount * 4)
        bytes.replaceSubrange(0..<9, with: serial[..<3] + [0x88 ^ serial[0] ^ serial[1] ^ serial[2]] + serial[3...] + [serial[3...].reduce(0, ^)])
        bytes[9] = 0x48
        func put(_ page: Int, _ values: [UInt8]) { bytes.replaceSubrange(page * 4..<page * 4 + values.count, with: values) }
        switch chip {
        case .ntag213:
            put(3, [0xE1, 0x10, 0x12, 0, 0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x00, 0xFE])
        case .ntag215: put(3, [0xE1, 0x10, 0x3E, 0, 0x03, 0x00, 0xFE])
        case .ntag216: put(3, [0xE1, 0x10, 0x6D, 0, 0x03, 0x00, 0xFE])
        // Its first page that takes a password is one it doesn't have.
        case .ultralightC: put(42, [0x30])
        case .ultralightSmall: put(16, [0, 0, 0, 0xFF])
        default: break
        }
        if let page = chip.lockPage, chip != .ultralightC { put(page, [0, 0, 0, 0xBD, 0x04, 0, 0, 0xFF, 0, 0x05]) }
        return bytes
    }

    // MARK: What can happen to it

    /// Takes the card away once it's been given this many more commands.
    public func takeAway(after commands: Int = 0) { commandsLeft = max(commands, 0) }

    /// Puts it back on the reader, as it was when it went.
    public func putBack() {
        commandsLeft = nil
        openSector = nil
        heldKeys = [:]
        isAsleep = false
        isHandingOn = false
        desfire?.loseField()
    }

    /// Changes a MIFARE DESFire card, as whoever owns it might have.
    public func changeDESFire(_ change: @Sendable (inout SimulatedDESFire) -> Void) {
        guard var card = desfire else { return }
        change(&card)
        desfire = card
    }

    /// Locks everything on it, for good.
    public func lock() {
        desfire?.settings = 0
        if let chip {
            put([0xFF, 0xFF], at: 10)
            put([0x0F], at: 15)
            if let page = chip.lockPage { put([0xFF, 0xFF], at: page * 4) }
        }
        // Blocks that are read with either key, and written with neither.
        for sector in 0..<kind.sectorCount { put([0x8F, 0x07, 0x87], at: ClassicSectors.keyBlock(of: sector) * 16 + 6) }
    }

    /// Gives a sector other keys than a new card's.
    public func setKeys(_ first: Data, _ second: Data, inSector sector: Int) {
        guard (0..<kind.sectorCount).contains(sector), first.count == 6, second.count == 6 else { return }
        let start = ClassicSectors.keyBlock(of: sector) * 16
        put([UInt8](first), at: start)
        put([UInt8](second), at: start + 10)
    }

    /// Has the reader refuse a command, by its second byte, with an answer: "I don't know that" unless another's given.
    public func refuse(_ command: UInt8, with answer: UInt16 = 0x6A81) { refusals[command] = answer }

    /// Changes what's on the card, as if somebody else had written it.
    func put(_ bytes: [UInt8], at place: Int) {
        guard place >= 0, place + bytes.count <= memory.count else { return }
        memory.replaceSubrange(place..<place + bytes.count, with: bytes)
    }

    // MARK: What's on it

    /// What a phone finds on it; nil when there's no whole message there.
    public var messages: [ChipMessage]? {
        guard let chip, memory[12] == 0xE1, memory[15] >> 4 == 0 else { return nil }
        let area = memory[16..<min(16 + Int(memory[14]) * 8, chip.pageCount * 4)]
        return ChipMessageArea.message(in: [UInt8](area)).flatMap(ChipMessageFormat.messages)
    }

    /// What's in a sector's blocks, without the one that has its keys; nil when the card has no such sector.
    public func contents(ofSector sector: Int) -> Data? {
        guard (0..<kind.sectorCount).contains(sector) else { return nil }
        return Data(memory[ClassicSectors.firstBlock(of: sector) * 16..<ClassicSectors.keyBlock(of: sector) * 16])
    }

    // MARK: Answering

    private static let done: [UInt8] = [0x90, 0x00], failed: [UInt8] = [0x63, 0x00], unknown: [UInt8] = [0x6A, 0x81], wrongLength: [UInt8] = [0x67, 0x00]
    private static let notAllowed: [UInt8] = [0x69, 0x82]

    public func send(_ command: Data) async throws -> Data {
        if let left = commandsLeft {
            guard left > 0 else { throw ChipError.cardGone }
            commandsLeft = left - 1
        }
        commandCount += 1
        return Data(answer([UInt8](command)))
    }

    private func answer(_ command: [UInt8]) -> [UInt8] {
        if desfire != nil, command.first != 0xFF { return desfire?.answer(command) ?? [] }
        guard command.count >= 4, command[0] == 0xFF else { return [0x6E, 0x00] }
        if let refusal = refusals[command[1]] { return [UInt8(refusal >> 8), UInt8(refusal & 0xFF)] }
        let place = Int(command[2]) << 8 | Int(command[3])
        if command[1] == 0xC2, reader == .standard { return handOn(command) }
        if command[1] == 0x00, reader == .direct { return handOnDirectly(command) }
        guard !isHandingOn else { return [0x69, 0x86] }
        switch command[1] {
        case 0xCA where place == 0: return (desfire?.shownNumber ?? [UInt8](number)) + Self.done
        case _ where isAsleep: return Self.failed
        case 0xB0:
            guard command.count == 5 else { return Self.wrongLength }
            return chip != nil ? readPages(place, command[4]) : kind.sectorCount > 0 ? readBlock(place, command[4]) : Self.unknown
        case 0xD6:
            guard command.count >= 5, command.count == 5 + Int(command[4]) else { return Self.wrongLength }
            let bytes = Array(command[5...])
            return chip != nil ? writePage(place, bytes) : kind.sectorCount > 0 ? writeBlock(place, bytes) : Self.unknown
        case 0x82 where kind.sectorCount > 0:
            guard command.count == 11, command[4] == 6 else { return Self.wrongLength }
            guard command[2] == 0, command[3] < 2 else { return [0x69, 0x88] }
            heldKeys[command[3]] = Array(command[5...])
            return Self.done
        case 0x86 where kind.sectorCount > 0: return open(command)
        default: return Self.unknown
        }
    }

    // MARK: Pages

    private func bytes(ofPage page: Int) -> [UInt8] {
        // A password reads as zeros.
        if let chip, chip != .ultralightC, let lockPage = chip.lockPage, page >= lockPage + 3 { return [0, 0, 0, 0] }
        return [UInt8](memory[page * 4..<page * 4 + 4])
    }

    private func readPages(_ page: Int, _ count: UInt8) -> [UInt8] {
        guard let chip else { return Self.unknown }
        guard count <= 16 else { return [0x6C, 0x10] }
        let pageCount = chip.readableCount
        guard page < pageCount else { return Self.failed }
        // Reading past the end goes on from the start.
        let bytes = (page..<page + 4).flatMap { bytes(ofPage: $0 % pageCount) }
        return bytes.prefix(count == 0 ? 16 : Int(count)) + Self.done
    }

    private func writePage(_ page: Int, _ bytes: [UInt8]) -> [UInt8] {
        guard let chip else { return Self.unknown }
        guard bytes.count == 4 else { return Self.wrongLength }
        let head = [UInt8](memory[0..<16]), tail = chip.lockPage.map { [UInt8](memory[$0 * 4..<min($0 * 4 + 16, memory.count)]) } ?? []
        guard (2..<chip.pageCount).contains(page), page == 2 || !chip.isClosed(page, head: head, tail: tail) else { return Self.failed }
        let old = [UInt8](memory[page * 4..<page * 4 + 4])
        // Bits that lock, and what's written once, are only ever added to.
        let new = page == 2 ? old[..<2] + [old[2] | bytes[2], old[3] | bytes[3]] : page == 3 || page == chip.lockPage ? zip(old, bytes).map { $0 | $1 }[...] : bytes[...]
        put(Array(new), at: page * 4)
        return Self.done
    }

    /// What the chip says it is; nil for one from before chips could say.
    private var version: [UInt8]? {
        switch chip {
        case PagedChip.ntag213: [0, 4, 4, 2, 1, 0, 0x0F, 3]
        case PagedChip.ntag215: [0, 4, 4, 2, 1, 0, 0x11, 3]
        case PagedChip.ntag216: [0, 4, 4, 2, 1, 0, 0x13, 3]
        case PagedChip.ultralightSmall: [0, 4, 3, 1, 1, 0, 0x0B, 3]
        case PagedChip.ultralightLarge: [0, 4, 3, 1, 1, 0, 0x0E, 3]
        default: nil
        }
    }

    private func handOn(_ command: [UInt8]) -> [UInt8] {
        let fine: [UInt8] = [0xC0, 0x03, 0x00, 0x90, 0x00]
        switch (command[3], command.dropFirst(5).first) {
        case (0, 0x81): isHandingOn = true
        case (0, 0x82):
            isHandingOn = false
            isAsleep = false
        case (1, 0x95) where isHandingOn && command.count >= 8:
            guard !isAsleep, command[7] == 0x60, let version else {
                isAsleep = true
                return [0xC0, 0x03, 0x01, 0x64, 0x01] + Self.done
            }
            return fine + [0x92, 0x01, 0x00, 0x96, 0x02, 0x00, 0x00, 0x97, UInt8(version.count)] + version + Self.done
        default: return Self.unknown
        }
        return fine + Self.done
    }

    private func handOnDirectly(_ command: [UInt8]) -> [UInt8] {
        switch Array(command.dropFirst(5)) {
        case [0xD4, 0x4A, 1, 0]:
            isAsleep = false
            return [0xD5, 0x4B, 1, 1, 0, 0x44, 0, UInt8(truncatingIfNeeded: number.count)] + [UInt8](number) + Self.done
        case [0xD4, 0x42, 0x60]:
            guard !isAsleep, let version else {
                isAsleep = true
                return [0xD5, 0x43, 0x01] + Self.done
            }
            return [0xD5, 0x43, 0x00] + version + Self.done
        default: return Self.failed
        }
    }

    // MARK: Sectors

    private func open(_ command: [UInt8]) -> [UInt8] {
        openSector = nil
        guard command.count == 10, command[4] == 5, command[5] == 1 else { return Self.wrongLength }
        let block = Int(command[6]) << 8 | Int(command[7]), isKeyB = command[8] == 0x61
        guard isKeyB || command[8] == 0x60, let key = heldKeys[command[9]] else { return [0x69, 0x84] }
        guard block * 16 < memory.count else { return Self.failed }
        let sector = ClassicSectors.sector(of: block), start = ClassicSectors.keyBlock(of: sector) * 16 + (isKeyB ? 10 : 0)
        guard key.elementsEqual(memory[start..<start + 6]) else { return Self.failed }
        openSector = (sector, isKeyB)
        return Self.done
    }

    /// The three bits that say what may be done with a block; nil when the sector isn't open, or its bits make no sense.
    private func condition(of block: Int) -> UInt8? {
        guard block >= 0, block * 16 < memory.count, let openSector, ClassicSectors.sector(of: block) == openSector.sector else { return nil }
        let sector = openSector.sector, start = ClassicSectors.keyBlock(of: sector) * 16, index = block - ClassicSectors.firstBlock(of: sector)
        let quarter = ClassicSectors.blocks(in: sector) == 4 ? index : index / 5
        let access = [UInt8](memory[start + 6..<start + 9])
        guard access[0] == ~(access[2] & 0xF) << 4 | ~(access[1] >> 4) & 0xF, access[1] & 0xF == ~(access[2] >> 4) & 0xF else { return nil }
        return (access[1] >> (4 + quarter) & 1) << 2 | (access[2] >> quarter & 1) << 1 | access[2] >> (4 + quarter) & 1
    }

    /// Whether the second key can be read, which makes it no key.
    private var isSecondKeyShown: Bool { openSector.flatMap { condition(of: ClassicSectors.keyBlock(of: $0.sector)) }.map { [0b000, 0b010, 0b001].contains($0) } ?? true }

    private func readBlock(_ block: Int, _ count: UInt8) -> [UInt8] {
        guard count <= 16 else { return [0x6C, 0x10] }
        guard let openSector, let condition = condition(of: block) else { return Self.notAllowed }
        guard !openSector.isKeyB || !isSecondKeyShown else { return Self.failed }
        var bytes = [UInt8](memory[block * 16..<block * 16 + 16])
        if block == ClassicSectors.keyBlock(of: openSector.sector) {
            bytes.replaceSubrange(0..<6, with: [UInt8](repeating: 0, count: 6))
            if !isSecondKeyShown { bytes.replaceSubrange(10..<16, with: [UInt8](repeating: 0, count: 6)) }
        } else if condition == 0b111 || ([0b011, 0b101].contains(condition) && !openSector.isKeyB) {
            return Self.failed
        }
        return bytes.prefix(count == 0 ? 16 : Int(count)) + Self.done
    }

    private func writeBlock(_ block: Int, _ bytes: [UInt8]) -> [UInt8] {
        guard bytes.count == 16 else { return Self.wrongLength }
        guard let openSector, let condition = condition(of: block) else { return Self.notAllowed }
        guard block > 0, !openSector.isKeyB || !isSecondKeyShown else { return Self.failed }
        let isAllowed = block == ClassicSectors.keyBlock(of: openSector.sector) ? (condition == 0b001 && !openSector.isKeyB) || (condition == 0b011 && openSector.isKeyB)
            : condition == 0b000 || ([0b100, 0b110, 0b011].contains(condition) && openSector.isKeyB)
        guard isAllowed else { return Self.failed }
        put(bytes, at: block * 16)
        return Self.done
    }
}
