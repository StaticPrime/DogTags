import AppKit
import DogTagsKit

/// The record a picture is for, and the fields it can go in.
struct PhotoTarget {
    struct Choice: Hashable {
        var destination: PictureDestination
        /// As it's listed: "Photo", or "New Field “Photo”".
        var title: String
        /// How the card shows the field's pictures.
        var use: PictureUse
    }

    let record: RecordID
    /// What to call the record: "Ana Silva".
    let recordTitle: String
    /// The likeliest first; never empty.
    let choices: [Choice]

    /// Whether to show which field is being used: when there's another, or the badge has none and gets a new one.
    var asksForField: Bool {
        if choices.count > 1 { return true }
        if case .newField = choices[0].destination { return true }
        return false
    }

    func use(of destination: PictureDestination) -> PictureUse {
        (choices.first { $0.destination == destination } ?? choices[0]).use
    }
}

extension DesignController {
    /// The record pictures go to: the one shown on the card, or else the one selected in the list.
    var photoRecord: BadgeRecord? {
        if let shownRecord { return shownRecord }
        guard state.selectedRecordIDs.count == 1, let id = state.selectedRecordIDs.first else { return nil }
        return data.record(id: id)
    }

    /// The field of the picture placeholder selected on the card, if that's what is selected.
    private var selectedPictureField: FieldID? { singleSelectedLayer?.placeholder?.field }

    /// Where a new photo or signature can go. With `field`, only there; otherwise the placeholder selected on the card comes first
    /// if it's of the same kind, or for a picture that could be of either, whatever kind it is. Nil when there's no record to
    /// put it in.
    func photoTarget(for kind: PlaceholderKind, orEither: Bool = false, field: FieldID? = nil) -> PhotoTarget? {
        guard let record = photoRecord else { return nil }
        let design = design
        var destinations = design.pictureDestinations(for: kind)
        if let field, design.data.field(id: field)?.kind == .picture {
            destinations = [.field(field)]
        } else if let selected = selectedPictureField, let index = destinations.firstIndex(of: .field(selected)),
                  orEither || design.pictureUse(of: selected).kind == kind {
            destinations.insert(destinations.remove(at: index), at: 0)
        }
        let choices = destinations.map { destination in
            let name = design.pictureFieldName(of: destination), isNew = if case .newField = destination { true } else { false }
            return PhotoTarget.Choice(destination: destination, title: isNew ? "New Field “\(name)”" : name, use: design.pictureUse(of: destination))
        }
        return PhotoTarget(record: record.id, recordTitle: design.data.title(of: record), choices: choices)
    }

    /// The picture fields the record has a picture in, the one selected on the card first.
    func filledPictureFields(in record: BadgeRecord) -> [DataField] {
        let filled = data.fields.filter { $0.kind == .picture && record.pictures[$0.id] != nil }
        guard let selected = selectedPictureField, let index = filled.firstIndex(where: { $0.id == selected }) else { return filled }
        return [filled[index]] + filled.filter { $0.id != selected }
    }

    /// Puts a picture whose bytes are already kept in a record, as one undo step (with the field, if it's a new one). False when
    /// the record or the field has gone since the picture was asked for.
    @discardableResult
    func keepPicture(_ picture: RecordPicture, at destination: PictureDestination, in record: RecordID, actionName: String) -> Bool {
        guard data.record(id: record) != nil else { return false }
        switch destination {
        case let .field(field):
            guard data.field(id: field)?.kind == .picture else { return false }
            setPicture(picture, for: field, in: record, actionName: actionName)
        case .newField:
            perform(actionName, update: [.data, .content]) { $0.setPicture(picture, at: destination, in: record) }
        }
        return true
    }

    /// Keeps a new photo's bytes and puts it in a record, as one undo step.
    @discardableResult
    func keepPhoto(_ photo: ImportedPhoto, at destination: PictureDestination, in record: RecordID, actionName: String) -> Bool {
        keepPicture(photo.picture(asset: addAsset(photo.data, fileExtension: photo.fileExtension)), at: destination, in: record,
                    actionName: actionName)
    }
}
