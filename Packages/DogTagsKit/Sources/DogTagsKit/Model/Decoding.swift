import Foundation

// Reading designs leniently: a value that's missing or can't be read takes its default, and a layer that can't be read
// is skipped, so a file from a newer DogTags, or a damaged one, opens with everything that can be kept. Numbers are kept
// to the ranges in `DecodingLimits`.

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when it's missing or can't be read.
    func decode<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) -> T {
        guard contains(key), let value = try? decode(T.self, forKey: key) else { return fallback() }
        return value
    }

    /// The number for `key` kept to `range`, or `fallback` when it's missing or can't be read.
    func decode(_ key: Key, in range: ClosedRange<Double>, or fallback: Double) -> Double {
        let value = decode(key, or: fallback)
        return value.isNaN ? fallback : DecodingLimits.clamp(value, to: range)
    }

    /// The angle in degrees for `key`, as less than a whole turn either way, or `fallback` when it's missing or can't be
    /// read.
    func decodeAngle(_ key: Key, or fallback: Double) -> Double {
        let angle = DecodingLimits.angle(decode(key, or: fallback))
        return angle.isNaN ? fallback : angle
    }

    /// The elements of the array for `key` that can be read, skipping the rest; empty if there's no array.
    func decodeLossyArray<T: Decodable>(_ key: Key, of type: T.Type = T.self) -> [T] {
        guard contains(key), let items = try? decode([Lossy<T>].self, forKey: key) else { return [] }
        return items.compactMap(\.value)
    }
}

/// One element of an array, or nil when it can't be read.
struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// The ranges numbers read from a file are kept to. Each reaches far past anything a badge needs, so nothing a person
/// makes is changed, but a damaged file's numbers (as large as 1e308) come out small enough to count in whole numbers.
enum DecodingLimits {
    /// Where things are on the card, in millimeters: a hundred meters either way.
    static let position: ClosedRange<Double> = -100_000...100_000
    /// Widths, heights, card edges, margins and corner radii, in millimeters: up to a hundred meters.
    static let length: ClosedRange<Double> = 0...100_000
    /// Type sizes, in points.
    static let typeSize: ClosedRange<Double> = 1...10_000
    /// Stroke widths and shadow blur, in points.
    static let thickness: ClosedRange<Double> = 0...10_000
    /// Shadow offsets and letter spacing, in points, either way.
    static let offset: ClosedRange<Double> = -10_000...10_000
    /// Line spacing, as a multiple of the font's own line height.
    static let lineSpacing: ClosedRange<Double> = 0...100
    /// A picture's own width or height, in pixels (in points, for a PDF).
    static let pixels: ClosedRange<Double> = 0...1_000_000_000
    /// Fractions of a whole: where a gradient's stops and center are, and how much of a picture its crop keeps.
    static let fraction: ClosedRange<Double> = 0...1

    /// `value` kept to `range`.
    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// `rect` with its corner kept to `position` and its size to `size`.
    static func clamp(_ rect: Rect, position: ClosedRange<Double>, size: ClosedRange<Double>) -> Rect {
        Rect(x: clamp(rect.x, to: position), y: clamp(rect.y, to: position), width: clamp(rect.width, to: size),
             height: clamp(rect.height, to: size))
    }

    /// An angle in degrees as the same angle less than a whole turn either way: 450 is 90, and -360 is 0.
    static func angle(_ degrees: Double) -> Double {
        degrees.truncatingRemainder(dividingBy: 360)
    }
}
