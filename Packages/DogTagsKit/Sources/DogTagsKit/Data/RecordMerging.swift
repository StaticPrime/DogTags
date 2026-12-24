import Foundation

extension BadgeDesign {
    /// PLACEHOLDER (data worker): the badge for one person. Tokens in text and barcodes become the record's values,
    /// placeholders become the record's pictures (one with no picture stays a placeholder), and layers whose rule says so are
    /// hidden. Layers keep their ids, places and order, and the result keeps the fields but no records. Everything that
    /// draws a badge draws this.
    public func merged(with record: BadgeRecord, context: ValueContext = ValueContext()) -> BadgeDesign { self }

    /// PLACEHOLDER (data worker): the fields the design's layers use, in the fields' order: in tokens, barcodes, placeholders
    /// and rules, and through computed fields.
    public var usedFields: [DataField] { [] }

    /// PLACEHOLDER (data worker): the design with a field renamed everywhere it's named: the field itself, and tokens in text,
    /// barcodes and computed fields. Unchanged when the name is taken or can't be a field's.
    public func renamingField(_ id: FieldID, to name: String) -> BadgeDesign { self }

    /// PLACEHOLDER (data worker): the design with a field taken away, its values and pictures with it. Placeholders and rules
    /// let go of it; tokens naming it stay as they were typed.
    public func removingField(_ id: FieldID) -> BadgeDesign { self }
}

extension VisibilityRule {
    /// PLACEHOLDER (data worker): whether the rule shows its layer for a record.
    public func isMet(by record: BadgeRecord, in data: BadgeData, context: ValueContext = ValueContext()) -> Bool { true }
}

/// Something about a record that would print wrong.
public struct RecordProblem: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A barcode that can't be made of the record's value.
        case barcode(BarcodeError)
        /// No picture for a placeholder.
        case missingPicture
        /// A field shown on the card is empty.
        case emptyField(FieldID)
        /// Text that doesn't fit its box, even at its smallest size.
        case textOverflows
    }

    public var record: RecordID
    public var side: SideKind
    public var layer: LayerID
    public var kind: Kind
    /// A sentence for the print sheet: "Ana Silva has no photo."
    public var message: String

    public init(record: RecordID, side: SideKind, layer: LayerID, kind: Kind, message: String) {
        self.record = record
        self.side = side
        self.layer = layer
        self.kind = kind
        self.message = message
    }
}

extension BadgeDesign {
    /// PLACEHOLDER (data worker): what would print wrong for a record, on `sides` (all of them by default). Layers that are
    /// hidden for the record are passed over.
    public func problems(for record: BadgeRecord, on sides: [SideKind]? = nil, context: ValueContext = ValueContext()) -> [RecordProblem] { [] }
}
