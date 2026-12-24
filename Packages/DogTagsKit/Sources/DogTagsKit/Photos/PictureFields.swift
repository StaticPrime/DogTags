import CoreGraphics
import Foundation

/// How a badge shows a picture field: as a photo or a signature, in what proportions, and cut to what shape.
public struct PictureUse: Hashable, Sendable {
    public var kind: PlaceholderKind
    /// The width of the place on the card divided by its height.
    public var aspect: Double
    public var mask: MaskShape
    /// For a rounded-rectangle mask, the corner radius as a fraction of the place's width.
    public var cornerFraction: Double

    public init(kind: PlaceholderKind, aspect: Double? = nil, mask: MaskShape = .none, cornerFraction: Double = 0) {
        self.kind = kind
        self.aspect = PhotoCrop.usable(aspect ?? (kind == .photo ? PhotoCrop.usualAspect : 3))
        self.mask = mask
        self.cornerFraction = cornerFraction
    }

    init(_ placeholder: PlaceholderContent, placement: Placement) {
        self.init(kind: placeholder.kind, aspect: placement.width / placement.height, mask: placeholder.mask,
                  cornerFraction: placement.width > 0 ? min(max(placeholder.maskCornerRadius / placement.width, 0), 0.5) : 0)
    }

    /// The proportions to crop a picture of this size to. A photo fills its place, so it's cropped to the place's; a signature
    /// is shown whole, so its own are kept.
    public func cropAspect(for size: CGSize) -> Double {
        kind == .photo ? aspect : PhotoCrop.usable(size.width / max(size.height, 1))
    }

    /// The part of a picture to show: a photo's best crop, or all of a signature.
    public func crop(for faces: [FaceMeasure], in size: CGSize) -> Rect {
        kind == .photo ? PhotoCrop.best(for: faces, in: size, aspect: aspect) : .unit
    }
}

/// Where a picture goes in a record: a field the badge has, or one to add for it.
public enum PictureDestination: Hashable, Sendable {
    case field(FieldID)
    case newField(PlaceholderKind)
}

extension BadgeDesign {
    /// How the card shows a picture field: by the first placeholder for it, front before back. A field nothing shows yet is a
    /// signature if its name says so, and otherwise a photo.
    public func pictureUse(of field: FieldID) -> PictureUse {
        if let shown = firstPlaceholder(where: { $0.field == field }) { return shown }
        return PictureUse(kind: data.field(id: field)?.name.localizedCaseInsensitiveContains("signature") == true ? .signature : .photo)
    }

    /// How the card would show a destination's pictures.
    public func pictureUse(of destination: PictureDestination) -> PictureUse {
        switch destination {
        case let .field(id): pictureUse(of: id)
        // A new field goes to the placeholders waiting for one.
        case let .newField(kind): firstPlaceholder { $0.field == nil && $0.kind == kind } ?? PictureUse(kind: kind)
        }
    }

    private func firstPlaceholder(where matches: (PlaceholderContent) -> Bool) -> PictureUse? {
        for side in sides {
            for layer in self[side].allLayers {
                if let placeholder = layer.placeholder, matches(placeholder) { return PictureUse(placeholder, placement: layer.placement) }
            }
        }
        return nil
    }

    /// Where a photo or signature can go, the likeliest first: the badge's picture fields of that kind, or if it has none, a
    /// new one; then its other picture fields.
    public func pictureDestinations(for kind: PlaceholderKind) -> [PictureDestination] {
        let fields = data.fields.filter { $0.kind == .picture }
        let fitting = fields.filter { pictureUse(of: $0.id).kind == kind }, others = fields.filter { !fitting.contains($0) }
        return (fitting.isEmpty ? [.newField(kind)] : fitting.map { .field($0.id) }) + others.map { .field($0.id) }
    }

    /// The name of a destination's field; for a new one, "Photo" or "Signature", with a number if that name is taken.
    public func pictureFieldName(of destination: PictureDestination) -> String {
        switch destination {
        case let .field(id): return data.field(id: id)?.name ?? "Picture"
        case let .newField(kind):
            guard data.field(named: kind.title) != nil else { return kind.title }
            // One more number than there are fields, so one of them is free.
            return (2...(data.fields.count + 2)).lazy.map { "\(kind.title) \($0)" }.first { data.field(named: $0) == nil } ?? kind.title
        }
    }

    /// The field for a destination. A new one is added first, and placeholders of its kind that show no field yet show it. Nil
    /// when the field is gone, or isn't for pictures.
    @discardableResult
    public mutating func addPictureField(for destination: PictureDestination) -> FieldID? {
        switch destination {
        case let .field(field):
            return data.field(id: field)?.kind == .picture ? field : nil
        case let .newField(kind):
            let field = DataField(name: pictureFieldName(of: destination), kind: .picture)
            data.fields.append(field)
            for side in sides {
                for layer in self[side].allLayers where layer.placeholder?.kind == kind && layer.placeholder?.field == nil {
                    self[side].updateLayer(id: layer.id) { $0.placeholder?.field = field.id }
                }
            }
            return field.id
        }
    }

    /// Puts a picture in a record, adding its field if it's a new one (see `addPictureField`). Returns the picture's field, or
    /// nil when the record or the field is gone.
    @discardableResult
    public mutating func setPicture(_ picture: RecordPicture, at destination: PictureDestination, in record: RecordID) -> FieldID? {
        guard let index = data.index(ofRecord: record), let id = addPictureField(for: destination) else { return nil }
        data.records[index].pictures[id] = picture
        return id
    }
}
