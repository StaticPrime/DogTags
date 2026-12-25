import Foundation

/// A fill with the look of a hologram: bands of color that move as the card is tilted, in the preview. On a printed card they stay
/// still: it's ink, and only looks like a hologram.
public struct Iridescence: Hashable, Sendable {
    public var palette: IridescencePalette
    public var texture: IridescenceTexture
    /// Which way the bands of color follow one another, in degrees: 0 runs left to right, 90 top to bottom.
    public var angle: Double
    /// How many times the colors come round across the shape.
    public var bands: Double
    /// How strong the texture is, from 0 to 1.
    public var strength: Double
    /// Which of a texture's variations it is.
    public var seed: Int

    public init(palette: IridescencePalette = .rainbow, texture: IridescenceTexture = .smooth, angle: Double = 30, bands: Double = 1.5, strength: Double = 0.5,
                seed: Int = 1) {
        self.palette = palette
        self.texture = texture
        self.angle = angle
        self.bands = bands
        self.strength = strength
        self.seed = seed
    }

    static let bandLimits: ClosedRange<Double> = 0.1...20

    /// The color a swatch shows for it.
    public var representativeColor: RGBAColor {
        switch palette {
        case .rainbow: RGBAColor(red: 0.72, green: 0.78, blue: 0.9)
        case .pastel: RGBAColor(red: 0.84, green: 0.8, blue: 0.92)
        case .silver: RGBAColor(red: 0.78, green: 0.79, blue: 0.82)
        case .gold: RGBAColor(red: 0.86, green: 0.73, blue: 0.45)
        case .ice: RGBAColor(red: 0.74, green: 0.84, blue: 0.92)
        }
    }
}

public enum IridescencePalette: String, Codable, CaseIterable, Sendable {
    case rainbow, pastel, silver, gold, ice

    public var title: String { rawValue.capitalized }
}

public enum IridescenceTexture: String, Codable, CaseIterable, Sendable {
    /// Nothing but the colors.
    case smooth
    /// Fine lines, as on brushed metal.
    case brushed
    /// Specks that catch the light.
    case sparkle
    /// A grid of small facets.
    case facets

    public var title: String { rawValue.capitalized }
}

extension Iridescence: Codable {
    private enum CodingKeys: String, CodingKey { case palette, texture, angle, bands, strength, seed }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let usual = Iridescence()
        self.init(palette: container.decode(.palette, or: usual.palette), texture: container.decode(.texture, or: usual.texture),
                  angle: container.decodeAngle(.angle, or: usual.angle), bands: container.decode(.bands, in: Self.bandLimits, or: usual.bands),
                  strength: container.decode(.strength, in: DecodingLimits.fraction, or: usual.strength), seed: container.decode(.seed, or: usual.seed))
    }
}
