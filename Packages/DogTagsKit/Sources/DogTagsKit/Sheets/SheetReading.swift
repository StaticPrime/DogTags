import CoreGraphics
import Foundation

/// What a person reads off the rulers on one side of a printed test page: at each, the number a badge's real edge crosses, in
/// millimeters.
public struct SheetReading: Hashable, Sendable {
    /// At the first badge's left and top edges, by the page's top-left corner.
    public var left: Double
    public var top: Double
    /// At the last badge's right and bottom edges, by the page's bottom-right corner.
    public var right: Double
    public var bottom: Double

    public init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }
}

extension SheetLayout {
    /// The calibration that puts right what was read off a test page printed with the layout's own calibration. The top-left
    /// ruler says how far to move the page, and what the other one adds to that says how much to stretch it. Without a
    /// reading of the back, the back keeps its own offset.
    public func calibration(correcting front: SheetReading, back: SheetReading? = nil) -> SheetCalibration {
        guard template.isUsable else { return calibration }
        let before = calibrationTransform(for: .front), beforeBack = calibrationTransform(for: .back)
        let box = onPage(template.cellsFrame, side: .front), backBox = onPage(template.cellsFrame, side: .back)
        let x = Self.correction(from: box.minX, to: box.maxX, readings: (front.left, front.right), scale: before.a, offset: before.tx)
        let y = Self.correction(from: box.minY, to: box.maxY, readings: (front.top, front.bottom), scale: before.d, offset: before.ty)
        var corrected = SheetCalibration(offsetX: x.offset, offsetY: y.offset, scaleX: x.scale, scaleY: y.scale,
                                         backOffsetX: beforeBack.tx - before.tx, backOffsetY: beforeBack.ty - before.ty)
        if let back {
            // The stretch is the front's, so the back's two rulers can disagree a little: it goes halfway between them.
            func offset(_ first: Double, _ last: Double, readings: (Double, Double), scale: Double, offset: Double, newScale: Double) -> Double {
                let middle = (first + last) / 2, reading = (Self.reading(readings.0) + Self.reading(readings.1)) / 2
                return scale * (middle + reading) + offset - newScale * middle
            }
            corrected.backOffsetX = offset(backBox.minX, backBox.maxX, readings: (back.left, back.right), scale: beforeBack.a,
                                           offset: beforeBack.tx, newScale: x.scale) - x.offset
            corrected.backOffsetY = offset(backBox.minY, backBox.maxY, readings: (back.top, back.bottom), scale: beforeBack.d,
                                           offset: beforeBack.ty, newScale: y.scale) - y.offset
        }
        return corrected
    }

    private static func reading(_ value: Double) -> Double { value.isFinite ? value : 0 }

    /// The stretch and offset that print `first` and `last` where what's now printed at `first` and `last` plus their readings
    /// goes.
    private static func correction(from first: Double, to last: Double, readings: (Double, Double), scale: Double,
                                   offset: Double) -> (scale: Double, offset: Double) {
        let start = scale * (first + reading(readings.0)) + offset, end = scale * (last + reading(readings.1)) + offset
        let stretched = (end - start) / (last - first)
        guard stretched.isFinite, stretched > 0 else { return (scale, offset + scale * reading(readings.0)) }
        return (stretched, start - stretched * first)
    }
}
