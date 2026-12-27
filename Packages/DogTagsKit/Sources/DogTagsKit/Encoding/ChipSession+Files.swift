import Foundation

// MIFARE DESFire cards.

extension ChipSession {
    // MARK: Knowing it

    /// What a card with a program of its own says it is.
    struct ProgramCard: Hashable, Sendable {
        var kind: ChipKind
        /// Whether it's of the generation that takes 28 applications at the most.
        var hasFewApplications = false
        /// The number it says it was made with; nil when it keeps it to itself.
        var number: [UInt8]?

        /// What its answer makes it: its maker, its type, a letter for its kind, two numbers for its generation, and later its own number.
        init(_ answer: [UInt8]) {
            guard answer.count >= 28 else {
                kind = .other(nil)
                return
            }
            let type = answer[1], generation = answer[3], number = Array(answer[14..<21])
            self.number = number.contains { $0 != 0 } ? number : nil
            hasFewApplications = generation == 0x01
            kind = switch (type, generation) {
            case (0x01, 0x00): .other("MIFARE DESFire without AES")
            case (0x08, _), (0x01, 0x30): .other("MIFARE DESFire Light")
            case (0x01, 0xA0): .other("MIFARE DUOX")
            // EV1, EV2 in its three sizes, EV3, and the last two as programs on other chips.
            case (0x01, 0x01), (0x01, 0x12), (0x01, 0x22), (0x01, 0x33), (0x01, 0x42), (0x81, 0x42), (0x81, 0x43): .desfire
            // One that's newer than this, or in a phone.
            case (0x01, _), (0x81, _), (0x83, _), (0x91, _), (0xA1, _): .other("MIFARE DESFire")
            case (0x02, _), (0x82, _): .other("MIFARE Plus")
            case (0x04, _): .other("NTAG")
            default: .other(nil)
            }
        }
    }

    /// Asks the card itself what it is. Cards of other kinds don't know the question, and don't mind it. Going to the card itself first signs
    /// out whoever was talking to it before: its answer comes in parts, and those aren't to be asked for by anybody who's signed in.
    func programCard() async throws -> ProgramCard {
        var card = DESFireCard(self)
        _ = try await ifAnswered { try await card.select(0) }
        return ProgramCard(try await ifAnswered { try await card.ask(.version) } ?? [])
    }

    // MARK: Before writing

    /// An application as it is on the card.
    private enum State {
        case missing
        /// It was made, and nothing more: DogTags was stopped right after it. All its keys are the ones new ones have, and it has nothing in it.
        case new
        /// It has its own key. Which of its keys were never changed, by what they say themselves.
        case there(newKeys: Set<Int>)
    }

    /// A file as it is on the card.
    private struct FoundFile {
        var size: Int
        var writer: Int
        var reader: Int?
        /// How far words from before go; nil when what's in it isn't only words.
        var wordsEnd: Int?
        /// What's in it before the first zero, whatever it is.
        var start: [UInt8] = []
    }

    private struct Found {
        var state: State
        var files: [Int: FoundFile] = [:]

        /// What has to be made for an entry: a file that isn't there, or one that's too short for its words.
        func isToMake(_ entry: ChipFilePlan.Entry) -> Bool { files[entry.file].map { $0.size < entry.bytes.count } ?? true }
    }

    /// The settings an application is made with: only its own key makes or deletes files and changes keys, anybody may ask what's in it, though
    /// not read it, and nothing about it is closed for good.
    private static let applicationSettings: UInt8 = 0x0B
    /// The settings bit that lets anybody make applications on a card, or files in an application.
    private static let isOpenBit: UInt8 = 4
    private static let aes: UInt8 = 0x80
    private static let encrypted: UInt8 = 3
    /// The rights every file is made with besides those to read and to write it: nobody has both in one, and only the application's own key
    /// changes them.
    private static let fileRights: UInt8 = 0xF0
    private static let anybody: UInt8 = 14
    /// The longest file that's looked at.
    private static let longestFile = 16_384

    /// Writes files and reads them back as a door would. All that can be wrong is looked for first, on the whole card.
    ///
    /// A card can be taken away after any command and put back: an application's own key is changed first, then its others, then its files are
    /// made, so what's there always says what's still to be done. Nothing is ever undone, and no key that was refused is tried again.
    func write(_ plans: [ChipFilePlan], to card: ProgramCard, approve: ([UUID: Data]) throws -> Void) async throws {
        var plans = plans
        if plans.contains(where: \.hasOwnKeys) {
            // A door can only work the keys out from the number it's given too.
            guard let number = card.number, let given = try await self.number(), given.elementsEqual(number) else { throw ChipError.needsNumber }
            plans = try plans.map { try $0.forCard(number) }
        }
        var talk = DESFireCard(self), found: [Found] = []
        for plan in plans { found.append(try await look(for: plan, on: &talk)) }
        try await checkRoom(for: zip(plans, found).map { ($0, $1) }, on: card, &talk)
        try Task.checkCancellation()
        try approve(Dictionary(zip(plans, found).flatMap { plan, found in plan.entries.compactMap { entry in found.files[entry.file].map { (entry.id, Data($0.start)) } } }) { first, _ in first })
        for (plan, found) in zip(plans, found) { try await write(plan, over: found, on: &talk) }
    }

    /// Finds out how an application is, and whether the keys open what they have to.
    private func look(for plan: ChipFilePlan, on card: inout DESFireCard) async throws -> Found {
        guard try await card.select(plan.application) else { return Found(state: .missing) }
        let another = ChipError.otherApplication(plan.application)
        // One that doesn't say how it's set up, or has another kind of keys, was made by somebody else.
        func ask(_ command: DESFireCard.Command, _ data: [UInt8] = []) async throws -> [UInt8] {
            do { return try await card.ask(command, data) } catch ChipError.refused { throw another }
        }
        let settings = try await ask(.settings)
        guard settings.count == 2, settings[1] & 0xC0 == Self.aes else { throw another }
        let keyCount = Int(settings[1] & 0x0F), files = Set(try await ask(.files).map(Int.init))
        /// Whether it's set up as DogTags does it. Files can have names of another kind too, which it knows nothing of.
        let isOurs = settings[0] == Self.applicationSettings && settings[1] & 0xF0 == Self.aes
        var newKeys = Set<Int>()
        for number in plan.keys.indices where number < keyCount {
            guard let version = try await ask(.keyVersion, [UInt8(number)]).first else { throw another }
            if version == 0 { newKeys.insert(number) }
        }
        if newKeys.contains(0), files.isEmpty, isOurs {
            guard keyCount >= plan.keys.count else { throw another }
            // It can also say so of a key that was changed. Then it's as any other that's there, and has to have the badge's.
            if try await card.signIn(0, with: ChipFilePlan.factoryKey) { return Found(state: .new) }
        }

        var found = Found(state: .there(newKeys: []))
        for entry in plan.entries where files.contains(entry.file) {
            found.files[entry.file] = try await look(at: entry, of: plan, settings: try await ask(.fileSettings, [UInt8(entry.file)]), keyCount: keyCount, isOurs: isOurs, on: &card)
        }
        let toMake = plan.entries.filter(found.isToMake)
        guard !toMake.isEmpty else { return found }
        // Files are made with the application's own key.
        try await open(plan, 0, on: &card)
        let missing = Set(toMake.filter { found.files[$0.file] == nil }.flatMap { [$0.writer, $0.reader ?? 0] }).subtracting([0])
        guard missing.allSatisfy({ $0 < keyCount }), missing.isDisjoint(with: newKeys) || settings[0] >> 4 == 0 else { throw another }
        for number in missing.subtracting(newKeys).sorted() { try await open(plan, number, on: &card) }
        // One that's set up as DogTags does may have been left before it had all its keys, those of files with nothing in them for this person too.
        found.state = .there(newKeys: (isOurs ? newKeys : newKeys.intersection(missing)).subtracting([0]))
        return found
    }

    /// Finds out how a file is, what's in it, and that its keys read and write it.
    private func look(at entry: ChipFilePlan.Entry, of plan: ChipFilePlan, settings: [UInt8], keyCount: Int, isOurs: Bool, on card: inout DESFireCard) async throws -> FoundFile {
        let another = ChipError.otherFile(application: plan.application, file: entry.file)
        guard settings.count >= 7, settings[0] == 0, settings[1] == Self.encrypted else { throw another }
        let read = settings[3] >> 4, write = settings[3] & 0xF, both = settings[2] >> 4, size = Int(settings[4]) | Int(settings[5]) << 8 | Int(settings[6]) << 16
        guard (1...Self.longestFile).contains(size), write != Self.anybody, both != Self.anybody else { throw another }
        /// The key that has a right, whether alone or with the other right.
        func holder(of right: UInt8) throws -> Int {
            guard let key = [right, both].map(Int.init).first(where: { $0 < keyCount }) else { throw another }
            return key
        }
        guard (entry.reader == nil) == (read == Self.anybody) else { throw another }
        var file = FoundFile(size: size, writer: try holder(of: write), reader: entry.reader == nil ? nil : try holder(of: read))
        if let number = file.reader, let key = entry.reader { try await open(plan, number, with: plan.keys[key], as: .read, on: &card) } else { _ = try await card.select(plan.application) }
        let bytes = try await card.read(0..<size, of: entry.file, isOpen: file.reader == nil)
        (file.wordsEnd, file.start) = (Self.wordsEnd(in: bytes), Array(bytes.prefix { $0 != 0 }))
        // A shorter one is made again, and only when it's just as DogTags makes them: another's would lose the rights it had.
        guard size >= entry.bytes.count || (isOurs && settings[2] == Self.fileRights && file.wordsEnd != nil && file.writer == entry.writer && file.reader == entry.reader) else {
            throw ChipError.fileTooLong(file: entry.file, count: entry.bytes.count, most: size)
        }
        try await open(plan, file.writer, with: plan.keys[entry.writer], as: .write, on: &card)
        return file
    }

    /// Where words end that go on from the start of some bytes, with nothing but zeros after them; nil when it's anything else.
    static func wordsEnd(in bytes: [UInt8]) -> Int? {
        let words = bytes.prefix { $0 != 0 }
        return bytes.dropFirst(words.count).allSatisfy { $0 == 0 } && areWords(words) ? words.count : nil
    }

    /// Whether bytes are text. The last letter may be cut short: a card can be taken away while the rest is being cleared.
    static func areWords(_ bytes: ArraySlice<UInt8>) -> Bool {
        (0...min(3, bytes.count)).contains { String(bytes: bytes.dropLast($0), encoding: .utf8) != nil }
    }

    /// Signs in with a key, once.
    private func open(_ plan: ChipFilePlan, _ number: Int, with key: [UInt8]? = nil, as use: ChipFile.Use? = nil, on card: inout DESFireCard) async throws {
        let key = key ?? plan.keys[number]
        guard try await card.signIn(number, with: key) else {
            throw ChipError.wrongFileKey(application: plan.application, use ?? (number == 0 ? .master : plan.entries.contains { $0.writer == number } ? .write : .read))
        }
    }

    /// Whether what has to be made can be, by what the card says of itself. It has to say it's open to new applications.
    private func checkRoom(for work: [(plan: ChipFilePlan, found: Found)], on card: ProgramCard, _ talk: inout DESFireCard) async throws {
        let toMake = work.flatMap { plan, found in plan.entries.filter(found.isToMake).map { (entry: $0, old: found.files[$0.file]) } }
        // What a file takes besides its bytes isn't known. One that's taken away first would be lost for want of it, so there has to be a little more.
        let needed = toMake.map { ChipFile.size(for: $0.entry.bytes.count) + ($0.old == nil ? 0 : ChipFile.step) }.reduce(0, +)
        guard needed > 0 else { return }
        _ = try await talk.select(0)
        let newCount = work.filter { if case .missing = $0.found.state { true } else { false } }.count
        if newCount > 0 {
            guard let settings = try await ifAnswered({ try await talk.ask(.settings) })?.first, settings & Self.isOpenBit != 0 else { throw ChipError.isClosed }
            if card.hasFewApplications, let count = try await ifAnswered({ try await talk.ask(.applications).count / 3 }), count + newCount > 28 { throw ChipError.isFull }
        }
        guard let room = try await ifAnswered({ try await talk.ask(.room) }), room.count == 3 else {
            if let (entry, old) = toMake.first(where: { $0.old != nil }), let old { throw ChipError.fileTooLong(file: entry.file, count: entry.bytes.count, most: old.size) }
            return
        }
        let left = Int(room[0]) | Int(room[1]) << 8 | Int(room[2]) << 16
        guard left >= needed else { throw ChipError.noRoom(needed: needed, left: left) }
    }

    // MARK: Writing

    private func write(_ plan: ChipFilePlan, over found: Found, on card: inout DESFireCard) async throws {
        var newKeys = Set(plan.keys.indices.dropFirst())
        switch found.state {
        case .missing:
            _ = try await card.select(0)
            try await make { try await card.ask(.makeApplication, DESFireCard.three(plan.application) + [Self.applicationSettings, Self.aes | UInt8(plan.keys.count)]) }
        case .new: break
        case let .there(left): newKeys = left
        }
        guard try await card.select(plan.application) else { throw ChipError.otherApplication(plan.application) }
        let toMake = plan.entries.filter(found.isToMake)
        if !toMake.isEmpty {
            // Its own key first, so that from then on it's the organization's whatever happens.
            if case .there = found.state {} else {
                try await open(plan, 0, with: ChipFilePlan.factoryKey, on: &card)
                try await card.changeKey(0, from: ChipFilePlan.factoryKey, to: plan.keys[0], isSignedIn: true)
            }
            try await open(plan, 0, on: &card)
            for number in newKeys.sorted() { try await put(number, of: plan, on: &card) }
            for entry in toMake { try await make(entry, isAgain: found.files[entry.file] != nil, on: &card) }
        }
        for entry in plan.entries { try await write(entry, of: plan, over: found.isToMake(entry) ? nil : found.files[entry.file], on: &card) }
    }

    /// Puts a key in a place that says it still has the one it was made with. When it hasn't, the card says so and nothing changes: then it
    /// has to be this one already.
    private func put(_ number: Int, of plan: ChipFilePlan, on card: inout DESFireCard) async throws {
        do {
            try await card.changeKey(number, from: ChipFilePlan.factoryKey, to: plan.keys[number], isSignedIn: false)
        } catch ChipError.refused(DESFireCard.Refusal.badCheck) {
            try await open(plan, number, on: &card)
            try await open(plan, 0, on: &card)
        }
    }

    /// Makes a file, after taking away the one that's too short.
    private func make(_ entry: ChipFilePlan.Entry, isAgain: Bool, on card: inout DESFireCard) async throws {
        if isAgain { _ = try await card.ask(.deleteFile, [UInt8(entry.file)]) }
        let reader = entry.reader.map(UInt8.init) ?? Self.anybody
        let settings = [UInt8(entry.file), Self.encrypted, Self.fileRights, reader << 4 | UInt8(entry.writer)] + DESFireCard.three(ChipFile.size(for: entry.bytes.count))
        try await make { try await card.ask(.makeFile, settings) }
    }

    /// Says what it means when a card won't make something.
    private func make(_ work: () async throws -> [UInt8]) async throws {
        do {
            _ = try await work()
        } catch ChipError.refused(DESFireCard.Refusal.noMemory), ChipError.refused(DESFireCard.Refusal.noMoreApplications) {
            throw ChipError.isFull
        } catch ChipError.refused(DESFireCard.Refusal.notAllowed), ChipError.refused(DESFireCard.Refusal.notSignedIn) {
            throw ChipError.isClosed
        }
    }

    /// Writes an entry's words, and zeros over what's left of longer ones from before, which may be about somebody else whose card this was.
    /// What isn't words stays: it's another's.
    private func write(_ entry: ChipFilePlan.Entry, of plan: ChipFilePlan, over old: FoundFile?, on card: inout DESFireCard) async throws {
        let size = old?.size ?? ChipFile.size(for: entry.bytes.count), step = DESFireCard.mostWritten, block = ChipCipher.blockSize
        let words = entry.bytes + [UInt8](repeating: 0, count: min((entry.bytes.count + block - 1) / block * block, size) - entry.bytes.count)
        let end = max(words.count, old?.wordsEnd ?? 0)
        try await open(plan, old?.writer ?? entry.writer, with: plan.keys[entry.writer], as: .write, on: &card)
        // From the end, so that what's still there if the card's taken away is always found next to the words before it.
        for place in stride(from: words.count, to: end, by: step).reversed() {
            try await card.write([UInt8](repeating: 0, count: min(step, end - place)), to: entry.file, at: place)
        }
        for place in stride(from: 0, to: words.count, by: step) {
            try await card.write(Array(words[place..<min(place + step, words.count)]), to: entry.file, at: place)
        }
        if let reader = entry.reader { try await open(plan, old?.reader ?? reader, with: plan.keys[reader], as: .read, on: &card) } else { _ = try await card.select(plan.application) }
        guard try await card.read(0..<end, of: entry.file, isOpen: entry.reader == nil) == words + [UInt8](repeating: 0, count: end - words.count) else { throw ChipError.notKept }
    }
}
