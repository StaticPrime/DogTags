import CoreGraphics
import Foundation

// The layers that are hard to copy by hand or with a photocopier: fine line patterns, and type too small to notice.

/// A pattern of fine lines, dots or small words that fills its frame.
///
/// The same settings make the same pattern on every Mac and in every version of DogTags, so badges printed years apart match.
public struct PatternContent: Hashable, Sendable {
    public var kind: PatternKind
    /// What the lines are painted with. A gradient runs across the whole frame, so lines change color along their way.
    public var ink: Fill
    /// How thick the lines are, in points.
    public var lineWidth: Double
    /// From one line to the next where they're neither bunched nor spread, or from one row of words or dots to the next, in millimeters.
    public var spacing: Double
    /// How far the lines swing, from 0 (hardly) to 1 (as far as they can).
    public var depth: Double
    /// How many waves, petals or loops there are.
    public var repeats: Int
    /// Which way the lines run, or the words are turned, in degrees clockwise.
    public var angle: Double
    /// Which of a kind's many variations it is. Any whole number is one.
    public var seed: Int
    /// The words, for the kinds that have some (`PatternKind.hasWords`). They may name fields: "{Full Name}".
    public var string: String

    public init(kind: PatternKind, ink: Fill = .solid(RGBAColor(red: 0.36, green: 0.52, blue: 0.72)), lineWidth: Double? = nil, spacing: Double? = nil,
                depth: Double = 0.5, repeats: Int? = nil, angle: Double? = nil, seed: Int = 1, string: String? = nil) {
        self.kind = kind
        self.ink = ink
        self.lineWidth = lineWidth ?? kind.usualLineWidth
        self.spacing = spacing ?? kind.usualSpacing
        self.depth = depth
        self.repeats = repeats ?? kind.usualRepeats
        self.angle = angle ?? kind.usualAngle
        self.seed = seed
        self.string = string ?? kind.usualString
    }

    /// The most waves, petals or loops there can be.
    public static let repeatLimits = 1...60
}

public enum PatternKind: String, Codable, CaseIterable, Sendable {
    /// Waving lines across the frame.
    case fineLines
    /// A guilloche rosette: curves turning around the middle.
    case rosette
    /// A guilloche ribbon: curves winding along the frame.
    case ribbon
    /// A guilloche border around the inside of the frame.
    case frame
    /// Lines spreading from the middle.
    case rays
    /// Small words repeated over the frame.
    case words
    /// A word made of coarse dots among fine ones, which looks like an even tint until some copiers lose the fine dots.
    case copyMark

    public var title: String {
        switch self {
        case .fineLines: "Fine Lines"
        case .rosette: "Rosette"
        case .ribbon: "Ribbon"
        case .frame: "Frame"
        case .rays: "Rays"
        case .words: "Repeated Words"
        case .copyMark: "Copy Mark"
        }
    }

    /// An SF Symbol for menus and the layers list.
    public var symbolName: String {
        switch self {
        case .fineLines: "water.waves"
        case .rosette: "seal"
        case .ribbon: "infinity"
        case .frame: "square.dashed"
        case .rays: "rays"
        case .words: "text.word.spacing"
        case .copyMark: "doc.on.doc"
        }
    }

    /// Whether it's made of words, or has one in it.
    public var hasWords: Bool { self == .words || self == .copyMark }

    // Which settings change it. The others are kept, for when it's made another kind.

    /// Whether `repeats` does: how many waves, petals or loops there are.
    public var usesRepeats: Bool { usesDepth }
    /// Whether `depth` does.
    public var usesDepth: Bool { !hasWords }
    /// Whether `angle` does. A ribbon runs along its frame and a border around it, whatever the angle.
    public var usesAngle: Bool { self != .ribbon && self != .frame }
    /// Whether `spacing` does: every kind's lines, rows of words or dots are that far apart.
    public var usesSpacing: Bool { true }
    /// Whether `seed` does.
    public var usesSeed: Bool { !hasWords }
    /// Whether `lineWidth` does. For a copy mark it's how wide its coarse dots are; small words are filled and have no lines.
    public var usesLineWidth: Bool { self != .words }

    var usualLineWidth: Double { self == .copyMark ? 0.5 : 0.25 }
    var usualSpacing: Double { self == .words ? 4 : self == .copyMark ? 0.5 : 0.8 }
    var usualRepeats: Int {
        switch self {
        case .fineLines: 3
        case .rosette: 12
        case .ribbon: 6
        case .frame: 24
        case .rays: 1
        case .words, .copyMark: 1
        }
    }
    var usualAngle: Double { self == .words ? -30 : 0 }
    var usualString: String { self == .words ? "AUTHENTIC" : self == .copyMark ? "COPY" : "" }
}

/// Type so small it looks like a line, repeated along a path or over lines. A magnifier reads it; a copier smears it.
public struct MicrotextContent: Hashable, Sendable {
    /// What it says, over and over. It may name fields: "{Full Name} {ID Number}".
    public var string: String
    public var path: MicrotextPath
    /// The typeface, and the type's size in points.
    public var font: FontSpec
    public var color: RGBAColor
    /// What goes between one repeat and the next.
    public var separator: String
    /// For lines of it, from one to the next, as a multiple of the type's own line height.
    public var lineSpacing: Double
    /// For a path around the frame, its corners' radius in millimeters.
    public var cornerRadius: Double
    /// For a wave, how many there are across the frame.
    public var waves: Int

    public init(string: String, path: MicrotextPath = .frame, font: FontSpec = FontSpec.bold.withSize(3), color: RGBAColor = .black, separator: String = " • ",
                lineSpacing: Double = 1.1, cornerRadius: Double = 2, waves: Int = 2) {
        self.string = string
        self.path = path
        self.font = font
        self.color = color
        self.separator = separator
        self.lineSpacing = lineSpacing
        self.cornerRadius = cornerRadius
        self.waves = waves
    }

    /// The most waves there can be.
    public static let waveLimits = 1...40
}

public enum MicrotextPath: String, Codable, CaseIterable, Sendable {
    /// Lines of it, filling the frame from the top.
    case lines
    /// Around the inside of the frame.
    case frame
    /// Around the oval that fills the frame.
    case oval
    /// Along a wave across the middle of the frame, as tall as the frame.
    case wave

    public var title: String {
        switch self {
        case .lines: "Lines"
        case .frame: "Around the Frame"
        case .oval: "Around an Oval"
        case .wave: "Along a Wave"
        }
    }
}

// MARK: Reading and writing

extension PatternContent: Codable {
    private enum CodingKeys: String, CodingKey { case kind, ink, lineWidth, spacing, depth, repeats, angle, seed, string }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // An unknown kind isn't guessed at: another pattern would pass for the one that was chosen.
        let kind = try container.decode(PatternKind.self, forKey: .kind)
        let usual = PatternContent(kind: kind)
        self.init(kind: kind, ink: container.decode(.ink, or: usual.ink), lineWidth: container.decode(.lineWidth, in: DecodingLimits.thickness, or: usual.lineWidth),
                  spacing: container.decode(.spacing, in: DecodingLimits.length, or: usual.spacing), depth: container.decode(.depth, in: DecodingLimits.fraction, or: usual.depth),
                  repeats: min(max(container.decode(.repeats, or: usual.repeats), Self.repeatLimits.lowerBound), Self.repeatLimits.upperBound),
                  angle: container.decodeAngle(.angle, or: usual.angle), seed: container.decode(.seed, or: usual.seed), string: container.decode(.string, or: usual.string))
    }
}

extension MicrotextContent: Codable {
    private enum CodingKeys: String, CodingKey { case string, path, font, color, separator, lineSpacing, cornerRadius, waves }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let usual = MicrotextContent(string: "")
        self.init(string: container.decode(.string, or: ""), path: container.decode(.path, or: usual.path), font: container.decode(.font, or: usual.font),
                  color: container.decode(.color, or: usual.color), separator: container.decode(.separator, or: usual.separator),
                  lineSpacing: container.decode(.lineSpacing, in: DecodingLimits.lineSpacing, or: usual.lineSpacing),
                  cornerRadius: container.decode(.cornerRadius, in: DecodingLimits.length, or: usual.cornerRadius),
                  waves: min(max(container.decode(.waves, or: usual.waves), Self.waveLimits.lowerBound), Self.waveLimits.upperBound))
    }
}
