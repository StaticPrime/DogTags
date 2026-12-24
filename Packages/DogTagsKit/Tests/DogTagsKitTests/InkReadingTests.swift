import CoreGraphics
import Foundation
import Testing
import Vision
@testable import DogTagsKit

/// Letters and bars in one shade of ink can still be read on the card, whatever they're over, in or drawn with.
@Suite struct InkReadingTests {
    private typealias P = CardProbe
    private let frame = CGRect(x: 10, y: 10, width: 60, height: 16)
    private let red = RGBAColor(red: 1, green: 0, blue: 0), yellow = RGBAColor(red: 1, green: 0.9, blue: 0), navy = RGBAColor(red: 0.05, green: 0.1, blue: 0.4)
    private let pale = RGBAColor(red: 0.8, green: 0.9, blue: 1)

    private func black(_ layers: [Layer], _ plan: CardPlan = P.color) throws -> Double {
        try #require(P.page(RenderProbe.design(layers), plan)).black(in: frame)
    }

    // MARK: Letters

    @Test(arguments: ["VISITOR", "VISITOR ⭐️", "VISITOR ♿️"]) func lettersWithEmojiPrintLikeAnyOthers(_ string: String) throws {
        // In color over a black band, white in resin over a red one, and in ink on the card.
        let onBlack = try #require(P.page(RenderProbe.design([P.box(.black, frame), P.text(string, size: 24, color: yellow, frame, .color)])))
        #expect(onBlack.inside(frame).count { $0 == 0xFF_E500 || $0 == 0xFF_E600 } > 10_000)
        let onRed = try #require(P.page(RenderProbe.design([P.box(red, frame, .color), P.text(string, size: 24, color: .white, frame)])))
        #expect(onRed.inside(frame).count { $0 == 0xFF_FFFF } > 10_000)
        let ink = try #require(P.page(RenderProbe.design([P.text(string, size: 24, color: RGBAColor(red: 0.1, green: 0.4, blue: 0.9), frame)])))
        #expect(ink.inside(frame).count { $0 == 0 } > 14_000)
    }

    @Test(arguments: [P.color, P.resinAlone]) func theSameLettersTwiceAreThereOnce(_ plan: CardPlan) throws {
        for color in [RGBAColor.black, RGBAColor(white: 0.5), yellow] {
            let text = P.text("Ana Silva", size: 24, color: color, frame)
            let once = try black([text], plan)
            #expect(once > 0.09)
            #expect(try black([text, text], plan) == once)
            #expect(try black([text, text, text], plan) == once)
        }
        let band = P.box(.black, frame), text = P.text("Ana Silva", size: 24, color: .white, frame)
        #expect(try black([band, text, text], plan) == black([band, text], plan))
    }

    @Test(arguments: [P.color, P.resinAlone]) func anOutlineOfTheSameColorMakesLettersBolder(_ plan: CardPlan) throws {
        for color in [RGBAColor.black, yellow] {
            var text = P.text("Ana Silva", size: 24, color: color, frame)
            var last = try black([text], plan)
            for width in [1.5, 4] {
                text.text?.outline = Stroke(color: color, width: width)
                let bold = try black([text], plan)
                #expect(bold > last + 0.05, "\(width)")
                last = bold
            }
        }
    }

    @Test func lettersOnABandThatsAllInkAreBare() throws {
        // A whole group in resin: its red band comes out black, and black letters on it would be lost.
        for color in [RGBAColor.white, .black, RGBAColor(white: 0.5), yellow] {
            var group = RenderProbe.group([P.box(red, frame, .color), P.text("Ana", size: 24, color: color, frame, .color)])
            group.channel = .resinBlack
            let band = try black([group])
            #expect(band > 0.8 && band < 0.97, "\(color)")
        }
        // Black ones on a color stay ink.
        #expect(try black([P.box(red, frame, .color), P.text("Ana", size: 24, frame)]) < 0.2)
    }

    // MARK: Fading

    @Test func aFadedGroupKeepsItsLettersAndBarsSolid() throws {
        let place = CGRect(x: 40, y: 10, width: 30, height: 14)
        let layers = [P.text("Ana Silva", size: 14, frame), P.layer(.barcode(BarcodeContent(symbology: .code128, value: "10482")), place)]
        let solid = try black(layers)
        for opacity in [0.99, 0.8, 0.5] {
            #expect(try black([RenderProbe.group(layers, opacity: opacity)]) == solid, "\(opacity)")
            #expect(try black([RenderProbe.group([RenderProbe.group(layers)], opacity: opacity)]) == solid, "\(opacity)")
        }
        #expect(try black([RenderProbe.group(layers, opacity: 0.3)]) < solid / 2)
        // With no letters in it, it's a pattern of dots as ever; and one in color is as faded as it looks.
        #expect(try abs(black([RenderProbe.group([P.box(.black, frame)], opacity: 0.8)]) - 0.8) < 0.03)
        let color = try #require(P.page(RenderProbe.design([RenderProbe.group([P.box(red, frame, .color), P.text("Ana", size: 14, frame)], opacity: 0.8)])))
        #expect(color.at(65, 24) == 0xFF_3333)
    }

    @Test func aFadedGroupHidesNoResinUnderIt() throws {
        let under = P.text("10482", size: 24, frame), over = [P.box(yellow, frame, .color), P.text("Ana", size: 8, CGRect(x: 50, y: 18, width: 18, height: 6))]
        let alone = try black([under]), faded = try black([under, RenderProbe.group(over, opacity: 0.8)])
        #expect(faded >= alone)
        #expect(try black([under, RenderProbe.group(over)]) < alone / 2)
    }

    // MARK: Bars

    @Test(arguments: [P.color, P.resinAlone]) func barsAreNeverLostInTheirOwnBackground(_ plan: CardPlan) throws {
        let place = CGRect(x: 10, y: 10, width: 25, height: 25)
        for (color, background) in [(RGBAColor.black, red), (.black, navy), (pale, navy), (.white, .black), (yellow, .black), (navy, pale), (.black, .white)] {
            let code = BarcodeContent(symbology: .qr, value: "DT-10482", color: color, background: background)
            let page = try #require(CardComposer.page(.front, of: RenderProbe.design([P.layer(.barcode(code), place)]), assets: AssetStore(), plan: plan, raster: P.raster))
            #expect(BarcodeProbe.scan(page, near: place, dpi: 300, for: .qr) == "DT-10482", "\(color) on \(background)")
        }
    }

    @Test func barsStandOutFromABandThatsAllInk() throws {
        let place = CGRect(x: 30, y: 12, width: 24, height: 24), band = CGRect(x: 0, y: 5, width: 85.6, height: 38)
        for (color, behind) in [(RGBAColor.black, red), (.black, .black), (.black, pale), (navy, yellow), (.white, navy)] {
            let code = P.layer(.barcode(BarcodeContent(symbology: .qr, value: "DT-10482", color: color, background: nil)), place, .color)
            let page = try #require(CardComposer.page(.front, of: RenderProbe.design([P.box(behind, band, .color), code]), assets: AssetStore(), plan: P.resinAlone, raster: P.raster))
            #expect(BarcodeProbe.scan(page, near: place, dpi: 300, for: .qr) == "DT-10482", "\(color) on \(behind)")
        }
    }

    @Test(arguments: [P.color, P.resinAlone]) func aLineAroundBarsStays(_ plan: CardPlan) throws {
        // Half of it is in the barcode's frame.
        let line = P.layer(.shape(ShapeContent(kind: .rectangle, fill: .none, stroke: Stroke(color: .black, width: 4))), frame)
        let code = P.layer(.barcode(BarcodeContent(symbology: .code128, value: "10482", background: nil)), frame)
        let page = try #require(P.page(RenderProbe.design([line, code]), plan))
        #expect(page.at(12, 10.3) == 0 && page.at(40, 10.3) == 0 && page.at(10.3, 24) == 0)
    }
}
