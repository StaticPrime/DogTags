import Foundation

// The layers that show each person's own data: barcodes and picture placeholders; and the rules that show or hide a layer.

// MARK: Barcodes

/// A barcode of a value, which may name fields: "{ID Number}".
public struct BarcodeContent: Hashable, Sendable {
    public var symbology: Symbology
    /// What it encodes, with fields' tokens in it.
    public var value: String
    public var color: RGBAColor
    /// Behind the bars and the quiet zone round them; nil lets the card show through.
    public var background: RGBAColor?
    /// Whether the value is written under the bars, for the kinds that can (see `Symbology.canShowText`).
    public var showsText: Bool
    public var correction: ErrorCorrection
    /// Whether the clear space scanners need round the code is kept inside the layer's frame.
    public var includesQuietZone: Bool
    /// The key its value is signed with; nil for a code that isn't signed. Only two-dimensional kinds have room for a signature.
    public var signing: CodeSigning?

    public init(symbology: Symbology = .qr, value: String = "", color: RGBAColor = .black, background: RGBAColor? = .white,
                showsText: Bool = true, correction: ErrorCorrection = .medium, includesQuietZone: Bool = true, signing: CodeSigning? = nil) {
        self.symbology = symbology
        self.value = value
        self.color = color
        self.background = background
        self.showsText = showsText
        self.correction = correction
        self.includesQuietZone = includesQuietZone
        self.signing = signing
    }
}

/// The kinds of barcode DogTags makes.
public enum Symbology: String, Codable, CaseIterable, Sendable {
    case qr, dataMatrix, aztec, pdf417
    case code128, code39, code93, codabar, interleaved2of5
    case ean13, ean8, upcA, upcE

    public var title: String {
        switch self {
        case .qr: "QR Code"
        case .dataMatrix: "Data Matrix"
        case .aztec: "Aztec"
        case .pdf417: "PDF417"
        case .code128: "Code 128"
        case .code39: "Code 39"
        case .code93: "Code 93"
        case .codabar: "Codabar"
        case .interleaved2of5: "Interleaved 2 of 5"
        case .ean13: "EAN-13"
        case .ean8: "EAN-8"
        case .upcA: "UPC-A"
        case .upcE: "UPC-E"
        }
    }

    /// Whether it's made of squares (or stacked rows) rather than one row of bars.
    public var isTwoDimensional: Bool {
        switch self {
        case .qr, .dataMatrix, .aztec, .pdf417: true
        default: false
        }
    }

    /// Whether its value can be written under it.
    public var canShowText: Bool { !isTwoDimensional }

    /// Whether how much damage it can stand is up to the person (see `ErrorCorrection`).
    public var hasCorrection: Bool { self == .qr || self == .aztec || self == .pdf417 }
}

/// How much of a code can be scratched or covered and still scan; more makes a denser code.
public enum ErrorCorrection: String, Codable, CaseIterable, Sendable {
    case low, medium, high, highest

    public var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .highest: "Highest"
        }
    }
}

// MARK: Placeholders

/// The place on the card for each person's own picture. Merging a record puts the person's picture here.
public struct PlaceholderContent: Hashable, Sendable {
    public var kind: PlaceholderKind
    /// The picture field it shows; nil until one is chosen.
    public var field: FieldID?
    public var scaling: ImageScaling
    public var mask: MaskShape
    /// For a rounded-rectangle mask, the corner radius in millimeters.
    public var maskCornerRadius: Double
    /// How each person's picture is toned: a ghost image is a second, smaller placeholder of the same field with a look of its own.
    public var look: PictureLook

    public init(kind: PlaceholderKind = .photo, field: FieldID? = nil, scaling: ImageScaling? = nil, mask: MaskShape = .none,
                maskCornerRadius: Double = 3, look: PictureLook = .plain) {
        self.kind = kind
        self.field = field
        self.scaling = scaling ?? (kind == .photo ? .fill : .fit)
        self.mask = mask
        self.maskCornerRadius = maskCornerRadius
        self.look = look
    }
}

public enum PlaceholderKind: String, Codable, CaseIterable, Sendable {
    case photo, signature

    public var title: String { self == .photo ? "Photo" : "Signature" }
    public var symbolName: String { self == .photo ? "person.crop.rectangle" : "signature" }
}

// MARK: Rules

/// When a layer shows, by what's in a person's record: "Show when Department is Security". With no conditions it always
/// shows. A condition on a field the badge no longer has is passed over.
///
/// A file from a newer version can have conditions this one doesn't know. The layer is hidden from everyone they could make a
/// difference to, rather than shown to people it isn't for, and `BadgeDesign.problems` says so.
public struct VisibilityRule: Hashable, Sendable {
    public enum Match: String, Codable, CaseIterable, Sendable {
        case all, any

        public var title: String { self == .all ? "All" : "Any" }
    }

    public var match: Match {
        didSet { unknownParts["match"] = nil }
    }
    public var conditions: [RuleCondition]

    /// The conditions this version doesn't know, and the rule's other parts it doesn't, as the file has them.
    private(set) var unknownConditions: [UnknownCondition] = []
    private(set) var unknownParts: [String: JSONValue] = [:]

    /// Whether some of the rule is unknown to this version of DogTags. It's kept in the file until the layer gets another rule.
    public var hasUnknownParts: Bool { !unknownConditions.isEmpty || !unknownParts.isEmpty }

    /// Whether there's nothing to go by, so the layer always shows.
    var isEmpty: Bool { conditions.isEmpty && unknownConditions.isEmpty && unknownParts.keys.allSatisfy { $0 == "match" } }

    public init(match: Match = .all, conditions: [RuleCondition] = []) {
        self.match = match
        self.conditions = conditions
    }

    /// Lets go of a field the badge no longer has.
    mutating func remove(_ field: FieldID) {
        conditions.removeAll { $0.field == field }
        unknownConditions.removeAll { $0.field == field }
    }

    func uses(_ field: FieldID) -> Bool {
        conditions.contains { $0.field == field } || unknownConditions.contains { $0.field == field }
    }
}

/// A condition this version doesn't know, as the file has it, and the field it's on when that much can be read.
struct UnknownCondition: Hashable, Sendable {
    let field: FieldID?
    let value: JSONValue
}

public struct RuleCondition: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var field: FieldID
    public var test: RuleTest
    /// What the field is compared with; not used by the tests that need none (see `RuleTest.needsValue`). For a date or number
    /// field it's kept as the field's values are, so it means the same on every Mac (see `BadgeData.storedValue(from:kind:)`).
    public var value: String

    public init(id: UUID = UUID(), field: FieldID, test: RuleTest = .isNotEmpty, value: String = "") {
        self.id = id
        self.field = field
        self.test = test
        self.value = value
    }
}

/// How a condition compares. Text is compared without case or the spaces around it; numbers and dates by their value.
public enum RuleTest: String, Codable, CaseIterable, Sendable {
    case equals, doesNotEqual, contains, doesNotContain, beginsWith, endsWith, isLessThan, isGreaterThan, isEmpty, isNotEmpty

    public var title: String {
        switch self {
        case .equals: "is"
        case .doesNotEqual: "is not"
        case .contains: "contains"
        case .doesNotContain: "does not contain"
        case .beginsWith: "begins with"
        case .endsWith: "ends with"
        case .isLessThan: "is less than"
        case .isGreaterThan: "is greater than"
        case .isEmpty: "is empty"
        case .isNotEmpty: "is not empty"
        }
    }

    public var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }
}

// MARK: Reading and writing

extension BarcodeContent: Codable {
    private enum CodingKeys: String, CodingKey { case symbology, value, color, background, showsText, correction, includesQuietZone, signing }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // An unknown kind isn't guessed at: a code of another kind wouldn't scan where this one did. Nor is a signature that can't be read
        // passed over: the code would come out unsigned.
        self.init(symbology: try container.decode(Symbology.self, forKey: .symbology), value: container.decode(.value, or: ""),
                  color: container.decode(.color, or: .black), background: container.decode(.background, or: nil),
                  showsText: container.decode(.showsText, or: true), correction: container.decode(.correction, or: .medium),
                  includesQuietZone: container.decode(.includesQuietZone, or: true), signing: try container.decodeIfPresent(CodeSigning.self, forKey: .signing))
    }
}

extension PlaceholderContent: Codable {
    private enum CodingKeys: String, CodingKey { case kind, field, scaling, mask, maskCornerRadius, look }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: container.decode(.kind, or: .photo), field: container.decode(.field, or: nil),
                  scaling: container.decode(.scaling, or: nil), mask: container.decode(.mask, or: .none),
                  maskCornerRadius: container.decode(.maskCornerRadius, in: DecodingLimits.length, or: 3), look: container.decode(.look, or: .plain))
    }
}

extension VisibilityRule: Codable {
    private enum CodingKeys: String, CodingKey { case match, conditions }

    /// Never throws, since a layer without its rule would show to everyone.
    public init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: AnyKey.self) else {
            unknownParts["rule"] = try JSONValue(from: decoder)
            return
        }
        for key in container.allKeys {
            switch CodingKeys(stringValue: key.stringValue) {
            case .match?:
                if let match = try? container.decode(Match.self, forKey: key) { self.match = match } else { try keep(key, in: container) }
            case .conditions?:
                guard let kept = try? container.decode([KeptCondition].self, forKey: key) else {
                    try keep(key, in: container)
                    continue
                }
                for condition in kept {
                    switch condition {
                    case let .known(condition): conditions.append(condition)
                    case let .unknown(condition): unknownConditions.append(condition)
                    }
                }
            case nil: try keep(key, in: container)
            }
        }
    }

    private mutating func keep(_ key: AnyKey, in container: KeyedDecodingContainer<AnyKey>) throws {
        unknownParts[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(match, forKey: AnyKey(CodingKeys.match.rawValue))
        try container.encode(conditions.map(KeptCondition.known) + unknownConditions.map(KeptCondition.unknown),
                             forKey: AnyKey(CodingKeys.conditions.rawValue))
        for (name, value) in unknownParts where name != CodingKeys.conditions.rawValue || conditions.isEmpty {
            try container.encode(value, forKey: AnyKey(name))
        }
    }

    private enum KeptCondition: Codable {
        case known(RuleCondition)
        case unknown(UnknownCondition)

        private struct FieldProbe: Decodable { var field: FieldID? }

        init(from decoder: Decoder) throws {
            if let condition = try? RuleCondition(from: decoder) {
                self = .known(condition)
            } else {
                self = .unknown(UnknownCondition(field: (try? FieldProbe(from: decoder))?.field, value: try JSONValue(from: decoder)))
            }
        }

        func encode(to encoder: Encoder) throws {
            switch self {
            case let .known(condition): try condition.encode(to: encoder)
            case let .unknown(condition): try condition.value.encode(to: encoder)
            }
        }
    }
}

extension RuleCondition: Codable {
    private enum CodingKeys: String, CodingKey { case id, field, test, value }

    /// Throws for a condition with anything in it that can't be read, as a formula does.
    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(besides: CodingKeys.self)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), field: try container.decode(FieldID.self, forKey: .field),
                  test: try container.decode(RuleTest.self, forKey: .test),
                  value: try container.decodeIfPresent(String.self, forKey: .value) ?? "")
    }
}
