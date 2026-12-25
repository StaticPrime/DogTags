import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// How microtext comes out: on screen, in a PDF, and in one shade of ink.
@Suite struct MicrotextDrawingTests {
    private typealias P = CardProbe
    private let blue = RGBAColor(red: 0.1, green: 0.25, blue: 0.5)
    private let frame = CGRect(x: 10, y: 10, width: 40, height: 24)

    private func micro(_ string: String = "Ana Silva A-1042", path: MicrotextPath = .frame, size: Double = 3, color: RGBAColor = .black, separator: String = " • ",
                       in frame: CGRect? = nil, on channel: PrintChannel = .color) -> Layer {
        P.layer(.microtext(MicrotextContent(string: string, path: path, font: FontSpec.bold.withSize(size), color: color, separator: separator)), frame ?? self.frame, channel)
    }

    /// How dark a rectangle on the card is, from 0 to 1.
    private func darkness(_ bitmap: RenderProbe.Bitmap, in rect: CGRect) -> Double {
        let scale = bitmap.dpi / Units.millimetersPerInch
        var total = 0, count = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                let pixel = bitmap.pixel(x, y)
                total += 255 * 3 - pixel.red - pixel.green - pixel.blue
                count += 3
            }
        }
        return Double(total) / Double(max(count, 1)) / 255
    }

    // MARK: As it looks

    @Test(arguments: MicrotextPath.allCases) func allOfItIsInsideItsFrame(_ path: MicrotextPath) throws {
        for (string, size) in [("Ana Silva A-1042", 3.0), ("Nguyễn Ấnh", 6), ("محمد الكندي", 5), ("gjpqy ÅÊ", 9)] {
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([micro(string, path: path, size: size)]), dpi: 600))
            #expect(bitmap.darkPixels(in: frame) > 500, "\(string)")
            let scale = 600 / Units.millimetersPerInch, reach = frame.insetBy(dx: -0.1, dy: -0.1)
            var stray = 0
            for y in 200..<bitmap.height - 200 {
                for x in 200..<bitmap.width - 200 where bitmap.pixel(x, y).red < 200 && !reach.contains(CGPoint(x: Double(x) / scale, y: Double(y) / scale)) { stray += 1 }
            }
            #expect(stray == 0, "\(string)")
        }
    }

    /// Too small to see, it's a line as dark as the letters are; and what shows doesn't jump where one becomes the other.
    @Test(arguments: MicrotextPath.allCases) func smallOnScreenItsALineAsDark(_ path: MicrotextPath) throws {
        for string in ["Ana Silva A-1042", "MEMBER", "محمد الكندي"] {
            let design = RenderProbe.design([micro(string, path: path)])
            let exact = try darkness(#require(RenderProbe.render(design, dpi: 1000)), in: frame)
            for dpi in [30.0, 50, 72, 95, 97] {
                // The type is 3 points: 4 pixels at 96 to the inch.
                let shown = try darkness(#require(RenderProbe.render(design, dpi: dpi, options: .screen)), in: frame.insetBy(dx: -1, dy: -1)) * 42 * 26 / 40 / 24
                #expect(abs(shown / exact - 1) < 0.1, "\(string) at \(dpi): \(shown), \(exact)")
            }
        }
        // Printed or exported, however small, it's letters.
        let layout = RenderMicrotext.layout(MicrotextContent(string: "OOOO"), size: frame.size)
        #expect(!layout.strips.isEmpty)
    }

    @Test func itTakesItsLayersOpacityAndTurn() throws {
        var layer = micro("■", path: .lines, size: 20, color: blue, separator: "")
        layer.opacity = 0.5
        layer.placement.rotation = 90
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 600))
        // Turned about the middle, its frame is 24 by 40.
        let turned = CGRect(x: 18, y: 2, width: 24, height: 40)
        #expect(bitmap.darkPixels(in: turned.insetBy(dx: 0, dy: 1), below: 250) > 1_000)
        #expect(bitmap.darkPixels(in: CGRect(x: 10, y: 10, width: 7.8, height: 24), below: 250) == 0)
        var darkest = 255
        for y in 100..<900 { for x in 420..<990 { darkest = min(darkest, bitmap.pixel(x, y).red) } }
        #expect(abs(darkest - (255 + 26) / 2) <= 2)
    }

    @Test func aPDFKeepsItAsType() throws {
        let layers = MicrotextPath.allCases.map { micro(path: $0, color: blue) }
        let data = CardRenderer.pdfData(of: [.front], in: RenderProbe.design(layers), assets: AssetStore())
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("/Font") && !text.contains("/Image"))
        // It draws like the bitmap.
        let drawn = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
        let context = try #require(CGContext(data: nil, width: 1011, height: 638, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
        context.scaleBy(x: 300 / 72, y: 300 / 72)
        context.setAllowsFontSmoothing(false)
        context.drawPDFPage(drawn)
        let page = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 300) })
        let bitmap = try #require(RenderProbe.render(RenderProbe.design(layers), dpi: 300))
        #expect(abs(darkness(page, in: frame) / darkness(bitmap, in: frame) - 1) < 0.03)
    }

    // MARK: One shade of ink

    private static let rasters = [300.0, 600].map { CardRaster(card: BadgeDesign.blank().size, dotsPerInch: $0) }

    @Test(arguments: MicrotextPath.allCases) func resinHasNoGray(_ path: MicrotextPath) throws {
        let layers = [micro(path: path, color: blue, on: .resinBlack), micro(path: path, in: CGRect(x: 52, y: 10, width: 30, height: 24), on: .resinBlack)]
        for raster in Self.rasters {
            var plan = P.color
            plan.dotsPerInch = raster.dotsPerInch
            let page = try #require(P.page(RenderProbe.design(layers), plan, raster: raster))
            #expect(page.shades == [0, 0xFF_FFFF])
            #expect(page.all.count { $0 == 0 } > 2_000)
        }
        let panel = try #require(P.panel(.resinBlack, of: RenderProbe.design(layers)))
        #expect(panel.shades == [0, 0xFF_FFFF])
    }

    /// Each letter is the same dots wherever it is, with its stems whole.
    @Test func lettersInResinAreAllAlike() throws {
        let place = CGRect(x: 10, y: 10, width: 33.7, height: 1.4)
        for size in [2.5, 3, 3.5] {
            let page = try #require(P.page(RenderProbe.design([micro("I", path: .lines, size: size, separator: "", in: place, on: .resinBlack)])))
            let row = (0..<page.width).map { page.dot($0, Int((10 + size * 0.24) / 25.4 * 300)) == 0 }
            // How many dots across each stem is.
            let stems = row.split(separator: false).map(\.count)
            #expect(stems.count > 50 && Set(stems).count == 1, "\(size): \(stems)")
        }
    }

    @Test func theWordsInResinHaveTheInkTheyShould() throws {
        let layer = micro(path: .lines, size: 4, on: .resinBlack), exact = try darkness(#require(RenderProbe.render(RenderProbe.design([layer]), dpi: 1200)), in: frame)
        let page = try #require(P.page(RenderProbe.design([layer])))
        #expect(abs(page.black(in: frame) / exact - 1) < 0.15)
    }

    @Test func whiteMicrotextStaysWhiteOnABand() throws {
        let band = P.box(.black, frame), white = micro(path: .lines, color: .white, on: .resinBlack)
        let page = try #require(P.page(RenderProbe.design([band, white]))), bare = page.inside(frame).count { $0 == 0xFF_FFFF }
        #expect(page.shades == [0, 0xFF_FFFF] && bare > 5_000 && page.black(in: frame) > 0.5)
        // And black on a red band that's all ink is bare, as text is, so it can be read.
        var group = RenderProbe.group([P.box(RGBAColor(red: 1, green: 0, blue: 0), frame, .color), micro(path: .lines)])
        group.channel = .resinBlack
        let read = try #require(P.page(RenderProbe.design([group]))).black(in: frame)
        #expect(read > 0.5 && read < 0.9)
    }

    @Test func fadedMicrotextIsSolidInResin() throws {
        let solid = micro(path: .lines, on: .resinBlack)
        var faded = solid, group = RenderProbe.group([solid], opacity: 0.6)
        faded.opacity = 0.6
        group.channel = .resinBlack
        let ink = try #require(P.page(RenderProbe.design([solid]))).all
        #expect(try #require(P.page(RenderProbe.design([faded]))).all == ink)
        #expect(try #require(P.page(RenderProbe.design([group]))).all == ink)
    }

    /// Color microtext over resin leaves the resin away where it is, and only there.
    @Test func colorMicrotextCoversResin() throws {
        let band = P.box(.black, frame), over = micro(path: .lines, size: 8, color: RGBAColor(red: 1, green: 0.9, blue: 0))
        let page = try #require(P.page(RenderProbe.design([band, over])))
        #expect(page.inside(frame).contains { $0 >> 16 > 0xF0 && $0 & 0xFF < 0x20 } && page.black(in: frame) > 0.4)
    }

    // MARK: Speed

    @Test func drawingItAgainIsQuick() throws {
        // At a window's size, on a screen with fine pixels. The tests are mostly run unoptimized, so this only catches what's far too slow.
        for path in MicrotextPath.allCases {
            let design = RenderProbe.design([micro(path: path, in: CGRect(x: 1, y: 1, width: 83, height: 52))]), blank = RenderProbe.design([])
            func seconds(_ design: BadgeDesign) -> Double {
                (0..<3).map { _ in WorkTimer.seconds { _ = CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 400, options: .screen) } }.min() ?? 0
            }
            _ = seconds(design)
            #expect(seconds(design) - seconds(blank) < 0.02, "\(path)")
        }
    }

    @Test func layoutsAreKept() {
        let microtext = MicrotextContent(string: "Kept between drawings"), first = RenderMicrotext.layout(microtext, size: CGSize(width: 40, height: 20))
        var red = microtext
        red.color = RGBAColor(red: 1, green: 0, blue: 0)
        // Whatever its color.
        #expect(RenderMicrotext.layout(red, size: CGSize(width: 40, height: 20)) === first)
        #expect(RenderMicrotext.layout(microtext, size: CGSize(width: 41, height: 20)) !== first)
    }
}
