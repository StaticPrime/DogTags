import CommonCrypto
import Foundation

/// A MIFARE DESFire card that isn't there, for tests and checks: what the card itself knows and does, down to its last check byte.
///
/// It's written from what's known of real cards, and on purpose has nothing of `ChipSession`'s in it, not even its arithmetic: two that
/// share a mistake would agree on it. Commands DogTags never sends are answered as ones the card doesn't know.
public struct SimulatedDESFire: Sendable {
    public enum Generation: CaseIterable, Sendable {
        /// The one from before AES.
        case first
        case ev1, ev2, ev3
    }

    /// A key of an application's, and the number a card tells anybody it has.
    public struct Key: Hashable, Sendable {
        public var bytes: Data
        public var version: UInt8

        public init(_ bytes: Data, version: UInt8 = 1) {
            self.bytes = bytes
            self.version = version
        }

        /// What a new application has in every place.
        public static let new = Key(Data(count: 16), version: 0)
    }

    public struct File: Hashable, Sendable {
        /// 0 for words that are written at once, 1 for ones that wait to be confirmed.
        public var type: UInt8
        /// 0 plain, 1 with a check, 3 encrypted.
        public var communication: UInt8
        /// Who may do what: the numbers of keys, 14 for anybody, 15 for nobody.
        public var read: UInt8, write: UInt8, readAndWrite: UInt8, change: UInt8
        public var bytes: Data

        public init(type: UInt8 = 0, communication: UInt8 = 3, read: UInt8, write: UInt8, readAndWrite: UInt8 = 15, change: UInt8 = 0, bytes: Data) {
            self.type = type
            self.communication = communication
            self.read = read
            self.write = write
            self.readAndWrite = readAndWrite
            self.change = change
            self.bytes = bytes
        }
    }

    public struct Application: Hashable, Sendable {
        /// What may be done without its own key, and what never again, as its bits have it.
        public var settings: UInt8
        /// 0x80 for AES keys, and 0x20 along with it for files that have names of another kind too.
        public var cipher: UInt8
        public var keys: [Key]
        public var files: [Int: File]
        /// How many times in a row each key was wrong.
        public internal(set) var refusals: [Int: Int] = [:]

        public init(settings: UInt8 = 0x0B, cipher: UInt8 = 0x80, keys: [Key], files: [Int: File] = [:]) {
            self.settings = settings
            self.cipher = cipher
            self.keys = keys
            self.files = files
        }
    }

    public let generation: Generation
    /// By their numbers.
    public var applications: [Int: Application] = [:]
    /// The same bits as an application's, for the card: 4 is for new applications without its key.
    public var settings: UInt8 = 0x0F
    /// The card's own key when it's an AES one; new cards have another kind.
    public var ownKey: Key?
    /// How many bytes it has left.
    public var room: Int
    /// What it says it is, in the three parts it says it in.
    public var version: [[UInt8]]
    /// What an application takes besides its files. Nobody has written down what it is on a real one.
    public var applicationSize = 32
    /// What a file takes besides its bytes, which nobody has written down either.
    public var fileSettingsSize = 0
    /// How many wrong keys in a row close a key for good; nil when it doesn't count.
    public var mostRefusals: Int?
    /// Whether it puts a check in its answer when the key it's signed in with was changed.
    public var checksOwnKeyChange = false
    /// Answers to give to commands, by their first byte, whatever it would have said.
    public var answers: [UInt8: UInt8] = [:]
    /// Every command it was given, by its first byte, and the first byte of its data.
    public private(set) var log: [[UInt8]] = []
    /// How often it was given a wrong key.
    public private(set) var refusedKeys = 0
    /// Whether it broke for good.
    public private(set) var isBroken = false

    let number: [UInt8]
    let givesRandomNumbers: Bool

    private var selected = 0
    private var session: Session?
    private var signing: Signing?
    /// The parts of an answer that are still to be given, and whether it's a list.
    private var leaving: (parts: [[UInt8]], isList: Bool)?
    /// A write whose data comes in more than one part.
    private var arriving: [UInt8]?
    private var draws: UInt64 = 0
    /// What it makes up next when it's signed in to; its own when there's none.
    var nextRandom: [UInt8]?

    private struct Session {
        var key: Int
        var secret: [UInt8]
        var chain = [UInt8](repeating: 0, count: 16)
    }

    private struct Signing {
        var key: Int
        var made: [UInt8]
        var sent: [UInt8]
    }

    /// Why it won't, as the byte it says so with.
    private struct No: Error { var status: UInt8 }

    public init(_ generation: Generation = .ev2, number: Data, givesRandomNumbers: Bool = false, room: Int = 4_096) {
        self.generation = generation
        self.number = Array(([UInt8](number) + [UInt8](repeating: 0, count: 7)).prefix(7))
        self.givesRandomNumbers = givesRandomNumbers
        self.room = room
        let major: UInt8 = switch generation {
        case .first: 0x00
        case .ev1: 0x01
        case .ev2: 0x12
        case .ev3: 0x33
        }
        let minor: UInt8 = generation == .first ? 0x02 : 0
        // One that gives random numbers doesn't tell its own here either.
        let told = givesRandomNumbers ? [UInt8](repeating: 0, count: 7) : self.number
        version = [[4, 1, 1, major, minor, 0x18, 5], [4, 1, 1, major, minor, 0x18, 5], told + [0xCF, 0x51, 0xD4, 0x45, 0x80, 0x12, 0x26]]
        if generation == .ev3 { mostRefusals = 5 }
    }

    /// What a reader gives as its number.
    var shownNumber: [UInt8] { givesRandomNumbers ? [0x08, 0x5A, 0xC3, UInt8(truncatingIfNeeded: draws)] : number }

    /// Everything on it that lasts, in one order, to tell whether anything changed. Its number comes first.
    var image: Data {
        var bytes = number + [settings] + (ownKey.map { [UInt8]($0.bytes) + [$0.version] } ?? []) + Self.three(room)
        for (id, application) in applications.sorted(by: { $0.key < $1.key }) {
            bytes += Self.three(id) + [application.settings, application.cipher]
            for key in application.keys { bytes += [UInt8](key.bytes) + [key.version] }
            for (id, file) in application.files.sorted(by: { $0.key < $1.key }) {
                bytes += [UInt8(truncatingIfNeeded: id), file.type, file.communication, file.readAndWrite << 4 | file.change, file.read << 4 | file.write] + [UInt8](file.bytes)
            }
        }
        return Data(bytes)
    }

    /// What a door finds: a file's bytes, when the key is the one that may read it, or anybody may.
    public func contents(ofFile file: Int, in application: Int, with key: Data? = nil) -> Data? {
        guard let application = applications[application], let file = application.files[file] else { return nil }
        if file.read == 14 || file.readAndWrite == 14 { return file.bytes }
        guard let key else { return nil }
        return [file.read, file.readAndWrite].contains { application.keys.indices.contains(Int($0)) && application.keys[Int($0)].bytes == key } ? file.bytes : nil
    }

    /// It left the reader: it forgets who it was talking to.
    mutating func loseField() {
        selected = 0
        session = nil
        signing = nil
        leaving = nil
        arriving = nil
    }

    // MARK: Answering

    mutating func answer(_ command: [UInt8]) -> [UInt8] {
        guard command.count >= 5, command[0] == 0x90 else { return [0x6E, 0x00] }
        guard !isBroken else { return [0x91, 0xCD] }
        let data: [UInt8]
        if command.count == 5, command[4] == 0 {
            data = []
        } else if command[4] > 0, command.count == Int(command[4]) + 6, command.last == 0 {
            data = Array(command[5..<command.count - 1])
        } else {
            return refuse(0x7E)
        }
        guard command[2] == 0, command[3] == 0 else { return refuse(0x9E) }
        guard data.count <= 54 else { return refuse(0x7E) }
        log.append([command[1]] + data.prefix(1))
        if let answer = answers[command[1]] { return refuse(answer) }
        do {
            return try run(command[1], data)
        } catch {
            return refuse((error as? No)?.status ?? 0x1E)
        }
    }

    /// Whatever went wrong ends the sign-in.
    private mutating func refuse(_ status: UInt8) -> [UInt8] {
        session = nil
        signing = nil
        leaving = nil
        arriving = nil
        return [0x91, status]
    }

    private mutating func run(_ command: UInt8, _ data: [UInt8]) throws -> [UInt8] {
        if command == 0xAF { return try goOn(data) }
        // The command before this one was never finished.
        guard signing == nil, leaving == nil, arriving == nil else { throw No(status: 0xCA) }
        switch command {
        case 0x5A:
            try expect(data, 3)
            session = nil
            let id = Self.number(data)
            guard id == 0 || applications[id] != nil else {
                selected = 0
                throw No(status: 0xA0)
            }
            selected = id
            return [0x91, 0x00]
        case 0xAA: return try beginSigning(data)
        case 0x3D: return try write(data)
        case 0xC4: return try changeKey(data)
        case 0xBD: return try read(data)
        case 0x51:
            guard generation != .first, session != nil else { throw No(status: session == nil ? 0xAE : 0x1C) }
            check(command, data)
            return give(try encrypted(number))
        case 0x60:
            try expect(data, 0)
            check(command, data)
            // Its parts are parts, however short they are.
            let last = withCheck(version.flatMap { $0 }).dropFirst(version.dropLast().joined().count)
            return give(version.dropLast() + [Array(last)])
        default:
            check(command, data)
            return give(withCheck(try plain(command, data)), isList: command == 0x6A || command == 0x6F)
        }
    }

    /// Commands that go in plain, whose answers do too.
    private mutating func plain(_ command: UInt8, _ data: [UInt8]) throws -> [UInt8] {
        switch command {
        case 0x45:
            try expect(data, 0)
            guard selected != 0 else {
                try expectOwnKey(unless: settings & 2 != 0)
                return [settings, ownKey == nil ? 0x01 : 0x81]
            }
            let application = try application()
            try expectOwnKey(unless: application.settings & 2 != 0)
            return [application.settings, application.cipher | UInt8(application.keys.count)]
        case 0x64:
            try expect(data, 1)
            let keys = selected == 0 ? [ownKey ?? .new] : try application().keys
            guard keys.indices.contains(Int(data[0])) else { throw No(status: 0x40) }
            return [keys[Int(data[0])].version]
        case 0x6E where generation != .first:
            try expect(data, 0)
            return Self.three(room)
        case 0x6A:
            try expect(data, 0)
            guard selected == 0 else { throw No(status: 0x9D) }
            try expectOwnKey(unless: settings & 2 != 0)
            return applications.keys.sorted().flatMap(Self.three)
        case 0x6F:
            try expect(data, 0)
            let application = try application()
            try expectOwnKey(unless: application.settings & 2 != 0)
            return application.files.keys.sorted().map { UInt8(truncatingIfNeeded: $0) }
        case 0xF5:
            try expect(data, 1)
            let application = try application()
            try expectOwnKey(unless: application.settings & 2 != 0)
            guard let file = application.files[Int(data[0])] else { throw No(status: 0xF0) }
            return [file.type, file.communication, file.readAndWrite << 4 | file.change, file.read << 4 | file.write] + Self.three(file.bytes.count)
        case 0xCA:
            try makeApplication(data)
            return []
        case 0xCD:
            try makeFile(data)
            return []
        case 0xDF:
            try expect(data, 1)
            let application = try application()
            try expectOwnKey(unless: application.settings & 4 != 0)
            // The room it took is only given back when the whole card is made new.
            guard applications[selected]?.files.removeValue(forKey: Int(data[0])) != nil else { throw No(status: 0xF0) }
            return []
        default: throw No(status: 0x1C)
        }
    }

    /// More of what's asked for, or of what's told.
    private mutating func goOn(_ data: [UInt8]) throws -> [UInt8] {
        if signing != nil { return try finishSigning(data) }
        if let started = arriving {
            arriving = nil
            return try write(started + data)
        }
        guard let left = leaving else { throw No(status: 0xCA) }
        try expect(data, 0)
        // Seen on three real ones: an EV1 asked for more of a list while it's signed in to breaks for good.
        if left.isList, session != nil, generation == .ev1 {
            isBroken = true
            throw No(status: 0xC1)
        }
        leaving = nil
        return give(left.parts, isList: left.isList)
    }

    /// An answer, in as many parts as it takes.
    private mutating func give(_ bytes: [UInt8], isList: Bool = false) -> [UInt8] {
        let most = isList ? 57 : 59
        return give(stride(from: 0, to: max(bytes.count, 1), by: most).map { Array(bytes[$0..<min($0 + most, bytes.count)]) }, isList: isList)
    }

    private mutating func give(_ parts: [[UInt8]], isList: Bool = false) -> [UInt8] {
        guard parts.count > 1 else { return (parts.first ?? []) + [0x91, 0x00] }
        leaving = (Array(parts.dropFirst()), isList)
        return parts[0] + [0x91, 0xAF]
    }

    // MARK: Who may

    private func application() throws -> Application {
        guard selected != 0, let application = applications[selected] else { throw No(status: 0x9D) }
        return application
    }

    /// Nothing's done without the own key of what's selected, unless it says anybody may.
    private func expectOwnKey(unless isOpen: Bool) throws {
        guard isOpen || session?.key == 0 else { throw No(status: 0xAE) }
    }

    private func expect(_ data: [UInt8], _ count: Int) throws {
        guard data.count == count else { throw No(status: 0x7E) }
    }

    /// How a file is read or written by whoever's signed in: as it says when they have a key to it, and in plain when it's for anybody.
    private func way(into file: File, by rights: [UInt8]) throws -> UInt8 {
        if let session, rights.contains(UInt8(session.key)) { return file.communication }
        if rights.contains(14) { return 0 }
        throw No(status: session == nil ? 0xAE : 0x9D)
    }

    // MARK: Making

    private mutating func makeApplication(_ data: [UInt8]) throws {
        try expect(data, 5)
        guard selected == 0 else { throw No(status: 0x9D) }
        try expectOwnKey(unless: settings & 4 != 0)
        let id = Self.number(Array(data[0..<3])), count = Int(data[4] & 0x0F), cipher = data[4] & 0xC0
        guard id != 0, (1...14).contains(count), data[4] & 0x10 == 0, generation != .first || cipher == 0 else { throw No(status: 0x9E) }
        guard applications[id] == nil else { throw No(status: 0xDE) }
        guard applications.count < 28 || generation == .ev2 || generation == .ev3 else { throw No(status: 0xCE) }
        guard room >= applicationSize else { throw No(status: 0x0E) }
        room -= applicationSize
        applications[id] = Application(settings: data[3], cipher: cipher, keys: Array(repeating: .new, count: count))
    }

    private mutating func makeFile(_ data: [UInt8]) throws {
        try expect(data, 7)
        let application = try application()
        try expectOwnKey(unless: application.settings & 4 != 0)
        let size = Self.number(Array(data[4..<7])), rights = [data[3] >> 4, data[3] & 0x0F, data[2] >> 4, data[2] & 0x0F]
        guard data[0] < 32, [0, 1, 3].contains(data[1]), size > 0, rights.allSatisfy({ $0 >= 14 || Int($0) < application.keys.count }) else { throw No(status: 0x9E) }
        guard application.files[Int(data[0])] == nil else { throw No(status: 0xDE) }
        let taken = (size + 31) / 32 * 32 + fileSettingsSize
        guard room >= taken else { throw No(status: 0x0E) }
        room -= taken
        applications[selected]?.files[Int(data[0])] = File(communication: data[1], read: rights[0], write: rights[1], readAndWrite: rights[2], change: rights[3], bytes: Data(count: size))
    }

    private mutating func changeKey(_ data: [UInt8]) throws -> [UInt8] {
        guard let session else { throw No(status: 0xAE) }
        guard data.count == 33 else { throw No(status: 0x7E) }
        let application = try application(), number = Int(data[0]), changer = application.settings >> 4
        guard application.keys.indices.contains(number) else { throw No(status: 0x40) }
        let isAllowed = number == 0 ? session.key == 0 && application.settings & 1 != 0
            : changer == 14 ? session.key == number : changer != 15 && session.key == Int(changer)
        guard isAllowed else { throw No(status: 0x9D) }
        let isOwn = session.key == number, told = decrypt(Array(data[1...])), head = [0xC4, data[0]] + told[0..<17]
        guard Self.crc(head) == Array(told[17..<21]) else { throw No(status: 0x1E) }
        var key = Array(told[0..<16])
        if !isOwn { key = zip(key, application.keys[number].bytes).map { $0 ^ $1 } }
        guard isOwn || Self.crc(key) == Array(told[21..<25]), told[(isOwn ? 21 : 25)...].allSatisfy({ $0 == 0 }) else { throw No(status: 0x1E) }
        applications[selected]?.keys[number] = Key(Data(key), version: told[16])
        applications[selected]?.refusals[number] = nil
        guard isOwn else { return give(withCheck([])) }
        let answer = checksOwnKeyChange ? withCheck([]) : []
        self.session = nil
        return give(answer)
    }

    // MARK: Files

    private mutating func read(_ data: [UInt8]) throws -> [UInt8] {
        try expect(data, 7)
        let application = try application()
        guard let file = application.files[Int(data[0])] else { throw No(status: 0xF0) }
        let way = try way(into: file, by: [file.read, file.readAndWrite])
        let start = Self.number(Array(data[1..<4])), count = Self.number(Array(data[4..<7]))
        guard start < file.bytes.count, start + count <= file.bytes.count else { throw No(status: 0xBE) }
        check(0xBD, data)
        let bytes = [UInt8](file.bytes)[start..<(count == 0 ? file.bytes.count : start + count)]
        return give(way == 3 ? try encrypted(Array(bytes), isAll: count == 0) : withCheck(Array(bytes)))
    }

    private mutating func write(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count >= 7 else { throw No(status: 0x7E) }
        let application = try application()
        guard let file = application.files[Int(data[0])] else { throw No(status: 0xF0) }
        let way = try way(into: file, by: [file.write, file.readAndWrite])
        let start = Self.number(Array(data[1..<4])), count = Self.number(Array(data[4..<7])), told = Array(data[7...])
        guard count > 0 else { throw No(status: 0x9E) }
        guard start + count <= file.bytes.count else { throw No(status: 0xBE) }
        let expected = way == 3 ? (count + 4 + 15) / 16 * 16 : way == 1 ? count + 8 : count
        guard told.count <= expected else { throw No(status: 0x7E) }
        guard told.count == expected else {
            arriving = data
            return [0x91, 0xAF]
        }
        let bytes: [UInt8]
        if way == 3 {
            let clear = decrypt(told)
            guard Self.crc([0x3D] + data[0..<7] + clear[0..<count]) == Array(clear[count..<count + 4]), clear[(count + 4)...].allSatisfy({ $0 == 0 }) else { throw No(status: 0x1E) }
            bytes = Array(clear[0..<count])
        } else {
            bytes = Array(told[0..<count])
            check(0x3D, Array(data[0..<7]) + bytes)
            if way == 1, session?.chain.prefix(8).elementsEqual(told[count...]) != true { throw No(status: 0x1E) }
        }
        applications[selected]?.files[Int(data[0])]?.bytes.replaceSubrange(start..<start + count, with: bytes)
        return give(withCheck([]))
    }

    // MARK: Signing in

    private mutating func beginSigning(_ data: [UInt8]) throws -> [UInt8] {
        session = nil
        try expect(data, 1)
        guard generation != .first else { throw No(status: 0x1C) }
        let key = try secret(Int(data[0]))
        draws += 1
        let made = nextRandom ?? Self.encipher([UInt8](repeating: 0x5C, count: 8) + withUnsafeBytes(of: draws.bigEndian, Array.init), number + [UInt8](repeating: 0xA7, count: 9))
        nextRandom = nil
        let sent = Self.encipher(made, key)
        signing = Signing(key: Int(data[0]), made: made, sent: sent)
        return sent + [0x91, 0xAF]
    }

    /// The key by a number of what's selected. A closed one is as good as none.
    private func secret(_ number: Int) throws -> [UInt8] {
        if selected == 0 {
            guard number == 0 else { throw No(status: 0x40) }
            guard let ownKey else { throw No(status: 0xAE) }
            return [UInt8](ownKey.bytes)
        }
        let application = try application()
        guard application.keys.indices.contains(number) else { throw No(status: 0x40) }
        guard application.cipher & 0xC0 == 0x80, mostRefusals.map({ application.refusals[number, default: 0] < $0 }) ?? true else { throw No(status: 0xAE) }
        return [UInt8](application.keys[number].bytes)
    }

    private mutating func finishSigning(_ data: [UInt8]) throws -> [UInt8] {
        guard let signing else { throw No(status: 0xCA) }
        self.signing = nil
        try expect(data, 32)
        let key = try secret(signing.key), first = Array(data[0..<16]), last = Array(data[16...])
        let theirs = Self.xor(Self.decipher(first, key), signing.sent), mine = Self.xor(Self.decipher(last, key), first)
        guard mine == Array(signing.made[1...] + signing.made[..<1]) else {
            refusedKeys += 1
            applications[selected]?.refusals[signing.key, default: 0] += 1
            throw No(status: 0xAE)
        }
        applications[selected]?.refusals[signing.key] = nil
        session = Session(key: signing.key, secret: Array(theirs[0..<4] + signing.made[0..<4] + theirs[12..<16] + signing.made[12..<16]))
        return Self.encipher(Self.xor(Array(theirs[1...]) + [theirs[0]], last), key) + [0x91, 0x00]
    }

    // MARK: What goes around each message

    /// Moves the chain on by a command in plain, as the other side does.
    private mutating func check(_ command: UInt8, _ data: [UInt8]) {
        guard let session else { return }
        self.session?.chain = Self.mac([command] + data, session.secret, from: session.chain)
    }

    /// An answer in plain, with a check at its end when somebody's signed in.
    private mutating func withCheck(_ bytes: [UInt8]) -> [UInt8] {
        guard let session else { return bytes }
        let mac = Self.mac(bytes + [0], session.secret, from: session.chain)
        self.session?.chain = mac
        return bytes + mac[..<8]
    }

    private mutating func encrypted(_ bytes: [UInt8], isAll: Bool = false) throws -> [UInt8] {
        guard let session else { throw No(status: 0xAE) }
        var clear = bytes + Self.crc(bytes + [0]) + (isAll ? [0x80] : [])
        while clear.count % 16 != 0 { clear.append(0) }
        var chain = session.chain, sent: [UInt8] = []
        for start in stride(from: 0, to: clear.count, by: 16) {
            chain = Self.encipher(Self.xor(Array(clear[start..<start + 16]), chain), session.secret)
            sent += chain
        }
        self.session?.chain = chain
        return sent
    }

    private mutating func decrypt(_ bytes: [UInt8]) -> [UInt8] {
        guard let session else { return bytes }
        var chain = session.chain, clear: [UInt8] = []
        for start in stride(from: 0, to: bytes.count, by: 16) {
            let block = Array(bytes[start..<start + 16])
            clear += Self.xor(Self.decipher(block, session.secret), chain)
            chain = block
        }
        self.session?.chain = chain
        return clear
    }

    // MARK: Arithmetic of its own

    private static func three(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF)] }
    private static func number(_ bytes: [UInt8]) -> Int { bytes.reversed().reduce(0) { $0 << 8 | Int($1) } }
    private static func xor(_ first: [UInt8], _ second: [UInt8]) -> [UInt8] { zip(first, second).map { $0 ^ $1 } }

    static func encipher(_ block: [UInt8], _ key: [UInt8]) -> [UInt8] { cipher(block, key, CCOperation(kCCEncrypt)) }
    static func decipher(_ block: [UInt8], _ key: [UInt8]) -> [UInt8] { cipher(block, key, CCOperation(kCCDecrypt)) }

    /// AES on one block.
    private static func cipher(_ block: [UInt8], _ key: [UInt8], _ operation: CCOperation) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: 16), count = 0
        CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode), key, kCCKeySizeAES128, nil, block, 16, &result, 16, &count)
        return result
    }

    /// NIST's CMAC, going on from a chain rather than from zeros.
    static func mac(_ message: [UInt8], _ key: [UInt8], from chain: [UInt8]) -> [UInt8] {
        func doubled(_ block: [UInt8]) -> [UInt8] {
            var result = (0..<16).map { block[$0] << 1 | ($0 < 15 ? block[$0 + 1] >> 7 : 0) }
            if block[0] >> 7 == 1 { result[15] ^= 0x87 }
            return result
        }
        let first = doubled(encipher([UInt8](repeating: 0, count: 16), key))
        var blocks = stride(from: 0, to: max(message.count, 1), by: 16).map { Array(message[$0..<min($0 + 16, message.count)]) }
        if blocks[blocks.count - 1].count == 16 {
            blocks[blocks.count - 1] = xor(blocks[blocks.count - 1], first)
        } else {
            let open = blocks[blocks.count - 1] + [0x80]
            blocks[blocks.count - 1] = xor(open + [UInt8](repeating: 0, count: 16 - open.count), doubled(first))
        }
        return blocks.reduce(chain) { encipher(xor($0, $1), key) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { byte in (0..<8).reduce(UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 } }

    /// The usual CRC32 without the turning round at its end, its last byte first.
    static func crc(_ bytes: [UInt8]) -> [UInt8] {
        let value = bytes.reduce(UInt32.max) { crcTable[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ $0 >> 8 }
        return (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
}
