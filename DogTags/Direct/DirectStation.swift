import DogTagsKit
import Foundation

/// Writes each card's chip in a printer with a card reader inside, just before the card prints. There's one for a whole print, its backs too.
///
/// A reader in a printer is like any other to macOS, so nothing tells that a card on it is the printer's. A card is only written when the
/// reader was empty, the printer was told to bring one, and one came. From the moment it's told, that card is one that may be left inside
/// (`DirectReach.noteCard`), until its own print has gone to the printer or it's been put out.
final class DirectStation {
    /// How long things have, before it's taken that they won't happen.
    struct Pace {
        /// For a card to come to the reader, while the printer has nothing to say; and at the most, however busy it says it is.
        var coming = Duration.seconds(45), longest = Duration.seconds(240)
        /// For a card that has printed to leave the reader, and for one that's put out.
        var leaving = Duration.seconds(60), puttingOut = Duration.seconds(20)
        /// How long the reader stays as it is before that's believed: a card in it can come and go for a moment.
        var settling = Duration.milliseconds(500)
        /// For a card that's there to be made out, or to be back when it was lost.
        var reading = Duration.seconds(3)
        /// How long it looks at the reader before it asks the printer again.
        var asking = Duration.seconds(2)
    }

    static var pace = Pace()

    /// Cards in a row that couldn't be written before it stops, whatever was chosen: the next won't be better.
    static let mostInARow = 3

    enum Turn {
        /// The card's at the reader, written, and waits for its print.
        case written
        /// It isn't to be printed on. The print goes on with the next person, or stops.
        case refused(why: String, goesOn: Bool)
        case canceled
    }

    /// The reader in the printer, by name.
    let readerName: String
    /// The people of the print, by their places. The ones whose cards are done have their chips' numbers.
    private(set) var records: [BadgeRecord]
    /// Whether the chip's number is on the card or its stripe, so a card can't be made before it's been read.
    let printsNumber: Bool
    /// Whether chips are written, and not only read for their numbers.
    var writes: Bool { encoding.people.recipe.writes }
    /// Why people's cards couldn't be written, by their places.
    private(set) var problems: [Int: StationProblem] = [:]
    /// The cards that were written and then not printed.
    private(set) var unprinted: Set<Int> = []
    /// How many cards couldn't be written, copies too.
    private(set) var refusedCount = 0
    /// How many cards of each person were sent to be printed, by their places.
    private(set) var printed: [Int: Int] = [:]
    /// The card that was still on the reader after it was printed, by its place.
    private(set) var stayed: Int?
    /// Whether a card was still inside at the end, as far as anybody knows.
    private(set) var isCardInside = false

    private let encoding: ChipEncoding
    private let readers: ChipReaders
    private let maker: DirectCardMaker
    private let names: [String]
    private let stopsAtFirst: Bool
    /// Puts a number in somebody's record in the badge; false when they aren't in it any more.
    private let keep: (String, FieldID, RecordID) -> Bool
    /// The chips written in this print, by the numbers they're made with. Kept only as long as this is.
    private var done: Set<Data> = []
    /// Whose record has each number, as the badge writes them.
    private var owners: [String: RecordID] = [:]
    /// What a card that hasn't been printed yet replaced, to put back if it never is.
    private var replaced: (place: Int, record: BadgeRecord, owners: [String: RecordID])?
    /// Whether a card may have been at the reader, and may be on its way out.
    private var isUsed: Bool
    private var last: Int?
    /// Whether anything may have been written to the card that's at the reader.
    private var hasBegun = false
    /// The card that waits for its print: its chip's number, when it has one, how many the reader had had when it came, and how many each reader
    /// had had before that.
    private var waiting: (chip: Data?, arrival: Int?, before: [String: Int])?
    private var failuresInARow = 0
    private var isWatching = false

    /// - Parameters:
    ///   - records: Whose cards print, in their order; nobody for a card that's the same for everybody.
    ///   - mayHoldCard: Whether a card was left in the printer before, which is put out first.
    init(_ encoding: ChipEncoding, on readerName: String, maker: DirectCardMaker, records: [BadgeRecord], names: [String], stopsAtFirst: Bool, mayHoldCard: Bool,
         readers: ChipReaders = .shared, keep: @escaping (String, FieldID, RecordID) -> Bool) {
        self.encoding = encoding
        self.readerName = readerName
        self.maker = maker
        self.records = records
        self.names = names
        self.stopsAtFirst = stopsAtFirst
        self.readers = readers
        self.keep = keep
        isUsed = mayHoldCard
        printsNumber = maker.run.design.printsChipNumber
        if let field = encoding.people.numberField {
            owners = Dictionary(maker.run.design.data.records.filter { !$0[field.id].isBlank }.map { ($0[field.id].uppercased(), $0.id) }) { first, _ in first }
        }
        isWatching = true
        // For as long as the print goes on, so no card comes or goes unseen.
        readers.watch()
    }

    /// Lets go of the readers.
    func end() {
        guard isWatching else { return }
        isWatching = false
        readers.stop()
        (done, owners) = ([], [:])
    }

    // MARK: Somebody's card

    /// Has the printer bring a card, and writes somebody's chip on it. Whatever isn't `written` may still be in the printer.
    func write(_ place: Int, for printing: DirectPrinting) async -> Turn {
        (hasBegun, waiting) = (false, nil)
        do {
            let before = try await bringCard(for: printing)
            try await encode(place, after: before, for: printing)
            failuresInARow = 0
            return .written
        } catch let problem as StationProblem {
            // Stopped as it was being written, which went wrong too: it comes out all the same.
            if printing.progress.isStopping, hasBegun { unprinted.insert(place) }
            guard !printing.progress.isStopping else { return .canceled }
            problems[place] = problem
            refusedCount += 1
            failuresInARow += 1
            return .refused(why: problem.words, goesOn: !problem.stopsEverybody && !stopsAtFirst && failuresInARow < Self.mostInARow)
        } catch {
            // Between two tries, say.
            if hasBegun { unprinted.insert(place) }
            return .canceled
        }
    }

    /// Why the card that was written can't have its print any more; nil when it's still at the reader. The printer would take a new one for it.
    func whyNotPrinted() async -> StationProblem? {
        let isThere = try? await Watching.until(within: Self.pace.reading) { self.reader?.hasCard == true || self.reader == nil }
        guard isThere == true, let reader, let waiting else { return .cardLeft }
        // The one the printer brought can come to its own reader only now.
        if let other = otherReader(since: waiting.before) { return .otherReader(other, not: shownName) }
        if readers.arrivals[readerName] == waiting.arrival { return nil }
        // The reader can lose a card for a moment, and it's the same one that's back.
        guard let chip = waiting.chip, let there = try? await encoding.identify(on: reader), there.number == chip else { return .cardLeft }
        return nil
    }

    /// Somebody's print has all gone to the printer, with the card.
    func sent(_ place: Int) {
        replaced = nil
        printed[place, default: 0] += 1
        last = place
    }

    /// Part of somebody's print has gone, so their card can still come out as it should.
    func cutOff(_ place: Int) { (replaced, last) = (nil, nil) }

    /// Nothing of somebody's print has gone. Their card comes out with nothing on it, and isn't theirs: its number isn't kept.
    func notPrinted(_ place: Int) {
        unprinted.insert(place)
        guard let replaced, replaced.place == place else { return }
        self.replaced = nil
        owners = replaced.owners
        if let field = encoding.people.numberField { _ = keep(replaced.record[field.id], field.id, replaced.record.id) }
        records[place] = replaced.record
    }

    // MARK: Bringing it

    private var reader: ChipReaders.Reader? { readers.reader(named: readerName) }
    private static func isTaken(_ reader: ChipReaders.Reader?) -> Bool { reader.map { $0.hasCard || $0.isUnreadable } ?? false }

    /// Tells the printer to bring a card, and waits until it's at the reader. Gives back how many cards each reader had had before.
    private func bringCard(for printing: DirectPrinting) async throws -> [String: Int] {
        // One that doesn't say when it's done with a card could still have the last one.
        guard await printing.isHeard() else { throw printing.progress.isStopping ? CancellationError() : printing.isLost ? StationProblem.unreached : .silent }
        guard let taking = maker.driver.takingCard(to: .contactless) else { throw StationProblem.noStation }
        guard reader != nil else { throw StationProblem.noReader(shownName) }
        guard try await isEmptied(within: isUsed ? Self.pace.leaving : .zero, for: printing) else {
            guard reader != nil else { throw StationProblem.noReader(shownName) }
            if let last { stayed = last }
            throw StationProblem.alreadyThere(shownName, after: last.map(name))
        }
        let before = readers.arrivals
        isUsed = true
        printing.takesCard()
        guard await printing.tell(taking) else { throw printing.progress.isStopping ? CancellationError() : StationProblem.unreached }
        try await waitForCard(after: before, telling: taking, for: printing)
        return before
    }

    /// Whether there's no card on the reader, nor was a moment ago.
    private func isEmptied(within patience: Duration, for printing: DirectPrinting) async throws -> Bool {
        let end = ContinuousClock.now + patience
        while true {
            // It's looked at once more even when there's no time left.
            _ = try await Watching.until(within: max(end - .now, .zero)) { !Self.isTaken(self.reader) || self.reader == nil || printing.progress.isStopping }
            try stopIfAsked(printing)
            guard reader != nil, !Self.isTaken(reader) else { return false }
            let count = readers.arrivals[readerName]
            let isChanged = try await Watching.until(within: Self.pace.settling) { Self.isTaken(self.reader) || self.reader == nil || self.readers.arrivals[self.readerName] != count || printing.progress.isStopping }
            try stopIfAsked(printing)
            if !isChanged { return true }
            guard reader != nil, end > .now else { return false }
        }
    }

    private func waitForCard(after before: [String: Int], telling taking: Data, for printing: DirectPrinting) async throws {
        let clock = ContinuousClock(), longest = clock.now + Self.pace.longest
        var end = clock.now + Self.pace.coming, hadStopped = false, isReached = true, isThere = false
        while true {
            _ = try await Watching.until(within: Self.pace.asking) {
                Self.isTaken(self.reader) || self.reader == nil || self.otherReader(since: before) != nil || printing.progress.isStopping || printing.progress.goesOn
            }
            try stopIfAsked(printing)
            guard reader != nil else { throw StationProblem.noReader(shownName) }
            if let other = otherReader(since: before) { throw StationProblem.otherReader(other, not: shownName) }
            // One that comes before the printer says it's done bringing one can be anybody's, on a reader that isn't the printer's.
            let wasThere = isThere
            isThere = Self.isTaken(reader)
            if isThere, !wasThere { end = min(clock.now + Self.pace.coming, longest) }
            // It's told again once what stopped it is put right: how it is can be all it says of the time before. There's only ever one card inside.
            if printing.takesGoingOn() {
                guard await printing.tell(taking) else { throw StationProblem.unreached }
                (end, hadStopped) = (clock.now + Self.pace.coming, false)
                continue
            }
            let status = await printing.look()
            isReached = status != nil
            switch status?.state {
            case let .stopped(problems):
                hadStopped = true
                printing.showStopped(by: problems)
                end = clock.now + Self.pace.coming
                if isThere { await printing.rest(DirectPrinting.pace.stopped) }
                continue
            case .busy:
                printing.show(.takingCard)
                end = min(clock.now + Self.pace.coming, longest)
            case .ready where hadStopped:
                printing.show(.takingCard)
                hadStopped = false
                guard await printing.tell(taking) else { throw StationProblem.unreached }
                end = clock.now + Self.pace.coming
                // What it says to that counts.
                continue
            case .ready, .unknown: printing.show(.takingCard)
            // It's being reached again, and that's said.
            case nil: break
            }
            try stopIfAsked(printing)
            if isThere, status?.state == .ready { break }
            guard clock.now < end || !isThere && Self.isTaken(reader) else { throw !isReached ? StationProblem.unreached : isThere ? .silent : .noCard(shownName) }
            if isThere { await printing.rest(DirectPrinting.pace.busy) }
        }
        printing.show(.takingCard)
        // It comes to rest, and shows whether it's the only one that came.
        _ = try await Watching.until(within: Self.pace.settling) { self.otherReader(since: before) != nil || printing.progress.isStopping }
        try stopIfAsked(printing)
        if let other = otherReader(since: before) { throw StationProblem.otherReader(other, not: shownName) }
        guard try await Watching.until(within: Self.pace.reading, { self.reader?.hasCard == true || self.reader == nil || printing.progress.isStopping }) else { throw StationProblem.unreadable }
        try stopIfAsked(printing)
        guard reader != nil else { throw StationProblem.noReader(shownName) }
    }

    /// Another reader that somebody put a card on, or the printer did.
    private func otherReader(since before: [String: Int]) -> String? {
        readers.readers.first { $0.name != readerName && $0.hasCard && readers.arrivals[$0.name] ?? 0 > before[$0.name] ?? 0 }.map { ChipWords.name(ofReader: $0.name) }
    }

    private func stopIfAsked(_ printing: DirectPrinting) throws { if printing.progress.isStopping { throw CancellationError() } }

    // MARK: Writing it

    private func encode(_ place: Int, after before: [String: Int], for printing: DirectPrinting) async throws {
        guard let reader else { throw StationProblem.noReader(shownName) }
        let record = records.indices.contains(place) ? records[place] : nil
        printing.show(writes ? .writingChip : .readingChip)
        /// The card's own number, once it's been read: nothing's written to any other. The inner one is nil for a card that has none.
        var number: Data??
        for attempt in 1... {
            let arrival = readers.arrivals[readerName]
            do {
                let card = try await encoding.encode(record, on: reader, within: Self.pace.reading) { reading, written in
                    try stopIfAsked(printing)
                    if let other = otherReader(since: before) { throw StationProblem.otherReader(other, not: shownName) }
                    if let number, number == nil || number != reading.number { throw StationProblem.anotherCard }
                    number = .some(reading.number)
                    try refuse(reading, written, for: record)
                    // From here on it's finished, and printed.
                    hasBegun = true
                    printing.beginsCard()
                }
                waiting = (card.reading.number, arrival, before)
                return try finish(card, at: place)
            } catch let error as ChipError where attempt < 3 && Self.isWorthTrying(error) && number != .some(nil) && !printing.progress.isStopping {
                // The reader can lose a card for a moment while it's still there.
                await printing.rest(Self.pace.settling)
            } catch let error as ChipError {
                throw self.reader == nil ? StationProblem.noReader(shownName) : StationProblem.chip(error)
            } catch let error as ChipReaderError {
                throw error == .noReader ? StationProblem.noReader(shownName) : .inUse
            } catch let error as ChipEncodingError {
                switch error {
                case .noNumber: throw StationProblem.noNumber
                case let .words(trouble), let .mayHaveRefused(trouble): throw StationProblem.chip(trouble)
                case .holdsAnothers: throw StationProblem.writtenBefore
                }
            }
        }
    }

    /// Whether the same card can do better the next time. One that refused a key to its files would only count it again.
    private static func isWorthTrying(_ error: ChipError) -> Bool {
        switch error {
        case .cardGone, .notKept, .refused: true
        default: false
        }
    }

    /// Stops a card that isn't this person's to have from being written, before anything is.
    private func refuse(_ reading: ChipReading, _ number: String?, for record: BadgeRecord?) throws {
        if let chip = reading.number, done.contains(chip) { throw StationProblem.sameCard }
        guard let number, let record, let field = encoding.people.numberField else { return }
        if let owner = owners[number.uppercased()], owner != record.id {
            let run = maker.run
            throw StationProblem.somebodyElses(run.design.data.record(id: owner).map { CodeAnswer.shown(run.design.data.title(of: $0, context: run.context)) } ?? "")
        }
        guard let tracks = maker.sharedTracks else { return }
        var filled = record
        filled[field.id] = number
        guard maker.stripe(of: maker.run.withOnlyItsStripe.badge(for: filled))?.tracks ?? [] == tracks else { throw StationProblem.stripe }
    }

    /// The card's written. Its number goes in the badge before the card prints, so a card never has one that nobody's record has.
    private func finish(_ card: ChipEncoding.Card, at place: Int) throws {
        if let chip = card.reading.number { done.insert(chip) }
        guard let record = card.record, records.indices.contains(place) else { return }
        if let number = card.number, let field = encoding.people.numberField {
            guard keep(number, field.id, record.id) else { throw StationProblem.notInBadge }
            replaced = (place, records[place], owners)
            // The card they had before can be anybody's now.
            owners = owners.filter { $0.value != record.id }
            owners[number.uppercased()] = record.id
        }
        records[place] = record
    }

    // MARK: The end

    /// Puts out a card that's still at the reader, or sees that the last one has gone from it.
    func finish(for printing: DirectPrinting) async {
        if printing.holdsCardAtReader {
            printing.show(.puttingOut)
            if await isPutOut(by: printing) { printing.cardIsOut() } else { isCardInside = true }
        } else if let last, stayed == nil, !printing.progress.isStopping, Self.isTaken(reader) {
            // Its print can't be on it, unless it goes yet.
            let hasGone = try? await Watching.until(within: Self.pace.leaving) { !Self.isTaken(self.reader) || printing.progress.isStopping }
            if hasGone == false { stayed = last }
        }
    }

    /// Has the card put out. It's out when the printer says that went well, and it isn't on the reader any more.
    private func isPutOut(by printing: DirectPrinting) async -> Bool {
        guard let ejecting = maker.driver.ejecting, await printing.tell(ejecting) else { return false }
        let end = ContinuousClock.now + Self.pace.puttingOut
        while ContinuousClock.now < end {
            switch await printing.look()?.state {
            case .ready, .stopped([.noCards]):
                return (try? await Watching.until(within: Self.pace.puttingOut) { !Self.isTaken(self.reader) }) == true
            // It can have nothing to say until it's done.
            case .busy, .unknown, nil: try? await Task.sleep(for: DirectPrinting.pace.busy)
            case .stopped: return false
            }
        }
        return false
    }

    // MARK: Names

    private var shownName: String { ChipWords.name(ofReader: readerName) }
    private func name(_ place: Int) -> String { names.indices.contains(place) ? names[place] : "" }
}

extension BadgeDesign {
    /// Whether the number of each card's chip is printed on it or written on its stripe, through computed fields and rules too.
    nonisolated var printsChipNumber: Bool {
        guard let field = chipNumberField else { return false }
        var design = self
        // What's on the chip itself is written while the card's at the reader, and a Wallet pass is no part of the card.
        design.chip = nil
        design.pass = nil
        return design.usedFields.contains { $0.id == field.id }
    }
}

extension DesignController {
    /// Puts the number of somebody's chip in their record as a print goes on. All the numbers of a print are one undo step: it was one command,
    /// and nobody wants to take 200 cards back one by one. False when the record, or the field, isn't there any more.
    func keepPrintedChipNumber(_ number: String, in field: FieldID, of record: RecordID, print: UUID) -> Bool {
        guard document != nil, let name = data.field(id: field)?.name, let index = data.index(ofRecord: record) else { return false }
        editInOneStep("Read \(name)", key: "chips.\(print)", update: [.data, .content]) { $0.data.records[index][field] = number }
        return true
    }
}
