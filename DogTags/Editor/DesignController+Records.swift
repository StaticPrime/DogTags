import AppKit
import DogTagsKit

/// The badge's fields and records, and the record shown on the card. Changes to them are undo steps like any other.
///
/// The card on the canvas is `shownDesign`: the design itself, tokens and all, or merged with the record being shown
/// (`EditorState.shownRecordID`). Editing always works on the design: a layer has the same id and place either way.
extension DesignController {
    var data: BadgeData { design.data }

    /// The record shown on the card; nil when it's the design itself that shows.
    var shownRecord: BadgeRecord? { state.shownRecordID.flatMap(data.record(id:)) }

    /// Shows a record on the card, or with nil, the design itself. Not an undo step.
    func showRecord(_ id: RecordID?) {
        let id = id.flatMap { data.record(id: $0)?.id }
        guard id != state.shownRecordID else { return }
        stopContinuousEdit()
        state.shownRecordID = id
        if let id { state.lastShownRecordID = id }
        notify(.record)
    }

    /// Shows the record `offset` places on from the one shown (-1 is the one before). From the design, going on shows the
    /// first record and going back the last. It stops at either end.
    func stepRecord(by offset: Int) {
        let records = data.records
        guard !records.isEmpty, offset != 0 else { return }
        guard let shown = state.shownRecordID.flatMap(data.index(ofRecord:)) else {
            showRecord(offset > 0 ? records[0].id : records[records.count - 1].id)
            return
        }
        showRecord(records[min(max(shown + offset, 0), records.count - 1)].id)
    }

    /// Switches the card between the design and a record: the one shown last or selected, or else the first.
    func toggleShownRecord() {
        guard state.shownRecordID == nil else { return showRecord(nil) }
        let last = state.lastShownRecordID.flatMap { data.record(id: $0)?.id }
        showRecord(last ?? selectedRecords.first?.id ?? data.records.first?.id)
    }

    /// The records selected in the list, in the list's order.
    var selectedRecords: [BadgeRecord] { data.records.filter { state.selectedRecordIDs.contains($0.id) } }

    /// Selects records in the list. Not an undo step.
    func selectRecords(_ ids: Set<RecordID>) {
        let ids = ids.intersection(data.records.map(\.id))
        guard ids != state.selectedRecordIDs else { return }
        stopContinuousEdit()
        state.selectedRecordIDs = ids
        notify(.record)
    }

    // MARK: Edits

    /// Changes the fields, records or link as one undo step.
    func editData(_ actionName: String, _ edit: (inout BadgeData) -> Void) {
        perform(actionName, update: [.data, .content]) { edit(&$0.data) }
    }

    /// Adds records to the end of the list and selects them.
    func addRecords(_ records: [BadgeRecord], actionName: String) {
        guard !records.isEmpty else { return }
        editData(actionName) { $0.records.append(contentsOf: records) }
        selectRecords(Set(records.map(\.id)))
    }

    /// Adds an empty record, with the next serial numbers, and selects it. Returns its id.
    @discardableResult
    func addRecord() -> RecordID {
        var id = RecordID()
        editData("Add Record") { data in
            let record = data.makeRecord()
            id = record.id
            data.records.append(record)
        }
        selectRecords([id])
        return id
    }

    func deleteRecords(_ ids: Set<RecordID>) {
        guard !ids.isEmpty else { return }
        editData(ids.count == 1 ? "Delete Record" : "Delete Records") { data in data.records.removeAll { ids.contains($0.id) } }
    }

    /// Sets what's typed for a field in a record.
    func setValue(_ value: String, for field: FieldID, in record: RecordID) {
        guard let index = data.index(ofRecord: record), data.records[index][field] != value else { return }
        let name = data.field(id: field)?.name ?? "Value"
        editData("Change \(name)") { $0.records[index][field] = value }
    }

    /// Sets a person's picture, or with nil takes it away. Keep its bytes first, with `addAsset`.
    func setPicture(_ picture: RecordPicture?, for field: FieldID, in record: RecordID, actionName: String) {
        guard let index = data.index(ofRecord: record), data.records[index].pictures[field] != picture else { return }
        editData(actionName) { $0.records[index].pictures[field] = picture }
    }
}
