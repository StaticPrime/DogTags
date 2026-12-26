import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The pictures of a card that a driver of DogTags' own prints, held against the dots of a finished job, read back from its bytes.
@Suite struct DirectPreviewTests {
    // MARK: A clear coat in a shape

    private func coat(_ layers: [Layer], model: String = "quantum") throws -> (job: PanelDots, picture: RenderProbe.Bitmap, advice: [PrintAdvice]) {
        let profile = EvolisProbe.profile(model), driver = EvolisProbe.driver(model), design = RenderProbe.design(layers), choices = PrinterChoices(), assets = AssetStore()
        let raster = try driver.raster(for: design.size), plan = try #require(profile.plan(for: choices, sides: [.front]))
        let panels = try #require(CardComposer.panels(.front, of: design, assets: assets, plan: plan, raster: raster))
        let read = try #require(JobReading.read(try driver.job(for: DirectCard(front: panels), choices: choices), as: .evolis)?.job)
        let image = try #require(PrintSimulator.image(of: .front, in: design, assets: assets, plan: plan, panel: .overlay, raster: raster))
        return (try #require(read.sides.first?.overlay), try #require(RenderProbe.Bitmap(image, dpi: 300)), design.advice(for: profile, choices: choices, sides: [.front]))
    }

    /// How much of a place, in millimeters, has ink on it.
    private func share(_ dots: PanelDots, _ place: CGRect) -> Double {
        let columns = Int(place.minX / 25.4 * 300) + 2..<Int(place.maxX / 25.4 * 300) + 2, rows = Int(place.minY / 25.4 * 300) + 5..<Int(place.maxY / 25.4 * 300) + 5
        return Double(rows.reduce(0) { sum, y in sum + columns.count { dots[$0, y] != 0 } }) / Double(columns.count * rows.count)
    }

    /// The printer has one strength of it. A faded mark is a pattern of dots, and the picture has the same ones.
    @Test func aFaintClearCoatIsAPatternOfDots() throws {
        let place = CGRect(x: 20, y: 15, width: 30, height: 20)
        for opacity in [0.25, 0.4, 0.7] {
            var mark = CardProbe.box(.black, place, .overlayMask)
            mark.opacity = opacity
            let got = try coat([mark]), printed = share(got.job, place.insetBy(dx: 1, dy: 1))
            #expect(abs(printed - opacity) < 0.05, "\(opacity): \(printed)")
            var shown = 0
            for y in 200..<400 { for x in 260..<560 where (got.picture.pixel(x, y).red < 246) != (got.job[x + 2, y + 5] != 0) { shown += 1 } }
            #expect(shown == 0, "\(opacity): \(shown) dots")
        }
    }

    /// Lines thinner than a dot, as a watermark's are, still print.
    @Test func fineLinesOfClearCoatPrint() throws {
        let place = CGRect(x: 5, y: 5, width: 70, height: 40)
        var pattern = PatternContent(kind: .fineLines)
        pattern.lineWidth = 0.1
        let layer = Layer(name: "Lines", content: .pattern(pattern), placement: Placement(frame: place), channel: .overlayMask)
        let printed = share(try coat([layer]).job, place)
        #expect(printed > 0.02 && printed < 0.9, "\(printed)")
    }

    /// Marks that put nothing on the card leave the whole of it its coat, rather than none.
    @Test func marksWithNothingInThemLeaveTheWholeCoat() throws {
        var gone = CardProbe.box(.black, CGRect(x: 20, y: 15, width: 30, height: 20), .overlayMask)
        gone.opacity = 0
        for (layer, name) in [(gone, "faded away"), (CardProbe.text("", CGRect(x: 20, y: 15, width: 30, height: 20), .overlayMask), "empty"), (CardProbe.box(.white, CGRect(x: 20, y: 15, width: 30, height: 20), .overlayMask), "white")] {
            let got = try coat([CardProbe.box(RGBAColor(red: 1, green: 0, blue: 0), CGRect(x: 2, y: 2, width: 20, height: 10), .color), layer])
            #expect(share(got.job, CGRect(x: 1, y: 1, width: 80, height: 50)) == 1, "\(name)")
            #expect(!got.advice.contains { $0.kind == .coatOnlyThere }, "\(name)")
        }
    }
}
