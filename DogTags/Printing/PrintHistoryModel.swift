import DogTagsKit
import Foundation
import Observation

/// What's been sent to a printer from a badge, for Print History: the prints, newest first, and the people in the one shown.
@Observable
final class PrintHistoryModel {
    /// Someone in the print shown, or in any of them.
    struct Person: Identifiable, Hashable {
        let id: RecordID
        /// What the record was called when it was printed.
        let name: String
        /// When it was sent to the printer: in the print shown, or for everyone, last.
        let date: Date
        /// Whether the record has been deleted since.
        let isGone: Bool
    }

    private weak var document: BadgeDocument?
    private(set) var jobs: [PrintJob] = []
    /// The print shown; nil shows everyone who's been printed.
    var shownJob: UUID? {
        didSet {
            guard shownJob != oldValue else { return }
            selection = []
            list()
        }
    }
    var selection: Set<RecordID> = []
    /// Part of a name, to find one person among thousands.
    var search = "" {
        didSet { if search != oldValue { find() } }
    }
    /// The people shown, less those whose names don't match the search.
    private(set) var people: [Person] = []
    /// Everyone in the print shown.
    private var everyone: [Person] = []

    init(document: BadgeDocument) {
        self.document = document
        read()
    }

    private func read() {
        guard let document else { return }
        isDoubleSided = document.design.isDoubleSided
        peopleCount = document.history.printedRecordIDs.count
        jobs = Array(document.history.jobs.enumerated()).sorted { ($0.element.date, $0.offset) > ($1.element.date, $1.offset) }.map(\.element)
        if let shownJob, !jobs.contains(where: { $0.id == shownJob }) { self.shownJob = nil }
        list()
    }

    private func list() {
        let here = Set(document?.design.data.records.map(\.id) ?? [])
        var seen = Set<RecordID>()
        // Newest first, so for everyone it's the last time each was printed that's kept.
        everyone = (shownJob == nil ? jobs : jobs.filter { $0.id == shownJob }).flatMap { job in
            job.records.compactMap { seen.insert($0.id).inserted ? Person(id: $0.id, name: $0.name, date: job.date, isGone: !here.contains($0.id)) : nil }
        }
        find()
    }

    private func find() {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        people = wanted.isEmpty ? everyone : everyone.filter { $0.name.localizedStandardContains(wanted) }
        // Someone who can't be seen isn't chosen.
        let shown = Set(people.map(\.id))
        if !selection.isSubset(of: shown) { selection.formIntersection(shown) }
    }

    var isEmpty: Bool { jobs.isEmpty }
    var job: PrintJob? { jobs.first { $0.id == shownJob } }
    /// How many people are in all the prints. A long history is counted once, not each time it's drawn.
    private(set) var peopleCount = 0
    /// Whether the badge has a back, so a print of fronts only is worth telling apart.
    private(set) var isDoubleSided = false

    /// Who a button acts on: the people chosen, or when nobody is, everyone listed for a print. With every print shown, someone
    /// has to be chosen.
    var chosen: [Person] {
        if !selection.isEmpty { return people.filter { selection.contains($0.id) } }
        return shownJob == nil ? [] : people
    }

    /// Those of them who can be printed again.
    var printable: [Person] { chosen.filter { !$0.isGone } }

    /// What to print for them: the same sides as the print shown.
    func request(_ way: PrintAgainRequest.Way) -> PrintAgainRequest {
        PrintAgainRequest(people: Set(printable.map(\.id)), sides: job.map { OutputSides(covering: $0.sides) }, way: way)
    }

    /// What to say about who's chosen, beside the buttons.
    var note: String {
        let gone = chosen.count - printable.count
        if chosen.isEmpty { return people.isEmpty ? "" : "Choose who to print again." }
        let count = chosen.count == 1 ? "1 person" : "\(chosen.count.formatted()) people"
        guard gone > 0 else { return count }
        return gone == chosen.count ? "\(count), no longer in this badge" : "\(count), \(gone.formatted()) no longer in this badge"
    }

    /// Takes the people chosen out of the history, so they count as not printed.
    func markChosenAsNotPrinted() {
        let ids = Set(chosen.map(\.id))
        guard !ids.isEmpty else { return }
        document?.editHistory { $0.markUnprinted(ids) }
        selection = []
        read()
    }

    /// Asked before `markChosenAsNotPrinted`, since the history has no undo.
    var markQuestion: (title: String, detail: String) {
        let chosen = chosen, name = chosen.first?.name ?? ""
        return (chosen.count == 1 ? "Mark “\(name)” as not printed?" : "Mark \(chosen.count.formatted()) people as not printed?",
                "They’ll be taken out of every print in the history and count as Not Yet Printed again. You can’t undo this.")
    }

    // MARK: Words

    static func title(of job: PrintJob) -> String { job.date.formatted(date: .abbreviated, time: .shortened) }

    func detail(of job: PrintJob) -> String { Self.detail(of: job, isDoubleSided: isDoubleSided) }

    static func detail(of job: PrintJob, isDoubleSided: Bool = false) -> String {
        var parts = [job.records.count == 1 ? "1 badge" : "\(job.records.count.formatted()) badges"]
        if job.copies > 1 { parts.append("\(job.copies.formatted()) copies") }
        if job.sides == [.back] { parts.append("backs only") }
        if job.sides == [.front], isDoubleSided { parts.append("fronts only") }
        if !job.printer.isEmpty { parts.append(job.printer) }
        return parts.joined(separator: " · ")
    }
}
