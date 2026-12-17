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
        // This thread's processor time rather than the clock's: other tests running at the same time (far slower under a
        // sanitizer) add to how long the draws take on the clock, but not to the work they do.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<100 {
            CardRenderer.draw(.front, of: design, assets: assets, in: context)
        }
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
        #expect(seconds < 1, "100 draws took \(seconds) seconds")
    }
}
