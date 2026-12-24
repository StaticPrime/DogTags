import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct PrintSimulatorTests {
    private typealias P = CardProbe
    private let frame = CGRect(x: 10, y: 10, width: 30, height: 12)
    private let red = RGBAColor(red: 1, green: 0, blue: 0)

    private func card(_ design: BadgeDesign, _ plan: CardPlan = P.color, assets: AssetStore = AssetStore(), dotsPerInch: Double? = nil, panel: Panel? = nil,
                      side: SideKind = .front) throws -> RenderProbe.Bitmap {
        let image = try #require(PrintSimulator.image(of: side, in: design, assets: assets, plan: plan, dotsPerInch: dotsPerInch, panel: panel))
        return try #require(RenderProbe.Bitmap(image, dpi: dotsPerInch ?? plan.dotsPerInch))
    }

    /// A red box, and a black one for each way of printing black.
    private var design: BadgeDesign {
        RenderProbe.design([P.box(red, frame, .color), P.box(.black, CGRect(x: 45, y: 10, width: 12, height: 12)), P.box(.black, CGRect(x: 60, y: 10, width: 12, height: 12), .color)])
    }

    @Test func resinIsBlackAndDyesAreSofter() throws {
        let card = try card(design)
        #expect(card.width == 1011 && card.height == 638)
        #expect(card.at(50, 15) == .black && card.at(5, 5) == .white && card.pixel(0, 0).alpha == 0)
        let dyed = card.at(66, 15), color = card.at(20, 15)
        #expect(dyed.red > 40 && dyed.red < 100 && dyed.red >= dyed.blue)
        #expect(color.red > 230 && color.green > 10 && color.green < 80)
        // A dye's edge is spread over a dot or two, and resin's isn't.
        let across = (0..<card.width).map { card.pixel($0, 177) }
        #expect(across.contains { $0.green > 80 && $0.green < 240 })
        let resinEdge = Int(45 * 300 / 25.4)
        #expect((resinEdge - 3...resinEdge + 3).contains { card.pixel($0, 177) == .black && card.pixel($0 - 1, 177).red > 150 })
    }

    @Test func itShowsWhatTheRuleTakesForResin() throws {
        // Dark dots that no one lifted: the test card's steps.
        let layers = [(50, 1), (55, 2), (56, 3)].map { shade, number in
            var step = P.box(RGBAColor(white: Double(shade) / 255), CGRect(x: Double(number) * 15, y: 10, width: 12, height: 12), .color)
            step.id = TestCard.exactID(number, isBack: false)
            return step
        }
        let card = try card(RenderProbe.design(layers))
        #expect(card.at(20, 15) == .black && card.at(36, 15) == .black && card.at(51, 15).red > 50)
        // Without a rule only pure black is sure to be.
        let unknown = try self.card(RenderProbe.design(layers), P.plan([.color, .resinBlack], resin: nil))
        #expect(unknown.at(20, 15).red > 40)
        #expect(try self.card(design, P.plan([.color, .resinBlack], resin: nil)).at(50, 15) == .black)
    }

    @Test func aPanelIsShownAlone() throws {
        let color = try card(design, panel: .color), resin = try card(design, panel: .resinBlack), coat = try card(design, panel: .overlay)
        #expect(color.at(20, 15).red > 230 && color.at(50, 15).red > 20 && color.at(50, 15).red < 60)
        #expect(resin.at(20, 15) == .white && resin.at(50, 15) == .black && resin.at(66, 15) == .white)
        #expect(coat.at(20, 15).blue > coat.at(20, 15).red && coat.at(20, 15).red > 180 && coat.at(50, 15).red > 180)
        // One the ribbon doesn't have puts nothing on the card.
        for panel in [Panel.dyeBlack, .uv, .metallic] { #expect(try card(design, panel: panel).at(20, 15) == .white) }
        #expect(try card(design, P.colorAlone, panel: .resinBlack).at(50, 15) == .white)
        #expect(try card(design, P.plan([.color, .resinBlack]), panel: .overlay).at(50, 15) == .white)
    }

    @Test func resinAloneLeavesNoColorUnderIt() throws {
        let plan = P.plan([.color, .resinBlack, .overlay], black: .resinOnly)
        #expect(try card(design, plan, panel: .color).at(50, 15) == .white)
        #expect(try card(design, plan).at(50, 15) == .black)
    }

    @Test func otherRibbonsPrintWhatTheyCan() throws {
        let mono = try card(design, P.resinAlone), gray = try card(design, P.dyeBlack), colors = try card(design, P.colorAlone), none = try card(design, P.plan([.overlay]))
        #expect(mono.at(20, 15) == .black && mono.at(50, 15) == .black && mono.at(66, 15) == .black)
        #expect(abs(gray.at(20, 15).red - gray.at(20, 15).blue) <= 3 && gray.at(20, 15).red < 100 && gray.at(50, 15).red > 30)
        #expect(colors.at(50, 15).red > 30 && colors.at(50, 15).red > colors.at(50, 15).blue)
        #expect(none.at(20, 15) == .white && none.at(50, 15) == .white)
    }

    @Test func theEdgeAPrinterCantReachIsBare() throws {
        let full = RenderProbe.design([], background: .solid(red))
        let edged = try card(full, P.plan([.color, .resinBlack], margin: 2))
        #expect(edged.at(1.5, 27) == .white && edged.at(84.2, 27) == .white && edged.at(40, 1.5) == .white && edged.at(2.5, 27).green < 80)
        #expect(try card(full).at(0.3, 27).green < 80)
        #expect(try card(full, P.plan([.color, .resinBlack], margin: 500)).at(40, 27) == .white)
    }

    @Test func whereTheCoatIsLeftOffIsMarked() throws {
        var design = RenderProbe.design([])
        design.back = CardSide()
        var plan = P.color
        plan.backGaps = [.magneticStripe]
        let stripe = try #require(ZoneGeometry.standardRect(for: .magneticStripe, stock: design.stock, orientation: design.orientation, side: .back))
        #expect(PrintSimulator.gaps(on: .back, of: design, plan: plan) == [stripe] && PrintSimulator.gaps(on: .front, of: design, plan: plan).isEmpty)
        let coat = try card(design, plan, panel: .overlay, side: .back), whole = try card(design, plan, side: .back)
        #expect(coat.at(40, stripe.midY) == .white && coat.at(40, stripe.maxY + 5) != .white)
        #expect((Int(stripe.minY * 11.81) - 3...Int(stripe.minY * 11.81) + 3).contains { y in (400..<440).contains { whole.pixel($0, y).red < 240 } })
        // The design's own chip, where it is.
        design.front.zones = [Zone(kind: .contactChip, frame: Rect(x: 50, y: 20, width: 12, height: 12))]
        plan.frontGaps = [.chip]
        let chip = try #require(PrintSimulator.gaps(on: .front, of: design, plan: plan).first)
        #expect(chip.contains(CGPoint(x: 56, y: 26)) && chip.width < 20)
        plan.frontGaps = [.everything]
        #expect(try card(design, plan, panel: .overlay).at(40, 20) == .white)
    }

    @Test func itComesInAnySize() throws {
        for dots in [72.0, 150, 300, 600] {
            let card = try card(design, dotsPerInch: dots), raster = CardRaster(card: design.size, dotsPerInch: dots)
            #expect(card.width == raster.width && card.height == raster.height)
            #expect(card.at(50, 15) == .black && card.at(20, 15).red > 230 && card.pixel(0, 0).alpha == 0)
        }
    }

    @Test func aCardTakesUnderThirtyMilliseconds() throws {
        var assets = AssetStore()
        var design = design
        design.front.background = .linearGradient(Gradient(stops: [GradientStop(color: red, location: 0), GradientStop(color: .white, location: 1)]))
        design.front.layers += [P.picture(P.darkPhoto(), CGRect(x: 8, y: 25, width: 22, height: 26), .color, in: &assets), P.text("Ana Silva", size: 16, CGRect(x: 35, y: 28, width: 45, height: 8)),
                                P.layer(.barcode(BarcodeContent(symbology: .code128, value: "DT-10482")), CGRect(x: 35, y: 38, width: 40, height: 12))]
        // Pictures and fonts are read once and kept.
        _ = try card(design, assets: assets)
        // Debug builds are many times slower, so only release builds are timed.
        #if !DEBUG
        let times = (0..<5).map { _ in WorkTimer.seconds { _ = PrintSimulator.image(of: .front, in: design, assets: assets, plan: P.color) } }
        #expect(times.min()! < 0.03, "\(times)")
        #endif
    }
}
