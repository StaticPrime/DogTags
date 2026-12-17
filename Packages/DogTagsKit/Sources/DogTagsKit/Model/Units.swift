import CoreGraphics
import Foundation

/// Lengths in DogTags are millimeters, measured from the card's top-left corner with y running down. Type sizes and
/// line widths are points, as type and print people use them.
public enum Units {
    /// Points in a millimeter (a point is 1/72 inch).
    public static let pointsPerMillimeter: Double = 72 / 25.4
    public static let millimetersPerInch: Double = 25.4

    public static func points(fromMillimeters millimeters: Double) -> Double { millimeters * pointsPerMillimeter }
    public static func millimeters(fromPoints points: Double) -> Double { points / pointsPerMillimeter }
    /// Device pixels (printer dots) for a length at a resolution in dots per inch.
    public static func pixels(fromMillimeters millimeters: Double, dpi: Double) -> Double { millimeters / millimetersPerInch * dpi }
}

/// The unit lengths are shown and typed in: the rulers and the inspector's fields.
public enum LengthUnit: String, Codable, CaseIterable, Sendable {
    case millimeters, inches

    public var symbol: String { self == .millimeters ? "mm" : "in" }
    public var title: String { self == .millimeters ? "Millimeters" : "Inches" }

    public func value(fromMillimeters millimeters: Double) -> Double {
        self == .millimeters ? millimeters : millimeters / Units.millimetersPerInch
    }

    public func millimeters(from value: Double) -> Double {
        self == .millimeters ? value : value * Units.millimetersPerInch
    }

    /// A length as it's shown: "85.6 mm", "3.37 in", with no more decimals than the unit needs.
    public func format(_ millimeters: Double, withSymbol: Bool = true) -> String {
        let value = value(fromMillimeters: millimeters)
        let decimals = self == .millimeters ? 1 : 2
        var text = String(format: "%.\(decimals)f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        if text == "-0" { text = "0" }
        return withSymbol ? "\(text) \(symbol)" : text
    }
}

/// A rectangle stored in a design: in millimeters on the card, or as fractions of a picture for crops.
public struct Rect: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// All of a picture, as a crop.
    public static let unit = Rect(x: 0, y: 0, width: 1, height: 1)
}
