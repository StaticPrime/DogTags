import CoreGraphics
import Foundation

/// Where a layer sits on the card: its frame in millimeters from the card's top-left corner (y running down), turned
/// clockwise about its center by `rotation` degrees, and mirrored within that frame by the flips.
public struct Placement: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Degrees, clockwise.
    public var rotation: Double
    public var flipsHorizontally: Bool
    public var flipsVertically: Bool

    public init(x: Double, y: Double, width: Double, height: Double, rotation: Double = 0,
                flipsHorizontally: Bool = false, flipsVertically: Bool = false) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotation = rotation
        self.flipsHorizontally = flipsHorizontally
        self.flipsVertically = flipsVertically
    }

    public init(frame: CGRect, rotation: Double = 0) {
        self.init(x: frame.origin.x, y: frame.origin.y, width: frame.width, height: frame.height, rotation: rotation)
    }

    /// The frame before rotation.
    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = newValue.origin.x
            y = newValue.origin.y
            width = newValue.width
            height = newValue.height
        }
    }

    /// Moving the center keeps the size.
    public var center: CGPoint {
        get { CGPoint(x: x + width / 2, y: y + height / 2) }
        set {
            x = newValue.x - width / 2
            y = newValue.y - height / 2
        }
    }

    public var radians: Double { rotation * .pi / 180 }

    /// From the layer's own space (millimeters, origin at its frame's top-left corner, before rotation and flips) to the
    /// card's.
    public var transform: CGAffineTransform {
        var transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: radians)
        transform = transform.scaledBy(x: flipsHorizontally ? -1 : 1, y: flipsVertically ? -1 : 1)
        return transform.translatedBy(x: -width / 2, y: -height / 2)
    }

    /// The frame's corners on the card after rotation: top-left, top-right, bottom-right, bottom-left as drawn before
    /// rotation (flips don't move them).
    public var corners: [CGPoint] {
        let rotate = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: radians).translatedBy(x: -center.x, y: -center.y)
        return [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y), CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)]
            .map { $0.applying(rotate) }
    }

    /// The smallest upright rectangle around the turned frame.
    public var boundingBox: CGRect {
        guard rotation.truncatingRemainder(dividingBy: 360) != 0 else { return frame }
        let points = corners
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Whether a point on the card falls inside the turned frame.
    public func contains(_ point: CGPoint) -> Bool {
        let unrotate = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -radians).translatedBy(x: -center.x, y: -center.y)
        return frame.contains(point.applying(unrotate))
    }
}

extension Placement: Codable {
    private enum CodingKeys: String, CodingKey { case x, y, width, height, rotation, flipsHorizontally, flipsVertically }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        x = container.decode(.x, in: DecodingLimits.position, or: 0)
        y = container.decode(.y, in: DecodingLimits.position, or: 0)
        width = container.decode(.width, in: DecodingLimits.length, or: 10)
        height = container.decode(.height, in: DecodingLimits.length, or: 10)
        rotation = container.decodeAngle(.rotation, or: 0)
        flipsHorizontally = container.decode(.flipsHorizontally, or: false)
        flipsVertically = container.decode(.flipsVertically, or: false)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        if rotation != 0 { try container.encode(rotation, forKey: .rotation) }
        if flipsHorizontally { try container.encode(true, forKey: .flipsHorizontally) }
        if flipsVertically { try container.encode(true, forKey: .flipsVertically) }
    }
}
