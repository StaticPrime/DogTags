import AppKit
import DogTagsKit
import Observation

/// The Edit Fields sheet's state: the fields as they're edited, the one chosen, and a question to answer before something
/// is lost. Nothing reaches the badge until Done.
@Observable
final class FieldsSheetModel {
    /// Something to ask before it's done.
    enum Question: Equatable {
        case delete(FieldID, detail: String)
        case change(FieldID, FieldKind, detail: String)
    }

    private(set) var draft: FieldDraft
    var selection: FieldID?
    var question: Question?
    /// Raised to put the keyboard in the name field, as for a field just added.
    private(set) var nameRequests = 0

    /// Whose values the examples show, and their name; an invented person when the badge has no records.
    @ObservationIgnored private let person: BadgeRecord?
    @ObservationIgnored let personName: String?
    /// How many records have a value for each field. They don't change while the sheet is open.
    @ObservationIgnored private var filled: [FieldID: Int] = [:]
    @ObservationIgnored private var unread: [FieldID: Int] = [:]

    init(design: BadgeDesign, person: BadgeRecord?, selecting id: FieldID? = nil) {
        draft = FieldDraft(design)
        self.person = person ?? design.data.records.first
        personName = self.person.map { design.data.title(of: $0) }
        selection = id ?? design.data.fields.first?.id
    }

    var field: DataField? { draft.field(selection) }
    var recordCount: Int { draft.design.data.records.count }

    // MARK: The list

    func add(_ kind: FieldKind = .text) {
        selection = draft.add(kind)
        nameRequests += 1
    }

    /// The fields most badges start with.
    func addUsualFields() {
        let name = draft.add(.text, named: "Full Name")
        draft.add(.text, named: "Job Title")
        draft.add(.serial, named: "ID Number")
        draft.add(.picture, named: "Photo")
        selection = name
    }

    /// Deletes the chosen field, asking first when something goes with it.
    func deleteSelection() {
        guard let id = selection, draft.field(id) != nil else { return }
        if let detail = draft.deletionWarning(for: id) { question = .delete(id, detail: detail) } else { delete(id) }
    }

    private func delete(_ id: FieldID) {
        let place = draft.fields.firstIndex { $0.id == id } ?? 0
        draft.remove(id)
        selection = draft.fields.isEmpty ? nil : draft.fields[min(place, draft.fields.count - 1)].id
    }

    func move(from source: IndexSet, to destination: Int) {
        guard source.allSatisfy(draft.fields.indices.contains), (0...draft.fields.count).contains(destination) else { return }
        var ids = draft.fields.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        draft.reorder(ids)
    }

    /// Moves the chosen field up (-1) or down (1).
    func moveSelection(by offset: Int) {
        guard canMoveSelection(by: offset), let place = draft.fields.firstIndex(where: { $0.id == selection }) else { return }
        var ids = draft.fields.map(\.id)
        ids.swapAt(place, place + offset)
        draft.reorder(ids)
    }

    func canMoveSelection(by offset: Int) -> Bool {
        draft.fields.firstIndex { $0.id == selection }.map { draft.fields.indices.contains($0 + offset) } ?? false
    }

    // MARK: The chosen field

    func rename(_ id: FieldID, to name: String) { draft.rename(id, to: name) }

    /// Makes the field another kind, asking first when what records have for it would go, or a placeholder would lose it.
    func setKind(_ kind: FieldKind, of id: FieldID) {
        guard draft.field(id)?.kind != kind else { return }
        let detail = [draft.kindWarning(for: id, to: kind), lostPlaceholders(of: id, to: kind)].compactMap(\.self).joined(separator: " ")
        if detail.isEmpty { change(id, to: kind) } else { question = .change(id, kind, detail: detail) }
    }

    /// The placeholders that would have no field, once theirs isn't for pictures.
    private func lostPlaceholders(of id: FieldID, to kind: FieldKind) -> String? {
        guard draft.field(id)?.kind == .picture, kind != .picture else { return nil }
        let places = draft.uses(of: id).compactMap { use in if case .placeholder = use { use.place } else { nil } }
        let named = places.count > 3 ? Array(places.prefix(2)) + ["\((places.count - 2).formatted()) more places"] : places
        return places.isEmpty ? nil : "It’s used by \(named.formatted(.list(type: .and))), which will be left without a field."
    }

    private func change(_ id: FieldID, to kind: FieldKind) {
        draft.setKind(kind, of: id)
        unread[id] = nil
    }

    func setSerial(_ id: FieldID, _ edit: (inout SerialFormat) -> Void) {
        guard var serial = draft.field(id)?.serial else { return }
        edit(&serial)
        draft.setSerial(serial, of: id)
    }

    func setFormula(_ formula: FieldFormula, of id: FieldID) { draft.setFormula(formula, of: id) }
    func setFormat(_ format: String?, of id: FieldID) { draft.setFormat(format, of: id) }
    func setNumbered(_ on: Bool, _ id: FieldID) { draft.setNumbered(on, id) }

    /// Does what was asked about, or with false, leaves things as they are.
    func answer(_ yes: Bool) {
        let asked = question
        question = nil
        guard yes else { return }
        switch asked {
        case let .delete(id, _)?: delete(id)
        case let .change(id, kind, _)?: change(id, to: kind)
        case nil: break
        }
    }

    // MARK: What it says about a field

    /// What the card shows for a field, for the person the examples are about.
    func example(of field: DataField) -> String {
        let data = draft.data
        return data.displayValue(of: field, in: person ?? data.exampleRecord(), format: field.format)
    }

    /// Where the field is used, and how many records have a value for it.
    func summary(of field: DataField) -> String {
        let uses = draft.uses(of: field.id)
        let places = uses.count > 3 ? uses.prefix(2).map(\.place) + ["\(uses.count - 2) more places"] : uses.map(\.place)
        var sentences = [uses.isEmpty ? "Not used on the card yet." : "Used by \(places.formatted(.list(type: .and)))."]
        if recordCount > 0, field.kind != .computed {
            let count = keptCount(of: field), what = field.kind == .picture ? "a picture" : "a value"
            sentences.append(count == recordCount ? "Every record has \(what)."
                : "\(count.formatted()) of \(recordCount.formatted()) records \(count == 1 ? "has" : "have") \(what).")
        }
        return sentences.joined(separator: " ")
    }

    /// How many records would be left without a serial number.
    func unnumberedCount(of id: FieldID) -> Int {
        let hadValues = draft.design.data.field(id: id)?.kind.isTyped == true
        return hadValues ? recordCount - filledCount(of: id) : recordCount
    }

    /// How many records will have something for the field: none once it's been made one for pictures, or from one, as what they
    /// had goes then.
    private func keptCount(of field: DataField) -> Int {
        let wasPicture = draft.design.data.field(id: field.id)?.kind == .picture
        return wasPicture == (field.kind == .picture) ? filledCount(of: field.id) : 0
    }

    func filledCount(of id: FieldID) -> Int {
        if let count = filled[id] { return count }
        let count = draft.filledCount(of: id)
        filled[id] = count
        return count
    }

    /// Records whose values don't fit the kind the field was just made: "3 values aren’t dates".
    func unreadNote(for field: DataField) -> String? {
        guard draft.design.data.field(id: field.id)?.kind != field.kind else { return nil }
        let count = unread[field.id] ?? draft.unreadCount(of: field.id)
        unread[field.id] = count
        guard count > 0 else { return nil }
        let what = field.kind == .date ? (count == 1 ? "a date" : "dates") : (count == 1 ? "a number" : "numbers")
        return count == 1 ? "1 record’s value isn’t \(what). It’s kept as it was typed." : "\(count.formatted()) records’ values aren’t \(what). They’re kept as they were typed."
    }
}
