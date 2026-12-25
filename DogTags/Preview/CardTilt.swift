import CoreGraphics
import Foundation

/// How far the card is tilted, across and down, each from -1 to 1, on its way to where the pointer or the keyboard wants it.
nonisolated struct CardTilt: Equatable, Sendable {
    /// Where it's going.
    private(set) var target = CGVector.zero
    /// Where it is.
    private(set) var shown = CGVector.zero

    /// How soon the card has gone most of the way (63%) to where it's wanted, in seconds: close behind the pointer, and more gently back
    /// to level.
    private static let pace = 0.055, levelingPace = 0.14
    /// Nearer than this it's there: a difference nobody would see.
    private static let near = 0.003
    /// A frame that comes late moves the card no further than this many seconds would.
    private static let longestFrame = 0.1

    var isStill: Bool { target == shown }

    /// Wants the card tilted this far. False when that's where it's going already.
    mutating func aim(_ tilt: CGVector) -> Bool {
        let tilt = Self.clamped(tilt)
        guard tilt != target else { return false }
        target = tilt
        return true
    }

    /// Goes there at once.
    mutating func finish() { shown = target }

    /// Goes part of the way there, as far as so many seconds take it.
    mutating func step(_ seconds: Double) {
        let time = seconds.isFinite ? min(max(seconds, 0), Self.longestFrame) : 0
        let share = 1 - exp(-time / (target == .zero ? Self.levelingPace : Self.pace))
        shown.dx += (target.dx - shown.dx) * share
        shown.dy += (target.dy - shown.dy) * share
        if hypot(target.dx - shown.dx, target.dy - shown.dy) < Self.near { finish() }
    }

    /// The tilt for a pointer on the card, which pushes away the edge it's near: nothing in the middle, and all the way at the edges.
    /// Nil off the card.
    static func under(_ point: CGPoint, of card: CGSize) -> CGVector? {
        // Its edges are part of it, give or take a rounding.
        guard card.width > 0, card.height > 0, CGRect(origin: .zero, size: card).insetBy(dx: -0.01, dy: -0.01).contains(point) else { return nil }
        return clamped(CGVector(dx: point.x / card.width * 2 - 1, dy: point.y / card.height * 2 - 1))
    }

    static func clamped(_ tilt: CGVector) -> CGVector {
        func clamped(_ value: CGFloat) -> CGFloat { value.isFinite ? min(max(value, -1), 1) : 0 }
        return CGVector(dx: clamped(tilt.dx), dy: clamped(tilt.dy))
    }
}
