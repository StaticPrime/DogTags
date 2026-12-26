import DogTagsKit
import Foundation
import Observation

/// Someone whose badge would print wrong, and what's wrong with it.
nonisolated struct PersonProblems: Identifiable, Hashable, Sendable {
    let id: RecordID
    let problems: [RecordProblem]

    /// Each thing said once: a field used in two places is one problem.
    var messages: [String] {
        var seen = Set<String>()
        return problems.map(\.message).filter { seen.insert($0).inserted }
    }
}

/// Finds what would print wrong for a run's people, off the main thread, and keeps what it found, so nobody is looked at twice
/// when the choice of badges changes.
@Observable
final class ProblemCheck {
    /// What a barcode's bars depend on: the printer's dots per inch, when it says, and how much smaller than designed the card is.
    nonisolated struct Printing: Hashable, Sendable {
        var dotsPerInch: Double?
        var scale = 1.0
        /// What the printer's own language keeps a magnetic stripe from having in it; nil when that's not DogTags' to know.
        var stripes: StripeLimits?
        /// The number each card's chip is about to put in a field that's empty until then; nil when none is read as the cards print.
        var chipNumber: ChipNumber?
    }

    /// Some chip's number, to look at a card with before its own is known.
    nonisolated struct ChipNumber: Hashable, Sendable {
        let field: FieldID
        let text: String

        func filling(_ record: BadgeRecord) -> BadgeRecord {
            var record = record
            record[field] = text
            return record
        }
    }

    /// Magnetic stripes that a printer can't be sent, though there's nothing wrong with them otherwise.
    nonisolated struct StripeLimits: Hashable, Sendable {
        /// Which printer it is. Another is asked again.
        let printer: String
        /// What it can't be sent in a stripe with somebody's details in it.
        let refusal: @Sendable (MagneticStripe) -> StripeError?

        static func == (one: StripeLimits, other: StripeLimits) -> Bool { one.printer == other.printer }
        func hash(into hasher: inout Hasher) { hasher.combine(printer) }
    }

    let run: BadgeRun
    /// The printer the badges are looked at for. For another, everyone is looked at again.
    var printing: Printing {
        didSet {
            guard printing != oldValue else { return }
            checking?.cancel()
            found = [:]
        }
    }
    /// Whether magnetic stripes are left alone, so that one can't be written doesn't matter.
    var leavesStripes = false
    /// By person, everyone looked at so far, with both sides' problems.
    private var found: [RecordID: [RecordProblem]] = [:]
    /// The people being looked at.
    @ObservationIgnored private var checking: Task<Void, Never>?

    init(run: BadgeRun, printing: Printing = Printing()) {
        self.run = run
        self.printing = printing
    }

    /// Whether everyone here has been looked at.
    func isDone(_ records: [BadgeRecord]) -> Bool { records.allSatisfy { found[$0.id] != nil } }

    /// Who among `records` has something wrong on `sides`, in their order.
    func problems(of records: [BadgeRecord], on sides: [SideKind]) -> [PersonProblems] {
        records.compactMap { record in
            let problems = (found[record.id] ?? []).filter { problem in
                if leavesStripes, case .stripe = problem.kind { return false }
                return problem.matters(on: sides)
            }
            return problems.isEmpty ? nil : PersonProblems(id: record.id, problems: problems)
        }
    }

    /// The people not looked at yet.
    func remaining(_ records: [BadgeRecord]) -> [BadgeRecord] { records.filter { found[$0.id] == nil } }

    /// Keeps what was found for a printer, unless another has been chosen since.
    func keep(_ more: [RecordID: [RecordProblem]], for printing: Printing) {
        if printing == self.printing { found.merge(more) { $1 } }
    }

    /// Looks at whoever hasn't been, on its own time. Asking about others drops what's still going on.
    func check(_ records: [BadgeRecord]) {
        checking?.cancel()
        let left = remaining(records), run = run, printing = printing
        guard !left.isEmpty else { return }
        checking = Task { [weak self] in
            guard let more = try? await ProblemCheck.find(in: run, records: left, printing: printing, progress: WorkProgress(total: left.count)) else { return }
            self?.keep(more, for: printing)
        }
    }

    func stop() { checking?.cancel() }

    @concurrent nonisolated static func find(in run: BadgeRun, records: [BadgeRecord], printing: Printing, progress: WorkProgress) async throws -> [RecordID: [RecordProblem]] {
        var found: [RecordID: [RecordProblem]] = [:]
        found.reserveCapacity(records.count)
        let bare = run.withOnlyItsStripe
        for record in printing.chipNumber.map({ records.map($0.filling) }) ?? records {
            try Task.checkCancellation()
            found[record.id] = autoreleasepool { run.design.problems(for: record, context: run.context, assets: run.assets,
                                                                         dotsPerInch: printing.dotsPerInch, scale: printing.scale) }
            if let problem = printing.stripes.flatMap({ refusedStripe(of: record, in: run, bare: bare, limits: $0) }), found[record.id]?.contains(where: { $0.isAboutStripe }) != true {
                found[record.id]?.append(problem)
            }
            progress.add()
        }
        return found
    }

    /// The stripe of somebody's card, when the printer can't be sent it.
    private nonisolated static func refusedStripe(of record: BadgeRecord, in run: BadgeRun, bare: BadgeRun, limits: StripeLimits) -> RecordProblem? {
        autoreleasepool {
            guard let stripe = bare.badge(for: record).stripe, let error = limits.refusal(stripe) else { return nil }
            let name = run.people([record]).first?.name ?? "", whose = name.isEmpty ? "The badge" : name
            return RecordProblem(record: record.id, side: run.design.stripeSide, layer: nil, kind: .stripe(error),
                                 message: "\(whose)’s magnetic stripe can’t be written by this printer. \(error.localizedDescription)")
        }
    }
}

nonisolated extension BadgeRun {
    /// The same people and the same magnetic stripe, on cards with nothing on them: quick to fill in for each of thousands.
    var withOnlyItsStripe: BadgeRun {
        var bare = design
        bare.front.layers = []
        bare.back?.layers = []
        return BadgeRun(design: bare, assets: assets, context: context)
    }
}

private nonisolated extension RecordProblem {
    var isAboutStripe: Bool { if case .stripe = kind { true } else { false } }
}
