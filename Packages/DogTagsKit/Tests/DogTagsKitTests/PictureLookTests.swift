import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// How a picture's look changes it: gray or one color, its contrast, and edges that fade away.
@Suite struct PictureLookTests {
    private typealias P = RenderProbe
    private let tint = RGBAColor(red: 0.2, green: 0.4, blue: 0.6)
    private let frame = CGRect(x: 10, y: 10, width: 40, height: 30)

    /// 200 × 150 dots of many colors, darker on the left than on the right. With `isClear`, its bottom half is half see-through and its
    /// bottom left quarter not there at all.
    private static func photo(isClear: Bool = false) -> Data {
        let width = 200, height = 150
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: RenderPaint.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let start = (y * width + x) * 4, light = Double(x) / Double(width - 1), alpha = isClear && y >= height / 2 ? (x < width / 2 ? 0 : 0.5) : 1
                for (part, sway) in [Double(y) / 150, 1 - Double(y) / 150, Double((x + y) % 50) / 50].enumerated() {
                    bytes[start + part] = UInt8((min(max(light + (sway - 0.5) * 0.5 * (1 - abs(light * 2 - 1)), 0), 1) * alpha * 255).rounded())
                }
                bytes[start + 3] = UInt8((alpha * 255).rounded())
            }
        }
        return CardProbe.png(context.makeImage()!)
    }

    private func picture(_ data: Data, _ look: PictureLook, fileExtension: String = "png", in assets: inout AssetStore, change: (inout ImageContent) -> Void = { _ in }) -> Layer {
        var image = ImageContent(asset: assets.add(data, fileExtension: fileExtension), pixelWidth: 200, pixelHeight: 150, look: look)
        change(&image)
        return Layer(name: "Picture", content: .image(image), placement: Placement(frame: frame))
    }

    /// A picture on a clear card, so what it leaves see-through shows.
    private func drawn(_ look: PictureLook, isClear: Bool = false, dpi: Double = P.dpi, options: RenderOptions = .print, background: Fill = .none,
                       change: (inout ImageContent) -> Void = { _ in }) throws -> P.Bitmap {
        var assets = AssetStore()
        let layer = picture(Self.photo(isClear: isClear), look, in: &assets, change: change)
        return try #require(P.render(P.design([layer], background: background), assets: assets, dpi: dpi, options: options))
    }

    /// Every pixel well inside the frame.
    private func pixels(_ bitmap: P.Bitmap, in frame: CGRect? = nil) -> [RenderPixel] {
        let frame = (frame ?? self.frame).insetBy(dx: 0.3, dy: 0.3), scale = bitmap.dpi / Units.millimetersPerInch
        return (Int(frame.minY * scale)..<Int(frame.maxY * scale)).flatMap { y in (Int(frame.minX * scale)..<Int(frame.maxX * scale)).map { bitmap.pixel($0, y) } }
    }

    // MARK: Colors

    /// One color: only shades from it to white, by how light the picture was.
    @Test func aTintedPictureIsAllShadesOfItsTint() throws {
        let all = pixels(try drawn(PictureLook(tone: .tinted, tint: tint)))
        func isBetween(_ pixel: RenderPixel) -> Bool {
            // How far from the tint to white, as each part of the color has it.
            let parts = [(pixel.red, 51), (pixel.green, 102), (pixel.blue, 153)].map { Double($0 - $1) / Double(255 - $1) }
            return parts.allSatisfy { $0 > -0.015 && abs($0 - parts[0]) < 0.02 }
        }
        #expect(all.allSatisfy(isBetween) && all.allSatisfy { $0.alpha == 255 })
        #expect(all.contains { $0.isClose(to: RenderPixel(51, 102, 153), tolerance: 6) } && all.contains { $0.isClose(to: .white, tolerance: 6) })
        #expect(Set(all.map(\.red)).count > 150)
    }

    @Test func aGrayPictureHasNoColor() throws {
        let gray = try drawn(PictureLook(tone: .gray)), plain = try drawn(.plain)
        #expect(pixels(gray).allSatisfy { $0.red == $0.green && $0.green == $0.blue })
        // As light as each color looks.
        for (own, before) in zip(pixels(gray), pixels(plain)) where abs(Double(own.red) - (Double(before.red) * 0.2126 + Double(before.green) * 0.7152 + Double(before.blue) * 0.0722)) > 4 {
            Issue.record("\(before) became \(own)")
            break
        }
    }

    /// A tint that's see-through is as it is on the card's white, not a hole in the picture.
    @Test func aTintIsNeverSeeThrough() throws {
        let half = try drawn(PictureLook(tone: .tinted, tint: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.5)))
        #expect(pixels(half).allSatisfy { $0.alpha == 255 && $0.red >= 126 })
    }

    @Test func contrastMovesShadesFromTheMiddleOrToIt() throws {
        func shades(_ contrast: Double) throws -> [Int] {
            let bitmap = try drawn(PictureLook(tone: .gray, contrast: contrast))
            return stride(from: 10.4, through: 49.6, by: 0.5).map { bitmap.at($0, 25).red }
        }
        let none = try shades(0), more = try shades(0.5), most = try shades(1), less = try shades(-0.5), flat = try shades(-1)
        for index in none.indices {
            // Darks darker and lights lighter, but never past the ends, and the other way round.
            if none[index] < 120 { #expect(most[index] <= more[index] && more[index] <= none[index] && none[index] <= less[index] + 1) }
            if none[index] > 135 { #expect(most[index] >= more[index] && more[index] >= none[index] && none[index] >= less[index] - 1) }
        }
        #expect(flat.allSatisfy { (127...128).contains($0) })
        #expect(Set(most).count > 25)
        // In color, each part of it.
        let color = try drawn(PictureLook(contrast: 1)), plain = try drawn(.plain)
        for (own, before) in zip(pixels(color), pixels(plain)) where before.green < 100 { #expect(own.green <= before.green + 1) }
    }

    @Test func aClearPictureStaysAsClear() throws {
        let plain = try drawn(.plain, isClear: true)
        for look in [PictureLook(tone: .tinted, tint: tint), PictureLook(tone: .gray), PictureLook(contrast: 0.6)] {
            let toned = try drawn(look, isClear: true)
            #expect(zip(pixels(toned), pixels(plain)).allSatisfy { abs($0.alpha - $1.alpha) <= 1 })
        }
        // What's half there has the colors it has where it's whole.
        let tinted = try drawn(PictureLook(tone: .tinted, tint: tint), isClear: true)
        let faint = pixels(tinted, in: CGRect(x: 31, y: 26, width: 18, height: 13))
        #expect(faint.allSatisfy { (126...129).contains($0.alpha) && $0.red >= 49 && $0.green >= 100 && $0.blue >= 151 })
    }

    // MARK: Fading

    @Test(arguments: MaskShape.allCases) func fadedEdgesReachClear(_ mask: MaskShape) throws {
        let bitmap = try drawn(PictureLook(edgeFade: 0.25)) { $0.mask = mask; $0.maskCornerRadius = 6 }
        // Whole in the middle, nothing at the edges, and never less further in.
        #expect(bitmap.at(30, 25).alpha == 255)
        for place in [(10.1, 25.0), (49.9, 25), (30, 10.1), (30, 39.9)] { #expect(bitmap.at(place.0, place.1).alpha <= 3) }
        let across = stride(from: 10.05, to: 30, by: 0.1).map { bitmap.at($0, 25).alpha }, down = stride(from: 10.05, to: 25, by: 0.1).map { bitmap.at(30, $0).alpha }
        for way in [across, down] {
            #expect(zip(way, way.dropFirst()).allSatisfy { $0 <= $1 + 1 } && way.last == 255)
            // It takes as long as it's said to: a quarter of 30.
            #expect(abs(Double(way.count { $0 < 250 }) / 10 - 7.2) < (mask == .ellipse && way == across ? 3 : 0.6))
        }
        // The corners as well, whatever their shape.
        for (x, y) in [(10.5, 10.5), (49.5, 10.5), (10.5, 39.5), (49.5, 39.5)] { #expect(bitmap.at(x, y).alpha <= 3) }
        // The same on all sides.
        for (x, y) in [(13.0, 14.0), (17, 12), (20, 20)] {
            let own = bitmap.at(x, y).alpha
            #expect([bitmap.at(59.95 - x, y), bitmap.at(x, 49.95 - y), bitmap.at(59.95 - x, 49.95 - y)].allSatisfy { abs($0.alpha - own) <= 4 })
        }
    }

    /// The edges are those of what shows, not of the frame or of what a crop leaves out.
    @Test func whatFadesIsWhatShows() throws {
        // A square of the picture's middle, fitted into the frame: 30 wide, from 15 to 45.
        let bitmap = try drawn(PictureLook(edgeFade: 0.2)) { $0.scaling = .fit; $0.crop = Rect(x: 0.125, y: 0, width: 0.75, height: 1) }
        #expect(bitmap.at(14.5, 25).alpha == 0 && bitmap.at(15.2, 25).alpha <= 3 && bitmap.at(44.8, 25).alpha <= 3)
        #expect(bitmap.at(18, 25).alpha > 60 && bitmap.at(18, 25).alpha < 200 && bitmap.at(21.5, 25).alpha == 255)
    }

    @Test func fadedPicturesShowWhatsBehindThem() throws {
        let bitmap = try drawn(PictureLook(tone: .tinted, tint: tint, edgeFade: 0.3), background: .solid(RGBAColor(red: 1, green: 0, blue: 0)))
        #expect(bitmap.at(10.1, 25).isClose(to: RenderPixel(255, 0, 0), tolerance: 4) && bitmap.at(30, 25).red < 220 && bitmap.at(30, 25).blue > 100)
    }

    // MARK: Everywhere the same

    private static let looks = [PictureLook.ghost, PictureLook(tone: .gray, contrast: 0.4), PictureLook(contrast: -0.3, edgeFade: 0.5)]

    @Test(arguments: looks) func theScreenAPDFAndAPageHaveTheSame(_ look: PictureLook) throws {
        var assets = AssetStore()
        let design = P.design([picture(Self.photo(), look, in: &assets) { $0.mask = .ellipse }])
        let exact = try #require(P.render(design, assets: assets, dpi: 300)), screen = try #require(P.render(design, assets: assets, dpi: 300, options: .screen))
        let data = CardRenderer.pdfData(of: [.front], in: design, assets: assets)
        let drawn = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
        let context = try #require(CGContext(data: nil, width: exact.width, height: exact.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
        context.scaleBy(x: 300 / 72, y: 300 / 72)
        context.drawPDFPage(drawn)
        let pdf = try #require(context.makeImage().flatMap { P.Bitmap($0, dpi: 300) })
        // Without a resin panel, whose rule keeps dark colors from being printed with it.
        let plan = CardProbe.colorAlone, page = try #require(CardProbe.page(design, plan, assets: assets)), panel = try #require(CardProbe.panel(.color, of: design, plan, assets: assets))
        for x in stride(from: 11.0, to: 50, by: 3) {
            // Not where the oval's own edge runs, whose dots are partly covered.
            for y in stride(from: 11.0, to: 40, by: 3) where abs(hypot((x - 30) / 20, (y - 25) / 15) - 1) > 0.04 {
                let pixel = exact.at(x, y)
                #expect(screen.at(x, y).isClose(to: pixel, tolerance: 6) && pdf.at(x, y).isClose(to: pixel, tolerance: 6), "\(x), \(y)")
                for dot in [page.at(x, y), panel.at(x, y)] {
                    let own = RenderPixel(Int(dot >> 16), Int(dot >> 8 & 0xFF), Int(dot & 0xFF))
                    #expect(own.isClose(to: pixel, tolerance: 8), "\(x), \(y)")
                }
            }
        }
    }

    @Test func artworkIsTonedAndFadedToo() throws {
        let art = P.pdfData(width: 200, height: 150, left: RGBAColor(red: 0, green: 0, blue: 0), right: RGBAColor(red: 1, green: 1, blue: 0))
        func drawn(_ look: PictureLook, _ options: RenderOptions = .print) throws -> P.Bitmap {
            var assets = AssetStore()
            let layer = picture(art, look, fileExtension: "pdf", in: &assets)
            return try #require(P.render(P.design([layer], background: .none), assets: assets, options: options))
        }
        for options in [RenderOptions.print, .screen] {
            let tinted = try drawn(PictureLook(tone: .tinted, tint: tint), options)
            #expect(tinted.at(20, 25).isClose(to: RenderPixel(51, 102, 153)) && tinted.at(40, 25).red == Int((51 + 204 * 0.9278).rounded()))
            let faded = try drawn(PictureLook(edgeFade: 0.2), options)
            #expect(faded.at(10.1, 25).alpha <= 3 && faded.at(20, 25).isClose(to: .black) && faded.at(40, 25).isClose(to: RenderPixel(255, 255, 0)))
        }
        // Only faded, it's still artwork in a PDF.
        var assets = AssetStore()
        let faded = picture(art, PictureLook(edgeFade: 0.2), fileExtension: "pdf", in: &assets), plainPDF = CardRenderer.pdfData(of: [.front], in: P.design([faded]), assets: assets)
        #expect(plainPDF.count < 40_000)
    }

    @Test func opacityAndBlendingWorkOnTheLook() throws {
        var assets = AssetStore()
        var layer = picture(Self.photo(), PictureLook(tone: .tinted, tint: tint, edgeFade: 0.1), in: &assets)
        let whole = try #require(P.render(P.design([layer]), assets: assets))
        layer.opacity = 0.5
        let half = try #require(P.render(P.design([layer]), assets: assets))
        layer.opacity = 1
        layer.blendMode = .multiply
        let ground = RGBAColor(red: 0.5, green: 1, blue: 1), multiplied = try #require(P.render(P.design([layer], background: .solid(ground)), assets: assets))
        for (x, y) in [(10.1, 20.0), (12, 25), (15, 15), (25, 25), (45, 30)] {
            let own = whole.at(x, y)
            #expect(half.at(x, y).isClose(to: RenderPixel((own.red + 255) / 2, (own.green + 255) / 2, (own.blue + 255) / 2), tolerance: 3))
            #expect(multiplied.at(x, y).isClose(to: RenderPixel(own.red / 2, own.green, own.blue), tolerance: 4))
        }
    }

    // MARK: Stand-ins

    /// The stand-in for each person's photo has the look their photo will.
    @Test func aStandInHasTheSameLook() throws {
        func drawn(_ look: PictureLook) throws -> P.Bitmap {
            let content = PlaceholderContent(kind: .photo, look: look)
            // Only the screen has them.
            return try #require(P.render(P.design([Layer(name: "Photo", content: .placeholder(content), placement: Placement(frame: frame))], background: .none), options: .screen))
        }
        let plain = try drawn(.plain), tinted = try drawn(PictureLook(tone: .tinted, tint: tint)), faded = try drawn(PictureLook(edgeFade: 0.2)), gray = try drawn(PictureLook(tone: .gray))
        #expect(pixels(plain) == pixels(gray))
        #expect(pixels(tinted).allSatisfy { $0.red < $0.green && $0.green < $0.blue && $0.red >= 51 })
        #expect(faded.at(10.1, 25).alpha <= 3 && faded.at(30, 25) == plain.at(30, 25))
        let half = faded.at(13, 25)
        #expect((60...200).contains(half.alpha) && half.isClose(to: RenderPixel(plain.at(13, 25).red, plain.at(13, 25).green, plain.at(13, 25).blue, half.alpha), tolerance: 3))
    }

    // MARK: One shade of ink

    /// A signature that's toned blue is as solid in black ink as a black one: ink has no lighter blue.
    @Test func aTintedSignatureIsSolidInOneShade() throws {
        let data = Self.signature()
        func page(_ look: PictureLook) throws -> CardProbe.Dots {
            var assets = AssetStore()
            var layer = picture(data, look, in: &assets)
            layer.channel = .resinBlack
            return try #require(CardProbe.page(P.design([layer]), assets: assets))
        }
        let plain = try page(.plain), tinted = try page(PictureLook(tone: .tinted, tint: tint))
        #expect(plain.shades == [0, 0xFF_FFFF] && tinted.shades == [0, 0xFF_FFFF])
        #expect(plain.black(in: frame) > 0.05 && abs(tinted.black(in: frame) / plain.black(in: frame) - 1) < 0.05)
        // Faded, a photo is dots all the way: there's no gray.
        var assets = AssetStore()
        var photo = picture(Self.photo(), .ghost, in: &assets)
        photo.channel = .resinBlack
        #expect(try #require(CardProbe.page(P.design([photo]), assets: assets)).shades == [0, 0xFF_FFFF])
    }

    /// A black wave on nothing.
    private static func signature() -> Data {
        let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setLineWidth(24)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: 80, y: 300))
        for step in 1...80 { context.addLine(to: CGPoint(x: 80 + Double(step) * 8, y: 300 + sin(Double(step) / 6) * 180)) }
        context.strokePath()
        return CardProbe.png(context.makeImage()!)
    }

    // MARK: What it costs

    /// A plain look goes the way pictures always have: no copy, and the same pixels as one that says nothing of looks.
    @Test func aPlainLookCostsNothing() throws {
        #expect(RenderLooks.Toning(.plain) == nil && RenderLooks.Toning(PictureLook(tint: tint, edgeFade: 0.3)) == nil && !RenderLooks.isFaded(.plain))
        // Contrast too little to see is none.
        #expect(RenderLooks.Toning(PictureLook(contrast: 0.001)) == nil)
        for mask in MaskShape.allCases {
            let plain = try drawn(.plain, isClear: true) { $0.mask = mask }, other = try drawn(PictureLook(tint: tint, contrast: 0.001), isClear: true) { $0.mask = mask }
            #expect(pixels(plain) == pixels(other))
        }
    }

    /// Sliding through every tint and contrast keeps only a few copies.
    @Test func onlyAFewTonedCopiesAreKept() throws {
        var assets = AssetStore()
        let asset = assets.add(Self.photo(), fileExtension: "png"), cache = RenderImageCache(), source = cache.source(asset, in: assets)
        var tones: [RenderLooks.Toning] = []
        for step in 1...100 {
            let toning = try #require(RenderLooks.Toning(PictureLook(tone: .tinted, tint: tint, contrast: Double(step) / 100)))
            tones.append(toning)
            #expect(cache.bitmap(asset, source: source, longEdge: 200, toning: toning) != nil)
            #expect(cache.tonedCopyCount(of: asset, longEdge: 200) <= RenderImageCache.tonedCopyLimit)
        }
        #expect(cache.tonedCopyCount(of: asset, longEdge: 200) == RenderImageCache.tonedCopyLimit)
        // The last one is kept, so drawing it again takes no work.
        let last = try #require(tones.last), known = try #require(cache.bitmap(asset, source: source, longEdge: 200, toning: last))
        #expect(cache.bitmap(asset, source: source, longEdge: 200, toning: last) === known)
        // Another size is counted on its own.
        #expect(cache.bitmap(asset, source: source, longEdge: 100, toning: last) != nil && cache.tonedCopyCount(of: asset, longEdge: 100) == 1)
    }

    @Test func aBigPictureIsTonedQuickly() throws {
        let context = try #require(CGContext(data: nil, width: 2000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
        for step in 0..<20 {
            context.setFillColor(CGColor(srgbRed: Double(step) / 20, green: 0.5, blue: 1 - Double(step) / 20, alpha: 1))
            context.fill(CGRect(x: step * 100, y: 0, width: 100, height: 1500))
        }
        let image = try #require(context.makeImage()), toning = try #require(RenderLooks.Toning(.ghost))
        // Three million dots, once: unoptimized, a second is plenty.
        let time = WorkTimer.seconds { #expect(toning.image(image) != nil) }
        #expect(time < 3)
    }

    // MARK: Hostile numbers

    @Test func strangeNumbersDoNoHarm() throws {
        let numbers = [Double.nan, .infinity, -.infinity, -5, 5, 1e300, -1e-300]
        for number in numbers {
            for tone in PictureTone.allCases {
                let look = PictureLook(tone: tone, tint: RGBAColor(red: number, green: 0.5, blue: 0.5, alpha: number), contrast: number, edgeFade: number)
                let bitmap = try drawn(look) { $0.mask = .roundedRectangle; $0.maskCornerRadius = number }
                // Something's there, wherever it fades.
                #expect(bitmap.at(30, 25).alpha > 200, "\(tone) \(number)")
            }
        }
        // A frame that's all but a line.
        var assets = AssetStore()
        var layer = picture(Self.photo(), .ghost, in: &assets)
        for size in [(1e-6, 30.0), (40, 1e-9), (0, 0), (1000, 0.01)] {
            layer.placement = Placement(x: 5, y: 5, width: size.0, height: size.1)
            #expect(P.render(P.design([layer]), assets: assets) != nil)
        }
    }
}
