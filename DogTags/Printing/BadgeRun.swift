import DogTagsKit
import Foundation

/// Which badges a print or an export makes.
nonisolated enum BadgeChoice: String, CaseIterable, Sendable {
    /// The people picked in Print History, to print again.
    case again
    case all, selected
    /// Everyone the badge's print history doesn't have.
    case unprinted
    /// The card as it's designed, with nobody's record in it.
    case design
}

/// A badge as it is when a print or an export begins: its design, its people, and which of them can be chosen. Changes made to
/// the badge afterwards don't reach it, so it can be drawn from any thread.
///
/// Nothing is merged until it's drawn: `badge(for:)` makes one person's badge at a time.
nonisolated struct BadgeRun: Sendable {
    let design: BadgeDesign
    let assets: AssetStore
    /// The day, and how dates are written, are the same for every badge, even past midnight.
    let context: ValueContext
    private let selected: Set<RecordID>
    private let printed: Set<RecordID>
    private let again: Set<RecordID>
    private let counts: [BadgeChoice: Int]

    init(design: BadgeDesign, assets: AssetStore, selected: Set<RecordID> = [], printed: Set<RecordID> = [], again: Set<RecordID> = [],
         context: ValueContext = ValueContext()) {
        self.design = design
        self.assets = assets
        self.context = context
        self.selected = selected
        self.printed = printed
        self.again = again
        var counts: [BadgeChoice: Int] = [.all: design.data.records.count, .design: 1]
        for record in design.data.records {
            if selected.contains(record.id) { counts[.selected, default: 0] += 1 }
            if !printed.contains(record.id) { counts[.unprinted, default: 0] += 1 }
            if again.contains(record.id) { counts[.again, default: 0] += 1 }
        }
        self.counts = counts
    }

    /// Whether there's anybody to choose.
    var hasRecords: Bool { !design.data.records.isEmpty }

    /// How many badges a choice makes.
    func count(_ choice: BadgeChoice) -> Int { counts[choice] ?? 0 }

    /// What's offered: the design alone for a badge with no records, and the people from Print History only when there are some.
    var choices: [BadgeChoice] {
        guard hasRecords else { return [.design] }
        return BadgeChoice.allCases.filter { $0 != .again || count(.again) > 0 }
    }

    func isAvailable(_ choice: BadgeChoice) -> Bool { choices.contains(choice) && count(choice) > 0 }

    /// What's chosen to begin with: the people picked in Print History, or else the ones selected in the list when there are
    /// several, or else everyone.
    var standardChoice: BadgeChoice {
        guard hasRecords else { return .design }
        if count(.again) > 0 { return .again }
        return count(.selected) > 1 ? .selected : .all
    }

    /// A choice as a pop-up lists it: "Not Yet Printed (12)".
    func title(_ choice: BadgeChoice) -> String {
        let count = count(choice).formatted()
        return switch choice {
        case .again: "Chosen in Print History (\(count))"
        case .all: "All (\(count))"
        case .selected: "Selected (\(count))"
        case .unprinted: "Not Yet Printed (\(count))"
        case .design: "The Design Only"
        }
    }

    /// The people a choice covers, in the list's order; nobody for the design alone.
    func records(_ choice: BadgeChoice) -> [BadgeRecord] {
        let records = design.data.records
        return switch choice {
        case .all: records
        case .selected: records.filter { selected.contains($0.id) }
        case .unprinted: records.filter { !printed.contains($0.id) }
        case .again: records.filter { again.contains($0.id) }
        case .design: []
        }
    }

    /// Whether the people left out of a print are just those the next one calls Not Yet Printed: nobody else was left out of this one, and
    /// none of them was printed before.
    func areJustUnprinted(_ left: Set<RecordID>, besides sent: Set<RecordID>) -> Bool { Set(records(.unprinted).map(\.id)).subtracting(sent) == left }

    /// One person's badge, or the design itself.
    func badge(for record: BadgeRecord?) -> BadgeDesign {
        record.map { design.merged(with: $0, context: context) } ?? design
    }

    /// People with what they're called, as the print history keeps them.
    func people(_ records: [BadgeRecord]) -> [PrintedRecord] {
        let wanted = Set(records.map(\.id))
        return zip(design.data.records, design.data.titles(context: context)).filter { wanted.contains($0.0.id) }
            .map { PrintedRecord(id: $0.0.id, name: $0.1) }
    }
}

/// The pages badges print on one after another: each person's front and then their back, or the design's own sides.
nonisolated struct BadgePages: Sendable {
    /// Nobody, for the design alone.
    let records: [BadgeRecord]
    let sides: [SideKind]
    /// Just these of the pages, in this order, for a job that prints part of them. Nil prints them all.
    var order: [Int]?

    var count: Int { order?.count ?? wholeCount }
    private var wholeCount: Int { max(records.count, 1) * max(sides.count, 1) }

    /// What's on a page, counting from 1; nil past the end.
    func page(_ number: Int) -> (record: BadgeRecord?, side: SideKind)? {
        guard let index = index(of: number) else { return nil }
        return (records.isEmpty ? nil : records[index / sides.count], sides[index % sides.count])
    }

    /// A page's place among all of them, counting from 0.
    private func index(of number: Int) -> Int? {
        guard number >= 1, number <= count, !sides.isEmpty else { return nil }
        let whole = order?[number - 1] ?? number
        return (1...wholeCount).contains(whole) ? whole - 1 : nil
    }

    /// The people on these pages, with the sides of theirs that are on them.
    func sent(on pages: IndexSet) -> [SentBadges] {
        guard !records.isEmpty, !sides.isEmpty else { return [] }
        return SentBadges.grouped(pages.compactMap(index(of:)).map { (sides[$0 % sides.count], [$0 / sides.count]) }, of: records)
    }
}

extension BadgeDocument {
    /// The badge as it is now, for a print or an export. `again` is who to print again, from Print History.
    func badgeRun(again: Set<RecordID> = []) -> BadgeRun {
        let window = windowControllers.lazy.compactMap { $0 as? BadgeWindowController }.first
        return BadgeRun(design: design, assets: assets, selected: window?.state.selectedRecordIDs ?? [], printed: history.printedRecordIDs, again: again)
    }
}
