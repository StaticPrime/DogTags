import Foundation

/// What's read from and written to a card's chip: where its own number goes, the messages phones read, and the sectors of the older cards that
/// locks use. Words have fields in them as text layers do.
///
/// Nothing here locks a chip: what DogTags writes can always be written over.
public struct ChipRecipe: Hashable, Sendable {
    /// The field that gets the number each chip is made with; nil to leave it alone.
    public var numberField: FieldID?
    public var numberFormat: ChipNumberFormat
    /// What a phone held to the card is told, in order.
    public var messages: [ChipMessage]
    /// What goes in the sectors of a MIFARE Classic card.
    public var sectors: [ChipSector]
    /// What goes in the files of a MIFARE DESFire card.
    public var files: [ChipFile]

    public init(numberField: FieldID? = nil, numberFormat: ChipNumberFormat = .hex, messages: [ChipMessage] = [], sectors: [ChipSector] = [],
                files: [ChipFile] = []) {
        self.numberField = numberField
        self.numberFormat = numberFormat
        self.messages = messages
        self.sectors = sectors
        self.files = files
    }

    /// Everything it writes, a line each, to find fields in: tokens are on one line.
    var allWords: String { (messages.map(\.words) + sectors.map(\.words) + files.map(\.words)).joined(separator: "\n") }

    /// Changes the words of every message, sector and file.
    mutating func editEachWords(_ edit: (String) -> String) {
        for index in messages.indices { messages[index].words = edit(messages[index].words) }
        for index in sectors.indices { sectors[index].words = edit(sectors[index].words) }
        for index in files.indices { files[index].words = edit(files[index].words) }
    }

    /// Whether there's nothing to read or write.
    public var isEmpty: Bool {
        numberField == nil && messages.allSatisfy { $0.words.isEmpty } && sectors.allSatisfy { $0.words.isEmpty } && files.allSatisfy { $0.words.isEmpty }
    }
}

/// How a chip's number is written down. Door systems and the readers people type with don't agree on one.
public enum ChipNumberFormat: String, Codable, CaseIterable, Sendable {
    /// Its bytes in order, two hexadecimal digits each: "04A2B3C4".
    case hex
    case hexReversed
    /// The bytes as one decimal number, the first counting most.
    case decimal
    case decimalReversed
}

/// Something a phone does or shows when it's held to the card (an NDEF record).
public struct ChipMessage: Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// A web address, phone number or email address to open.
        case link
        case text
    }

    public var id: UUID
    public var kind: Kind
    public var words: String

    public init(id: UUID = UUID(), kind: Kind = .link, words: String = "") {
        self.id = id
        self.kind = kind
        self.words = words
    }
}

/// Words in a block of a MIFARE Classic card, and the key that opens it.
public struct ChipSector: Hashable, Identifiable, Sendable {
    /// A key a sector is opened with. The key itself is never in a badge file: the badge has its name, and the Keychain has the key.
    public enum Key: Hashable, Sendable {
        /// The one new cards come with, which everybody knows.
        case factory
        case kept(UUID, name: String)
    }

    public var id: UUID
    /// 0 to 39.
    public var sector: Int
    /// The first block written, counting from 0 in its sector. Never the sector's last, which has its keys, or the card's first.
    public var block: Int
    public var words: String
    public var key: Key
    /// Whether it's the sector's second key (B) rather than its first (A).
    public var isKeyB: Bool

    public init(id: UUID = UUID(), sector: Int = 1, block: Int = 0, words: String = "", key: Key = .factory, isKeyB: Bool = false) {
        self.id = id
        self.sector = sector
        self.block = block
        self.words = words
        self.key = key
        self.isKeyB = isKeyB
    }
}

/// Words in a file of their own on a MIFARE DESFire card, in an application only the organization's keys open.
public struct ChipFile: Hashable, Identifiable, Sendable {
    public typealias Key = ChipSector.Key

    public var id: UUID
    /// The application's number, 1 to 0xFFFFFF. Door systems call it the AID.
    public var application: Int
    /// The file's number in it, 0 to 31.
    public var file: Int
    public var words: String
    /// The application's own key, which changes everything about it. Never the one new cards come with.
    public var masterKey: Key
    public var writeKey: Key
    /// The key doors read it with; nil when any reader may.
    public var readKey: Key?
    /// Whether every card gets keys of its own, worked out from the ones above and the card's number (NXP's AN10922). The doors have to know.
    public var hasOwnKeys: Bool

    public init(id: UUID = UUID(), application: Int = 1, file: Int = 0, words: String = "", masterKey: Key = .factory, writeKey: Key = .factory,
                readKey: Key? = nil, hasOwnKeys: Bool = false) {
        self.id = id
        self.application = application
        self.file = file
        self.words = words
        self.masterKey = masterKey
        self.writeKey = writeKey
        self.readKey = readKey
        self.hasOwnKeys = hasOwnKeys
    }
}

/// What a chip is, as far as it tells.
public enum ChipKind: Hashable, Sendable {
    case ntag213, ntag215, ntag216, ultralight
    case classic1K, classic4K
    /// Any MIFARE DESFire that has AES keys (EV1 and later).
    case desfire
    /// One DogTags can read the number of and nothing else, by its name when that's known.
    case other(String?)
}

/// What was found on a card.
public struct ChipReading: Hashable, Sendable {
    public var kind: ChipKind
    /// The number it was made with; nil when it gives none, or a new one every time.
    public var number: Data?
    /// How many bytes its messages can take; 0 for none.
    public var room: Int

    public init(kind: ChipKind, number: Data?, room: Int = 0) {
        self.kind = kind
        self.number = number
        self.room = room
    }
}

/// Why a chip couldn't be read or written.
public enum ChipError: Error, Hashable, Sendable {
    /// The card was taken away, or never answered.
    case cardGone
    /// It isn't a kind the recipe can be written to.
    case wrongKind(ChipKind)
    /// The messages are longer than the chip has room for, in bytes.
    case tooLong(count: Int, most: Int)
    /// A link no phone could open, with why. The link itself, which may be about somebody, is never in it.
    case badLink(String)
    /// The sector's words are longer than what's left of it.
    case sectorTooLong(sector: Int, count: Int, most: Int)
    /// The sector doesn't exist on the card, or the block can't be written.
    case badSector(Int)
    /// Two of the recipe's sectors have the same block to write.
    case sectorsOverlap(Int)
    /// The recipe has messages and sectors, and no card takes both.
    case messagesAndSectors
    /// The recipe has files, and messages or sectors.
    case filesAndOthers
    /// No card has an application or a file with that number.
    case badFile(application: Int, file: Int)
    case fileTooLong(file: Int, count: Int, most: Int)
    /// Two of the recipe's entries go in one file.
    case filesOverlap(application: Int, file: Int)
    /// A file has the key everybody knows where only one of the organization's will do.
    case needsKey(application: Int)
    /// The recipe's files in an application don't agree on its own key, or on whether each card has keys of its own.
    case keysDiffer(application: Int)
    case tooManyKeys(application: Int)
    /// The recipe has files, and the card isn't one that takes them.
    case needsDESFire(ChipKind)
    /// A key isn't the one the application on the card has.
    case wrongFileKey(application: Int, ChipFile.Use)
    /// The card has an application with that number that isn't set up as the recipe has it.
    case otherApplication(Int)
    case otherFile(application: Int, file: Int)
    /// The files take more bytes than the card has left.
    case noRoom(needed: Int, left: Int)
    /// The card has no place for another application, or for a file in it.
    case isFull
    /// Whoever set up the card lets nobody make an application on it.
    case isClosed
    /// The card gives no number that its own keys could be worked out from.
    case needsNumber
    /// The card was given wrong keys, and has everybody wait.
    case isWaiting
    /// The key doesn't open the sector.
    case wrongKey(sector: Int)
    /// The key isn't in this Mac's Keychain, by its name.
    case missingKey(String)
    case isLocked
    /// What was written didn't read back the same.
    case notKept
    /// The reader refused, with its two answer bytes.
    case refused(UInt16)
}

/// A card on a reader. Commands and answers are ISO/IEC 7816-4 APDUs, and what a reader adds to them (PC/SC part 3).
public protocol ChipChannel: Sendable {
    /// What the card said as it was put down (its ATR).
    var greeting: Data { get }
    /// The whole answer, its two status bytes with it. Throws `ChipError.cardGone` when there's no card any more.
    func send(_ command: Data) async throws -> Data
}

// MARK: Reading and writing

extension ChipRecipe: Codable {
    private enum CodingKeys: String, CodingKey { case numberField, numberFormat, messages, sectors, files }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(numberField: container.decode(.numberField, or: nil), numberFormat: container.decode(.numberFormat, or: .hex),
                  messages: Array(container.decodeLossyArray(.messages).prefix(Self.mostEntries)),
                  sectors: Array(container.decodeLossyArray(.sectors).prefix(Self.mostEntries)),
                  files: Array(container.decodeLossyArray(.files).prefix(Self.mostEntries)))
        // They're found by their ids, so ones that share one (in a damaged file) each get their own.
        var seen = Set<UUID>()
        for index in messages.indices where !seen.insert(messages[index].id).inserted { messages[index].id = UUID() }
        for index in sectors.indices where !seen.insert(sectors[index].id).inserted { sectors[index].id = UUID() }
        for index in files.indices where !seen.insert(files[index].id).inserted { files[index].id = UUID() }
    }

    /// The most messages, or sectors, read from a file: more than any card has room for.
    static let mostEntries = 1_000

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(numberField, forKey: .numberField)
        try container.encode(numberFormat, forKey: .numberFormat)
        if !messages.isEmpty { try container.encode(messages, forKey: .messages) }
        if !sectors.isEmpty { try container.encode(sectors, forKey: .sectors) }
        if !files.isEmpty { try container.encode(files, forKey: .files) }
    }
}

extension ChipMessage: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, words }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), kind: container.decode(.kind, or: .text), words: container.decode(.words, or: ""))
    }
}

extension ChipSector: Codable {
    private enum CodingKeys: String, CodingKey { case id, sector, block, words, key, keyName, isKeyB }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A key that can't be read is one that's missing, and not the one everybody knows.
        let key: UUID? = container.contains(.key) ? container.decode(.key, or: UUID()) : nil
        // Words whose place can't be read aren't put somewhere else.
        self.init(id: container.decode(.id, or: UUID()), sector: try container.decodeIfPresent(Int.self, forKey: .sector) ?? 1,
                  block: try container.decodeIfPresent(Int.self, forKey: .block) ?? 0,
                  words: container.decode(.words, or: ""), key: key.map { .kept($0, name: container.decode(.keyName, or: "")) } ?? .factory,
                  isKeyB: container.decode(.isKeyB, or: false))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sector, forKey: .sector)
        try container.encode(block, forKey: .block)
        try container.encode(words, forKey: .words)
        if case let .kept(key, name) = key {
            try container.encode(key, forKey: .key)
            try container.encode(name, forKey: .keyName)
        }
        if isKeyB { try container.encode(isKeyB, forKey: .isKeyB) }
    }
}

extension ChipFile: Codable {
    /// What a badge file has for a read key that nobody has chosen yet.
    private static let notChosen = ""

    private enum CodingKeys: String, CodingKey {
        case id, application, file, words, masterKey, masterKeyName, writeKey, writeKeyName, readKey, readKeyName, hasOwnKeys
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A key that can't be read is one that's missing, and not the one everybody knows.
        func key(_ id: CodingKeys, _ name: CodingKeys) -> Key? {
            container.contains(id) ? .kept(container.decode(id, or: UUID()), name: container.decode(name, or: "")) : nil
        }
        let isReadKeyOpen = (try? container.decode(String.self, forKey: .readKey)) == Self.notChosen
        // Words whose place can't be read aren't put somewhere else.
        self.init(id: container.decode(.id, or: UUID()), application: try container.decode(Int.self, forKey: .application),
                  file: try container.decode(Int.self, forKey: .file), words: container.decode(.words, or: ""),
                  masterKey: key(.masterKey, .masterKeyName) ?? .factory, writeKey: key(.writeKey, .writeKeyName) ?? .factory,
                  readKey: isReadKeyOpen ? .factory : key(.readKey, .readKeyName), hasOwnKeys: container.decode(.hasOwnKeys, or: false))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(application, forKey: .application)
        try container.encode(file, forKey: .file)
        try container.encode(words, forKey: .words)
        for (key, id, name) in [(masterKey, CodingKeys.masterKey, CodingKeys.masterKeyName), (writeKey, .writeKey, .writeKeyName)] {
            guard case let .kept(kept, title) = key else { continue }
            try container.encode(kept, forKey: id)
            try container.encode(title, forKey: name)
        }
        switch readKey {
        case let .kept(kept, title):
            try container.encode(kept, forKey: .readKey)
            try container.encode(title, forKey: .readKeyName)
        // Leaving it out would let anybody read the file.
        case .factory: try container.encode(Self.notChosen, forKey: .readKey)
        case nil: break
        }
        if hasOwnKeys { try container.encode(hasOwnKeys, forKey: .hasOwnKeys) }
    }
}
