import AppKit
import DogTagsKit
import Observation

/// How a direct print is going, and what whoever is watching has asked of it.
@Observable
final class DirectProgress {
    enum State: Equatable {
        case connecting
        /// The printer is busy with something from before this print.
        case waiting
        /// A card is on its way to the printer, or coming out of it.
        case printing
        /// The printer needs somebody, with what to do.
        case stopped([String])
        /// Nothing is heard from the printer any more, though it was before.
        case lost(String)
        /// Every card has been sent, and the last one is still coming out.
        case finishing
        /// A card is on its way to the reader in the printer, is there, or is put out with nothing printed on it.
        case takingCard, readingChip, writingChip, puttingOut
    }

    let title: String
    let printer: String
    /// How many cards there are in this pass, and how many have been sent.
    let total: Int
    fileprivate(set) var sent = 0
    /// How many weren't printed, as their chips couldn't be written.
    fileprivate(set) var passedOver = 0
    /// Whether there's nothing left to send, only the last card to wait for.
    var isAllSent: Bool { sent + passedOver >= total && !isSending }
    /// Whose card is printing; empty for a card that's nobody's.
    fileprivate(set) var name = ""
    fileprivate(set) var state = State.connecting
    /// Whether it has been asked how the printer is and got nothing that says so, so only somebody beside it knows when something's wrong.
    /// It's said from the first time on, and doesn't hold anything up.
    fileprivate(set) var isSilent = false
    /// Whether it has said how it is at other times.
    fileprivate(set) var hasAnswered = false
    /// Whether the printer has taken nothing for a while of the card it's being sent.
    fileprivate(set) var isStalled = false
    /// Whether it has waited so long that going on without the printer's word is offered.
    fileprivate(set) var offersToGoOn = false
    /// Whether part of a card has been sent, and the rest is still going.
    fileprivate(set) var isSending = false

    /// Cancel was pressed: nothing's sent after the card that's on its way.
    private(set) var isStopping = false
    /// The card on its way isn't to be waited for either.
    private(set) var stopsNow = false
    fileprivate(set) var goesOn = false
    /// Woken when something's been asked, so a wait ends at once.
    @ObservationIgnored fileprivate var wake: (() -> Void)?

    init(title: String, printer: String, total: Int) {
        self.title = title
        self.printer = printer
        self.total = max(total, 1)
    }

    func stop() { ask { isStopping = true } }
    func stopNow() { ask { (isStopping, stopsNow) = (true, true) } }
    func goOn() { ask { goesOn = true } }

    private func ask(_ change: () -> Void) {
        change()
        wake?()
    }
}

/// Prints cards on a printer DogTags drives itself, one after another, and asks the printer how it is in between when it can answer.
///
/// A card is made while the one before it prints, away from the main thread, and there are never more than two of them. Once a card is on
/// its way it's sent to the end, unless somebody says not to wait: half a card can leave a printer waiting for the rest.
final class DirectPrinting {
    enum Outcome: Equatable {
        case done, canceled
        /// The printer couldn't be reached to begin with. Nothing was sent.
        case unreached(String)
        /// Somebody's card couldn't be made or sent, with why.
        case failed(place: Int, why: String)
    }

    /// How long it waits between questions, and before it says that something takes long.
    struct Pace {
        var busy = Duration.seconds(1), stopped = Duration.seconds(2)
        var stalled = Duration.seconds(15), goingOn = Duration.seconds(45)
        /// How long a card that's been called off has to be let go of.
        var lettingGo = Duration.seconds(3)
    }

    static var pace = Pace()

    let progress: DirectProgress
    private var printer: DirectPrinter
    private let maker: DirectCardMaker
    private let finder: any DirectPrinterFinding
    /// Nobody, for a card that's nobody's.
    private var records: [BadgeRecord]
    private let names: [String]
    private let copies: Int
    /// Whether a key the codes are signed with has gone, and what to do about it: false to stop.
    private let codes: SignedCodeWatch?
    private let askAboutCodes: () async -> Bool
    /// Has somebody see to it that no card is left in the printer: false to stop.
    private let askAboutCard: () async -> Bool
    /// Told as each card has been sent.
    private let cardSent: () -> Void
    /// Writes each card's chip in the printer first; nil to leave them alone.
    private let station: DirectStation?

    private var connection: (any DirectConnection)?
    private var making: [Int: Task<Data, any Error>] = [:]
    /// How the printer said it's set up, which can be in its cards.
    private var setup: [String: String] = [:]
    /// The card sent last, by its place.
    private var last: Int?
    /// The one to be sent next, when it has been turned over and is waiting in the printer with others: nil otherwise.
    private var nextTurned: Int?
    /// Cards in a row it said nothing at all before.
    private var silences = 0
    /// Whether a card may still be in the printer that didn't come out right. The next one would print on it.
    private var mayHoldCard: Bool
    /// What this print knows of the cards inside: nothing yet, that one has gone in since, that none is there, or that one was taken to the reader.
    private enum Inside { case unsure, sent, empty, atReader }
    private var inside = Inside.unsure

    /// Whether the printer had stopped when it was last asked, and not only to cool down.
    private var isStopped = false
    /// The cards before and after somebody went on although it had stopped, until it says that it's well. If it was right it may have printed
    /// neither.
    private var sentAnyway: Set<Int> = []

    /// How many copies of each card have been sent, by its place.
    private(set) var sent: [Int: Int] = [:]
    /// The cards that were printing when the printer stopped for something that can spoil one, by their places.
    private(set) var doubtful: Set<Int> = []
    /// The card that was called off partway, or that the printer stopped taking. It isn't counted as sent, though it can still come out.
    private(set) var cutShort: Int?
    /// Whether any of the card on its way has gone.
    private var hasBegun = false

    init(_ progress: DirectProgress, to printer: DirectPrinter, maker: DirectCardMaker, records: [BadgeRecord], names: [String], copies: Int,
         finder: any DirectPrinterFinding, codes: SignedCodeWatch?, askAboutCodes: @escaping () async -> Bool,
         askAboutCard: @escaping () async -> Bool, cardSent: @escaping () -> Void, station: DirectStation? = nil) {
        self.progress = progress
        self.printer = printer
        self.maker = maker
        self.records = records
        self.names = names
        self.copies = max(copies, 1)
        self.finder = finder
        self.codes = codes
        self.askAboutCodes = askAboutCodes
        self.askAboutCard = askAboutCard
        mayHoldCard = DirectReach.mayHoldCard(printer, among: finder.printers)
        self.cardSent = cardSent
        self.station = station
    }

    /// Prints some sides of the cards at these places, in this order. When cards are `waiting` for it, a printer that can't be reached is
    /// waited for.
    func run(_ places: [Int], sides: [SideKind], waiting: Bool = false) async -> Outcome {
        let outcome = await print(places, sides: sides, waiting: waiting)
        doubtful.formUnion(sentAnyway)
        dropCards()
        await station?.finish(for: self)
        await letGo()
        if mayHoldCard { DirectReach.noteCard(in: printer) }
        return outcome
    }

    private func print(_ places: [Int], sides: [SideKind], waiting: Bool) async -> Outcome {
        for (index, place) in places.enumerated() {
            for _ in 0..<copies {
                guard !progress.isStopping else { return .canceled }
                if connection == nil, !waiting, last == nil {
                    do { try await connect() } catch { return progress.isStopping ? .canceled : .unreached(DirectReach.words(for: error)) }
                }
                hasBegun = false
                nextTurned = waiting && places.count > 1 ? place : nil
                if let station {
                    if let outcome = await print(place, sides: sides, with: station, next: index + 1 < places.count ? places[index + 1] : nil) { return outcome }
                    continue
                }
                do {
                    guard await isReady(), let job = try await job(place, sides: sides), !progress.isStopping else { return .canceled }
                    if index + 1 < places.count { make(places[index + 1], sides: sides) }
                    progress.name = names.indices.contains(place) ? names[place] : ""
                    try await send(job, tracks: maker.writesStripe(with: sides) ? maker.sharedTracks ?? [] : [])
                } catch {
                    if hasBegun || progress.stopsNow { (cutShort, mayHoldCard) = (place, true) } else { DirectReach.noteEmpty(printer, among: finder.printers) }
                    if progress.stopsNow { return .canceled }
                    return .failed(place: place, why: DirectReach.words(for: error))
                }
                DirectReach.noteEmpty(printer, among: finder.printers)
                if isStopped { sentAnyway.formUnion([last ?? place, place]) }
                last = place
                sent[place, default: 0] += 1
                progress.sent += 1
                cardSent()
            }
            making[place] = nil
        }
        nextTurned = nil
        await waitForLastCard()
        return .done
    }

    // MARK: Making cards

    private func make(_ place: Int, sides: [SideKind]) {
        guard making[place] == nil else { return }
        let record = records.indices.contains(place) ? records[place] : nil
        making[place] = Task.detached(priority: .userInitiated) { [maker, setup] in try await maker.made(for: record, sides: sides, setup: setup) }
    }

    /// Lets go of the cards made ahead.
    private func dropCards() {
        making.values.forEach { $0.cancel() }
        making = [:]
    }

    /// What the printer is sent for a card, with its codes signed by keys that were here when it was made. Nil when a key has gone and the
    /// print isn't to go on without it.
    private func job(_ place: Int, sides: [SideKind]) async throws -> Data? {
        while true {
            if codes?.hasLostAKey == true {
                // Cards made ahead can have been made without it.
                dropCards()
                guard await askAboutCodes() else { return nil }
            }
            make(place, sides: sides)
            guard let making = making[place] else { return nil }
            let job = try await making.value
            if codes?.hasLostAKey != true { return job }
        }
    }

    // MARK: The way to the printer

    private func connect() async throws {
        // One that was unplugged and plugged in again can have another place now.
        printer = finder.printers.first { $0.id == printer.id } ?? printer
        connection = try await finder.connect(to: printer)
    }

    private func letGo() async {
        guard let connection else { return }
        self.connection = nil
        _ = await DirectReach.within(Self.pace.lettingGo) { await connection.close() }
    }

    /// Sends a card, however long the printer takes over it. Throws `CancellationError` once it isn't to be waited for.
    private func send(_ job: Data, tracks: Set<StripeTrack>) async throws {
        // Even if it's cut short, they can be in the printer.
        DirectStripes.note(tracks, sentTo: printer)
        // Until all of it has gone, in case DogTags is quit by force or the Mac goes off meanwhile.
        DirectReach.noteCard(in: printer)
        progress.state = .printing
        progress.isSending = true
        inside = .sent
        defer { (progress.isSending, progress.isStalled) = (false, false) }
        for attempt in 1... {
            if connection == nil {
                try await connect()
                // While it was away it can have let go of the card that's written, and it would take a new one for this print.
                if let why = await station?.whyNotPrinted() { throw why }
            }
            guard let connection else { throw DirectError.notReached("") }
            let taken = Taken()
            let sending = Task.detached(priority: .userInitiated) { try await connection.send(job) { taken.count($0) } }
            do {
                return try await follow(sending, taken)
            } catch {
                hasBegun = taken.bytes > 0
                guard attempt == 1, !hasBegun, !progress.stopsNow else { throw error }
                // It had let go of DogTags since the card before. Nothing of this one has gone, so it can be sent again.
                await letGo()
            }
        }
    }

    private func follow(_ sending: Task<Void, any Error>, _ taken: Taken) async throws {
        let ending = DirectEnding { await sending.result }
        while true {
            if let result = await ending.value(within: .milliseconds(200)) { return try result.get() }
            if progress.stopsNow {
                sending.cancel()
                // It can have had all of the card by then, and prints it.
                if case .success = await ending.value(within: Self.pace.lettingGo) { return }
                throw CancellationError()
            }
            let isStalled = taken.idle > Self.pace.stalled
            if progress.isStalled != isStalled {
                progress.isStalled = isStalled
                if isStalled { callAttention(DirectProgressSheet.stalled) }
            }
        }
    }

    /// How much of a card the printer has taken, counted from any thread. The same count again means that it's getting on with the ones before.
    private nonisolated final class Taken: @unchecked Sendable {
        private let lock = NSLock()
        private var most = 0
        private var since = ContinuousClock.now

        func count(_ bytes: Int) {
            lock.withLock {
                guard bytes >= most else { return }
                most = bytes
                since = .now
            }
        }

        var bytes: Int { lock.withLock { most } }
        var idle: Duration { lock.withLock { ContinuousClock.now - since } }
    }

    // MARK: How the printer is

    /// Waits until the printer can take a card, and has none left inside. False once the print is to stop.
    private func isReady() async -> Bool {
        guard let goesOnAnyway = await isWell() else { return false }
        guard mayHoldCard else { return true }
        guard await isEmptied() else { return false }
        // Somebody who went on whatever it says isn't asked twice for one card.
        if goesOnAnyway { return !progress.isStopping }
        return await isWell() != nil
    }

    /// Waits until the printer says it's ready, or can't say. Nil once the print is to stop; true when somebody went on without its word.
    private func isWell() async -> Bool? {
        progress.goesOn = false
        defer { (progress.offersToGoOn, progress.goesOn) = (false, false) }
        // One that has said nothing for three cards has nothing to say. One that has said something before can get stuck later on.
        guard connection?.hearsAnswers != false, silences < 3 || progress.hasAnswered else {
            noteSilence()
            return progress.isStopping ? nil : false
        }
        return await wait(for: .nextCard) ? progress.goesOn : nil
    }

    /// Has a card that may still be inside put out. A printer that answers after it was told to has taken it in. One that doesn't may have
    /// taken it for more of the card it was in the middle of, so somebody has to look, as with one that can't be told. False to stop.
    private func isEmptied() async -> Bool {
        var isOut = false
        if let ejecting = maker.driver.ejecting, let connection, connection.hearsAnswers, !maker.driver.questions.isEmpty {
            let telling = Task.detached { try await connection.send(ejecting, sent: nil) }
            let told = await DirectReach.within(.seconds(20)) { await telling.result }
            if case .success = told {
                var status = await ask()
                // One that only had a card at its reader does put it out, and can have nothing to say until it has.
                let end = ContinuousClock.now + DirectStation.pace.puttingOut
                while inside == .atReader, status ?? DirectStatus() == DirectStatus(), ContinuousClock.now < end, !progress.isStopping {
                    await pause(Self.pace.busy)
                    status = await ask()
                }
                isOut = status.map { $0 != DirectStatus() } ?? false
            } else {
                telling.cancel()
                await letGo()
            }
        }
        guard !progress.isStopping else { return false }
        if !isOut { guard await askAboutCard() else { return false } }
        (mayHoldCard, inside) = (false, .empty)
        DirectReach.noteEmpty(printer, among: finder.printers)
        return !progress.isStopping
    }

    /// Waits for the last card to come out, so whatever goes wrong with it is said too.
    private func waitForLastCard() async {
        guard progress.hasAnswered, !progress.isStopping else { return }
        progress.state = .finishing
        progress.goesOn = false
        _ = await wait(for: .lastCard)
    }

    private enum Reason { case nextCard, lastCard }

    private func wait(for reason: Reason) async -> Bool {
        let began = ContinuousClock.now
        var quiet = 0
        while true {
            guard !progress.isStopping else { return false }
            guard !progress.goesOn else { return true }
            guard let status = await ask() else {
                if inside == .sent { noteLeftInside() }
                noteSentAnyway()
                if reason == .lastCard { return true }
                await pause(Self.pace.stopped)
                continue
            }
            if !status.setup.isEmpty, status.setup != setup {
                // What was made ahead was made for how it was before.
                setup = status.setup
                dropCards()
            }
            switch status.state {
            case .ready:
                (progress.hasAnswered, silences) = (true, 0)
                (isStopped, sentAnyway) = (false, [])
                resume(reason)
                return true
            case .busy:
                (progress.hasAnswered, silences, quiet) = (true, 0, 0)
                resume(reason)
                if ContinuousClock.now - began > Self.pace.goingOn { progress.offersToGoOn = true }
                await pause(Self.pace.busy)
            case let .stopped(problems):
                (progress.hasAnswered, silences, quiet) = (true, 0, 0)
                isStopped = problems.contains { $0 != .headTooHot } || problems.isEmpty
                if isStopped { noteSentAnyway() }
                stopped(by: problems)
                // What it says can be how its last card went, and stay so after that's been put right.
                progress.offersToGoOn = true
                await pause(Self.pace.stopped)
            case .unknown:
                quiet += 1
                // What it had stopped for isn't put right by an answer that's lost, so it's asked a few times more.
                if case .stopped = progress.state, quiet < 3 {
                    await pause(Self.pace.stopped)
                    continue
                }
                isStopped = false
                noteSentAnyway()
                // Not knowing holds nothing up. An answer that only leaves out how it is still says how it's set up, so it's asked again.
                silences = status == DirectStatus() ? silences + 1 : 0
                noteSilence()
                resume(reason)
                return true
            }
        }
    }

    /// Asks the printer how it is, reaching it again if it has let go; nil while it can't be reached.
    private func ask() async -> DirectStatus? {
        do {
            if connection == nil { try await connect() }
            guard let connection else { return nil }
            guard connection.hearsAnswers else { return DirectStatus() }
            let driver = maker.driver
            let asked = Task.detached { () -> Result<DirectStatus, any Error> in
                do { return .success(try await connection.status(with: driver)) } catch { return .failure(error) }
            }
            // A driver has a few questions, and each has its own patience. This is for a connection that never comes back.
            guard let answer = await DirectReach.within(.seconds(20), { await asked.value }) else {
                asked.cancel()
                throw DirectError.noAnswer
            }
            return try answer.get()
        } catch {
            await letGo()
            guard !progress.isStopping else { return nil }
            let words = DirectReach.words(for: error)
            if case .lost = progress.state {} else { callAttention(words) }
            if progress.state != .lost(words) { progress.state = .lost(words) }
            return nil
        }
    }

    private func stopped(by problems: [DirectProblem]) {
        var seen = Set<String>()
        var words = problems.isEmpty ? ["Something is wrong with the printer. Look at its lights or its screen."] : problems.map(\.words).filter { seen.insert($0).inserted }
        if let last, problems.contains(where: \.canSpoilACard) { doubtful.insert(last) }
        switch inside {
        case .sent: if problems.isEmpty || problems.contains(where: \.canLeaveACard) { noteLeftInside() }
        // From a print before this one, that nobody waited for.
        case .unsure: if problems.contains(.cardStuck) { mayHoldCard = true }
        case .empty, .atReader: break
        }
        if let whose = whoseIsNext(problems) { words.append(whose) }
        guard progress.state != .stopped(words) else { return }
        progress.state = .stopped(words)
        callAttention(words.joined(separator: " "))
    }

    /// The printer hasn't come round since somebody went on without its word.
    private func noteSentAnyway() {
        doubtful.formUnion(sentAnyway)
        sentAnyway = []
    }

    /// Whose card has to be the next to go in, for cards that are turned over: whoever takes one out of the printer may take out the stack as
    /// well, and each card has to get its own back. One that's out of cards may not have taken the one for the last back it was sent.
    private func whoseIsNext(_ problems: [DirectProblem]) -> String? {
        guard let nextTurned, names.indices.contains(nextTurned) else { return nil }
        if problems.contains(.noCards), let last, last != nextTurned {
            return "The next card to go in has to be \(names[last])’s, or \(names[nextTurned])’s if that one has its back already."
        }
        return "The next card to go in has to be \(names[nextTurned])’s."
    }

    /// The card sent last can still be inside. It's put out before the next, finished or not, so it's one to look at as well.
    private func noteLeftInside() {
        mayHoldCard = true
        DirectReach.noteCard(in: printer)
        if let last { doubtful.insert(last) }
    }

    /// Says that the printer doesn't tell how it is, once in a print.
    private func noteSilence() {
        guard !progress.isSilent else { return }
        progress.isSilent = true
        Self.announce(DirectProgressSheet.silence(ofOneThatAnswers: progress.hasAnswered))
    }

    /// Shows that it's printing, or waiting to, once nothing's wrong any more.
    private func resume(_ reason: Reason) {
        let state: DirectProgress.State = reason == .lastCard ? .finishing : last == nil ? .waiting : .printing
        guard progress.state != state else { return }
        switch progress.state {
        case .stopped, .lost: Self.announce("The printer goes on.")
        default: break
        }
        progress.state = state
    }

    /// Waits a moment, or until something's asked of the print.
    private func pause(_ time: Duration) async {
        let waiting = Task { try? await Task.sleep(for: time) }
        progress.wake = { waiting.cancel() }
        _ = await waiting.value
        progress.wake = nil
    }

    // MARK: Telling somebody

    /// Whoever is printing may be at the printer, or in another app.
    private func callAttention(_ words: String) {
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        Self.announce(words)
    }

    #if DEBUG
    /// Told what VoiceOver is given to say, for checks.
    static var announced: ((String) -> Void)?
    #endif

    /// Says something with VoiceOver, when it's on.
    static func announce(_ words: String) {
        #if DEBUG
        announced?(words)
        #endif
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

// MARK: - With a chip

extension DirectPrinting {
    /// Writes somebody's chip in the printer, and then prints on that card. Nil once the print can go on with the next one.
    private func print(_ place: Int, sides: [SideKind], with station: DirectStation, next: Int?) async -> Outcome? {
        guard await isReady() else { return .canceled }
        progress.name = names.indices.contains(place) ? names[place] : ""
        do {
            // What can go wrong with the picture does before there's a card waiting for it, unless the chip's number is in it.
            if !station.printsNumber {
                guard try await job(place, sides: sides) != nil else { return .canceled }
            } else if codes?.hasLostAKey == true {
                // It can't be made yet, and this is asked before there's a card for it.
                guard await askAboutCodes() else { return .canceled }
            }
            guard !progress.isStopping else { return .canceled }
        } catch {
            return .failed(place: place, why: DirectReach.words(for: error))
        }
        if station.printsNumber { making[place] = nil }

        switch await station.write(place, for: self) {
        case .written: break
        case .canceled:
            progress.isSending = false
            return .canceled
        case let .refused(why, goesOn):
            progress.isSending = false
            guard goesOn else { return .failed(place: place, why: why) }
            progress.passedOver += 1
            return nil
        }

        // From here the card has its print, whatever is asked, unless it's to stop at once: it's written, and somebody's.
        if records.indices.contains(place) { records[place] = station.records[place] }
        if let next, !station.printsNumber { make(next, sides: sides) }
        var isOnItsWay = false
        do {
            guard !progress.stopsNow, let job = try await job(place, sides: sides), !progress.stopsNow else {
                progress.isSending = false
                station.notPrinted(place)
                return .canceled
            }
            if let why = await station.whyNotPrinted() {
                progress.isSending = false
                station.notPrinted(place)
                return .failed(place: place, why: why.words)
            }
            isOnItsWay = true
            try await send(job, tracks: maker.writesStripe(with: sides) ? maker.sharedTracks ?? [] : [])
        } catch {
            progress.isSending = false
            if isOnItsWay, hasBegun || progress.stopsNow {
                (cutShort, mayHoldCard) = (place, true)
                station.cutOff(place)
            } else {
                // Still at the reader, with nothing of its print.
                inside = .atReader
                station.notPrinted(place)
            }
            return progress.stopsNow ? .canceled : .failed(place: place, why: DirectReach.words(for: error))
        }
        // It comes out by itself at the end of its print.
        mayHoldCard = false
        DirectReach.noteEmpty(printer, among: finder.printers)
        station.sent(place)
        if isStopped { sentAnyway.formUnion([last ?? place, place]) }
        last = place
        sent[place, default: 0] += 1
        progress.sent += 1
        cardSent()
        return nil
    }

    // MARK: What the station asks of the printer

    /// Whether the printer says how it is, and is ready. One that has before can have nothing to say while it's busy with the last card, so it has
    /// as long as that can take.
    func isHeard() async -> Bool {
        guard connection?.hearsAnswers != false, !maker.driver.questions.isEmpty else { return false }
        if progress.hasAnswered, silences == 0 { return true }
        let end = ContinuousClock.now + (progress.hasAnswered ? DirectStation.pace.longest : .zero), whose = progress.name
        if let last, names.indices.contains(last) { progress.name = names[last] }
        defer { progress.name = whose }
        var tries = 0
        while tries < 3 || ContinuousClock.now < end {
            guard !progress.isStopping else { return false }
            if let status = await ask() {
                if case .lost = progress.state { progress.state = last == nil ? .waiting : .printing }
                if status.state != .unknown {
                    (progress.hasAnswered, silences) = (true, 0)
                    // What it says of the last card, now that it's done with it, is seen to as it always is.
                    guard await isReady() else {
                        progress.stop()
                        return false
                    }
                    return true
                }
            }
            tries += 1
            await rest(Self.pace.stopped)
        }
        return false
    }

    /// Whether the printer couldn't be reached when it was last asked.
    var isLost: Bool { if case .lost = progress.state { true } else { false } }

    /// Notes that a card is about to be taken to the reader. It's one that may be left inside from now on, even if DogTags is quit.
    func takesCard() {
        (mayHoldCard, inside) = (true, .atReader)
        DirectReach.noteCard(in: printer)
        show(.takingCard)
    }

    /// Whether a card was taken to the reader, and nothing has printed on it nor put it out.
    var holdsCardAtReader: Bool { mayHoldCard && inside == .atReader }

    func cardIsOut() {
        (mayHoldCard, inside) = (false, .empty)
        DirectReach.noteEmpty(printer, among: finder.printers)
    }

    /// Something's about to be written to the card, so it's finished before the print stops.
    func beginsCard() { progress.isSending = true }

    /// Tells the printer to do something that does no harm twice. False when it can't be told.
    func tell(_ command: Data) async -> Bool {
        for _ in 0..<2 {
            if connection == nil { try? await connect() }
            guard let connection else { continue }
            let telling = Task.detached { try await connection.send(command, sent: nil) }
            if case .success = await DirectReach.within(.seconds(20), { await telling.result }) { return true }
            telling.cancel()
            // It may have let go of DogTags since it was last spoken to.
            await letGo()
        }
        return false
    }

    /// How the printer is; nil while it can't be reached, which is said.
    func look() async -> DirectStatus? {
        let status = await ask()
        // Whatever it had stopped for is over, so what it's sent from here on is as good as any.
        if status?.state == .ready { (isStopped, sentAnyway) = (false, []) }
        return status
    }

    func show(_ state: DirectProgress.State) {
        progress.offersToGoOn = false
        if progress.state != state { progress.state = state }
    }

    /// Says what the printer needs before it can bring a card. The card before was done already, so there's nothing to look at on that one.
    func showStopped(by problems: [DirectProblem]) {
        let known = doubtful
        stopped(by: problems)
        doubtful = known
        progress.offersToGoOn = true
    }

    /// Whether somebody has said to go on whatever the printer says, once.
    func takesGoingOn() -> Bool {
        defer { progress.goesOn = false }
        return progress.goesOn
    }

    func rest(_ time: Duration) async { await pause(time) }
}

private extension DirectProblem {
    /// Whether the card that was in the printer may not have come out right.
    var canSpoilACard: Bool {
        switch self {
        case .cardStuck, .ribbonOut, .stripeNotWritten, .other: true
        case .noCards, .coverOpen, .ribbonMissing, .wrongRibbon, .headTooHot: false
        }
    }

    /// Whether a card can be in the printer still. One that has none to take, or only waits a moment, has put out the last.
    var canLeaveACard: Bool {
        switch self {
        case .noCards, .headTooHot: false
        case .cardStuck, .ribbonOut, .stripeNotWritten, .other, .coverOpen, .ribbonMissing, .wrongRibbon: true
        }
    }
}
