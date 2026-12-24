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
            let problems = (found[record.id] ?? []).filter { sides.contains($0.side) }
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
        for record in records {
            try Task.checkCancellation()
            found[record.id] = autoreleasepool { run.design.problems(for: record, context: run.context, assets: run.assets,
                                                                         dotsPerInch: printing.dotsPerInch, scale: printing.scale) }
            progress.add()
        }
        return found
    }
}
