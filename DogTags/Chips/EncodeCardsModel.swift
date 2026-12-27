import DogTagsKit
import Foundation
import Observation

/// Whose cards are encoded: the ones a print can be of, or the people whose record has no number yet.
enum EncodeChoice: Hashable {
    case badges(BadgeChoice)
    case withoutNumber
}

/// Encode Smart Cards: whose, on which reader, and then one person after another. Both hands hold cards, so it goes on by itself: a card put down
/// is read and written, one taken away brings the next person, and a mistake is waited for until it's put right.
@Observable
final class EncodeCardsModel {
    enum Phase { case settingUp, encoding, finished }

    /// Where it is with the person whose turn it is.
    enum Stage: Equatable {
        /// For their card to be put down.
        case waiting
        case working
        case done
        case problem(EncodeProblem)
        /// The reader was unplugged.
        case noReader
    }

    struct Person: Identifiable {
        let id: Int
        /// Nil for a card that's the same for everybody.
        let record: BadgeRecord?
        /// Nil for that too.
        let name: String?
        var outcome: Outcome?
    }

    enum Outcome: Equatable {
        case done, skipped
        /// Their card was used for somebody else after all.
        case givenAway(to: String)
        /// It's written, and the badge has no record of them any more to put its number in.
        case notInBadge
    }

    private enum Command { case skip, again, act, stop }
    enum Sound { case yes, no }

    let run: BadgeRun
    let recipe: ChipRecipe
    let readers: ChipReaders
    let keys: SectorKeys
    @ObservationIgnored private let data: BadgeData

    private(set) var phase = Phase.settingUp
    private(set) var stage = Stage.waiting
    var choice: EncodeChoice { didSet { if choice != oldValue { lookAtPeople() } } }
    /// How many cards there are of a badge that's the same for everybody.
    var copies = 1
    /// The reader chosen, by name. It stays chosen while it's unplugged.
    var readerName: String?
    private(set) var people: [Person] = []
    /// The place of the person whose turn it is.
    private(set) var current = 0
    /// The place of the one before, for doing it again.
    private(set) var last: Int?
    /// Why it can't begin.
    private(set) var startProblem: String?
    private(set) var isStarting = false
    /// Whether it stops once the card that's being written is done.
    private(set) var isStopping = false
    /// How the cards come out, once that's been looked at.
    private(set) var report: ChipReport?
    private var command: Command?

    /// Puts a number in a person's record, and takes it out of others'.
    @ObservationIgnored var keep: (String, FieldID, RecordID, Set<RecordID>) -> Bool = { _, _, _, _ in true }
    /// Told the name of the reader it begins with.
    @ObservationIgnored var started: (String) -> Void = { _ in }
    /// Plays a sound.
    @ObservationIgnored var play: (Sound) -> Void = { _ in }
    /// Reads something out, for whoever can't look.
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    /// How long a card has to be gone for before it counts as taken away. Readers without contacts lose a card for a moment now and then.
    @ObservationIgnored var settling = Duration.milliseconds(400)
    /// How long a reader that's just been plugged in takes to find a card that's on it.
    @ObservationIgnored var waking = Duration.milliseconds(1_500)

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var isWatching = false
    /// Whether it's been closed, so nothing begins that was still waiting for the Keychain.
    @ObservationIgnored private var isClosed = false
    /// Whoever's putting cards on a reader. Two badges' windows can both have this open, and each would write its own person's on every card.
    @ObservationIgnored private static weak var going: AnyObject?
    /// The reader it's going on with; nil once that's been unplugged.
    @ObservationIgnored private var attached: String?
    /// The last card there was, by its arrival, that isn't to be taken for the next person's.
    @ObservationIgnored private var seen: Int?
    /// What was shown last, and whose turn it was.
    @ObservationIgnored private var shown: (stage: Stage, person: Int)?
    /// Whose card each number is that's been read here. Kept only as long as this is open.
    @ObservationIgnored private var owners: [Data: Int] = [:]
    /// The same for cards that have no number of their own.
    @ObservationIgnored private var unnumbered = UnnumberedCards()
    /// Whose record has each number, as the badge writes them.
    @ObservationIgnored private var numbers: [String: RecordID] = [:]

    init(run: BadgeRun, readers: ChipReaders = .shared, keys: SectorKeys = .shared, remembered: String? = nil) {
        self.run = run
        self.readers = readers
        self.keys = keys
        data = run.design.data
        recipe = run.design.chip ?? ChipRecipe()
        readerName = remembered
        choice = .badges(run.standardChoice)
        lookAtPeople()
        #if DEBUG
        Self.latest = self
        #endif
    }

    #if DEBUG
    /// The one made last, for checks to follow what its sheet does.
    static weak var latest: EncodeCardsModel?
    #endif

    // MARK: Setting up

    /// The field each chip's number goes in.
    var numberField: DataField? { run.design.chipNumberField }

    var choices: [EncodeChoice] { run.choices.map(EncodeChoice.badges) + (numberField != nil && run.hasRecords ? [.withoutNumber] : []) }

    func records(_ choice: EncodeChoice) -> [BadgeRecord] {
        switch choice {
        case let .badges(choice): run.records(choice)
        case .withoutNumber: numberField.map { field in data.records.filter { $0[field.id].isEmpty } } ?? []
        }
    }

    func title(_ choice: EncodeChoice) -> String {
        switch choice {
        case .badges(.design): "The Same for Everybody"
        case let .badges(choice): run.title(choice)
        case .withoutNumber: "Without a \(numberField?.name ?? "Number") (\(records(choice).count.formatted()))"
        }
    }

    func isAvailable(_ choice: EncodeChoice) -> Bool { choice == .badges(.design) || !records(choice).isEmpty }

    var isForNobody: Bool { choice == .badges(.design) }
    var count: Int { isForNobody ? copies : records(choice).count }

    var reader: ChipReaders.Reader? { readers.reader(named: readerName) }

    /// How many of the people chosen have a number already, which is written over.
    var alreadyNumbered: Int { numberField.map { field in records(choice).count { !$0[field.id].isEmpty } } ?? 0 }

    /// What there's nobody to do for: a badge without records whose cards are each somebody's.
    var needsRecords: Bool { isForNobody && (!recipe.writes || ChipPeople(recipe, data: data).usesFields) }

    /// Names in braces that no field has, which every card would have in place of somebody's own.
    @ObservationIgnored private(set) lazy var strayNames = ChipPeople(recipe, data: data, context: run.context).strayNames

    var canStart: Bool { phase == .settingUp && !isStarting && reader != nil && count > 0 && !needsRecords && keys.missing(for: recipe) == nil }

    private func lookAtPeople() {
        startProblem = nil
        report = nil
        looking?.cancel()
        let records = records(choice), people = ChipPeople(recipe, data: data, context: run.context), data = data
        guard !records.isEmpty else { return }
        looking = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { ChipReport(people, records: records, data: data) { Task.isCancelled } }
            let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { self?.report = made }
        }
    }

    /// Watches the readers for as long as it's open, and looks for the keys it needs.
    func open() async {
        if !isWatching {
            isWatching = true
            readers.watch()
        }
        chooseReader()
        if !SectorKeys.kept(in: recipe).isEmpty { await keys.load() }
    }

    /// Chooses the only reader there is, or the first with a card on it, when the one remembered isn't there.
    func chooseReader() {
        guard phase == .settingUp, reader == nil else { return }
        if let first = readers.readers.first(where: \.hasCard) ?? readers.readers.first { readerName = first.name }
    }

    /// Lets go of everything. A card that's being written is finished first, and nobody's told.
    func close() {
        isClosed = true
        letOthersGo()
        work?.cancel()
        looking?.cancel()
        owners = [:]
        unnumbered = UnnumberedCards()
        numbers = [:]
        guard isWatching else { return }
        isWatching = false
        readers.stop()
    }

    // MARK: Going

    /// Begins with whoever's chosen.
    func start() async {
        guard canStart else { return }
        let records = records(choice)
        let names = Dictionary(run.people(records).map { ($0.id, $0.name) }) { first, _ in first }
        people = isForNobody ? (0..<copies).map { Person(id: $0, record: nil, name: nil) }
            : records.enumerated().map { Person(id: $0, record: $1, name: CodeAnswer.shown(names[$1.id] ?? "")) }
        owners = [:]
        unnumbered = UnnumberedCards()
        if let field = numberField { numbers = Dictionary(data.records.filter { !$0[field.id].isEmpty }.map { ($0[field.id].uppercased(), $0.id) }) { first, _ in first } }
        await go()
    }

    /// Goes on with everybody who isn't done.
    func doTheRest() async {
        guard phase == .finished else { return }
        for index in people.indices where people[index].outcome != .done { people[index].outcome = nil }
        await go()
    }

    private func go() async {
        guard !isStarting, !isClosed, let first = next else { return }
        guard Self.take(for: self) else {
            startProblem = "The cards of another badge are being encoded. Finish those first, or stop them."
            return
        }
        isStarting = true
        defer { isStarting = false }
        startProblem = nil
        last = nil
        let encoding: ChipEncoding
        do {
            encoding = try await ChipEncoding(run.design, context: run.context, keys: keys, readers: readers, unnumbered: unnumbered)
        } catch {
            let problem = EncodeWords.problem(error, for: nil)
            startProblem = "\(problem.title) \(problem.detail)"
            letOthersGo()
            return
        }
        // The Keychain can ask somebody first, and this can be closed before they've answered.
        guard !isClosed else { return }
        current = first
        command = nil
        isStopping = false
        shown = nil
        if let readerName { started(readerName) }
        phase = .encoding
        work = Task { [weak self] in
            await self?.everybody(with: encoding)
            guard let self, !Task.isCancelled else { return }
            phase = .finished
            letOthersGo()
            announce(summary)
        }
    }

    private func letOthersGo() { Self.letGo(by: self) }

    /// Has nobody else put cards on a reader until `letGo`, for a print that encodes them in the printer. False when somebody is already.
    static func take(for owner: AnyObject) -> Bool {
        guard going == nil || going === owner else { return false }
        going = owner
        return true
    }

    static func letGo(by owner: AnyObject) { if going === owner { going = nil } }

    /// The first person who hasn't had a turn.
    private var next: Int? { people.firstIndex { $0.outcome == nil } }

    // MARK: What's pressed

    /// Goes on to the next person without this one's card.
    func skip() { if stage != .working { command = .skip } }
    /// Does the card that was just done, or skipped, over again.
    func again() { if canDoAgain { command = .again } }
    /// Does what the button beside a problem says.
    func act() { if way != nil { command = .act } }
    /// Stops, once a card that's being written is done.
    func stop() {
        guard phase == .encoding else { return }
        isStopping = true
        command = .stop
    }

    var canDoAgain: Bool { phase == .encoding && (stage == .done || (last != nil && stage != .working)) }
    /// Whose card would be done again.
    var againName: String? { people.indices.contains(stage == .done ? current : last ?? -1) ? people[stage == .done ? current : last!].name : nil }

    var way: EncodeProblem.Way? {
        guard case let .problem(problem) = stage, let way = problem.way else { return nil }
        // What's done with the card that's there needs one there.
        return problem.isAboutWords || reader?.hasCard == true ? way : nil
    }

    private func take() -> Command? {
        defer { command = nil }
        return command
    }

    // MARK: One after another

    private enum Turn { case next, stop }

    private func everybody(with encoding: ChipEncoding) async {
        // A card that's there as it begins wasn't put down for anybody yet.
        attached = reader?.name
        seen = arrival
        while let index = next {
            current = index
            guard let turn = try? await turn(of: index, with: encoding), turn == .next else { return }
        }
    }

    /// Which card's on the reader, by how many there have been; nil when there's none.
    private var arrival: Int? { reader.flatMap { $0.hasCard ? readers.arrivals[$0.name] ?? 0 : nil } }

    private func turn(of index: Int, with encoding: ChipEncoding) async throws -> Turn {
        let person = people[index]
        // The number of the card that was refused last for being somebody else's, and of the one that's this person's all the same.
        var refused: Data?, given: Data?
        var problem: EncodeProblem?, writesBlanks = false
        // The card that's another than one before, and the one with somebody else's words that's this person's all the same, by their arrival: they
        // don't say which they are. And whose words those are.
        var another: Int?, taken: Int?, owner: (arrival: Int, index: Int)?
        while true {
            // Whose card it was until somebody said that it's this person's, once it's about to be written.
            var former: Int?
            // What's wrong with the words is said before anybody reaches for a card.
            if let trouble = encoding.people.trouble(for: person.record) {
                problem = EncodeWords.words(trouble, for: person.name)
            } else if let record = person.record, !writesBlanks, case let blanks = encoding.people.emptyFields(for: record), !blanks.isEmpty {
                problem = EncodeWords.empty(blanks, for: person.name ?? "", leavesSomething: encoding.people.leavesSomething(for: record))
            } else if let reader {
                if attached != reader.name {
                    try await attach(reader)
                    // Each reader counts its own.
                    (another, taken, owner) = (nil, nil, nil)
                }
                if reader.isUnreadable { problem = EncodeWords.unreadable } else if problem == EncodeWords.unreadable { problem = nil }
            } else {
                attached = nil
                problem = nil
            }
            if problem?.isAboutWords != true, let reader {
                if let there = arrival, there != seen {
                    seen = there
                    show(.working)
                    do {
                        // Those were said of the card that was there, and of no other.
                        let card = try await encoding.encode(person.record, on: reader, within: .seconds(2), isAnother: another == there, takesOver: taken == there) { reading, number in
                            // Another can be put down in its place as the button's pressed, and nobody's said anything about that one.
                            if let given, reading.number == given { return former = self.owners[given] }
                            refused = reading.number
                            try self.refuseAnothers(reading, number, for: index)
                            if let owner, owner.arrival == there { former = owner.index }
                        }
                        // It was closed as the card was being written.
                        try Task.checkCancellation()
                        finish(index, with: card)
                        if let former { people[former].outcome = .givenAway(to: person.name ?? "") }
                        return try await afterwards(index, with: encoding)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch ChipEncodingError.holdsAnothers(let record) {
                        let place = people.firstIndex { $0.record?.id == record }
                        owner = place.map { (there, $0) }
                        problem = EncodeWords.problem(CardIsTaken(name: place.flatMap { people[$0].name }, isJustDone: true, isByWords: true), for: person.name)
                        given = nil
                    } catch {
                        // Some of this person's words can be on it already, whatever becomes of it now.
                        if let former, Self.canBeHalfWritten(after: error) { people[former].outcome = .givenAway(to: person.name ?? "") }
                        problem = EncodeWords.problem(error, for: person.name)
                        given = nil
                    }
                    if isStopping { return .stop }
                    continue
                }
                // One that was there before is somebody else's, or left from something else.
                if arrival != nil, problem == nil { problem = EncodeWords.alreadyThere(person.name) }
                if arrival == nil, problem?.way == .useCard { problem = nil }
            }
            show(problem.map(Stage.problem) ?? (reader == nil ? .noReader : .waiting))

            let before = (arrival, reader)
            try await Watching.until { self.command != nil || self.arrival != before.0 || self.reader != before.1 }
            switch take() {
            case nil: break
            case .stop: return .stop
            case .skip:
                people[index].outcome = .skipped
                last = index
                return .next
            case .again:
                if let last { people[last].outcome = nil }
                return .next
            case .act:
                switch problem?.way {
                case .writeAnyway: writesBlanks = true
                case .giveCard: (given, taken, seen) = (refused, seen, nil)
                case .isAnother: (another, seen) = (seen, nil)
                case .tryAgain, .useCard: seen = nil
                case nil: break
                }
                problem = nil
            }
        }
    }

    /// Whether a card may have been written to before this went wrong. Anything else is found out first.
    private static func canBeHalfWritten(after error: any Error) -> Bool {
        switch error {
        case ChipError.cardGone, ChipError.notKept, ChipError.refused: true
        default: !(error is ChipError || error is ChipEncodingError)
        }
    }

    /// Starts using a reader that's been plugged in again, or chosen in place of another. A card that's on it already, or that it finds as it
    /// wakes up, is left until somebody says whose it is.
    private func attach(_ reader: ChipReaders.Reader) async throws {
        if attached == nil { try await Watching.until(within: waking) { self.command != nil || self.arrival != nil } }
        attached = self.reader?.name
        seen = arrival
    }

    /// Stops a card that's somebody else's from being written over, before anything is.
    private func refuseAnothers(_ reading: ChipReading, _ number: String?, for index: Int) throws {
        if let bytes = reading.number, let owner = owners[bytes], owner != index { throw CardIsTaken(name: people[owner].name, isJustDone: true) }
        guard let number, let owner = numbers[number.uppercased()], owner != people[index].record?.id, let record = data.record(id: owner) else { return }
        throw CardIsTaken(name: CodeAnswer.shown(data.title(of: record, context: run.context)), isJustDone: false)
    }

    private func finish(_ index: Int, with card: ChipEncoding.Card) {
        people[index].outcome = .done
        var others = Set<RecordID>()
        if let bytes = card.reading.number {
            if let owner = owners[bytes], owner != index {
                people[owner].outcome = .givenAway(to: people[index].name ?? "")
                if let record = people[owner].record { others.insert(record.id) }
            }
            // A person's earlier card, done over, can be anybody's now.
            owners = owners.filter { $0.value != index }
            owners[bytes] = index
        }
        guard let number = card.number, let record = people[index].record, let field = numberField else { return }
        let key = number.uppercased()
        if let owner = numbers[key], owner != record.id { others.insert(owner) }
        numbers = numbers.filter { $0.value != record.id }
        numbers[key] = record.id
        if !keep(number, field.id, record.id, others) { people[index].outcome = .notInBadge }
    }

    /// Says that a card's done, and waits for it to be taken away, or for another to take its place.
    private func afterwards(_ index: Int, with encoding: ChipEncoding) async throws -> Turn {
        show(.done)
        if isStopping { return .stop }
        while true {
            try await Watching.until { self.command != nil || self.arrival != self.seen }
            switch take() {
            case .stop: return .stop
            case .again:
                people[index].outcome = nil
                seen = nil
                return .next
            case .skip, .act, nil: break
            }
            guard arrival != seen else { continue }
            // Readers without contacts lose a card for a moment now and then, so one that's back at once can be the same.
            if arrival == nil, reader != nil { try await Watching.until(within: settling) { self.arrival != nil } }
            if let there = arrival, let reader, try await isStill(index, there, on: reader, with: encoding) {
                seen = there
                continue
            }
            last = index
            return .next
        }
    }

    /// Whether a card that's on the reader is the one that was just done.
    private func isStill(_ index: Int, _ there: Int, on reader: ChipReaders.Reader, with encoding: ChipEncoding) async throws -> Bool {
        do {
            // One with no number of its own can't be told from another, and it's likelier to be the same.
            guard let number = try await encoding.identify(on: reader).number else { return true }
            return owners[number] == index
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // It was on its way off. If it isn't, it's looked at again as the next person's, which says what's wrong.
            try await Watching.until(within: settling) { self.arrival != there }
            return false
        }
    }

    private func show(_ new: Stage) {
        guard shown?.stage != new || shown?.person != current else { return }
        shown = (new, current)
        stage = new
        switch new {
        case .done: play(.yes)
        case let .problem(problem): if !problem.isQuiet { play(.no) }
        case .noReader: play(.no)
        case .waiting, .working: break
        }
        guard new != .working else { return }
        // Whose card it is, when what's said doesn't.
        let words = "\(title) \(detail)", name = person?.name ?? ""
        announce(name.isEmpty || words.contains(name) ? words : "\(name): \(words)")
    }

    // MARK: What's said

    var person: Person? { people.indices.contains(current) ? people[current] : nil }
    /// Who comes after.
    var following: Person? { people.indices.first { $0 != current && people[$0].outcome == nil }.map { people[$0] } }
    var doneCount: Int { people.count { $0.outcome == .done } }
    /// Everybody who's not done, in order.
    var undone: [Person] { people.filter { $0.outcome != .done } }

    var title: String {
        let name = person?.name
        switch stage {
        case .waiting: return name.map { "Put \($0)’s card on the reader." } ?? "Put a card on the reader."
        case .working: return "\(recipe.writes ? "Writing" : "Reading") \(name.map { "\($0)’s" } ?? "the") card…"
        case .done: return name.map { "\($0)’s card is done." } ?? "The card is done."
        case let .problem(problem): return problem.title
        case .noReader: return "The card reader was unplugged."
        }
    }

    var detail: String {
        switch stage {
        case .waiting: return "Leave it there until it’s done."
        case .working: return isStopping ? "It stops once this card is done." : "Leave it on the reader."
        case .done: return "Take it away."
        case let .problem(problem): return problem.detail
        case .noReader:
            return "Plug “\(ChipWords.name(ofReader: readerName ?? ""))” in again to go on\(readers.readers.isEmpty ? "" : ", or choose another")."
        }
    }

    /// How it went: "118 of 120 cards are done."
    var summary: String {
        let done = doneCount, all = people.count
        if done == all { return all == 1 ? "The card is done." : "All \(all.formatted()) cards are done." }
        return done == 0 ? "No card was done." : "\(done.formatted()) of \(all.formatted()) cards \(done == 1 ? "is" : "are") done."
    }

    static func words(for outcome: Outcome?) -> String {
        switch outcome {
        case .done: "Done"
        case .skipped: "Skipped"
        case let .givenAway(name): "The card was used for \(name.isEmpty ? "somebody else" : name)"
        case .notInBadge: "The card is done, but the record is no longer in the badge"
        case nil: "Not reached"
        }
    }
}
