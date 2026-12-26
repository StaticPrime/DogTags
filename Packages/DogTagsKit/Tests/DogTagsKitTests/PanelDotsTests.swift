import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What a panel prints, as numbers: made from pictures, turned, and packed into bits.
struct PanelDotsTests {
    /// 3 across and 2 down: 1 2 3 / 4 5 6.
    private let small = PanelDots(width: 3, height: 2, values: [1, 2, 3, 4, 5, 6])!

    @Test func turning() {
        #expect(small.turned(quarters: 1) == PanelDots(width: 2, height: 3, values: [4, 1, 5, 2, 6, 3]))
        #expect(small.turned(quarters: 2) == PanelDots(width: 3, height: 2, values: [6, 5, 4, 3, 2, 1]))
        #expect(small.turned(quarters: 3) == PanelDots(width: 2, height: 3, values: [3, 6, 2, 5, 1, 4]))
        #expect(small.turned(quarters: 3) == small.turned(quarters: -1) && small.turned(quarters: 4) == small)
        #expect(small.turned(quarters: 1).turned(quarters: 3) == small)
    }

    @Test func partsReachPastTheEdges() {
        #expect(small.part(x: 1, y: 0, width: 2, height: 2)?.values == [2, 3, 5, 6])
        #expect(small.part(x: -1, y: 1, width: 5, height: 2)?.values == [0, 4, 5, 6, 0, 0, 0, 0, 0, 0])
        #expect(small.part(x: 0, y: 0, width: 0, height: 2) == nil && PanelDots(width: 2, height: 2, values: [1]) == nil)
        #expect(PanelDots(width: Int.max, height: 2) == nil)
    }

    @Test func bitsAreInWholeBytes() throws {
        let dots = try #require(PanelDots(width: 10, height: 2, values: [255, 0, 0, 0, 0, 0, 0, 128, 0, 200] + [127, 255] + [UInt8](repeating: 0, count: 8)))
        #expect(Array(dots.bits) == [0b1000_0001, 0b0100_0000, 0b0100_0000, 0])
        let back = try #require(PanelDots(bits: dots.bits, width: 10, height: 2))
        #expect(back.bits == dots.bits && back[0, 0] == 255 && back[0, 1] == 0)
        #expect(PanelDots(bits: Data([0]), width: 10, height: 2) == nil)
        // A piece of other data counts from its own start.
        #expect(PanelDots(bits: (Data([9]) + dots.bits).dropFirst(), width: 10, height: 2) == back)
    }

    /// Every shade comes through exactly, for a card drawn the way it's printed.
    @Test func panelsBecomeInk() throws {
        let color = RGBAColor(red: 1, green: 0.4, blue: 0)
        let design = RenderProbe.design([CardProbe.box(color, CGRect(x: 0, y: 0, width: 40, height: 54), .color), CardProbe.box(.black, CGRect(x: 50, y: 10, width: 20, height: 20))])
        let raster = CardRaster(card: design.size, dotsPerInch: 300)
        let panels = try #require(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: CardPlan(), raster: raster))
        let dyes = try #require(PanelDots.dyes(of: panels.color)), black = try #require(panels.others[.resinBlack].flatMap { PanelDots($0) })
        #expect(dyes.yellow.width == raster.width && black.height == raster.height)
        #expect([dyes.yellow[100, 100], dyes.magenta[100, 100], dyes.cyan[100, 100], black[100, 100]] == [255, 153, 0, 0])
        #expect([dyes.yellow[900, 500], dyes.magenta[900, 500], dyes.cyan[900, 500]] == [0, 0, 0])
        #expect(black[700, 200] == 255 && Set(black.values) == [0, 255])
    }

    @Test func aGrayPictureKeepsItsShades() throws {
        let grays = (0...255).map { UInt8($0) }
        let picture = try #require(PanelPixels.image(grays: grays, width: 256))
        #expect(try #require(PanelDots(picture)).values == grays.map { 255 - $0 })
    }
}
