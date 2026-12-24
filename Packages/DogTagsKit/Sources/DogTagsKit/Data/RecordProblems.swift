import Foundation

/// Something about a record that would print wrong.
public struct RecordProblem: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A barcode that can't be made of the record's value.
        case barcode(BarcodeError)
        /// No picture for a placeholder, or one whose file the badge has lost.
        case missingPicture
        /// A field shown on the card is empty.
        case emptyField(FieldID)
        /// Text that doesn't fit its box, even at its smallest size.
        case textOverflows
        /// A name in braces that isn't a field's, which prints as it's typed: "{Full Nmae}".
        case unknownField(String)
        /// A field shown on the card has a formula this version of DogTags doesn't know, so it's blank.
        case unknownFormula(FieldID)
        /// The layer's rule is one this version of DogTags doesn't know, so the layer is left out.
        case unknownRule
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
    /// passed over, and so are ones that are never printed. With the badge's `assets`, a person's picture that isn't among
    /// them (a damaged file's) is found too.
    public func problems(for record: BadgeRecord, on sides: [SideKind]? = nil, context: ValueContext = ValueContext(),
                         assets: AssetStore? = nil) -> [RecordProblem] {
        var finder = ProblemFinder(data: data, record: record, context: context, assets: assets)
        for side in self.sides where sides?.contains(side) ?? true { finder.look(through: self[side].layers, on: side) }
        return finder.problems
    }
}

struct ProblemFinder {
    let data: BadgeData
    let context: ValueContext
    let merger: RecordMerger
    let assets: AssetStore?
    var problems: [RecordProblem] = []
    /// Worked out when there's a problem to name it in.
    private lazy var title = data.title(of: merger.record, context: context)

    init(data: BadgeData, record: BadgeRecord, context: ValueContext, assets: AssetStore? = nil) {
        self.data = data
        self.context = context
        self.assets = assets
        merger = RecordMerger(data, record: record, context: context)
    }

    mutating func look(through layers: [Layer], on side: SideKind) {
        for layer in layers where !layer.isHidden && layer.channel != .previewOnly {
            if let rule = layer.rule {
                let verdict = rule.verdict(by: merger.text)
                if verdict == nil {
                    let message = "“\(layer.name.shortened(to: 40))” is left off \(title)’s badge: this version of DogTags doesn’t know when it shows."
                    add(.unknownRule, message, layer, side)
                }
                guard verdict == true else { continue }
            }
            switch layer.content {
            case let .group(group): look(through: group.layers, on: side)
            case let .text(text): check(text, of: layer, on: side)
            case let .barcode(barcode): check(barcode, of: layer, on: side)
            case let .placeholder(placeholder):
                // Merging makes a picture of a placeholder that has one.
                if let image = merger.merged(layer).image {
                    if let assets, assets[image.asset] == nil { addMissingPicture(placeholder, isLost: true, of: layer, on: side) }
                } else {
                    addMissingPicture(placeholder, isLost: false, of: layer, on: side)
                }
            case .image, .shape: break
            }
        }
    }

    /// Finds the names in braces that aren't fields', in a layer's text or in the computed fields it shows, and with
    /// `includingEmpty`, the fields that are empty.
    private mutating func checkTokens(in text: String, includingEmpty: Bool, of layer: Layer, on side: SideKind) {
        let index = merger.text.index
        var seen = Set<Int>(), unknown = Set<String>(), unworkable = Set<Int>()
        func noteUnknown(in text: String) -> [String] {
            FieldTokens.tokens(in: text).filter { index.index(named: $0.name) == nil && Self.isMeantAsField($0.name) }
                .map(\.name).filter { unknown.insert(BadgeData.key(for: $0)).inserted }
        }
        var strays = noteUnknown(in: text)
        for token in FieldTokens.tokens(in: text) {
            guard let place = index.index(named: token.name), seen.insert(place).inserted else { continue }
            let field = index.fields[place]
            if field.kind == .computed {
                for step in index.steps(for: place) {
                    if case let .combined(text)? = index.fields[step].formula { strays += noteUnknown(in: text) }
                }
            }
            let causes = merger.text.unknownFormulas(of: place)
            for cause in causes where unworkable.insert(cause).inserted {
                let field = index.fields[cause]
                add(.unknownFormula(field.id), "\(title)’s \(field.name) is blank: this version of DogTags can’t work it out.", layer, side)
            }
            guard causes.isEmpty else { continue }
            // A picture's field has no text for anyone, so it says nothing about this record.
            if includingEmpty, field.kind != .picture, merger.text.isBlank(place) {
                add(.emptyField(field.id), "\(title)’s \(field.name) is empty.", layer, side)
            }
        }
        for name in strays {
            let name = name.shortened(to: 40)
            add(.unknownField(name), "\(title)’s badge has “{\(name)}” in it, but there’s no field with that name.", layer, side)
        }
    }

    /// Whether braces are round what could be a field's name, and not a piece of data for a machine to read: {"site":4}.
    private static func isMeantAsField(_ name: String) -> Bool { !name.contains("\"") }

    private mutating func check(_ text: TextContent, of layer: Layer, on side: SideKind) {
        checkTokens(in: text.string, includingEmpty: true, of: layer, on: side)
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
            // It scans, but as "E-" for everyone without a number.
            checkTokens(in: barcode.value, includingEmpty: true, of: layer, on: side)
        } catch {
            checkTokens(in: barcode.value, includingEmpty: false, of: layer, on: side)
            let error = error as? BarcodeError ?? .unsupportedCharacters(value.shortened(to: 40), barcode.symbology)
            let message = switch error {
            case .empty: "\(title)’s \(barcode.symbology.title) has no value."
            default: "\(title)’s barcode can’t be made. \(error.localizedDescription)"
            }
            add(.barcode(error), message, layer, side)
        }
    }

    private mutating func addMissingPicture(_ placeholder: PlaceholderContent, isLost: Bool, of layer: Layer, on side: SideKind) {
        let picture = placeholder.kind == .photo ? "photo" : "signature"
        let hasField = placeholder.field.flatMap(data.field(id:))?.kind == .picture
        let message = if isLost {
            "\(title)’s \(picture) is missing from the badge’s file."
        } else if hasField {
            "\(title) has no \(picture)."
        } else {
            "\(title)’s \(picture) can’t show: no field is chosen for it."
        }
        add(.missingPicture, message, layer, side)
    }

    private mutating func add(_ kind: RecordProblem.Kind, _ message: String, _ layer: Layer, _ side: SideKind) {
        problems.append(RecordProblem(record: merger.record.id, side: side, layer: layer.id, kind: kind, message: message))
    }
}
