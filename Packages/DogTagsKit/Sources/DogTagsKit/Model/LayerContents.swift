import CoreGraphics
import Foundation

// MARK: Text

/// Text in a box. One style for the whole box, as badge text (a name, a title, an ID number) usually is.
public struct TextContent: Hashable, Sendable {
    public var string: String
    public var font: FontSpec
    public var color: RGBAColor
    public var alignment: TextAlignment
    public var verticalAlignment: VerticalAlignment
    /// What happens when the text doesn't fit its box.
    public var fit: TextFit
    /// The smallest size, in points, that shrinking to fit goes down to.
    public var minimumFontSize: Double
    /// A multiple of the font's own line height.
    public var lineSpacing: Double
    /// Points added between letters (negative brings them closer).
    public var letterSpacing: Double
    public var textCase: TextCase
    public var isUnderlined: Bool
    /// An outline around the letters.
    public var outline: Stroke?

    public init(string: String, font: FontSpec = .default, color: RGBAColor = .black, alignment: TextAlignment = .center,
                verticalAlignment: VerticalAlignment = .middle, fit: TextFit = .shrinkToFit, minimumFontSize: Double = 5,
                lineSpacing: Double = 1, letterSpacing: Double = 0, textCase: TextCase = .asTyped,
                isUnderlined: Bool = false, outline: Stroke? = nil) {
        self.string = string
        self.font = font
        self.color = color
        self.alignment = alignment
        self.verticalAlignment = verticalAlignment
        self.fit = fit
        self.minimumFontSize = minimumFontSize
        self.lineSpacing = lineSpacing
        self.letterSpacing = letterSpacing
        self.textCase = textCase
        self.isUnderlined = isUnderlined
        self.outline = outline
    }

    /// The string as it's drawn, after its case is applied.
    public var displayString: String {
        switch textCase {
        case .asTyped: string
        case .uppercase: string.uppercased()
        case .lowercase: string.lowercased()
        }
    }
}

/// A typeface and size. The face is kept by its PostScript name, the font's own name for it; the family is shown in
/// menus and stands in if the face isn't on this Mac.
public struct FontSpec: Hashable, Sendable {
    /// "HelveticaNeue-Bold".
    public var name: String
    /// "Helvetica Neue".
    public var family: String
    /// In points.
    public var size: Double

    public init(name: String, family: String, size: Double) {
        self.name = name
        self.family = family
        self.size = size
    }

    public static let `default` = FontSpec(name: "HelveticaNeue", family: "Helvetica Neue", size: 12)
    public static let bold = FontSpec(name: "HelveticaNeue-Bold", family: "Helvetica Neue", size: 12)

    public func withSize(_ size: Double) -> FontSpec { FontSpec(name: name, family: family, size: size) }
}

public enum TextAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right, justified
}

public enum VerticalAlignment: String, Codable, CaseIterable, Sendable {
    case top, middle, bottom
}

public enum TextFit: String, Codable, CaseIterable, Sendable {
    /// Text that doesn't fit runs past the bottom of its box.
    case none
    /// The type gets smaller until the text fits, down to the minimum size: long names still fit their line.
    case shrinkToFit

    public var title: String { self == .none ? "Don’t Fit" : "Shrink to Fit" }
}

public enum TextCase: String, Codable, CaseIterable, Sendable {
    case asTyped, uppercase, lowercase

    public var title: String {
        switch self {
        case .asTyped: "As Typed"
        case .uppercase: "UPPERCASE"
        case .lowercase: "lowercase"
        }
    }
}

// MARK: Images

/// A file kept inside a design: its SHA-256 and its extension, "3a7bd3…e1.png". The same picture is kept once however
/// often it's used.
public struct AssetID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// "png", "jpg", "pdf"…
    public var fileExtension: String { (rawValue as NSString).pathExtension.lowercased() }
    public var description: String { rawValue }
}

/// A picture: a photo, a logo, artwork.
public struct ImageContent: Hashable, Sendable {
    public var asset: AssetID
    /// How the picture fills its frame.
    public var scaling: ImageScaling
    /// The part of the picture shown, as fractions of its width and height (all of it is 0, 0, 1, 1).
    public var crop: Rect
    /// A shape the picture is cut to.
    public var mask: MaskShape
    /// For a rounded-rectangle mask, the corner radius in millimeters.
    public var maskCornerRadius: Double
    /// The picture's own size in pixels (for a PDF, in points), for its proportions.
    public var pixelWidth: Double
    public var pixelHeight: Double
    /// The name of the file it came from, if it came from one.
    public var originalName: String?
    /// How it's toned.
    public var look: PictureLook

    public init(asset: AssetID, pixelWidth: Double, pixelHeight: Double, scaling: ImageScaling = .fill, crop: Rect = .unit,
                mask: MaskShape = .none, maskCornerRadius: Double = 3, originalName: String? = nil, look: PictureLook = .plain) {
        self.asset = asset
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scaling = scaling
        self.crop = crop
        self.mask = mask
        self.maskCornerRadius = maskCornerRadius
        self.originalName = originalName
        self.look = look
    }

    /// Width over height of the shown part of the picture.
    public var aspectRatio: Double {
        let width = pixelWidth * crop.width, height = pixelHeight * crop.height
        return height > 0 ? width / height : 1
    }
}

public enum ImageScaling: String, Codable, CaseIterable, Sendable {
    /// Covers the frame, cutting off what overflows.
    case fill
    /// All of it shows, inside the frame.
    case fit
    /// Stretched to the frame's proportions.
    case stretch

    public var title: String {
        switch self {
        case .fill: "Fill"
        case .fit: "Fit"
        case .stretch: "Stretch"
        }
    }
}

public enum MaskShape: String, Codable, CaseIterable, Sendable {
    case none, ellipse, roundedRectangle

    public var title: String {
        switch self {
        case .none: "None"
        case .ellipse: "Oval"
        case .roundedRectangle: "Rounded Rectangle"
        }
    }
}

// MARK: Shapes

public enum ShapeKind: String, Codable, CaseIterable, Sendable {
    case rectangle, roundedRectangle, ellipse, line, triangle, star, polygon

    public var title: String {
        switch self {
        case .rectangle: "Rectangle"
        case .roundedRectangle: "Rounded Rectangle"
        case .ellipse: "Oval"
        case .line: "Line"
        case .triangle: "Triangle"
        case .star: "Star"
        case .polygon: "Polygon"
        }
    }

    public var symbolName: String {
        switch self {
        case .rectangle: "rectangle"
        case .roundedRectangle: "rectangle.roundedtop"
        case .ellipse: "oval"
        case .line: "line.diagonal"
        case .triangle: "triangle"
        case .star: "star"
        case .polygon: "pentagon"
        }
    }
}

/// A shape, filled and outlined. A line runs across the middle of its frame, from left to right; turn the layer to
/// angle it.
public struct ShapeContent: Hashable, Sendable {
    public var kind: ShapeKind
    public var fill: Fill
    public var stroke: Stroke?
    /// For a rounded rectangle, in millimeters.
    public var cornerRadius: Double
    /// Points of a star, or sides of a polygon.
    public var sides: Int

    public init(kind: ShapeKind, fill: Fill = .solid(RGBAColor(white: 0.85)), stroke: Stroke? = nil,
                cornerRadius: Double = 2, sides: Int = 5) {
        self.kind = kind
        self.fill = fill
        self.stroke = stroke
        self.cornerRadius = cornerRadius
        self.sides = sides
    }
}

// MARK: Reading and writing

extension FontSpec: Codable {
    private enum CodingKeys: String, CodingKey { case name, family, size }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = container.decode(.name, or: FontSpec.default.name)
        family = container.decode(.family, or: FontSpec.default.family)
        size = container.decode(.size, in: DecodingLimits.typeSize, or: 12)
    }
}

extension TextContent: Codable {
    private enum CodingKeys: String, CodingKey {
        case string, font, color, alignment, verticalAlignment, fit, minimumFontSize, lineSpacing, letterSpacing, textCase
        case isUnderlined, outline
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        string = container.decode(.string, or: "")
        font = container.decode(.font, or: .default)
        color = container.decode(.color, or: .black)
        alignment = container.decode(.alignment, or: .center)
        verticalAlignment = container.decode(.verticalAlignment, or: .middle)
        fit = container.decode(.fit, or: .shrinkToFit)
        minimumFontSize = container.decode(.minimumFontSize, in: DecodingLimits.typeSize, or: 5)
        lineSpacing = container.decode(.lineSpacing, in: DecodingLimits.lineSpacing, or: 1)
        letterSpacing = container.decode(.letterSpacing, in: DecodingLimits.offset, or: 0)
        textCase = container.decode(.textCase, or: .asTyped)
        isUnderlined = container.decode(.isUnderlined, or: false)
        outline = container.decode(.outline, or: nil)
    }
}

extension ImageContent: Codable {
    private enum CodingKeys: String, CodingKey {
        case asset, scaling, crop, mask, maskCornerRadius, pixelWidth, pixelHeight, originalName, look
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        asset = try container.decode(AssetID.self, forKey: .asset)
        scaling = container.decode(.scaling, or: .fill)
        crop = DecodingLimits.clamp(container.decode(.crop, or: .unit), position: DecodingLimits.fraction,
                                    size: DecodingLimits.fraction)
        mask = container.decode(.mask, or: .none)
        maskCornerRadius = container.decode(.maskCornerRadius, in: DecodingLimits.length, or: 3)
        pixelWidth = container.decode(.pixelWidth, in: DecodingLimits.pixels, or: 1)
        pixelHeight = container.decode(.pixelHeight, in: DecodingLimits.pixels, or: 1)
        originalName = container.decode(.originalName, or: nil)
        look = container.decode(.look, or: .plain)
    }
}

extension ShapeContent: Codable {
    private enum CodingKeys: String, CodingKey { case kind, fill, stroke, cornerRadius, sides }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = container.decode(.kind, or: .rectangle)
        fill = container.decode(.fill, or: .none)
        stroke = container.decode(.stroke, or: nil)
        cornerRadius = container.decode(.cornerRadius, in: DecodingLimits.length, or: 2)
        sides = min(max(container.decode(.sides, or: 5), 3), 64)
    }
}
