import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DogTagsKit

@Suite struct RenderOutputTests {
    private func doubleSided() -> BadgeDesign {
        let name = Layer(name: "Name", content: .text(TextContent(string: "Avery Quinn", font: .bold.withSize(14))),
                         placement: Placement(x: 5, y: 20, width: 75, height: 9))
        let bar = Layer(name: "Bar", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: .black, to: .white)))),
                        placement: Placement(x: 0, y: 0, width: 85.6, height: 12), opacity: 0.5, blendMode: .multiply)
        return BadgeDesign(front: CardSide(layers: [bar, name]), back: CardSide(background: .solid(RGBAColor(hex: "#1F6FEB")!)))
    }

    @Test func pdfHasAPagePerSideWithItsBoxes() throws {
        let design = doubleSided()
        let points = Units.pointsPerMillimeter
        let data = CardRenderer.pdfData(of: [.front, .back], in: design, assets: AssetStore())
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(document.numberOfPages == 2)
        for index in 1...2 {
            let page = try #require(document.page(at: index))
            let media = page.getBoxRect(.mediaBox), trim = page.getBoxRect(.trimBox)
            #expect(abs(media.width - 85.6 * points) < 0.01 && abs(media.height - 53.98 * points) < 0.01)
            #expect(abs(trim.width - media.width) < 0.01 && abs(trim.minX) < 0.01)
        }

        var options = RenderOptions.print
        options.bleed = 2
        let bled = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore(), options: options)
        let bledDocument = try #require(CGPDFDocument(CGDataProvider(data: bled as CFData)!))
        #expect(bledDocument.numberOfPages == 1)
        let page = try #require(bledDocument.page(at: 1))
        let media = page.getBoxRect(.mediaBox), trim = page.getBoxRect(.trimBox), bleed = page.getBoxRect(.bleedBox)
        #expect(abs(media.width - 89.6 * points) < 0.01 && abs(media.height - 57.98 * points) < 0.01)
        #expect(abs(trim.minX - 2 * points) < 0.01 && abs(trim.minY - 2 * points) < 0.01)
        #expect(abs(trim.width - 85.6 * points) < 0.01 && abs(trim.height - 53.98 * points) < 0.01)
        #expect(abs(bleed.width - media.width) < 0.01 && abs(bleed.height - media.height) < 0.01)
    }

    @Test func pdfKeepsTextAndShapesAsVectors() throws {
        let data = CardRenderer.pdfData(of: [.front], in: doubleSided(), assets: AssetStore())
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("/Font"))
        #expect(!text.contains("/Subtype /Image"))
    }

    /// Core Graphics leaves the alpha out of a PDF's gradients, so a color fading to nothing came out black.
    @Test func gradientsFadeInAPDFAsTheyDoInABitmap() throws {
        let red = RGBAColor(red: 0.9, green: 0.1, blue: 0.1), blue = RGBAColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 0.35)
        let gone = RGBAColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 0), clear = RGBAColor(white: 0, alpha: 0)
        let stops = Gradient(stops: [red, clear, blue].enumerated().map { GradientStop(color: $1, location: Double($0) / 2) }, angle: 30)
        let fills: [Fill] = [
            .linearGradient(Gradient(from: red, to: gone, angle: 0)), .linearGradient(stops), .radialGradient(Gradient(from: red, to: clear)),
            .linearGradient(Gradient(from: blue, to: RGBAColor(red: 0.9, green: 0.8, blue: 0.1, alpha: 0.35))),
        ]
        var options = RenderOptions.print
        options.bleed = 2
        for (index, fill) in fills.enumerated() {
            var turned = Layer(name: "Shape", content: .shape(ShapeContent(kind: .ellipse, fill: fill)), placement: Placement(x: 12, y: 10, width: 50, height: 30))
            turned.placement.rotation = 20
            let faint = Layer(name: "Faint", content: .shape(ShapeContent(kind: .rectangle, fill: fill)), placement: Placement(x: 55, y: 25, width: 28, height: 26), opacity: 0.6)
            for design in [RenderProbe.design([turned, faint], background: .solid(RGBAColor(hex: "#DDEECC")!)), RenderProbe.design([], background: fill)] {
                let bitmap = try #require(RenderProbe.render(design, dpi: 144, options: options))
                let page = try #require(CGDataProvider(data: CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore(), options: options) as CFData)
                    .flatMap(CGPDFDocument.init)?.page(at: 1))
                let context = try #require(CGContext(data: nil, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
                context.scaleBy(x: 2, y: 2)
                context.drawPDFPage(page)
                let pdf = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 144, bleed: 2) })
                // As it looks on white.
                func seen(_ pixel: RenderPixel) -> [Int] { [pixel.red, pixel.green, pixel.blue].map { 255 - (255 - $0) * pixel.alpha / 255 } + [pixel.alpha] }
                var wrong: [String] = []
                for x in stride(from: -1.0, to: 86, by: 4.1) {
                    // Not on the shapes' edges, whose pixels are partly covered.
                    for y in stride(from: -1.0, to: 54, by: 3.9) {
                        let one = bitmap.at(x, y), near = [bitmap.at(x - 0.4, y), bitmap.at(x + 0.4, y), bitmap.at(x, y - 0.4), bitmap.at(x, y + 0.4)]
                        guard near.allSatisfy({ zip(seen($0), seen(one)).allSatisfy { abs($0 - $1) <= 12 } }) else { continue }
                        let other = pdf.at(x, y)
                        if zip(seen(one), seen(other)).contains(where: { abs($0 - $1) > 4 }) { wrong.append("\(x), \(y): \(other), not \(one)") }
                    }
                }
                #expect(wrong.isEmpty, "fill \(index)")
            }
        }
    }

    /// Layers that are faded, blended or shadowed as a whole are put together in the design's own colors. In a PDF's, pure blue came out lighter.
    @Test func strongColorsAreTheSameInAPDF() throws {
        let colors = [RGBAColor(red: 0, green: 0, blue: 1), RGBAColor(red: 1, green: 0, blue: 0), RGBAColor(red: 0, green: 1, blue: 0), RGBAColor(red: 0, green: 1, blue: 1)]
        for color in colors {
            func box(_ x: Double) -> Layer { RenderProbe.rectangle(color, CGRect(x: x, y: 10, width: 14, height: 30)) }
            var shadowed = box(5)
            shadowed.shadow = Shadow()
            let design = RenderProbe.design([shadowed, RenderProbe.group([box(25)], opacity: 0.6), RenderProbe.group([box(45)], blendMode: .multiply), box(65)])
            let bitmap = try #require(RenderProbe.render(design, dpi: 144)), data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
            let page = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
            let context = try #require(CGContext(data: nil, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
            context.scaleBy(x: 2, y: 2)
            context.drawPDFPage(page)
            let pdf = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 144, bleed: 0) })
            for x in [12.0, 32, 52, 72] {
                let one = bitmap.at(x, 25), other = pdf.at(x, 25)
                #expect(abs(one.red - other.red) <= 2 && abs(one.green - other.green) <= 2 && abs(one.blue - other.blue) <= 2, "\(x): \(other), not \(one)")
            }
        }
    }

    /// See-through gradients with a stop as sharp as a cut: across, turned, and from the middle out.
    private var cutGradients: [Fill] {
        let blue = RGBAColor(red: 0.1, green: 0.2, blue: 0.8), clear = RGBAColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 0)
        let stops = [(blue, 0.0), (blue, 0.5), (clear, 0.5), (clear, 1.0)].map { GradientStop(color: $0.0, location: $0.1) }
        return [.linearGradient(Gradient(stops: stops, angle: 0)), .linearGradient(Gradient(stops: stops, angle: 37)), .radialGradient(Gradient(stops: stops))]
    }

    /// A PDF paints a see-through gradient through a picture of its alpha, which mustn't be so coarse that a sharp stop is a blur.
    @Test func aSharpStopIsSharpInAPDF() throws {
        for (index, fill) in cutGradients.enumerated() {
            let design = RenderProbe.design([], background: fill)
            let bitmap = try #require(RenderProbe.render(design, dpi: 720)), data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
            let page = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
            let context = try #require(CGContext(data: nil, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
            context.scaleBy(x: 10, y: 10)
            context.drawPDFPage(page)
            let pdf = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 720, bleed: 0) })
            // On a line across the middle, the pixels that are neither one side of the stop nor the other. There were 20 or so at each stop.
            let between = stride(from: 5.0, to: 80, by: 25.4 / 720).map { pdf.at($0, 27).alpha }.count { $0 > 12 && $0 < 243 }
            #expect(between <= 8, "fill \(index)")
        }
    }

    /// The pages of a PDF share what a see-through gradient is painted through.
    @Test func pagesWithTheSameGradientShareItsPicture() throws {
        let blue = RGBAColor(red: 0.1, green: 0.2, blue: 0.8), smooth = Gradient(from: blue, to: RGBAColor(white: 1, alpha: 0), angle: 30)
        for (index, fill) in (cutGradients + [.linearGradient(smooth), .radialGradient(smooth)]).enumerated() {
            var design = RenderProbe.design([], background: fill)
            let one = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore()).count
            design.back = design.front
            let two = CardRenderer.pdfData(of: [.front, .back], in: design, assets: AssetStore()).count
            #expect(two - one < one / 3, "fill \(index): \(one) bytes, and \(two) with two pages")
        }
    }

    /// A window's context has no pixels to read, as a PDF's has none, but it draws see-through gradients by itself.
    @Test func aWindowDrawsSeeThroughGradientsAsABitmapDoes() throws {
        let blue = RGBAColor(red: 0.1, green: 0.2, blue: 0.8), clear = RGBAColor(white: 1, alpha: 0)
        for (index, fill) in (cutGradients + [.linearGradient(Gradient(from: blue, to: clear, angle: 10))]).enumerated() {
            var turned = Layer(name: "Shape", content: .shape(ShapeContent(kind: .ellipse, fill: fill)), placement: Placement(x: 12, y: 10, width: 50, height: 30))
            turned.placement.rotation = 20
            let line = Layer(name: "Line", content: .shape(ShapeContent(kind: .line, fill: fill)), placement: Placement(x: 5, y: 5, width: 60, height: 30))
            let design = RenderProbe.design([turned, line], background: fill)
            let bitmap = try #require(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: RenderProbe.dpi, options: .screen))
            let (width, height) = (bitmap.width, bitmap.height)
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                                 bitmapInfo: CardRenderer.bitmapInfo))
            let window = try #require(CGLayer(context, size: CGSize(width: width, height: height), auxiliaryInfo: nil)), drawing = try #require(window.context)
            #expect(drawing.data == nil)
            drawing.translateBy(x: 0, y: CGFloat(height))
            drawing.scaleBy(x: CGFloat(width) / design.size.width, y: -CGFloat(height) / design.size.height)
            CardRenderer.draw(.front, of: design, assets: AssetStore(), in: drawing, options: .screen)
            context.draw(window, at: .zero)
            let one = RenderProbe.Bitmap(bitmap, dpi: RenderProbe.dpi, bleed: 0), two = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: RenderProbe.dpi, bleed: 0) })
            var wrong = 0
            for x in 0..<width { for y in 0..<height where one?.pixel(x, y).isClose(to: two.pixel(x, y), tolerance: 2) != true { wrong += 1 } }
            #expect(wrong == 0, "fill \(index)")
        }
    }

    @Test func pngDataRoundTripsAtItsResolution() throws {
        let data = try #require(CardRenderer.pngData(of: .front, in: doubleSided(), assets: AssetStore(), dpi: 300))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 1011)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 638)
        #expect((properties[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 300) < 1 } == true)
    }

    @Test func thumbnailsFitTheirLongEdge() throws {
        let thumbnail = try #require(CardRenderer.thumbnail(of: .front, in: doubleSided(), assets: AssetStore(), maxPixelSize: 256))
        #expect(thumbnail.width == 256)
        #expect(thumbnail.height == 161)
        var portrait = doubleSided()
        portrait.orientation = .portrait
        let tall = try #require(CardRenderer.thumbnail(of: .front, in: portrait, assets: AssetStore(), maxPixelSize: 256))
        #expect(tall.height == 256 && tall.width == 161)
        #expect(CardRenderer.image(of: .front, in: portrait, assets: AssetStore(), dpi: 0) == nil)
    }

    @Test func cardsTooLargeForABitmapGiveNone() throws {
        // A card, or a bleed around it, wider than a whole number of pixels can count (reading a file keeps sizes far
        // smaller, but code can make any).
        let design = BadgeDesign(stock: .custom(width: 1e20, height: 50), margins: CardMargins(bleed: 1e20))
        #expect(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 300) == nil)
        #expect(CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 300) == nil)

        var options = RenderOptions.print
        options.bleed = design.margins.bleed
        #expect(CardRenderer.image(of: .front, in: doubleSided(), assets: AssetStore(), dpi: 300, options: options) == nil)
        #expect(CardRenderer.image(of: .front, in: doubleSided(), assets: AssetStore(), dpi: 1e300) == nil)
    }

    @Test func drawingFromManyThreadsAtOnceIsSafe() {
        var store = AssetStore()
        let photo = store.add(RenderProbe.pictureData(width: 600, height: 800, left: .black, right: .white), fileExtension: "png")
        let logo = store.add(RenderProbe.pdfData(width: 200, height: 100, left: .black, right: .white), fileExtension: "pdf")
        let assets = store
        DispatchQueue.concurrentPerform(iterations: 16) { index in
            let font = index.isMultiple(of: 2) ? FontSpec.bold.withSize(14) : FontSpec(name: "Missing-Bold", family: "Missing", size: 12)
            let layers = [
                Layer(name: "Name", content: .text(TextContent(string: "Name \(index % 5) Featherstonehaugh", font: font, alignment: .left)),
                      placement: Placement(x: 33, y: 20, width: 48, height: 9), opacity: 0.9),
                Layer(name: "Photo", content: .image(ImageContent(asset: photo, pixelWidth: 600, pixelHeight: 800, mask: .ellipse)),
                      placement: Placement(x: 5, y: 18, width: 24 + Double(index % 4), height: 30)),
                Layer(name: "Logo", content: .image(ImageContent(asset: logo, pixelWidth: 200, pixelHeight: 100)),
                      placement: Placement(x: 40, y: 40, width: 20, height: 10), shadow: Shadow()),
            ]
            let design = RenderProbe.design(layers)
            let options: RenderOptions = index.isMultiple(of: 3) ? .screen : .print
            #expect(CardRenderer.image(of: .front, in: design, assets: assets, dpi: Double(100 + index * 13), options: options) != nil)
            #expect(!CardRenderer.pdfData(of: [.front], in: design, assets: assets).isEmpty)
        }
    }

    @Test func aTypicalCardDrawsInAFewMilliseconds() throws {
        let blue = RGBAColor(hex: "#1F5FAD")!, teal = RGBAColor(hex: "#2BB3A3")!
        var assets = AssetStore()
        let photo = assets.add(RenderProbe.pictureData(width: 1200, height: 1500, left: blue, right: teal), fileExtension: "png")
        let layers: [Layer] = [
            Layer(name: "Header", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: blue, to: teal, angle: 0)))),
                  placement: Placement(x: 0, y: 0, width: 85.6, height: 14)),
            Layer(name: "Organization", content: .text(TextContent(string: "Organization Name", font: .bold.withSize(11), color: .white, alignment: .left)),
                  placement: Placement(x: 5, y: 3, width: 60, height: 8)),
            Layer(name: "Photo Frame", content: .shape(ShapeContent(kind: .roundedRectangle, fill: .solid(RGBAColor(white: 0.88)),
                                                                    stroke: Stroke(color: RGBAColor(white: 0.6), width: 0.75))),
                  placement: Placement(x: 4.5, y: 17.5, width: 25, height: 31)),
            Layer(name: "Photo", content: .image(ImageContent(asset: photo, pixelWidth: 1200, pixelHeight: 1500, mask: .roundedRectangle)),
                  placement: Placement(x: 5, y: 18, width: 24, height: 30)),
            Layer(name: "Name", content: .text(TextContent(string: "Maximiliana Featherstonehaugh", font: .bold.withSize(14), alignment: .left)),
                  placement: Placement(x: 33, y: 20, width: 48, height: 9)),
            Layer(name: "Title", content: .text(TextContent(string: "Job Title", font: .default.withSize(9), alignment: .left)),
                  placement: Placement(x: 33, y: 29, width: 48, height: 6), opacity: 0.8),
            Layer(name: "Rule", content: .shape(ShapeContent(kind: .line, fill: .solid(teal))), placement: Placement(x: 33, y: 37, width: 48, height: 1)),
            Layer(name: "Number", content: .text(TextContent(string: "ID 000123", font: .bold.withSize(8), alignment: .left)),
                  placement: Placement(x: 33, y: 40, width: 30, height: 5), channel: .resinBlack),
            Layer(name: "Seal", content: .shape(ShapeContent(kind: .star, fill: .radialGradient(Gradient(from: .white, to: teal)), sides: 8)),
                  placement: Placement(x: 68, y: 36, width: 13, height: 13, rotation: 12), opacity: 0.8, blendMode: .multiply),
            RenderProbe.group([RenderProbe.rectangle(teal, CGRect(x: 60, y: 47, width: 10, height: 4)),
                               RenderProbe.rectangle(blue, CGRect(x: 66, y: 48, width: 10, height: 4))], opacity: 0.7),
        ]
        let design = RenderProbe.design(layers)
        // As the canvas draws it at a zoom of about 250% on a high-resolution screen: 14 pixels a millimeter.
        let scale = 14.0
        let context = try #require(CGContext(data: nil, width: Int(85.6 * scale), height: Int(53.98 * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CardRenderer.bitmapInfo))
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        CardRenderer.draw(.front, of: design, assets: assets, in: context)
        let seconds = WorkTimer.seconds {
            for _ in 0..<100 {
                CardRenderer.draw(.front, of: design, assets: assets, in: context)
            }
        }
        #expect(seconds < 1, "100 draws took \(seconds) seconds")
    }
}
