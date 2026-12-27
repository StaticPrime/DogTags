import AppKit
import DogTagsKit
import Observation
import SwiftUI

/// What's chosen in Print Directly about the chips of a badge's cards: whether they're written in the printer, and with which reader.
@Observable
final class DirectStationChoice {
    let recipe: ChipRecipe
    /// What's to be written for each person, before there's a card.
    let people: ChipPeople
    let readers: ChipReaders
    let keys: SectorKeys
    @ObservationIgnored private let run: BadgeRun

    /// Whether somebody turned it on. It's off again the next time: a card's chip can't be written back to what it was.
    var isWanted = false {
        didSet {
            guard isWanted != oldValue else { return }
            wantedChanged()
            changed()
        }
    }
    /// Which reader is the one in the printer, by name. Nothing tells, so it's nobody's until somebody says.
    var readerName: String?
    /// Whether the first card that can't be written ends the print, or just isn't printed.
    var stopsAtFirst = false
    /// Whether the printer can take a card to a reader inside it that suits the badge's chips.
    private(set) var isOffered = false
    /// How everybody's chips come out, once that's been looked at.
    private(set) var outlook: StationOutlook?
    /// Told when what's printed changes with it.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var records: [BadgeRecord] = []
    @ObservationIgnored private var printerID: String?
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(run: BadgeRun, readers: ChipReaders = .shared, keys: SectorKeys = .shared) {
        self.run = run
        self.readers = readers
        self.keys = keys
        recipe = run.design.chip ?? ChipRecipe()
        people = ChipPeople(run.design, context: run.context)
    }

    // MARK: While the options are up

    func open() {
        isOpen = true
        wantedChanged()
    }

    func close() {
        isOpen = false
        wantedChanged()
        looking?.cancel()
    }

    /// Nothing's asked of the Mac's readers or its Keychain until it's turned on.
    private func wantedChanged() {
        let watches = isOpen && isWanted
        guard watches != isWatching else { return }
        isWatching = watches
        guard watches else { return readers.stop() }
        readers.watch()
        lookAtPeople()
        if !SectorKeys.kept(in: recipe).isEmpty { Task { await keys.load() } }
    }

    func use(_ printer: DirectPrinter?, driver: (any DirectDriver)?) {
        // What was chosen stays so while a printer is gone. One that's unplugged as its print begins isn't one whose chips are to be left alone.
        guard let printer, let driver else { return }
        // Every chip DogTags writes is read through the air, so a station for a card's contacts is of no use. A printer that can't be told to put
        // a card out, or asked how it is, could have the last one inside.
        isOffered = isRelevant && driver.takingCard(to: .contactless) != nil && driver.ejecting != nil && !driver.questions.isEmpty
        guard printer.id != printerID else { return }
        printerID = printer.id
        readerName = DirectPreferences.reader(in: printer.id)
    }

    func choose(_ records: [BadgeRecord]) {
        guard records.map(\.id) != self.records.map(\.id) || outlook == nil else { return }
        self.records = records
        outlook = nil
        if isWatching { lookAtPeople() }
    }

    private func lookAtPeople() {
        looking?.cancel()
        guard outlook == nil else { return }
        looking = Task { [weak self, records, people] in
            let found = await StationOutlook.look(at: records, with: people)
            if !Task.isCancelled, let found { self?.outlook = found }
        }
    }

    // MARK: What's chosen

    /// Whether there's something to say about it at all.
    var isRelevant: Bool { !recipe.isEmpty }
    /// Whether the cards' chips are written in the printer.
    var isOn: Bool { isOffered && isWanted }
    /// Each card's number is somebody's, so nobody can have two.
    var isOneEach: Bool { isOn && people.numberField != nil }

    /// Whether the chip's number is on the card or its stripe. Then it has to be read first, wherever that's done.
    var printsNumber: Bool { run.design.printsChipNumber }

    /// A number as a chip could have it, to look at everybody's card with before there's one.
    var sample: ProblemCheck.ChipNumber? {
        guard isOn, let field = people.numberField else { return nil }
        return .init(field: field.id, text: recipe.numberFormat.example)
    }

    /// The people as they'll be once their chips' numbers are in their records.
    func filled(_ records: [BadgeRecord]) -> [BadgeRecord] { sample.map { records.map($0.filling) } ?? records }

    /// Why it can't be done as it's chosen; nil when it can, as far as that's known.
    var problem: String? {
        guard isOn else { return nil }
        if records.isEmpty, !recipe.writes || people.usesFields { return "Each card is a person’s own, and the badge has nobody’s record yet. Add records in the sidebar first." }
        if let key = keys.missing(for: recipe) { return "The key “\(CodeAnswer.shown(key))” isn’t on this Mac. Add it in Smart Card, in the Card menu." }
        if case let .refused(problem) = keys.phase, !SectorKeys.kept(in: recipe).isEmpty { return problem.localizedDescription }
        guard let readerName else { return readers.readers.isEmpty ? (readers.isLooking ? "Looking for card readers…" : StationNotes.noReader) : "Choose the reader that’s in the printer." }
        guard let reader = readers.reader(named: readerName) else { return readers.isLooking ? "Looking for card readers…" : StationProblem.noReader(ChipWords.name(ofReader: readerName)).words }
        guard let printerID, reader.hasCard || reader.isUnreadable, !DirectReach.isKnownToHoldCard(printerID) else { return nil }
        return StationProblem.alreadyThere(ChipWords.name(ofReader: readerName), after: nil).words
    }

    // MARK: Going

    /// How everybody's chips come out, once that's known.
    private func wholeOutlook() async -> StationOutlook? {
        looking?.cancel()
        if outlook == nil { outlook = await StationOutlook.look(at: records, with: people) }
        return outlook
    }

    /// The people `askWhoPrints` is about to ask about, by their places: whatever else is wrong with their cards doesn't matter.
    func whoIsHeldBack() async -> Set<Int> { isOn ? await wholeOutlook()?.heldBack ?? [] : [] }

    /// Asks about the people whose chips can't be written. Whose cards don't print, by their places; nil to go back.
    func askWhoPrints(names: [String], on window: NSWindow) async -> Set<Int>? {
        guard let outlook = await wholeOutlook() else { return nil }
        guard !outlook.heldBack.isEmpty else { return [] }
        return await StationWords.ask(about: outlook, names: names, on: window) ? outlook.heldBack : nil
    }

    /// Gets a print's part ready. Throws what's in the way, in words.
    func start(_ job: DirectJob, with maker: DirectCardMaker, mayHoldCard: Bool, keep: @escaping (String, FieldID, RecordID) -> Bool) async throws -> DirectStation {
        guard let readerName, let printerID else { throw Trouble(words: "Choose the reader that’s in the printer.") }
        let encoding: ChipEncoding
        do {
            encoding = try await ChipEncoding(run.design, context: run.context, keys: keys, readers: readers)
        } catch {
            let problem = EncodeWords.problem(error, for: nil)
            throw Trouble(words: "\(problem.title) \(problem.detail)")
        }
        let station = DirectStation(encoding, on: readerName, maker: maker, records: job.records, names: job.names, stopsAtFirst: stopsAtFirst, mayHoldCard: mayHoldCard, readers: readers, keep: keep)
        // Two badges' cards on one reader would each get the other's.
        guard EncodeCardsModel.take(for: station) else {
            station.end()
            throw Trouble(words: "Smart cards are being encoded in another window. Finish those first, or stop them.")
        }
        DirectPreferences.setReader(readerName, in: printerID)
        return station
    }

    struct Trouble: Error { let words: String }
}

extension PrintDirectlyModel {
    /// Why the chips can't be written as it's chosen; nil when they can, or aren't to be.
    var stationProblem: String? {
        guard station.isOn else { return nil }
        if watch.hearing == .onlySends { return "The printer can’t say how it is the way it’s connected, so DogTags can’t tell when a card is at its reader. Connect it by USB or the network." }
        return station.problem ?? stripeNumberProblem
    }

    /// That the chip's number can't go on the stripe, whoever's card it is.
    private var stripeNumberProblem: String? {
        guard let sample = station.sample, let maker, passes.contains(where: maker.writesStripe) else { return nil }
        let run = maker.run.withOnlyItsStripe, first = run.records(choice).first ?? BadgeRecord()
        func isWritten(_ number: String) -> Bool { maker.stripe(of: run.badge(for: ProblemCheck.ChipNumber(field: sample.field, text: number).filling(first))) != nil }
        guard !isWritten(sample.text), isWritten("0") else { return nil }
        let hasLetters = sample.text.contains(where: \.isLetter)
        return "The chip’s number can’t be written on the magnetic stripe\(hasLetters ? ": it has letters, and the track takes only digits. Choose “\(ChipNumberFormat.decimal.title)” in Smart Card, in the Card menu, or leave the stripe out." : ". Leave the stripe out, or take the number off it.")"
    }

    /// How many of each badge print: one, when each card's number is kept in somebody's record.
    var cardCopies: Int { station.isOneEach ? 1 : copies }
}

enum StationNotes {
    static let noReader = "No card reader is there. The one in the printer shows here once it’s connected to this Mac."

    /// For a printer that can't write a badge's chips: where that's done, and when.
    static func elsewhere(printsNumber: Bool) -> String {
        "DogTags can’t write this badge’s chips in this printer. Encode Smart Cards, in the File menu, does it on a card reader\(printsNumber ? ". Do that first: the chip’s number is on the card." : ", before or after you print.")"
    }
}

/// The rows about chips in Print Directly's options.
struct DirectStationRows: View {
    let model: PrintDirectlyModel
    @Bindable var station: DirectStationChoice

    init(model: PrintDirectlyModel) {
        self.model = model
        station = model.station
    }

    var body: some View {
        if station.isOffered {
            Toggle(station.recipe.writes ? "Write each card’s chip in the printer first" : "Read each card’s chip in the printer first", isOn: $station.isWanted)
                .help("Takes each card to the card reader in the printer before it prints, if the printer has one")
            if station.isWanted {
                if !station.readers.readers.isEmpty {
                    Picker("Reader in the printer", selection: $station.readerName) {
                        if station.readers.reader(named: station.readerName) == nil {
                            Text(station.readerName.map { "\(ChipWords.name(ofReader: $0)) (not found)" } ?? "Choose a Reader").tag(station.readerName)
                        }
                        ForEach(station.readers.readers) { Text(ChipWords.name(ofReader: $0.name)).tag(String?.some($0.name)) }
                    }
                    .help("macOS doesn’t say which reader is in the printer. A reader on your desk is not the one")
                }
                Toggle("Stop at the first card that can’t be \(station.recipe.writes ? "written" : "read")", isOn: $station.stopsAtFirst)
                    .help("Otherwise that card comes out with nothing printed on it, and the print goes on with the next person")
                if let problem = model.stationProblem { FieldNote(problem, isProblem: true) }
                notes
            }
        } else {
            FieldNote(StationNotes.elsewhere(printsNumber: station.printsNumber))
        }
    }

    @ViewBuilder private var notes: some View {
        FieldNote("Each card goes to the reader in the printer, and prints once its chip is done. A card whose chip can’t be \(station.recipe.writes ? "written" : "read") isn’t printed on. Nobody has tried this on a real printer yet, so begin with one card.")
        if station.recipe.writesFiles { FieldNote(ChipWords.untriedFiles) }
        if let field = station.people.numberField, let outlook = station.outlook, outlook.count > 0 {
            FieldNote("The chip’s number goes in “\(field.name)”, so there’s one card for each person."
                + (outlook.numbered > 0 ? " It replaces what \(outlook.numbered.formatted()) of them already \(outlook.numbered == 1 ? "has" : "have") there." : "")
                + " A card with somebody else’s number isn’t used.")
        }
        if let outlook = station.outlook {
            let held = outlook.heldBack.count
            if held > 0 { FieldNote(held == outlook.count ? "Nobody’s chip can be written." : "\(held.formatted()) of these \(outlook.count.formatted()) \(held == 1 ? "chips can’t" : "can’t") be written. Print says whose.", isProblem: true) }
            if outlook.blanks > 0 {
                FieldNote("Part of what’s written is empty for \(outlook.blanks.formatted()) of \(outlook.count.formatted()) \(outlook.count == 1 ? "person" : "people").", isProblem: true)
            }
        }
        if let name = station.people.strayNames.first {
            FieldNote("There’s no field called “\(CodeAnswer.shown(name))”, so its name is written on the chips as it’s typed.", isProblem: true)
        }
    }
}
