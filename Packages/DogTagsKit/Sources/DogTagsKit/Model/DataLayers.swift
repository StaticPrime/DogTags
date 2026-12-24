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

    public init(symbology: Symbology = .qr, value: String = "", color: RGBAColor = .black, background: RGBAColor? = .white,
                showsText: Bool = true, correction: ErrorCorrection = .medium, includesQuietZone: Bool = true) {
        self.symbology = symbology
        self.value = value
        self.color = color
        self.background = background
        self.showsText = showsText
        self.correction = correction
        self.includesQuietZone = includesQuietZone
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

    public init(kind: PlaceholderKind = .photo, field: FieldID? = nil, scaling: ImageScaling? = nil, mask: MaskShape = .none,
                maskCornerRadius: Double = 3) {
        self.kind = kind
        self.field = field
        self.scaling = scaling ?? (kind == .photo ? .fill : .fit)
        self.mask = mask
        self.maskCornerRadius = maskCornerRadius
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
public struct VisibilityRule: Hashable, Sendable {
    public enum Match: String, Codable, CaseIterable, Sendable {
        case all, any

        public var title: String { self == .all ? "All" : "Any" }
    }

    public var match: Match
    public var conditions: [RuleCondition]

    public init(match: Match = .all, conditions: [RuleCondition] = []) {
        self.match = match
        self.conditions = conditions
    }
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
    private enum CodingKeys: String, CodingKey { case symbology, value, color, background, showsText, correction, includesQuietZone }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // An unknown kind isn't guessed at: a code of another kind wouldn't scan where this one did.
        self.init(symbology: try container.decode(Symbology.self, forKey: .symbology), value: container.decode(.value, or: ""),
                  color: container.decode(.color, or: .black), background: container.decode(.background, or: nil),
                  showsText: container.decode(.showsText, or: true), correction: container.decode(.correction, or: .medium),
                  includesQuietZone: container.decode(.includesQuietZone, or: true))
    }
}

extension PlaceholderContent: Codable {
    private enum CodingKeys: String, CodingKey { case kind, field, scaling, mask, maskCornerRadius }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: container.decode(.kind, or: .photo), field: container.decode(.field, or: nil),
                  scaling: container.decode(.scaling, or: nil), mask: container.decode(.mask, or: .none),
                  maskCornerRadius: container.decode(.maskCornerRadius, in: DecodingLimits.length, or: 3))
    }
}

extension VisibilityRule: Codable {
    private enum CodingKeys: String, CodingKey { case match, conditions }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(match: container.decode(.match, or: .all), conditions: container.decodeLossyArray(.conditions))
    }
}

extension RuleCondition: Codable {
    private enum CodingKeys: String, CodingKey { case id, field, test, value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), field: try container.decode(FieldID.self, forKey: .field),
                  test: try container.decode(RuleTest.self, forKey: .test), value: container.decode(.value, or: ""))
    }
}
