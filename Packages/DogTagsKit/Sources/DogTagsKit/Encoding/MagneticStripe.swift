import Foundation

/// What's written to a card's magnetic stripe: text for each of its three tracks, with fields in it as text layers have them
/// ("{ID Number}={Expires|yyMM}"). Start and end marks aren't part of it: they're added as a track is written.
public struct MagneticStripe: Hashable, Sendable {
    /// How strong a magnet the stripe takes, which the card is made for.
    public enum Coercivity: String, Codable, CaseIterable, Sendable {
        /// Keeps its data near magnets: usually a black stripe.
        case high
        /// Easily wiped: usually a brown stripe, on hotel keys and the like.
        case low

        public var title: String { self == .high ? "High (HiCo)" : "Low (LoCo)" }
    }

    public var track1: String
    public var track2: String
    public var track3: String
    public var coercivity: Coercivity

    public init(track1: String = "", track2: String = "", track3: String = "", coercivity: Coercivity = .high) {
        self.track1 = track1
        self.track2 = track2
        self.track3 = track3
        self.coercivity = coercivity
    }

    public var isEmpty: Bool { StripeTrack.allCases.allSatisfy { self[$0].isEmpty } }

    public subscript(track: StripeTrack) -> String {
        get {
            switch track {
            case .one: track1
            case .two: track2
            case .three: track3
            }
        }
        set {
            switch track {
            case .one: track1 = newValue
            case .two: track2 = newValue
            case .three: track3 = newValue
            }
        }
    }
}

/// A track of a magnetic stripe, as ISO/IEC 7811 has them.
public enum StripeTrack: Int, Codable, CaseIterable, Identifiable, Sendable {
    /// Capital letters, digits and most punctuation, 76 at most.
    case one = 1
    /// Digits and ":<=>", 37 at most.
    case two
    /// Digits and ":<=>", 104 at most.
    case three

    public var id: Int { rawValue }
    public var title: String { "Track \(rawValue)" }
}

/// Why a track can't be written.
public enum StripeError: Error, Hashable, Sendable {
    /// The first character the track has no code for, or one of its own marks.
    case characterNotAllowed(Character, StripeTrack)
    case tooLong(StripeTrack, count: Int, most: Int)
    /// Text meant to have its marks already is without one, so no reader would find it.
    case notMarked(StripeTrack)
}

extension MagneticStripe: Codable {
    private enum CodingKeys: String, CodingKey { case track1, track2, track3, coercivity }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(track1: container.decode(.track1, or: ""), track2: container.decode(.track2, or: ""), track3: container.decode(.track3, or: ""),
                  coercivity: container.decode(.coercivity, or: .high))
    }
}
