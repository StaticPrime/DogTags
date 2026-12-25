import Foundation

/// How a picture is toned, for a ghost image: a second, faint copy of someone's photo that's hard to swap without spoiling what's under
/// it. The picture itself is never changed.
public struct PictureLook: Hashable, Sendable {
    public var tone: PictureTone
    /// For a tinted picture, the color its darks take. Its lights go to the card's white.
    public var tint: RGBAColor
    /// How much further apart its lights and darks are, from -1 (flat) to 1.
    public var contrast: Double
    /// How far in from its edges it fades away, as a fraction of its shorter side: 0 for sharp edges, up to 0.5.
    public var edgeFade: Double

    public init(tone: PictureTone = .original, tint: RGBAColor = RGBAColor(red: 0.25, green: 0.38, blue: 0.56), contrast: Double = 0, edgeFade: Double = 0) {
        self.tone = tone
        self.tint = tint
        self.contrast = contrast
        self.edgeFade = edgeFade
    }

    /// As it is.
    public static let plain = PictureLook()
    /// A new ghost image's.
    public static let ghost = PictureLook(tone: .tinted, contrast: 0.15, edgeFade: 0.2)

    /// Whether it leaves the picture as it is.
    public var isPlain: Bool { tone == .original && contrast == 0 && edgeFade == 0 }

    static let contrastLimits: ClosedRange<Double> = -1...1, fadeLimits: ClosedRange<Double> = 0...0.5
}

public enum PictureTone: String, Codable, CaseIterable, Sendable {
    case original, gray, tinted

    public var title: String {
        switch self {
        case .original: "Original"
        case .gray: "Gray"
        case .tinted: "One Color"
        }
    }
}

extension PictureLook: Codable {
    private enum CodingKeys: String, CodingKey { case tone, tint, contrast, edgeFade }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(tone: container.decode(.tone, or: .original), tint: container.decode(.tint, or: PictureLook.plain.tint),
                  contrast: container.decode(.contrast, in: Self.contrastLimits, or: 0), edgeFade: container.decode(.edgeFade, in: Self.fadeLimits, or: 0))
    }
}
