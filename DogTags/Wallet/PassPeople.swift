import DogTagsKit
import Foundation

/// What each person's pass says: the badge's pass with their details in it.
nonisolated struct PassPeople: Sendable {
    /// The badge's fields, records and pass, and nothing of the card that the pass doesn't show, so it's quick to fill in for each of thousands.
    private var design: BadgeDesign
    let assets: AssetStore
    let context: ValueContext

    init(_ pass: WalletPass, on badge: BadgeDesign, assets: AssetStore, context: ValueContext = ValueContext()) {
        var badge = badge
        badge.pass = pass
        design = badge.withOnlyItsPass
        design.data = badge.data
        self.assets = assets
        self.context = context
    }

    init(_ run: BadgeRun) { self.init(run.design.pass ?? WalletPass(), on: run.design, assets: run.assets, context: run.context) }

    /// The pass for one person.
    func pass(for record: BadgeRecord) -> WalletPass { design.merged(with: record, context: context).pass ?? WalletPass() }

    /// What's wrong with one person's; nil when nothing is.
    func trouble(for record: BadgeRecord) -> PersonProblems? {
        let problems = design.passProblems(for: record, context: context, assets: assets)
        return problems.isEmpty ? nil : PersonProblems(id: record.id, problems: problems)
    }

    /// Who has something wrong with their pass, in the records' order. It's for work off the main thread.
    @concurrent func troubles(of records: [BadgeRecord], progress: WorkProgress) async throws -> [PersonProblems] {
        var found: [PersonProblems] = []
        for record in records {
            try Task.checkCancellation()
            if let trouble = autoreleasepool(invoking: { trouble(for: record) }) { found.append(trouble) }
            progress.add()
        }
        return found
    }

    /// The lines that there's no room for on somebody's pass, each with the first of them. A line that's empty for one person leaves its room to
    /// the others, so it isn't the same for everybody. It's for work off the main thread.
    @concurrent func firstWithoutRoom(of records: [BadgeRecord]) async throws -> [UUID: BadgeRecord] {
        // There's never less room than with every line filled in.
        guard let pass = design.pass, !pass.layout.left.isEmpty else { return [:] }
        var found: [UUID: BadgeRecord] = [:]
        for record in records {
            try Task.checkCancellation()
            for line in autoreleasepool(invoking: { self.pass(for: record).layout.left }) where found[line.id] == nil { found[line.id] = record }
        }
        return found
    }

    /// The first of them whose code scanners may misread, for its kind. It's for work off the main thread.
    @concurrent func firstMisread(of records: [BadgeRecord]) async throws -> BadgeRecord? {
        guard let kind = design.pass?.code?.kind, kind == .aztec || kind == .pdf417 else { return nil }
        for record in records {
            try Task.checkCancellation()
            if autoreleasepool(invoking: { pass(for: record).code?.mayBeMisread == true }) { return record }
        }
        return nil
    }
}

nonisolated extension PersonProblems {
    /// Whether there can't be a pass until something's put right, as against one that's without something.
    var keepsPassFromBeingMade: Bool { problems.contains(where: \.keepsPassFromBeingMade) }
}

/// How the pass comes out for everyone.
nonisolated struct PassReport: Equatable, Sendable {
    let count: Int
    /// How many have something wrong, and for how many of them there's no making a pass.
    let troubled: Int
    let impossible: Int
    /// The first who has something wrong: first those with no pass at all.
    let first: PersonProblems?

    init(_ troubles: [PersonProblems], of count: Int) {
        self.count = count
        troubled = troubles.count
        impossible = troubles.count { $0.keepsPassFromBeingMade }
        first = troubles.first { $0.keepsPassFromBeingMade } ?? troubles.first
    }

    /// "2 of these 120 passes can’t be made."; nil when nothing's wrong.
    var heading: String? {
        guard troubled > 0 else { return nil }
        let number = impossible > 0 ? impossible : troubled
        if count == 1 { return impossible > 0 ? "This pass can’t be made." : "This pass isn’t as it was meant." }
        let whose = "\(number.formatted()) of these \(count.formatted()) passes"
        return impossible > 0 ? "\(whose) can’t be made." : "\(whose) \(number == 1 ? "isn’t" : "aren’t") as \(number == 1 ? "it was" : "they were") meant."
    }

    /// The same, with what's wrong with the first of them.
    var words: String? { heading.map { ([$0] + (first?.messages.prefix(1) ?? [])).joined(separator: " ") } }
}
