import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct RenderImageTests {
    private let red = RGBAColor(red: 1, green: 0, blue: 0)
    private let blue = RGBAColor(red: 0, green: 0, blue: 1)
    private let redPixel = RenderPixel(255, 0, 0)
    private let bluePixel = RenderPixel(0, 0, 255)

    private func picture(_ asset: AssetID, frame: CGRect, scaling: ImageScaling = .fill, crop: Rect = .unit, mask: MaskShape = .none,
                         pixelWidth: Double = 200, pixelHeight: Double = 100) -> Layer {
        Layer(name: "Picture", content: .image(ImageContent(asset: asset, pixelWidth: pixelWidth, pixelHeight: pixelHeight, scaling: scaling,
                                                            crop: crop, mask: mask)),
              placement: Placement(frame: frame))
    }

    /// A store holding a picture whose left half is red and right half blue.
    private func store(_ data: Data, fileExtension: String) -> (AssetStore, AssetID) {
        var store = AssetStore()
        let id = store.add(data, fileExtension: fileExtension)
        return (store, id)
    }

    @Test func missingAndUnreadablePicturesDrawAPlaceholder() throws {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 20)
        let missing = picture(AssetID(rawValue: "0000.png"), frame: frame, mask: .ellipse)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([missing])))
        #expect(bitmap.at(30, 13).isClose(to: RenderPixel(230, 230, 230), tolerance: 2))
        #expect(bitmap.at(30, 20).red < 200)
        #expect(bitmap.at(10.5, 10.5) == .white)

        let (assets, id) = store(Data("not a picture".utf8), fileExtension: "png")
        let unreadable = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: frame)]), assets: assets))
        #expect(unreadable.at(30, 13).isClose(to: RenderPixel(230, 230, 230), tolerance: 2))

        let (pdfAssets, pdfID) = store(Data("%PDF-1.4 broken".utf8), fileExtension: "pdf")
        let brokenPDF = try #require(RenderProbe.render(RenderProbe.design([picture(pdfID, frame: frame)]), assets: pdfAssets, options: .screen))
        #expect(brokenPDF.at(30, 13).isClose(to: RenderPixel(230, 230, 230), tolerance: 2))
    }

    @Test func picturesFillFitAndStretch() throws {
        let (assets, id) = store(RenderProbe.pictureData(width: 200, height: 100, left: red, right: blue), fileExtension: "png")
        let wide = CGRect(x: 10, y: 10, width: 40, height: 20)
        let same = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: wide)]), assets: assets))
        #expect(same.at(12, 20).isClose(to: redPixel))
        #expect(same.at(48, 20).isClose(to: bluePixel))

        let square = CGRect(x: 10, y: 10, width: 30, height: 30)
        let filled = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: square, scaling: .fill)]), assets: assets))
        #expect(filled.at(12, 12).isClose(to: redPixel))
        #expect(filled.at(38, 38).isClose(to: bluePixel))
        #expect(filled.at(9.5, 25) == .white)

        let fitted = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: square, scaling: .fit)]), assets: assets))
        #expect(fitted.at(25, 12) == .white)
        #expect(fitted.at(12, 25).isClose(to: redPixel))
        #expect(fitted.at(38, 25).isClose(to: bluePixel))

        let stretched = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: square, scaling: .stretch)]), assets: assets))
        #expect(stretched.at(12, 12).isClose(to: redPixel))
        #expect(stretched.at(38, 38).isClose(to: bluePixel))
    }

    @Test func cropsAndMasksCutThePicture() throws {
        let (assets, id) = store(RenderProbe.pictureData(width: 200, height: 100, left: red, right: blue), fileExtension: "png")
        let frame = CGRect(x: 10, y: 10, width: 30, height: 30)
        let rightHalf = Rect(x: 0.5, y: 0, width: 0.5, height: 1)
        let cropped = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: frame, crop: rightHalf)]), assets: assets))
        #expect(cropped.at(11, 11).isClose(to: bluePixel))
        #expect(cropped.at(39, 39).isClose(to: bluePixel))

        let oval = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: frame, mask: .ellipse)]), assets: assets))
        #expect(oval.at(10.5, 10.5) == .white)
        #expect(oval.at(12, 25).isClose(to: redPixel))

        var rounded = picture(id, frame: frame, mask: .roundedRectangle)
        rounded.image?.maskCornerRadius = 6
        let corners = try #require(RenderProbe.render(RenderProbe.design([rounded]), assets: assets))
        #expect(corners.at(10.5, 10.5) == .white)
        #expect(corners.at(10.5, 25).isClose(to: redPixel))
    }

    @Test func photosAreDrawnUpright() throws {
        // A JPEG stored on its side (orientation 6): its stored left half shows along the top.
        let data = RenderProbe.pictureData(width: 200, height: 100, left: red, right: blue, orientation: 6)
        let (assets, id) = store(data, fileExtension: "jpg")
        let frame = CGRect(x: 10, y: 5, width: 20, height: 40)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: frame, pixelWidth: 100, pixelHeight: 200)]), assets: assets))
        #expect(bitmap.at(20, 8).isClose(to: redPixel, tolerance: 12))
        #expect(bitmap.at(20, 42).isClose(to: bluePixel, tolerance: 12))
    }

    @Test func pdfArtworkDrawsAsVectorsOrScreenBitmaps() throws {
        let (assets, id) = store(RenderProbe.pdfData(width: 200, height: 100, left: red, right: blue), fileExtension: "pdf")
        let frame = CGRect(x: 10, y: 10, width: 40, height: 20)
        for options in [RenderOptions.print, .screen] {
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([picture(id, frame: frame)]), assets: assets, options: options))
            #expect(bitmap.at(12, 20).isClose(to: redPixel))
            #expect(bitmap.at(48, 20).isClose(to: bluePixel))
        }
    }

    @Test func turnedPDFPagesDrawUpright() throws {
        // A page 200 × 100 points, its left half red, shown turned a quarter clockwise: red along the top.
        let content = "1 0 0 rg 0 0 100 100 re f 0 0 1 rg 100 0 100 100 re f"
        let text = """
        %PDF-1.4
        1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
        2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
        3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Rotate 90 /Contents 4 0 R >> endobj
        4 0 obj << /Length \(content.utf8.count) >> stream
        \(content)
        endstream endobj
        trailer << /Root 1 0 R >>
        %%EOF
        """
        let (assets, id) = store(Data(text.utf8), fileExtension: "pdf")
        let frame = CGRect(x: 10, y: 5, width: 20, height: 40)
        let source = RenderImageCache.shared.source(id, in: assets)
        try #require(source.isReadable)
        #expect(source.size == CGSize(width: 100, height: 200))
        for options in [RenderOptions.print, .screen] {
            let layer = picture(id, frame: frame, pixelWidth: 100, pixelHeight: 200)
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([layer]), assets: assets, options: options))
            #expect(bitmap.at(20, 8).isClose(to: redPixel))
            #expect(bitmap.at(20, 42).isClose(to: bluePixel))
        }
    }

    @Test func fadedPicturesBlendOnce() throws {
        let (assets, id) = store(RenderProbe.pictureData(width: 200, height: 100, left: .white, right: .white), fileExtension: "png")
        var layer = picture(id, frame: CGRect(x: 10, y: 10, width: 40, height: 20))
        layer.opacity = 0.5
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([layer], background: .solid(.black)), assets: assets))
        #expect(bitmap.at(30, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
    }

    @Test func picturesFarLargerThanAnyCardDontStopTheCardDrawing() throws {
        // A damaged file can make a picture so large that the pixels it would need can't be counted in a whole number.
        let (assets, id) = store(RenderProbe.pictureData(width: 4, height: 4, left: red, right: red), fileExtension: "png")
        let huge = picture(id, frame: CGRect(x: 0, y: 0, width: 1e20, height: 1e20), pixelWidth: 4, pixelHeight: 4)
        let mark = RenderProbe.rectangle(blue, CGRect(x: 10, y: 10, width: 20, height: 10))
        for options in [RenderOptions.print, .screen] {
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([huge, mark]), assets: assets, options: options))
            #expect(bitmap.at(20, 15).isClose(to: bluePixel))
        }
    }

    @Test func pictureFilesAreKeptReadUpToALimitInBytes() throws {
        // A megabyte's room: two pictures of over 600 kilobytes each don't both stay.
        let cache = RenderImageCache(sourceByteLimit: 1_000_000)
        let picture = RenderProbe.pictureData(width: 8, height: 8, left: red, right: blue)
        var assets = AssetStore()
        let first = assets.add(picture + Data(count: 600_000), fileExtension: "png")
        let second = assets.add(picture + Data(count: 600_001), fileExtension: "png")
        let read = cache.source(first, in: assets)
        #expect(read.isReadable && read.size == CGSize(width: 8, height: 8))
        #expect(cache.source(first, in: assets) === read)
        #expect(cache.source(second, in: assets).isReadable)
        // The first was let go to make room, so it's read again.
        #expect(cache.source(first, in: assets) !== read)
    }

    @Test func screenCopiesAreSizedToTheirPixels() throws {
        let (assets, id) = store(RenderProbe.pictureData(width: 2000, height: 1000, left: red, right: blue), fileExtension: "png")
        let source = RenderImageCache.shared.source(id, in: assets)
        #expect(source.size == CGSize(width: 2000, height: 1000))
        let small = try #require(RenderImageCache.shared.bitmap(id, source: source, longEdge: 181))
        #expect(small.width == 181)
        let full = try #require(RenderImageCache.shared.bitmap(id, source: source, longEdge: 5000))
        #expect(full.width == 2000 && full.height == 1000)
    }
}
