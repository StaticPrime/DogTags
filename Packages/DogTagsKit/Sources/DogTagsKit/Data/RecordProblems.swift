import Foundation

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
    /// What would print wrong for a record, on `sides` (all of them by default). Layers that are hidden for the record are
    /// passed over, and so are ones that are never printed.
    public func problems(for record: BadgeRecord, on sides: [SideKind]? = nil, context: ValueContext = ValueContext()) -> [RecordProblem] {
        var finder = ProblemFinder(data: data, record: record, context: context)
        for side in self.sides where sides?.contains(side) ?? true { finder.look(through: self[side].layers, on: side) }
        return finder.problems
    }
}

struct ProblemFinder {
    let data: BadgeData
    let context: ValueContext
    let merger: RecordMerger
    var problems: [RecordProblem] = []
    /// Worked out when there's a problem to name it in.
    private lazy var title = data.title(of: merger.record, context: context)

    init(data: BadgeData, record: BadgeRecord, context: ValueContext) {
        self.data = data
        self.context = context
        merger = RecordMerger(data, record: record, context: context)
    }

    mutating func look(through layers: [Layer], on side: SideKind) {
        for layer in layers where !layer.isHidden && layer.channel != .previewOnly {
            if let rule = layer.rule, !rule.isMet(by: merger.text) { continue }
            switch layer.content {
            case let .group(group): look(through: group.layers, on: side)
            case let .text(text): check(text, of: layer, on: side)
            case let .barcode(barcode): check(barcode, of: layer, on: side)
            case let .placeholder(placeholder):
                // Merging makes a picture of a placeholder that has one.
                if merger.merged(layer).kind == .placeholder { addMissingPicture(placeholder, of: layer, on: side) }
            case .image, .shape: break
            }
        }
    }

    private mutating func check(_ text: TextContent, of layer: Layer, on side: SideKind) {
        var seen = Set<Int>()
        for token in FieldTokens.tokens(in: text.string) {
            // A picture's field has no text for anyone, so it says nothing about this record.
            guard let index = merger.text.index.index(named: token.name), seen.insert(index).inserted,
                  merger.text.index.fields[index].kind != .picture, merger.text.value(index).trimmed.isEmpty else { continue }
            let field = merger.text.index.fields[index]
            add(.emptyField(field.id), "\(title)’s \(field.name) is empty.", layer, side)
        }
        var merged = text
        merged.string = merger.text.merge(text.string)
        if !Self.fits(merged, in: layer.placement) {
            add(.textOverflows, "\(title)’s text doesn’t fit: “\(merged.displayString.shortened(to: 40))”.", layer, side)
        }
    }

    /// Whether text fits its box at the size it's drawn at (`CardRenderer.fittedFontSize`), which for text that shrinks is its
    /// smallest when no other does. So there are only two sizes to try. They're laid out here, not through the cache the
    /// canvas draws from: thousands of records' texts would push the card's own out of it.
    static func fits(_ text: TextContent, in placement: Placement) -> Bool {
        guard !text.displayString.trimmed.isEmpty else { return true }
        guard placement.width.isFinite, placement.height.isFinite else { return false }
        let width = max(placement.width, 0) * Units.pointsPerMillimeter, height = max(placement.height, 0) * Units.pointsPerMillimeter
        let size = text.font.size.isFinite && text.font.size > 0 ? text.font.size : FontSpec.default.size
        func fits(at size: Double) -> Bool {
            FontRequests.shared.one { RenderTextLayout(text, fontSize: size, width: width).fits(height: height) }
        }
        if fits(at: size) { return true }
        let smallest = max(text.minimumFontSize.isFinite ? text.minimumFontSize : 1, 1)
        return text.fit == .shrinkToFit && smallest < size && fits(at: smallest)
    }

    private mutating func check(_ barcode: BarcodeContent, of layer: Layer, on side: SideKind) {
        let value = merger.code.merge(barcode.value)
        do {
            _ = try BarcodeEncoder.encode(value, as: barcode.symbology, correction: barcode.correction)
        } catch {
            let error = error as? BarcodeError ?? .unsupportedCharacters(value.shortened(to: 40), barcode.symbology)
            let message = switch error {
            case .empty: "\(title)’s \(barcode.symbology.title) has no value."
            default: "\(title)’s barcode can’t be made. \(error.localizedDescription)"
            }
            add(.barcode(error), message, layer, side)
        }
    }

    private mutating func addMissingPicture(_ placeholder: PlaceholderContent, of layer: Layer, on side: SideKind) {
        let picture = placeholder.kind == .photo ? "photo" : "signature"
        let hasField = placeholder.field.flatMap(data.field(id:))?.kind == .picture
        add(.missingPicture, hasField ? "\(title) has no \(picture)." : "\(title)’s \(picture) can’t show: no field is chosen for it.", layer, side)
    }

    private mutating func add(_ kind: RecordProblem.Kind, _ message: String, _ layer: Layer, _ side: SideKind) {
        problems.append(RecordProblem(record: merger.record.id, side: side, layer: layer.id, kind: kind, message: message))
    }
}
