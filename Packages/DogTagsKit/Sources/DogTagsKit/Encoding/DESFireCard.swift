import Foundation

/// A MIFARE DESFire card on a reader, and who it's talking to: a command at a time, with what goes around each once somebody's signed in.
struct DESFireCard {
    /// The commands DogTags has for it. None of them changes the card itself or its own key, makes it new, or takes an application away.
    enum Command: UInt8, CaseIterable {
        case version = 0x60
        case more = 0xAF
        case select = 0x5A
        case signIn = 0xAA
        case settings = 0x45
        case keyVersion = 0x64
        case room = 0x6E
        case applications = 0x6A
        case files = 0x6F
        case fileSettings = 0xF5
        case makeApplication = 0xCA
        case makeFile = 0xCD
        case deleteFile = 0xDF
        case changeKey = 0xC4
        case read = 0xBD
        case write = 0x3D
    }

    /// What it says when it won't, in the two bytes readers give.
    enum Refusal {
        static let done: UInt16 = 0x9100, more: UInt16 = 0x91AF
        static let noMemory: UInt16 = 0x910E, badCheck: UInt16 = 0x911E, notAllowed: UInt16 = 0x919D, noApplication: UInt16 = 0x91A0
        static let notSignedIn: UInt16 = 0x91AE, tooSoon: UInt16 = 0x91AD, noMoreApplications: UInt16 = 0x91CE, alreadyThere: UInt16 = 0x91DE
    }

    /// The most of a file that's read or written at once, so that each is a single part: a real card broke for good when it was asked for
    /// another part of an answer while somebody was signed in.
    static let mostRead = 44, mostWritten = 28
    /// The most parts of an answer that are asked for: enough for the numbers of 600 applications.
    private static let mostParts = 32

    let session: ChipSession
    private(set) var chain: Chain?
    /// Makes up 16 bytes nobody can guess.
    var random: @Sendable () -> [UInt8] = { (0..<16).map { _ in UInt8.random(in: 0...255) } }

    init(_ session: ChipSession) { self.session = session }

    // MARK: Asking

    /// Gives it a command, and has its whole answer. `secret`, with its sums in it, is told so that only the card can read it, and so is an
    /// answer of `hidden` bytes. Neither goes without somebody signed in.
    mutating func ask(_ command: Command, _ data: [UInt8] = [], secret: [UInt8]? = nil, hidden: Int? = nil) async throws -> [UInt8] {
        do {
            // A key would go through the air for all to hear.
            guard chain != nil || (secret == nil && hidden == nil) else { throw ChipError.refused(0) }
            var told = data
            if let secret, let sent = try chain?.hide(secret) { told += sent } else { try chain?.follow([command.rawValue] + data) }
            var answer = try await send(command, told), bytes = answer.data, parts = 1
            while answer.status == Refusal.more, chain == nil, parts < Self.mostParts {
                answer = try await send(.more, [])
                bytes += answer.data
                parts += 1
            }
            guard answer.status == Refusal.done else { throw answer.status == Refusal.tooSoon ? ChipError.isWaiting : answer.refusal }
            if let hidden, let clear = try chain?.reveal(bytes, count: hidden) { return clear }
            return try chain?.verify(bytes) ?? bytes
        } catch {
            // Whatever went wrong, the card has signed them out.
            chain = nil
            throw error
        }
    }

    private func send(_ command: Command, _ data: [UInt8]) async throws -> ChipSession.Answer {
        try await session.exchange([0x90, command.rawValue, 0, 0] + (data.isEmpty ? [0] : [UInt8(data.count)] + data + [0]))
    }

    /// Goes to an application, or to the card itself with 0. False when it isn't there. Nobody's signed in after it.
    mutating func select(_ application: Int) async throws -> Bool {
        chain = nil
        do {
            _ = try await ask(.select, Self.three(application))
            return true
        } catch ChipError.refused(Refusal.noApplication) {
            return false
        }
    }

    /// Signs in with a key of the application's, by its number. False when it isn't the key, which is never tried again.
    mutating func signIn(_ number: Int, with key: [UInt8]) async throws -> Bool {
        chain = nil
        let first = try await send(.signIn, [UInt8(number)])
        guard first.status != Refusal.notSignedIn else { return false }
        guard first.status != Refusal.tooSoon else { throw ChipError.isWaiting }
        guard first.status == Refusal.more, first.data.count == ChipCipher.blockSize else { throw first.refusal }
        let theirs = try ChipCipher.decrypt(first.data, key: key), mine = random()
        let token = try ChipCipher.encrypt(mine + Self.turned(theirs), key: key, start: first.data)
        let second = try await send(.more, token)
        guard second.status != Refusal.notSignedIn else { return false }
        guard second.status != Refusal.tooSoon else { throw ChipError.isWaiting }
        guard second.status == Refusal.done, second.data.count == ChipCipher.blockSize else { throw second.refusal }
        // It has to know the key too.
        guard try ChipCipher.decrypt(second.data, key: key, start: Array(token.suffix(ChipCipher.blockSize))) == Self.turned(mine) else { throw ChipError.refused(0) }
        chain = Chain(key: Array(mine[0..<4] + theirs[0..<4] + mine[12..<16] + theirs[12..<16]))
        return true
    }

    /// The first byte put last.
    private static func turned(_ bytes: [UInt8]) -> [UInt8] { Array(bytes[1...] + bytes[..<1]) }

    /// Changes a key of the application's. When it's the one that's signed in with, nobody is after it.
    mutating func changeKey(_ number: Int, from old: [UInt8], to new: [UInt8], isSignedIn: Bool) async throws {
        let head = [UInt8(number)], told = (isSignedIn ? new : zip(old, new).map { $0 ^ $1 }) + [Self.keyVersion]
        let secret = told + ChipCipher.sum([Command.changeKey.rawValue] + head + told)
        guard isSignedIn else {
            _ = try await ask(.changeKey, head, secret: secret + ChipCipher.sum(new))
            return
        }
        guard var after = chain else { throw ChipError.refused(0) }
        chain = nil
        let answer = try await send(.changeKey, head + after.hide(secret))
        guard answer.status == Refusal.done else { throw answer.refusal }
        // Its answer has a check on it or none: who it was talking to isn't signed in any more.
        if !answer.data.isEmpty { _ = try after.verify(answer.data) }
    }

    /// What DogTags says a key's version is, which anybody can ask for. New ones have 0, so it tells the ones it put there.
    static let keyVersion: UInt8 = 1

    static func three(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF)] }

    // MARK: Files

    /// Reads part of a file. `isOpen` is for one anybody may read, which says it in plain.
    mutating func read(_ range: Range<Int>, of file: Int, isOpen: Bool) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        while bytes.count < range.count {
            let count = min(range.count - bytes.count, Self.mostRead)
            let part = try await ask(.read, [UInt8(file)] + Self.three(range.lowerBound + bytes.count) + Self.three(count), hidden: isOpen ? nil : count)
            guard part.count == count else { throw ChipError.refused(0) }
            bytes += part
        }
        return bytes
    }

    /// Writes a piece of a file, of no more than `mostWritten` bytes, encrypted.
    mutating func write(_ bytes: [UInt8], to file: Int, at place: Int) async throws {
        let head = [UInt8(file)] + Self.three(place) + Self.three(bytes.count)
        _ = try await ask(.write, head, secret: bytes + ChipCipher.sum([Command.write.rawValue] + head + bytes))
    }

    // MARK: Around each message

    /// What's agreed on by signing in. Each message's check goes on from the one before it, so none can be left out, changed or said again.
    struct Chain {
        var key: [UInt8]
        var last = ChipCipher.zeros

        init(key: [UInt8]) { self.key = key }

        /// Goes on with a message that's in plain.
        mutating func follow(_ message: [UInt8]) throws { last = try ChipCipher.check(message, key: key, start: last) }

        /// Encrypts what only the card's to read, filled up with zeros.
        mutating func hide(_ secret: [UInt8]) throws -> [UInt8] {
            let blocks = (secret.count + ChipCipher.blockSize - 1) / ChipCipher.blockSize
            let hidden = try ChipCipher.encrypt(secret + [UInt8](repeating: 0, count: blocks * ChipCipher.blockSize - secret.count), key: key, start: last)
            last = Array(hidden.suffix(ChipCipher.blockSize))
            return hidden
        }

        /// Checks an answer in plain, and has it without its check.
        mutating func verify(_ answer: [UInt8]) throws -> [UInt8] {
            let bytes = Array(answer.dropLast(8))
            try follow(bytes + [0])
            guard answer.count >= 8, answer.suffix(8).elementsEqual(last.prefix(8)) else { throw ChipError.refused(0) }
            return bytes
        }

        /// Decrypts an answer that has this many bytes in it.
        mutating func reveal(_ answer: [UInt8], count: Int) throws -> [UInt8] {
            guard answer.count >= count + 4, answer.count.isMultiple(of: ChipCipher.blockSize) else { throw ChipError.refused(0) }
            let clear = try ChipCipher.decrypt(answer, key: key, start: last), bytes = Array(clear.prefix(count))
            last = Array(answer.suffix(ChipCipher.blockSize))
            guard clear[count..<count + 4].elementsEqual(ChipCipher.sum(bytes + [0])) else { throw ChipError.refused(0) }
            return bytes
        }
    }
}
