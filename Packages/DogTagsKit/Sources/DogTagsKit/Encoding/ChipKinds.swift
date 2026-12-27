import Foundation

extension ChipKind {
    /// What it's called on the screen.
    public var title: String {
        switch self {
        case .ntag213: "NTAG 213"
        case .ntag215: "NTAG 215"
        case .ntag216: "NTAG 216"
        case .ultralight: "MIFARE Ultralight"
        case .classic1K: "MIFARE Classic 1K"
        case .classic4K: "MIFARE Classic 4K"
        case .desfire: "MIFARE DESFire"
        case let .other(name): name ?? "Another kind of card"
        }
    }

    /// The kinds DogTags writes to.
    public static let writable: [ChipKind] = [.ntag213, .ntag215, .ntag216, .ultralight, .classic1K, .classic4K, .desfire]

    /// How many bytes of messages a new one has room for, to go by before there's a card on the reader; 0 for one that takes none.
    /// A card's own room is in its `ChipReading`.
    public var room: Int {
        switch self {
        // Its first five bytes say how it's locked, and are left where they are.
        case .ntag213: ChipMessageArea.room(in: PagedChip.ntag213.messageBytes - 5)
        case .ntag215: ChipMessageArea.room(in: PagedChip.ntag215.messageBytes)
        case .ntag216: ChipMessageArea.room(in: PagedChip.ntag216.messageBytes)
        case .ultralight: ChipMessageArea.room(in: PagedChip.ultralight.messageBytes)
        case .classic1K, .classic4K, .desfire, .other: 0
        }
    }

    /// How many sectors it has; 0 for one that has none.
    public var sectorCount: Int {
        switch self {
        case .classic1K: 16
        case .classic4K: 40
        default: 0
        }
    }
}

/// How the sectors of a MIFARE Classic card are laid out: blocks of 16 bytes, the last of each sector with its keys. A 4K card's
/// last eight sectors are longer than the others.
enum ClassicSectors {
    static let blockSize = 16
    static let count = 40

    static func blocks(in sector: Int) -> Int { sector < 32 ? 4 : 16 }
    /// Where a sector starts, counting blocks from the card's first.
    static func firstBlock(of sector: Int) -> Int { sector < 32 ? sector * 4 : 128 + (sector - 32) * 16 }
    static func keyBlock(of sector: Int) -> Int { firstBlock(of: sector) + blocks(in: sector) - 1 }
    static func sector(of block: Int) -> Int { block < 128 ? block / 4 : 32 + (block - 128) / 16 }

    /// How many bytes there are from a block to the sector's keys; nil when the block isn't one to write: there's no such sector or
    /// block, it has the sector's keys, or it's the card's first, which has its number.
    static func room(in sector: Int, from block: Int) -> Int? {
        guard (0..<count).contains(sector), (0..<blocks(in: sector) - 1).contains(block), sector > 0 || block > 0 else { return nil }
        return (blocks(in: sector) - 1 - block) * blockSize
    }
}

/// A chip whose memory comes in pages of 4 bytes, as phones read them (an NFC Forum type 2 tag). Pages 0 to 3 have its number, the
/// bits that lock pages 3 to 15, and what it has room for; messages start at page 4.
struct PagedChip: Hashable, Sendable {
    /// Which pages the bits on `lockPage` lock.
    enum Locks: Hashable, Sendable {
        /// Each bit locks this many pages, from page 16 on.
        case every(Int)
        /// Four pages a bit, with other things between the bits.
        case ultralightC
    }

    var kind: ChipKind
    var pageCount: Int
    /// The most its messages can take, from page 4 on, with what's around them.
    var messageBytes: Int
    /// The page that locks the ones from 16 on. The pages after it have the chip's settings. Nil for a chip with none.
    var lockPage: Int?
    var locks: Locks = .every(2)

    static let ultralight = PagedChip(kind: .ultralight, pageCount: 16, messageBytes: 48, lockPage: nil)
    static let ultralightC = PagedChip(kind: .ultralight, pageCount: 48, messageBytes: 144, lockPage: 40, locks: .ultralightC)
    /// The two sizes of Ultralight EV1. The smaller can't tell what it has locked: its settings are where an Ultralight ends.
    static let ultralightSmall = PagedChip(kind: .ultralight, pageCount: 20, messageBytes: 48, lockPage: nil)
    static let ultralightLarge = PagedChip(kind: .ultralight, pageCount: 41, messageBytes: 128, lockPage: 36)
    static let ntag213 = PagedChip(kind: .ntag213, pageCount: 45, messageBytes: 144, lockPage: 40)
    static let ntag215 = PagedChip(kind: .ntag215, pageCount: 135, messageBytes: 496, lockPage: 130, locks: .every(16))
    static let ntag216 = PagedChip(kind: .ntag216, pageCount: 231, messageBytes: 872, lockPage: 226, locks: .every(16))

    /// Every one there is here, from the smallest.
    static let all = [ultralight, ultralightSmall, ultralightLarge, ultralightC, ntag213, ntag215, ntag216]

    /// How many pages can be read, which is all but an Ultralight C's last four: they have its secret. Reading goes on from the first after them.
    var readableCount: Int { locks == .ultralightC ? pageCount - 4 : pageCount }

    /// Whether a page can't be written, going by the card's first 16 bytes and the 16 from `lockPage`: it's locked for good, or it
    /// takes a password.
    func isClosed(_ page: Int, head: [UInt8], tail: [UInt8]) -> Bool {
        guard head.count >= 16 else { return true }
        // Page 2 ends in a bit for each page from 3 to 15. The three before those say which bits can't change any more.
        if page < 16, (Int(head[10]) | Int(head[11]) << 8) >> page & 1 == 1 { return true }
        guard lockPage != nil else { return false }
        guard tail.count >= 16 else { return true }
        if page >= 16 {
            let bit = switch locks {
            case let .every(pages): (page - 16) / pages
            case .ultralightC: page < 28 ? 1 + (page - 16) / 4 : 5 + (page - 28) / 4
            }
            if (Int(tail[0]) | Int(tail[1]) << 8) >> bit & 1 == 1 { return true }
        }
        // The first page that takes a password.
        return page >= Int(locks == .ultralightC ? tail[8] : tail[7])
    }

    /// What it says when it's asked what it is (the GET_VERSION command); nil when that isn't known here.
    enum Version: Hashable, Sendable {
        case known(PagedChip)
        /// One DogTags doesn't write to, by its name when that's known.
        case other(String?)

        /// Reads the 8 bytes. The second has the chip's maker, which isn't looked at: other makers' chips work the same.
        init?(_ answer: [UInt8]) {
            guard answer.count == 8, answer[0] == 0 else { return nil }
            switch (answer[2], answer[3], answer[6]) {
            case (4, 2, 0x0F): self = .known(.ntag213)
            case (4, 2, 0x11): self = .known(.ntag215)
            case (4, 2, 0x13): self = .known(.ntag216)
            // The Ultralight Nano says the same of its size, and has less. It's the second of its kind.
            case (3, _, 0x0B) where answer[4] == 1: self = .known(.ultralightSmall)
            case (3, _, 0x0E): self = .known(.ultralightLarge)
            case (4, _, _): self = .other("NTAG")
            default: self = .other(nil)
            }
        }
    }
}

/// What a card says as it's put down (its ATR). A contactless card with no program of its own is described by the reader, as PC/SC
/// part 3 has it: who made the list of names, the standard it follows, and its name on the list.
enum ChipGreeting: Hashable, Sendable {
    /// A MIFARE Classic card.
    case sectors(ChipKind)
    /// An Ultralight or an NTAG, which readers give the same name. The chip itself when the name says which.
    case pages(PagedChip?)
    /// One with a program of its own, which can be asked what it is. MIFARE DESFire cards are among them, and so are bank cards.
    case program
    case other(String?)

    init(_ greeting: Data) {
        let bytes = [UInt8](greeting.prefix(64)), list: [UInt8] = [0xA0, 0, 0, 3, 6]
        guard let place = bytes.indices.first(where: { bytes[$0...].starts(with: list) }), bytes.count >= place + 8 else {
            // These start the same whatever the card is: how it's talked to, and then what it says of itself, if it does.
            self = bytes.count >= 5 && bytes[0] == 0x3B && bytes[1] & 0xF0 == 0x80 && bytes[2] == 0x80 && bytes[3] == 0x01 ? .program : .other(nil)
            return
        }
        self = switch Int(bytes[place + 6]) << 8 | Int(bytes[place + 7]) {
        case 0x0001: .sectors(.classic1K)
        case 0x0002: .sectors(.classic4K)
        case 0x0003, 0x003D: .pages(nil)
        case 0x003A: .pages(.ultralightC)
        case 0x0026: .other("MIFARE Mini")
        case 0x0036, 0x0037, 0x0038, 0x0039: .other("MIFARE Plus")
        case 0x003B: .other("FeliCa")
        // What some readers say of a card they only know has a program.
        case 0xFF20: .program
        default: .other(nil)
        }
    }

    /// What a reader says for a name on the list.
    static func bytes(named name: UInt16) -> Data {
        let bytes: [UInt8] = [0x8F, 0x80, 0x01, 0x80, 0x4F, 0x0C, 0xA0, 0, 0, 3, 6, 3, UInt8(name >> 8), UInt8(name & 0xFF), 0, 0, 0, 0]
        return Data([0x3B] + bytes + [bytes.reduce(0, ^)])
    }
}
