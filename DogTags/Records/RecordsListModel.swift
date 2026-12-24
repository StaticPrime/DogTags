import DogTagsKit
import Foundation
import Observation

/// What a row of the records list shows.
nonisolated struct RecordRow: Identifiable, Equatable, Sendable {
    var id: RecordID
    var title: String
    /// Its photo; nil when it has none.
    var picture: RecordPictureKey?
    /// When it was last printed, if it has been.
    var printed: Date?
}

/// The records list's rows, and searching them. Rows are kept from one change to the next and only the records that changed are
/// worked out again, so typing in one of thousands of records costs no more than typing in one of ten.
@Observable
final class RecordsListModel {
    /// Weak, so a window that's closing lets go of its badge.
    @ObservationIgnored private(set) weak var controller: DesignController?

    /// What's typed in the search field.
    var query = "" {
        didSet { if query != oldValue { search(isNew: true) } }
    }
    /// The records the search found; nil when nothing is searched for.
    private(set) var matches: Set<RecordID>?

    @ObservationIgnored private var all: [RecordRow] = []
    @ObservationIgnored private var visible: [RecordRow] = []
    /// What `all` and `visible` were made from.
    @ObservationIgnored private var fields: [DataField] = []
    @ObservationIgnored private var records: [BadgeRecord] = []
    @ObservationIgnored private var photoField: FieldID?
    @ObservationIgnored private var history = PrintHistory()
    @ObservationIgnored private var printed: [RecordID: Date] = [:]
    @ObservationIgnored private var visibleMatches: Set<RecordID>?

    @ObservationIgnored private var index = RecordSearch()
    @ObservationIgnored private var searching: Task<Void, Never>?

    /// The size of a row's picture, in pixels: 24 points on a Retina screen.
    static let pictureSize = 48
    /// How many changed records are named one by one; past that it's quicker to name them all at once.
    private static let fewRecords = 64

    /// The lists on screen, by the badge they're of.
    private static let lists = NSMapTable<DesignController, RecordsListModel>.weakToWeakObjects()

    /// The list a badge's records are showing in; nil while the sidebar shows something else.
    static func onScreen(for controller: DesignController) -> RecordsListModel? { lists.object(forKey: controller) }

    init(controller: DesignController) {
        self.controller = controller
    }

    /// Called once the list is in its window.
    func isShown() {
        if let controller { Self.lists.setObject(self, forKey: controller) }
    }

    var isSearching: Bool { matches != nil }

    // MARK: Rows

    /// The rows to show now: every record's, or the ones the search found. The same array as last time when nothing in it has
    /// changed.
    func rows() -> [RecordRow] {
        let isChanged = update()
        if isChanged || visibleMatches != matches {
            visibleMatches = matches
            visible = matches.map { found in all.filter { found.contains($0.id) } } ?? all
        }
        return visible
    }

    /// Brings `all` up to date with the badge. Returns whether anything changed.
    private func update() -> Bool {
        guard let controller else { return false }
        let data = controller.data, newHistory = controller.document?.history ?? PrintHistory()
        let photoField = Self.photoField(of: controller.design)
        // Arrays that share their storage are equal without a look inside, as they are after a change to something else.
        let isSameData = fields == data.fields && records == data.records && photoField == self.photoField, isSameHistory = history == newHistory
        guard !isSameData || !isSameHistory else { return false }
        // The rows to work out again; nil for all of them.
        var changed: [Int]? = []
        if !isSameHistory {
            changed = nil
            history = newHistory
            printed = newHistory.jobs.reduce(into: [:]) { dates, job in
                for record in job.records { dates[record.id] = job.date }
            }
        }
        if !isSameData {
            let renamed = retitle(data)
            if renamed == nil || photoField != self.photoField { changed = nil } else if changed != nil { changed = renamed }
            let known = Set(records.map(\.id)), added = matches == nil ? [] : data.records.map(\.id).filter { !known.contains($0) }
            fields = data.fields
            records = data.records
            self.photoField = photoField
            if matches != nil {
                // A record just added shows, whatever is searched for: it's there to be filled in.
                let matches = matches?.union(added)
                Task { [weak self] in
                    self?.matches = matches
                    self?.search(isNew: false)
                }
            }
        }
        for index in changed ?? Array(all.indices) {
            let record = data.records[index]
            all[index].picture = photoField.flatMap { record.pictures[$0] }.map { RecordPictureKey($0, pixels: Self.pictureSize) }
            all[index].printed = printed[record.id]
        }
        return true
    }

    /// Names the rows for `data`'s records, only the changed ones when they're few. Returns which it named, or nil for all.
    private func retitle(_ data: BadgeData) -> [Int]? {
        if fields == data.fields, records.count == data.records.count, all.count == records.count {
            var changed: [Int] = [], isSameList = true
            for index in records.indices {
                if records[index].id != data.records[index].id { isSameList = false; break }
                if records[index] != data.records[index] { changed.append(index) }
                if changed.count > Self.fewRecords { break }
            }
            if isSameList, changed.count <= Self.fewRecords {
                for index in changed { all[index].title = data.title(of: data.records[index]) }
                return changed
            }
        }
        all = zip(data.records, data.titles()).map { RecordRow(id: $0.id, title: $1) }
        return nil
    }

    /// The picture field whose pictures stand for the people: the first shown as a photo.
    static func photoField(of design: BadgeDesign) -> FieldID? {
        design.data.fields.first { $0.kind == .picture && design.pictureUse(of: $0.id).kind == .photo }?.id
    }

    // MARK: Searching

    /// Looks for the records that have what's typed, off the main thread. When it isn't a new search, records it had found stay
    /// even if a change means they no longer match, so one being edited doesn't vanish.
    private func search(isNew: Bool) {
        searching?.cancel()
        guard let controller, !query.allSatisfy(\.isWhitespace) else {
            matches = nil
            return
        }
        let text = query, data = controller.data, index = index, earlier = isNew ? nil : matches
        searching = Task { [weak self] in
            let (updated, found) = await Task.detached(priority: .userInitiated) {
                var index = index
                index.update(to: data)
                return (index, index.matches(text))
            }.value
            guard !Task.isCancelled, let self else { return }
            self.index = updated
            let matches = found.map { Set($0).union(earlier ?? []) }
            self.matches = matches
            // What can't be seen isn't left selected, or a command would change it unnoticed.
            if isNew, let matches, !controller.state.selectedRecordIDs.isSubset(of: matches) {
                controller.selectRecords(controller.state.selectedRecordIDs.intersection(matches))
                self.showOneSelected()
            }
        }
    }

    /// Waits for the search going on, if any: for checks.
    func finishSearching() async { await searching?.value }

    // MARK: Choosing

    /// Selects records as they're picked in the list. One picked alone shows on the card, and the card never goes on showing
    /// somebody who isn't picked.
    func select(_ ids: Set<RecordID>) {
        guard let controller else { return }
        // The inspector shows the layers selected on the card before the record.
        controller.select([])
        controller.selectRecords(ids)
        if ids.count == 1 { controller.showRecord(ids.first) } else { showOneSelected() }
    }

    /// Goes on to somebody who's selected when the card shows a record that isn't: commands work on the one on the card then.
    private func showOneSelected() {
        guard let controller, let shown = controller.state.shownRecordID, let first = controller.selectedRecords.first,
              !controller.state.selectedRecordIDs.contains(shown) else { return }
        controller.showRecord(first.id)
    }

    /// Selects the record the card has gone on to, when it isn't one of those selected.
    func followShownRecord() {
        guard let controller, let shown = controller.state.shownRecordID, !controller.state.selectedRecordIDs.contains(shown) else { return }
        controller.selectRecords([shown])
    }
}
