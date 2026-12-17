import CoreGraphics
import Foundation

/// A color in sRGB, with its components from 0 to 1. Designs store colors as hex ("#1F6FEBFF"), so a color is kept to
/// 8 bits a channel from the moment it's made: a badge reads back from its file exactly as it was saved, and that's
/// what card printers take anyway. Pure black (0, 0, 0) matters: printers put it on the resin black panel.
public struct RGBAColor: Hashable, Sendable {
    public var red: Double { didSet { red = Self.channel(red) } }
    public var green: Double { didSet { green = Self.channel(green) } }
    public var blue: Double { didSet { blue = Self.channel(blue) } }
    public var alpha: Double { didSet { alpha = Self.channel(alpha) } }

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.channel(red)
        self.green = Self.channel(green)
        self.blue = Self.channel(blue)
        self.alpha = Self.channel(alpha)
    }

    /// A component as a file keeps it: the nearest of 256 steps from 0 to 1, with anything past either end held
    /// there and a NaN read as 0.
    public static func channel(_ value: Double) -> Double {
        value.isNaN ? 0 : (min(max(value, 0), 1) * 255).rounded() / 255
    }

    public init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    /// "#RGB", "#RRGGBB" or "#RRGGBBAA", with or without the "#".
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        if text.count == 6 { text += "FF" }
        guard text.count == 8, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 24) & 0xFF) / 255, green: Double((value >> 16) & 0xFF) / 255,
                  blue: Double((value >> 8) & 0xFF) / 255, alpha: Double(value & 0xFF) / 255)
    }

    /// "#RRGGBB" when opaque, otherwise "#RRGGBBAA".
    public var hex: String {
        func byte(_ component: Double) -> Int { Int((Self.channel(component) * 255).rounded()) }
        let rgb = String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        return byte(alpha) == 255 ? rgb : rgb + String(format: "%02X", byte(alpha))
    }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [red, green, blue, alpha])
            ?? CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// A Core Graphics color in sRGB terms, if it can be converted.
    public init?(cgColor: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else { return nil }
        self.init(red: components[0], green: components[1], blue: components[2],
                  alpha: components.count > 3 ? components[3] : 1)
    }

    /// True for exactly 0, 0, 0 and fully opaque: what card printers print with resin black.
    public var isPureBlack: Bool { hex == "#000000" }

    public func withAlpha(_ alpha: Double) -> RGBAColor { RGBAColor(red: red, green: green, blue: blue, alpha: alpha) }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
    public static let clear = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)
}

extension RGBAColor: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let color = RGBAColor(hex: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a color: \(text)")
        }
        self = color
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }
}
