import Foundation

/// What paints the inside of a shape or a side's background.
public enum Fill: Hashable, Sendable {
    case none
    case solid(RGBAColor)
    case linearGradient(Gradient)
    case radialGradient(Gradient)
    /// The look of a hologram.
    case iridescent(Iridescence)

    /// The color a swatch shows for this fill: the solid color, or a gradient's first stop.
    public var representativeColor: RGBAColor? {
        switch self {
        case .none: nil
        case let .solid(color): color
        case let .linearGradient(gradient), let .radialGradient(gradient): gradient.stops.first?.color
        case let .iridescent(iridescence): iridescence.representativeColor
        }
    }

    public var gradient: Gradient? {
        switch self {
        case let .linearGradient(gradient), let .radialGradient(gradient): gradient
        default: nil
        }
    }
}

/// Colors blending into one another across a shape.
public struct Gradient: Hashable, Sendable {
    /// At least two, in order of location.
    public var stops: [GradientStop]
    /// For a linear gradient, its direction in degrees: 0 runs left to right, 90 top to bottom.
    public var angle: Double
    /// For a radial gradient, its center as fractions of the shape's width and height (0.5, 0.5 is the middle).
    public var centerX: Double
    public var centerY: Double

    public init(stops: [GradientStop], angle: Double = 90, centerX: Double = 0.5, centerY: Double = 0.5) {
        self.stops = stops
        self.angle = angle
        self.centerX = centerX
        self.centerY = centerY
    }

    public init(from start: RGBAColor, to end: RGBAColor, angle: Double = 90) {
        self.init(stops: [GradientStop(color: start, location: 0), GradientStop(color: end, location: 1)], angle: angle)
    }
}

public struct GradientStop: Hashable, Sendable {
    public var color: RGBAColor
    /// From 0 (the start) to 1 (the end).
    public var location: Double

    public init(color: RGBAColor, location: Double) {
        self.color = color
        self.location = location
    }
}

/// An outline: around a shape, or around the letters of text.
public struct Stroke: Hashable, Sendable {
    public var color: RGBAColor
    /// In points.
    public var width: Double
    public var dash: DashStyle

    public init(color: RGBAColor, width: Double, dash: DashStyle = .solid) {
        self.color = color
        self.width = width
        self.dash = dash
    }
}

public enum DashStyle: String, Codable, CaseIterable, Sendable {
    case solid, dashed, dotted

    public var title: String {
        switch self {
        case .solid: "Solid"
        case .dashed: "Dashed"
        case .dotted: "Dotted"
        }
    }
}

/// A soft shadow under a layer.
public struct Shadow: Hashable, Sendable {
    public var color: RGBAColor
    /// Offsets and blur, in points; y runs down.
    public var offsetX: Double
    public var offsetY: Double
    public var blur: Double

    public init(color: RGBAColor = RGBAColor(white: 0, alpha: 0.4), offsetX: Double = 0, offsetY: Double = 1, blur: Double = 3) {
        self.color = color
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.blur = blur
    }
}

// MARK: Reading and writing

extension Fill: Codable {
    private enum CodingKeys: String, CodingKey { case type, color, gradient, iridescence }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "none": self = .none
        case "solid": self = .solid(try container.decode(RGBAColor.self, forKey: .color))
        case "linear": self = .linearGradient(try container.decode(Gradient.self, forKey: .gradient))
        case "radial": self = .radialGradient(try container.decode(Gradient.self, forKey: .gradient))
        case "iridescent": self = .iridescent(try container.decode(Iridescence.self, forKey: .iridescence))
        case let type: throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown fill \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode("none", forKey: .type)
        case let .solid(color):
            try container.encode("solid", forKey: .type)
            try container.encode(color, forKey: .color)
        case let .linearGradient(gradient):
            try container.encode("linear", forKey: .type)
            try container.encode(gradient, forKey: .gradient)
        case let .radialGradient(gradient):
            try container.encode("radial", forKey: .type)
            try container.encode(gradient, forKey: .gradient)
        case let .iridescent(iridescence):
            try container.encode("iridescent", forKey: .type)
            try container.encode(iridescence, forKey: .iridescence)
        }
    }
}

extension Gradient: Codable {
    private enum CodingKeys: String, CodingKey { case stops, angle, centerX, centerY }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stops = container.decodeLossyArray(.stops)
        if stops.isEmpty { stops = [GradientStop(color: .white, location: 0), GradientStop(color: .black, location: 1)] }
        angle = container.decodeAngle(.angle, or: 90)
        centerX = container.decode(.centerX, in: DecodingLimits.fraction, or: 0.5)
        centerY = container.decode(.centerY, in: DecodingLimits.fraction, or: 0.5)
    }
}

extension GradientStop: Codable {
    private enum CodingKeys: String, CodingKey { case color, location }

    /// A stop needs both its color and its location; one without either is skipped.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        color = try container.decode(RGBAColor.self, forKey: .color)
        location = DecodingLimits.clamp(try container.decode(Double.self, forKey: .location), to: DecodingLimits.fraction)
    }
}

extension Stroke: Codable {
    private enum CodingKeys: String, CodingKey { case color, width, dash }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        color = container.decode(.color, or: .black)
        width = container.decode(.width, in: DecodingLimits.thickness, or: 1)
        dash = container.decode(.dash, or: .solid)
    }
}

extension Shadow: Codable {
    private enum CodingKeys: String, CodingKey { case color, offsetX, offsetY, blur }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        color = container.decode(.color, or: RGBAColor(white: 0, alpha: 0.4))
        offsetX = container.decode(.offsetX, in: DecodingLimits.offset, or: 0)
        offsetY = container.decode(.offsetY, in: DecodingLimits.offset, or: 1)
        blur = container.decode(.blur, in: DecodingLimits.thickness, or: 3)
    }
}
