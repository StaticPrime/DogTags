import Foundation

// Ultralight and NTAG cards.

extension ChipSession {
    /// A card with a paged chip, as it was found.
    struct PagedCard {
        /// Nil for one that isn't laid out in a way that's known here.
        var chip: PagedChip?
        var kind: ChipKind
        /// Whether it was never set up for messages, so what says it has room for them has to be written.
        var isNew = false
        /// Where messages start, and how many bytes there are for them, both counted from page 4.
        var start = 0
        var bytes = 0
        /// The pages that can be written, of 0 to the last with messages.
        var openPages = Set<Int>()

        /// The bytes from where messages start to the first page that can't be written.
        var openBytes: Int {
            guard !isNew || openPages.contains(PagedCard.settingsPage) else { return 0 }
            let first = PagedCard.firstPage + start / 4, last = PagedCard.firstPage + bytes / 4
            let end = (first..<max(first, last)).first { !openPages.contains($0) } ?? last
            return max((end - PagedCard.firstPage) * 4 - start, 0)
        }

        /// How many bytes of messages it takes.
        var room: Int { ChipMessageArea.room(in: openBytes) }

        static let settingsPage = 3
        static let firstPage = 4
    }

    // MARK: Knowing it

    /// Finds out which chip it is and what of it can be written. What it says of its room settles which it is for all that are sold set up
    /// for messages, so the chip itself is only asked when that leaves a doubt: older ones stop listening when they're asked.
    func pagedCard(_ named: PagedChip?) async throws -> PagedCard {
        let head = try await pages(0, count: 4), settings = Array(head[12..<16])
        let isNew = settings == [0, 0, 0, 0], claimed = Int(settings[2]) * 8
        // Something else is written where a card's room goes, and it can't be changed. It has no room, then.
        guard isNew || (settings[0] == 0xE1 && settings[1] >> 4 == 1) else { return PagedCard(chip: named ?? .ultralight, kind: .ultralight) }

        var tail: [UInt8] = []
        func readTail(of chip: PagedChip) async throws {
            guard let page = chip.lockPage else { return }
            tail = try await ifAnswered { try await pages(page, count: 4) } ?? []
            // Settings that a password keeps from being read come back as the chip's first pages. What takes a password starts at them, then.
            if chip.locks != .ultralightC, tail.count >= 16, tail[4..<8] == head[0..<4] { tail.replaceSubrange(4..<16, with: [0, 0, 0, UInt8(page + 1)] + [UInt8](repeating: 0, count: 8)) }
        }
        /// The chip its name says it is, or else it says itself, or else it must be.
        func ask(orElse usual: PagedChip) async throws -> PagedChip.Version {
            if let named { return .known(named) }
            return try await askVersion() ?? .known(usual)
        }
        var version: PagedChip.Version?
        switch claimed {
        case _ where isNew: version = try await newChip(named, startingWith: Array(head[0..<4]))
        case PagedChip.ntag216.messageBytes: version = .known(.ntag216)
        case PagedChip.ntag215.messageBytes: version = .known(.ntag215)
        case PagedChip.ntag213.messageBytes:
            // An Ultralight C has as much room. It has a zero where an NTAG 213 has the first page that takes a password, which is a page
            // past its last as a rule.
            try await readTail(of: .ntag213)
            if tail.count >= 16, tail[7] != 0 { version = .known(.ntag213) } else { version = try await ask(orElse: .ultralightC) }
        case PagedChip.ultralightLarge.messageBytes: version = .known(.ultralightLarge)
        case ...PagedChip.ultralight.messageBytes: version = .known(.ultralight)
        default: version = try await askVersion()
        }
        guard case let .known(chip) = version else {
            guard case let .other(name) = version else { return PagedCard(chip: nil, kind: .other(nil)) }
            return PagedCard(chip: nil, kind: .other(name))
        }

        var card = PagedCard(chip: chip, kind: chip.kind, isNew: isNew)
        // The last byte of its settings says whether anyone may read it, and write it.
        guard settings[3] == 0 else { return card }
        if tail.isEmpty { try await readTail(of: chip) }
        card.bytes = isNew ? chip.messageBytes : min(claimed, chip.messageBytes)
        guard let area = try await ifAnswered({ try await pages(PagedCard.firstPage, count: 4) }) else { return card }
        card.start = isNew ? 0 : ChipMessageArea.start(in: area)
        card.openPages = Set((PagedCard.settingsPage..<PagedCard.firstPage + card.bytes / 4).filter { !chip.isClosed($0, head: head, tail: tail) })
        return card
    }

    /// Which chip one is that was never set up for messages. How much room it has is written on it once, for good, so that's never guessed:
    /// one that can't be told isn't written to.
    ///
    /// Reading goes on from a chip's first page after its last, which shows where it ends. That asks nothing an old chip doesn't know, and for
    /// no page that isn't there.
    private func newChip(_ named: PagedChip?, startingWith first: [UInt8]) async throws -> PagedChip.Version {
        for chip in PagedChip.all where first.contains(where: { $0 != 0 }) {
            guard let end = try await ifAnswered({ try await exchange(ReaderCommand.read(chip.readableCount - 3, count: 16)) }) else { break }
            if end.isDone, end.data.count >= 16 {
                if end.data[12..<16].elementsEqual(first) { return .known(chip) }
                continue
            }
            // A reader that gives a page at a time doesn't show it. Only the smallest has no page after its sixteenth.
            if end.isDone || end.status == 0x6700, try await ifAnswered({ try await pages(15, count: 1) }) != nil, try await ifAnswered({ try await pages(16, count: 1) }) == nil {
                return .known(.ultralight)
            }
            break
        }
        if let named { return .known(named) }
        return try await askVersion() ?? .other(nil)
    }

    /// Asks the chip what it is, through a reader that hands questions on; nil when it or the reader can't say.
    private func askVersion() async throws -> PagedChip.Version? {
        let question: [UInt8] = [0x60]
        if let answer = try await ifAnswered({ try await exchange(ReaderCommand.handOnDirectly(question)) }), answer.isDone, answer.data.starts(with: [0xD5, 0x43]) {
            if answer.data.count > 3, answer.data[2] == 0 { return PagedChip.Version(Array(answer.data[3...])) }
            _ = try await ifAnswered { try await exchange(ReaderCommand.findAgain) }
            return nil
        }
        guard try await ifAnswered({ try await exchange(ReaderCommand.startHandingOn) })?.isDone == true else { return nil }
        let answer = try await ifAnswered { try await exchange(ReaderCommand.handOn(question)) }
        // The reader does nothing else until it's told that this is over.
        _ = try await ifAnswered { try await exchange(ReaderCommand.endHandingOn) }
        guard let answer, answer.isDone else { return nil }
        return Self.handedBack(answer.data).flatMap(PagedChip.Version.init)
    }

    /// What the card said, out of a reader's pieces: each with what it is in a byte or two, and its length.
    static func handedBack(_ pieces: [UInt8]) -> [UInt8]? {
        var rest = pieces[...]
        while let kind = rest.popFirst() {
            if kind & 0x1F == 0x1F { _ = rest.popFirst() }
            guard let count = rest.popFirst(), count < 0x80, count <= rest.count else { return nil }
            if kind == 0x97 { return Array(rest.prefix(Int(count))) }
            rest = rest.dropFirst(Int(count))
        }
        return nil
    }

    // MARK: Writing it

    /// Writes messages and reads them back. How long they are goes on last, so a card that's taken away before that has none, and
    /// never part of them.
    func write(_ message: [UInt8], to card: PagedCard) async throws {
        guard !card.openPages.isEmpty else { throw ChipError.isLocked }
        // One that's too long for all of the chip is too long. One that isn't needs a part that's locked.
        let most = ChipMessageArea.room(in: card.bytes - card.start)
        guard message.count <= most else { throw ChipError.tooLong(count: message.count, most: most) }
        guard message.count <= card.room else { throw ChipError.isLocked }

        // The pages as they'll be. What was before the message on its first page stays.
        let area = try await pages(PagedCard.firstPage, count: 4)
        var image = Array(area.prefix(card.start)) + ChipMessageArea.wrapped(message, room: card.openBytes)
        image += [UInt8](repeating: 0, count: (4 - image.count % 4) % 4)
        let firstPage = card.start / 4, lengthPage = (card.start + 1) / 4, last = image.count / 4
        func page(_ index: Int, of image: [UInt8]) -> [UInt8] { Array(image[index * 4..<index * 4 + 4]) }
        // With no length, there's no message.
        var unsaid = image
        unsaid[card.start + 1] = 0
        try Task.checkCancellation()

        try await write(page(lengthPage, of: unsaid), toPage: PagedCard.firstPage + lengthPage)
        if card.isNew { try await setUp(card) }
        // From its end, so that what's still there if the card's taken away is always found next to the message after it.
        let end = try await endOfWhatsLeft(after: last, on: card)
        for index in (last..<end).reversed() { try await write([0, 0, 0, 0], toPage: PagedCard.firstPage + index) }
        for index in firstPage..<last where index != lengthPage { try await write(page(index, of: unsaid), toPage: PagedCard.firstPage + index) }
        guard try await pages(PagedCard.firstPage, count: end) == unsaid + [UInt8](repeating: 0, count: (end - last) * 4) else { throw ChipError.notKept }
        try await write(page(lengthPage, of: image), toPage: PagedCard.firstPage + lengthPage)
        guard try await pages(PagedCard.firstPage, count: last) == image else { throw ChipError.notKept }
    }

    /// Where the rest of a longer message ends that was there before, counting pages from the first with messages: `last` when there's none.
    /// It may be about somebody else, whose card this was, and there are ways to read it without a message's length.
    private func endOfWhatsLeft(after last: Int, on card: PagedCard) async throws -> Int {
        let most = (card.start + card.openBytes) / 4
        var place = last, end = last
        while place < most {
            let count = min(most - place, 4)
            guard let used = try await pages(PagedCard.firstPage + place, count: count).lastIndex(where: { $0 != 0 }) else { break }
            end = place + used / 4 + 1
            place += count
        }
        return end
    }

    /// Says on a new card that it has messages, and how much room for them: once written, that stays. Everybody may read and write them.
    private func setUp(_ card: PagedCard) async throws {
        let settings: [UInt8] = [0xE1, 0x10, UInt8(card.bytes / 8), 0]
        try await write(settings, toPage: PagedCard.settingsPage)
        guard try await pages(PagedCard.settingsPage, count: 1) == settings else { throw ChipError.notKept }
    }

    private func write(_ bytes: [UInt8], toPage page: Int) async throws {
        let command = ReaderCommand.write(bytes, at: page), answer = try await exchange(command)
        guard answer.status != 0x9000 else { return }
        // It may be how the card lies. When it can be read, and won't be written a second time either, it's the card.
        guard !answer.isUnknownCommand, let now = try await ifAnswered({ try await pages(page, count: 1) }) else { throw answer.refusal }
        if now == bytes { return }
        guard try await exchange(command).status == 0x9000 else { throw ChipError.isLocked }
    }

    // MARK: Reading pages

    /// The bytes of some pages. They come four pages at a time, or one from readers that give no more.
    func pages(_ first: Int, count: Int) async throws -> [UInt8] {
        var bytes: [UInt8] = [], asked = 16
        while bytes.count < count * 4 {
            let answer = try await exchange(ReaderCommand.read(first + bytes.count / 4, count: asked))
            if answer.status == 0x6700, asked > 4 {
                asked = 4
                continue
            }
            guard answer.isDone, answer.data.count >= 4 else { throw answer.refusal }
            asked = min(answer.data.count / 4 * 4, asked)
            bytes += answer.data.prefix(asked)
        }
        return Array(bytes.prefix(count * 4))
    }
}
