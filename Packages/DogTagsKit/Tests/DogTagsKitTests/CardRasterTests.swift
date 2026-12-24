import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct CardRasterTests {
    private let portrait = CGSize(width: 53.98, height: 85.6)

    @Test func aCardIsCenteredOnThePaperInWholeDots() {
        // A card printer's paper for a CR80: the card is a dot and a half wider.
        let raster = CardRaster(card: portrait, paper: CGSize(width: 152.6, height: 242.9), dotsPerInch: 300)
        #expect(raster.width == 636 && raster.height == 1012)
        let corner = (x: raster.origin.x * 300 / 25.4, y: raster.origin.y * 300 / 25.4)
        #expect(abs(corner.x - corner.x.rounded()) < 1e-9 && abs(corner.y - corner.y.rounded()) < 1e-9)
        #expect(corner.x.rounded() == -1 && corner.y.rounded() == 0)
        #expect(abs(raster.pointSize.width - 152.64) < 1e-9 && abs(raster.pointSize.height - 242.88) < 1e-9)
    }

    @Test func aSmallCardGoesInTheMiddleOfLargePaper() {
        let raster = CardRaster(card: portrait, paper: CGSize(width: 612, height: 792), dotsPerInch: 300)
        #expect(raster.width == 2550 && raster.height == 3300)
        #expect(abs(raster.origin.x + portrait.width / 2 - 612 / 72 * 25.4 / 2) < 25.4 / 300)
        #expect(abs(raster.origin.y + portrait.height / 2 - 792 / 72 * 25.4 / 2) < 25.4 / 300)
    }

    @Test func aCardAloneIsAsLargeAsItsPicture() throws {
        for (dots, bleed) in [(300.0, 0.0), (300, 2), (600, 1.5), (254, 0)] {
            let design = BadgeDesign.blank(), raster = CardRaster(card: design.size, bleed: bleed, dotsPerInch: dots)
            var options = RenderOptions.print
            options.bleed = bleed
            let image = try #require(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: dots, options: options))
            // The bleed is in whole dots here, so it can differ by the part of one at each end.
            #expect(abs(raster.width - image.width) <= 1 && abs(raster.height - image.height) <= 1)
            #expect(bleed > 0 || (raster.width == image.width && raster.height == image.height))
            let edge = raster.origin.x * dots / 25.4
            #expect(abs(edge - edge.rounded()) < 1e-9 && raster.origin.x == raster.origin.y)
        }
    }

    @Test(arguments: [0, -10, 1e9, .infinity, .nan] as [Double]) func sizesNoPictureCanHaveGiveNoDots(_ size: Double) {
        let paper = CardRaster(card: portrait, paper: CGSize(width: size, height: 200), dotsPerInch: 300)
        #expect(paper.width == 0 && paper.height == 0 && paper.origin == .zero && !paper.isDrawable)
        let alone = CardRaster(card: CGSize(width: 50, height: size), dotsPerInch: 300)
        #expect(alone.width == 0 && !alone.isDrawable)
        let dots = CardRaster(card: portrait, paper: CGSize(width: 150, height: 200), dotsPerInch: size)
        #expect(!dots.isDrawable)
        #expect(!CardRaster(card: CGSize(width: size, height: 50), paper: CGSize(width: 150, height: 200), dotsPerInch: 300).origin.x.isNaN)
        #expect(CardRaster(card: portrait, bleed: size, dotsPerInch: 300).width >= 0)
    }

    @Test func pagesThatCantBeDrawnAreNil() {
        let design = BadgeDesign.blank()
        for raster in [CardRaster(width: 0, height: 0, dotsPerInch: 300, origin: .zero), CardRaster(width: 100_000, height: 10, dotsPerInch: 300, origin: .zero),
                       CardRaster(width: -4, height: 10, dotsPerInch: 300, origin: .zero), CardRaster(width: 10, height: 10, dotsPerInch: .nan, origin: .zero),
                       CardRaster(width: 10, height: 10, dotsPerInch: 300, origin: CGPoint(x: Double.infinity, y: 0))] {
            #expect(CardComposer.page(.front, of: design, assets: AssetStore(), plan: CardProbe.color, raster: raster) == nil)
            #expect(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: CardProbe.color, raster: raster) == nil)
        }
        #expect(PrintSimulator.image(of: .front, in: design, assets: AssetStore(), plan: CardPlan(dotsPerInch: .nan)) == nil)
        #expect(PrintSimulator.image(of: .front, in: design, assets: AssetStore(), plan: CardProbe.color, dotsPerInch: 1e12) == nil)
    }
}
