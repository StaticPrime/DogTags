import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite("Signatures")
struct PhotoSignatureTests {
    /// A looping scrawl, 300 points across.
    private func scrawl(pressure: Double? = nil, pointsPerSecond: Double = 400) -> SignatureInk {
        let ink = SignatureInk()
        func point(_ t: Double) -> CGPoint { CGPoint(x: 80 + t * 300, y: 100 + sin(t * 25) * 40) }
        var time = 0.0, last = point(0)
        ink.beginStroke(at: last, pressure: pressure, time: 0)
        for step in 1..<200 {
            let next = point(Double(step) / 200)
            time += hypot(next.x - last.x, next.y - last.y) / pointsPerSecond
            ink.continueStroke(to: next, pressure: pressure, time: time)
            last = next
        }
        ink.endStroke(at: last, pressure: pressure, time: time + 0.01)
        return ink
    }

    private func inked(_ image: CGImage) -> Int {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = PhotoPixels(context)!
        return (0..<image.height).reduce(0) { count, y in count + (0..<image.width).count { pixels[$0, y].alpha > 128 } }
    }

    @Test("The picture is black on nothing, trimmed to the ink")
    func picture() throws {
        let ink = scrawl()
        let image = try #require(ink.image())
        #expect(image.width == 1200 && image.height < 500)
        #expect(PhotoProbe.pixel(image, x: 0, y: 0).alpha == 0)
        // Every edge has ink within a few pixels of it.
        let context = PhotoProbe.draw(width: image.width, height: image.height, alpha: true) { $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
        let edges = [CGRect(x: 0, y: 0, width: 4, height: image.height), CGRect(x: image.width - 4, y: 0, width: 4, height: image.height),
                     CGRect(x: 0, y: 0, width: image.width, height: 4), CGRect(x: 0, y: image.height - 4, width: image.width, height: 4)]
        for edge in edges { #expect(inked(try #require(context.cropping(to: edge))) > 0) }
        let photo = try RecordPhotoImport.photo(from: image)
        #expect(photo.fileExtension == "png" && photo.pixelWidth == 1200 && photo.name == nil)
        #expect(SignatureInk().image() == nil)
    }

    /// Pieces of a stroke wound opposite ways would leave holes where they overlap.
    @Test("Strokes are solid along their length")
    func solid() throws {
        for (pressure, speed) in [(nil, 200), (nil, 3000), (0.2, 400), (1, 400)] as [(Double?, Double)] {
            let ink = scrawl(pressure: pressure, pointsPerSecond: speed), bounds = ink.bounds
            let image = try #require(ink.image())
            let scale = Double(image.width) / bounds.width
            let spots = ink.strokes[0].spots
            for (a, b) in zip(spots, spots.dropFirst()).dropFirst().dropLast() {
                // The curve runs through the middles between spots.
                let x = ((a.center.x + b.center.x) / 2 - bounds.minX) * scale, y = ((a.center.y + b.center.y) / 2 - bounds.minY) * scale
                #expect(PhotoProbe.pixel(image, x: Int(x), y: Int(y)).alpha > 240)
                if spots.count > 60 { break }
            }
        }
    }

    @Test("Pressing harder, or going slower with a mouse, makes thicker ink")
    func thickness() {
        func width(_ ink: SignatureInk) -> Double { ink.strokes[0].spots[100].width }
        #expect(width(scrawl(pressure: 0.9)) > width(scrawl(pressure: 0.3)) * 1.3)
        #expect(width(scrawl(pointsPerSecond: 150)) > width(scrawl(pointsPerSecond: 1500)) * 1.3)
        // The same whatever the speed, when pressure is felt.
        #expect(abs(width(scrawl(pressure: 0.5, pointsPerSecond: 150)) - width(scrawl(pressure: 0.5, pointsPerSecond: 1500))) < 0.01)
    }

    @Test("Strokes are undone one at a time, dots count, and nonsense is passed over")
    func editing() {
        let ink = scrawl()
        let wide = ink.bounds
        ink.beginStroke(at: CGPoint(x: 700, y: 20), time: 5)
        ink.endStroke(at: CGPoint(x: 700, y: 20), time: 5.1)
        #expect(ink.strokeCount == 2 && ink.bounds.maxX > 700)
        ink.undoStroke()
        #expect(ink.strokeCount == 1 && ink.bounds == wide)
        ink.beginStroke(at: CGPoint(x: Double.nan, y: 0), time: 6)
        ink.continueStroke(to: CGPoint(x: 0, y: Double.infinity), pressure: .nan, time: .nan)
        #expect(ink.strokeCount == 1 && ink.bounds == wide)
        ink.clear()
        #expect(ink.isEmpty && ink.bounds.isNull)
        ink.undoStroke()
        ink.continueStroke(to: .zero, time: 0)
        ink.endStroke(at: .zero, time: 0)
        #expect(ink.isEmpty)
    }

    @Test("A quick flick with no points between its ends is still a line")
    func flick() {
        let ink = SignatureInk()
        ink.beginStroke(at: CGPoint(x: 0, y: 0), time: 0)
        ink.endStroke(at: CGPoint(x: 100, y: 0), time: 0.02)
        #expect(ink.bounds.width > 50)
    }

    // MARK: From pictures

    /// The scrawl in blue ink on paper that's darker toward one side, as a photo of it would be.
    private func onPaper(ink color: CGColor, light: CGFloat = 0.95, dark: CGFloat = 0.55) -> CGImage {
        PhotoProbe.draw(width: 800, height: 400, alpha: false) { context in
            for x in 0..<800 {
                let level = light + (dark - light) * CGFloat(x) / 800
                context.setFillColor(CGColor(srgbRed: level, green: level, blue: level * 0.97, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 1, height: 400))
            }
            context.translateBy(x: 100, y: 100)
            scrawl().draw(in: context, color: color)
        }
    }

    @Test("A signature photographed on shaded paper is lifted off it")
    func lifting() throws {
        let page = onPaper(ink: CGColor(srgbRed: 0.05, green: 0.1, blue: 0.5, alpha: 1))
        let lifted = try SignatureInk.lifted(from: page)
        // About the scrawl's own size: the shadow wasn't taken for ink.
        #expect(abs(lifted.width - 302) <= 8 && abs(lifted.height - 82) <= 8)
        let context = CGContext(data: nil, width: lifted.width, height: lifted.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(lifted, in: CGRect(x: 0, y: 0, width: lifted.width, height: lifted.height))
        let pixels = PhotoPixels(context)!
        var clear = 0, blue = 0
        for y in 0..<lifted.height {
            for x in 0..<lifted.width {
                let pixel = pixels[x, y]
                if pixel.alpha == 0 { clear += 1 }
                if pixel.alpha == 255, pixel.blue > pixel.red { blue += 1 }
            }
        }
        #expect(clear > lifted.width * lifted.height / 2 && blue > 200)
    }

    @Test("A sketch with a clear background is trimmed, and white ink turned black")
    func sketches() throws {
        let sketch = PhotoProbe.draw(width: 800, height: 400, alpha: true) { context in
            context.translateBy(x: 100, y: 100)
            scrawl().draw(in: context, color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        }
        let lifted = try SignatureInk.lifted(from: sketch)
        #expect(abs(lifted.width - 302) <= 8 && abs(lifted.height - 82) <= 8)
        let photo = try RecordPhotoImport.photo(from: lifted)
        #expect(photo.fileExtension == "png")
        #expect(inked(lifted) > 200)
        let context = PhotoProbe.draw(width: lifted.width, height: lifted.height, alpha: false) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: lifted.width, height: lifted.height))
            context.draw(lifted, in: CGRect(x: 0, y: 0, width: lifted.width, height: lifted.height))
        }
        #expect((0..<lifted.width).contains { PhotoProbe.pixel(context, x: $0, y: lifted.height / 2).red < 60 })
    }

    @Test("A picture with no writing says so")
    func noInk() {
        for alpha in [true, false] {
            let blank = PhotoProbe.draw(width: 300, height: 200, alpha: alpha) { context in
                guard !alpha else { return }
                context.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.88, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            }
            #expect(throws: RecordPhotoError.noInk) { try SignatureInk.lifted(from: blank) }
        }
        #expect(throws: RecordPhotoError.noInk) { try SignatureInk.lifted(from: PhotoProbe.draw(width: 1, height: 1, alpha: false) { _ in }) }
    }
}
