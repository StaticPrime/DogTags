import CoreGraphics
import Foundation
@testable import DogTagsKit

/// Sheets and badges for the sheet tests, and pages drawn as bitmaps.
enum SheetProbe {
    /// Five pixels a millimeter.
    static let dpi = 127.0

    static let red = RGBAColor(red: 1, green: 0, blue: 0), green = RGBAColor(red: 0, green: 1, blue: 0)
    static let blue = RGBAColor(red: 0, green: 0, blue: 1), yellow = RGBAColor(red: 1, green: 1, blue: 0)
    static let cyan = RGBAColor(red: 0, green: 1, blue: 1)

    /// A sheet whose margins differ all round, so nothing lands right by luck.
    static func lopsided(paper: CGSize, columns: Int, rows: Int, cell: CGSize, gap: Double = 5) -> SheetTemplate {
        SheetTemplate(id: "lopsided", name: "Lopsided", paperWidth: paper.width, paperHeight: paper.height, columns: columns, rows: rows,
                      cellWidth: cell.width, cellHeight: cell.height, left: 7, top: 11, pitchX: cell.width + gap, pitchY: cell.height + gap)
    }

    /// A badge with a colored square in each corner of its front: red top left, green top right, blue bottom left, yellow
    /// bottom right. Its back has the front's seen in a mirror, so on a badge that's right, each is behind its own color.
    static func marked(stock: CardStock, orientation: Orientation = .landscape) -> BadgeDesign {
        var design = BadgeDesign(stock: stock, orientation: orientation)
        let size = design.size
        func side(_ colors: [RGBAColor]) -> CardSide {
            let corners = [CGPoint(x: 0, y: 0), CGPoint(x: size.width - 10, y: 0), CGPoint(x: 0, y: size.height - 10),
                           CGPoint(x: size.width - 10, y: size.height - 10)]
            return CardSide(background: .solid(RGBAColor(white: 0.8)), layers: zip(colors, corners).map { color, corner in
                RenderProbe.rectangle(color, CGRect(origin: corner, size: CGSize(width: 10, height: 10)))
            })
        }
        design.front = side([red, green, blue, yellow])
        design.back = side([green, red, yellow, blue])
        return design
    }

    /// A badge of one color, with artwork running far off it on every side.
    static func flooded(_ color: RGBAColor, stock: CardStock) -> BadgeDesign {
        let side = CardSide(background: .solid(color), layers: [RenderProbe.rectangle(color, CGRect(x: -500, y: -500, width: 1000, height: 1000))])
        return BadgeDesign(stock: stock, front: side, back: side)
    }

    /// White paper drawn on by `draw`, in the page's millimeters, y down.
    static func paper(_ template: SheetTemplate, dpi: Double = dpi, draw: (CGContext) -> Void) -> CGImage? {
        let scale = dpi / Units.millimetersPerInch
        let width = Int((template.paperWidth * scale).rounded()), height = Int((template.paperHeight * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }

    /// A page of `design`s, read back.
    static func render(_ page: SheetLayout.Page, _ layout: SheetLayout, design: BadgeDesign, options: RenderOptions = .print,
                       dpi: Double = dpi) -> RenderProbe.Bitmap? {
        paper(layout.template, dpi: dpi) {
            SheetRenderer.draw(page, layout: layout, assets: AssetStore(), in: $0, options: options) { _ in design }
        }.flatMap { RenderProbe.Bitmap($0, dpi: dpi) }
    }

    /// A PDF's first page, square, as `pixels` pixels a side.
    static func raster(_ pdf: Data, pixels: Int) -> CGImage? {
        guard let page = CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init)?.page(at: 1),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let box = page.getBoxRect(.mediaBox)
        context.scaleBy(x: Double(pixels) / box.width, y: Double(pixels) / box.height)
        context.drawPDFPage(page)
        return context.makeImage()
    }

    /// The pages of `layout` as a PDF.
    static func pdf(_ template: SheetTemplate, pages: Int, draw: (Int, CGContext) -> Void) -> Data {
        let data = NSMutableData(), points = Units.pointsPerMillimeter
        var box = CGRect(x: 0, y: 0, width: template.paperWidth * points, height: template.paperHeight * points)
        let context = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for page in 0..<pages {
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: points, y: -points)
            draw(page, context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
