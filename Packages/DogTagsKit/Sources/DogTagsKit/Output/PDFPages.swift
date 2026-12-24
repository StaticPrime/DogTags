import CoreGraphics
import Foundation

/// Writes a PDF file a page at a time, so the pages of thousands of badges are never all in memory. Core Graphics keeps the
/// pictures as they're stored in the file until it's finished, so with photos it takes about as much memory as the file's size.
///
/// Each page is drawn in millimeters from its top-left corner, y running down, as the renderers draw.
public final class PDFPages {
    private let context: CGContext
    private let url: URL
    private var pageCount = 0

    /// Starts a PDF at `url`, over any file that's there. Nil when it can't be written there.
    public init?(url: URL) {
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &media, [kCGPDFContextCreator: "DogTags"] as CFDictionary) else { return nil }
        self.context = context
        self.url = url
    }

    /// Adds a page `size` millimeters across and down, and `bleed` more all round. `draw` works from the corner of the page
    /// without its bleed, which the page's trim box marks.
    public func addPage(size: CGSize, bleed: Double = 0, _ draw: (CGContext) -> Void) {
        let points = Units.pointsPerMillimeter, bleed = bleed.isFinite ? max(bleed, 0) : 0
        let media = CGRect(x: 0, y: 0, width: (size.width + bleed * 2) * points, height: (size.height + bleed * 2) * points)
        let trim = media.insetBy(dx: bleed * points, dy: bleed * points)
        var page: [CFString: Any] = [kCGPDFContextMediaBox: Self.box(media), kCGPDFContextTrimBox: Self.box(trim)]
        if bleed > 0 { page[kCGPDFContextBleedBox] = Self.box(media) }
        context.beginPDFPage(page as CFDictionary)
        context.saveGState()
        context.translateBy(x: 0, y: media.height)
        context.scaleBy(x: points, y: -points)
        context.translateBy(x: bleed, y: bleed)
        autoreleasepool { draw(context) }
        context.restoreGState()
        context.endPDFPage()
        pageCount += 1
    }

    /// Finishes the file. False when what's on the disk isn't the whole PDF: Core Graphics doesn't say when a disk fills up.
    public func finish() -> Bool {
        context.closePDF()
        guard pageCount > 0, let written = CGPDFDocument(url as CFURL) else { return false }
        return written.numberOfPages == pageCount
    }

    /// A page box as the PDF context takes it.
    private static func box(_ rect: CGRect) -> CFData {
        var rect = rect
        return withUnsafeBytes(of: &rect) { Data($0) } as CFData
    }
}
