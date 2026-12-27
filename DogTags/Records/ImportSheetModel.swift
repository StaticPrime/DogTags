import DogTagsKit
import Foundation
import Observation

/// Data ▸ Import Records, Link to File and Link to Database, once the file or the database is read: the choices being made, and what
/// they'd do, worked out off the main thread after each change. Nothing in the badge changes until it's done.
@Observable
final class ImportSheetModel {
    nonisolated enum Purpose: Equatable, Sendable {
        case importing
        /// Remembering the file or the database, to refresh from.
        case linking
        /// Refreshing from a linked file or database whose columns have changed.
        case remapping(LinkedSource)

        /// Whether the file is one the badge goes on refreshing from. Rows must find their records then.
        var isLink: Bool { self != .importing }
    }

    let purpose: Purpose
    private(set) var file: ReadTable
    /// How the file's text is taken to be stored: as chosen, at once.
    private(set) var encoding: TableEncoding?
    /// The badge's data as it was when the plan was made.
    private(set) var data: BadgeData
    private(set) var tableIndex: Int
    /// Nil until the table has been looked at.
    private(set) var plan: ImportPlan?
    /// What the plan would do; nil while it's worked out, or when it can't be done yet.
    private(set) var outcome: Outcome?

    struct Outcome: Sendable {
        var data: BadgeData
        var result: ImportResult
    }

    @ObservationIgnored private var planning: Task<Void, Never>?
    @ObservationIgnored private var forecasting: Task<Void, Never>?
    /// The last one begun, which may have been given up since.
    @ObservationIgnored private var applying: Task<Outcome?, Never>?

    init(_ file: ReadTable, data: BadgeData, purpose: Purpose) {
        self.file = file
        encoding = file.encoding
        self.data = data
        self.purpose = purpose
        if case let .remapping(source) = purpose, let name = source.sheetName, let same = file.tables.firstIndex(where: { $0.name == name }) {
            tableIndex = same
        } else {
            tableIndex = file.tables.firstIndex { !$0.rows.isEmpty } ?? 0
        }
        look(hasHeader: nil)
    }

    /// Whether the first row may be headings or not. A database's always is.
    var asksAboutHeader: Bool { file.database == nil }

    /// What has to be put right first, in words; nil when nothing does.
    var problem: String? {
        guard file.database != nil, let plan, plan.rowCount == 0 else { return plan?.problem }
        return "There’s nobody in it: it has no rows."
    }

    var title: String {
        switch purpose {
        case .importing: "Import from “\(file.fileName)”"
        case .linking: "Link to “\(file.fileName)”"
        case .remapping: "The columns in “\(file.fileName)” have changed"
        }
    }

    var buttonTitle: String {
        switch purpose {
        case .importing: "Import"
        case .linking: "Link"
        case .remapping: "Refresh"
        }
    }

    // MARK: Choosing

    func choose(table index: Int) {
        guard file.tables.indices.contains(index), index != tableIndex else { return }
        tableIndex = index
        look(hasHeader: nil)
    }

    /// Reads a text file's characters another way, which can change its headings, and so makes the likeliest choices again.
    func choose(encoding: TableEncoding) {
        guard self.encoding != encoding else { return }
        self.encoding = encoding
        planning?.cancel()
        forecasting?.cancel()
        plan = nil
        outcome = nil
        let file = file
        planning = Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) { file.read(as: encoding) }.value
            guard !Task.isCancelled, let self else { return }
            self.file = read
            self.encoding = read.encoding
            self.look(hasHeader: nil)
        }
    }

    /// Says whether the first row is headings, which makes the likeliest choices again.
    func setHasHeader(_ hasHeader: Bool) {
        guard asksAboutHeader, let plan, plan.hasHeader != hasHeader else { return }
        look(hasHeader: hasHeader)
    }

    /// Makes the likeliest plan for the table chosen.
    private func look(hasHeader: Bool?) {
        planning?.cancel()
        forecasting?.cancel()
        applying?.cancel()
        plan = nil
        outcome = nil
        let table = file.tables.indices.contains(tableIndex) ? file.tables[tableIndex] : DataTable(), data = data, purpose = purpose
        let hasHeader = asksAboutHeader ? hasHeader : true
        planning = Task { [weak self] in
            let plan = await Task.detached(priority: .userInitiated) {
                if case let .remapping(source) = purpose, hasHeader == nil || hasHeader == source.options.hasHeader {
                    return ImportPlan(table, data: data, keeping: source.options)
                }
                var plan = ImportPlan(table, data: data, hasHeader: hasHeader)
                if purpose.isLink { plan.updates = true }
                return plan
            }.value
            guard !Task.isCancelled, let self else { return }
            self.plan = plan
            self.forecast()
        }
    }

    /// Changes the plan, then works out again what it does.
    func edit(_ change: (inout ImportPlan) -> Void) {
        guard var changed = plan else { return }
        change(&changed)
        plan = changed
        forecast()
    }

    private func forecast() {
        forecasting?.cancel()
        applying?.cancel()
        outcome = nil
        guard let plan, plan.problem == nil else { return }
        forecasting = Task { [weak self] in
            // A name being typed changes the plan with every key.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let last = self?.applying
            let applying = Task.detached(priority: .userInitiated) { () -> Outcome? in
                // One at a time: each makes a copy of everyone, and one that has begun goes on to its end.
                _ = await last?.value
                guard !Task.isCancelled else { return nil }
                let (data, result) = plan.apply()
                return Outcome(data: data, result: result)
            }
            self?.applying = applying
            let outcome = await applying.value
            guard !Task.isCancelled, let self else { return }
            self.outcome = outcome
        }
    }

    /// Waits until the plan and what it does are worked out.
    func settle() async {
        // Reading the file another way goes on to plan again.
        var last: Task<Void, Never>?
        while planning != last {
            last = planning
            await last?.value
        }
        await forecasting?.value
    }

    func stop() {
        planning?.cancel()
        forecasting?.cancel()
        applying?.cancel()
    }

    // MARK: Done

    /// The badge's data afterwards, with the link if there's one, and what was done. Nil while it isn't ready. `current` is the
    /// badge's data now: a photo dropped just before the sheet opened can come in while it's up, and isn't lost.
    func finished(in current: BadgeData, on date: Date = Date()) -> Outcome? {
        guard var outcome, let plan else { return nil }
        if current != data {
            guard current.fields == data.fields else {
                data = current
                look(hasHeader: plan.hasHeader)
                return nil
            }
            let (data, result) = plan.apply(to: current)
            outcome = Outcome(data: data, result: result)
        }
        guard purpose.isLink else { return outcome }
        let name = file.tables.count > 1 ? file.tables[tableIndex].name : nil
        if case var .remapping(source) = purpose {
            source.fileName = file.fileName
            source.database = file.database
            source.sheetName = name
            source.encoding = file.isEncodingChosen ? file.encoding : nil
            source.options = plan.options
            source.refreshed = date
            outcome.data.source = source
        } else {
            outcome.data.source = LinkedSource(fileName: file.fileName, database: file.database, sheetName: name, encoding: file.isEncodingChosen ? file.encoding : nil, options: plan.options, refreshed: date)
        }
        return outcome
    }
}
