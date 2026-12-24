import CoreGraphics
import Foundation

/// Drawing barcode layers.
enum RenderBarcodes {
    /// PLACEHOLDER (barcodes worker): draws a barcode in its own space, `size` in millimeters. With `dotsPerMillimeter` (the
    /// printer's), every module is a whole number of dots wide. A value that can't be encoded shows as a marked box when
    /// `showsProblems` is set, and as nothing otherwise.
    static func draw(_ barcode: BarcodeContent, size: CGSize, dotsPerMillimeter: Double?, showsProblems: Bool, in context: CGContext) {
        guard size.width > 0, size.height > 0 else { return }
        context.setFillColor(RenderPaint.color(barcode.color))
        context.fill(CGRect(origin: .zero, size: size))
    }
}
