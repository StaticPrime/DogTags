import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct CardComposerTests {
    private typealias P = CardProbe
    private let blue = RGBAColor(red: 0, green: 0, blue: 1), red = RGBAColor(red: 1, green: 0, blue: 0), green = RGBAColor(red: 0, green: 0.5, blue: 0)
    private let frame = CGRect(x: 10, y: 10, width: 30, height: 12)

    // MARK: Edges

    @Test func resinHasNoSoftEdges() throws {
        var turned = P.box(.black, CGRect(x: 60, y: 30, width: 12, height: 8))
        turned.placement.rotation = 17
        let circle = P.layer(.shape(ShapeContent(kind: .ellipse, fill: .solid(.black), stroke: Stroke(color: .black, width: 0.3))), CGRect(x: 60, y: 8, width: 12, height: 12))
        let design = RenderProbe.design([
            P.text("Ana Silva", size: 6, CGRect(x: 5, y: 5, width: 40, height: 4)), P.text("Bo Chen", size: 14, CGRect(x: 5, y: 12, width: 40, height: 8)), turned, circle,
            P.layer(.barcode(BarcodeContent(symbology: .qr, value: "DT-10482")), CGRect(x: 5, y: 25, width: 20, height: 20)),
        ])
        #expect(try #require(P.panel(.resinBlack, of: design)).shades == [0, 0xFF_FFFF])
        // The page has nothing else on it, so it's the same two shades, whichever ribbon prints it.
        for plan in [P.color, P.resinAlone, P.colorAlone, P.plan([.color, .resinBlack], black: .color)] {
            #expect(try #require(P.page(design, plan)).shades == [0, 0xFF_FFFF])
        }
    }

    @Test func colorKeepsItsSoftEdges() throws {
        let design = RenderProbe.design([P.text("Ana Silva", size: 14, color: blue, CGRect(x: 5, y: 12, width: 60, height: 8), .color)])
        #expect(try #require(P.page(design)).shades.count > 20)
    }

    @Test(arguments: [Symbology.code128, .qr, .pdf417]) func barsAreWholeDotsWide(_ symbology: Symbology) throws {
        // On a paper that puts the card's corner a dot off the page.
        let raster = CardRaster(card: BadgeDesign.blank().size, paper: CGSize(width: 242.9, height: 152.6), dotsPerInch: 300)
        let place = CGRect(x: 7.13, y: 11.37, width: 45, height: 22)
        let design = RenderProbe.design([P.layer(.barcode(BarcodeContent(symbology: symbology, value: "DT10482", showsText: false)), place)])
        let page = try #require(P.page(design, raster: raster))
        let y = Int((place.midY + raster.origin.y) * 300 / 25.4)
        var runs: [Int] = [], last: UInt32 = 0xFF_FFFF, length = 0
        for x in 0..<page.width {
            if page.dot(x, y) == last { length += 1 } else { runs.append(length); last = page.dot(x, y); length = 1 }
        }
        // Without the white before it, every bar and gap is some number of modules.
        let bars = runs.dropFirst(), module = bars.min() ?? 0
        #expect(bars.count > 8 && module >= 2)
        #expect(bars.allSatisfy { $0 % module == 0 }, "\(bars)")
    }

    @Test func smallTypeStaysWhole() throws {
        // Half of 6 point type's strokes are under two dots wide: they'd break up if a dot had to be all in one to print.
        let place = CGRect(x: 5, y: 5, width: 60, height: 4)
        let design = RenderProbe.design([P.text("Illinois 1011 till", size: 6, place)])
        let resin = try #require(P.panel(.resinBlack, of: design))
        var soft = design
        soft.front.layers[0].channel = .color
        let drawn = try #require(P.panel(.color, of: soft))
        let ink = Double(resin.inside(place).count { $0 == 0 }), covered = drawn.inside(place).reduce(0.0) { $0 + 1 - Double($1 & 0xFF) / 255 }
        #expect(covered > 100 && ink > covered * 0.95 && ink < covered * 1.25)
    }

    @Test func aLineThinnerThanADotStillPrints() throws {
        for y in stride(from: 10.0, to: 10.09, by: 0.01) {
            let line = P.layer(.shape(ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: .black, width: 0.1))), CGRect(x: 10, y: y, width: 30, height: 0))
            let resin = try #require(P.panel(.resinBlack, of: RenderProbe.design([line])))
            let column = Int(25 * 300 / 25.4)
            #expect((0..<resin.height).count { resin.dot(column, $0) == 0 } == 1, "\(y)")
        }
    }

    // MARK: Which panel

    @Test func layersGoToTheirPanels() throws {
        let design = RenderProbe.design([P.box(blue, frame, .color), P.box(green, CGRect(x: 50, y: 10, width: 20, height: 12))])
        let color = try #require(P.panel(.color, of: design)), resin = try #require(P.panel(.resinBlack, of: design))
        #expect(color.at(20, 15) == 0x00_00FF && color.at(60, 15) == 0xFF_FFFF)
        // A dark enough color is solid, whatever it is.
        #expect(resin.at(20, 15) == 0xFF_FFFF)
        #expect(resin.black(in: CGRect(x: 50, y: 10, width: 20, height: 12)) == 1)
        #expect(try #require(P.panels(design)).others.keys.sorted { $0.rawValue < $1.rawValue } == [.resinBlack])
    }

    @Test func pageIsBothPanelsTogether() throws {
        let design = RenderProbe.design([P.box(red, frame, .color), P.text("Bo Chen", size: 16, frame)])
        let page = try #require(P.page(design)), resin = try #require(P.panel(.resinBlack, of: design)), color = try #require(P.panel(.color, of: design))
        for (index, dot) in page.all.enumerated() { #expect(dot == (resin.all[index] == 0 ? 0 : color.all[index])) }
        #expect(page.at(11, 11) == 0xFF_0000 && resin.shades == [0, 0xFF_FFFF])
        // The color panels print under the letters, so no edge of theirs shows.
        #expect(Set(color.inside(frame)) == [0xFF_0000])
    }

    @Test func opaqueColorOverResinCutsItAway() throws {
        let over = CGRect(x: 20, y: 12, width: 10, height: 6)
        func resin(_ change: (inout Layer) -> Void) throws -> UInt32 {
            var top = P.box(red, over, .color)
            change(&top)
            return try #require(P.panel(.resinBlack, of: RenderProbe.design([P.box(.black, frame), top]))).at(25, 15)
        }
        #expect(try resin { _ in } == 0xFF_FFFF)
        // What's see-through or blended with the black under it doesn't hide it.
        #expect(try resin { $0.opacity = 0.7 } == 0)
        #expect(try resin { $0.blendMode = .multiply } == 0)
        #expect(try resin { $0.shape?.fill = .solid(RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.5)) } == 0)
        #expect(try resin { $0.isHidden = true } == 0)
        #expect(try resin { $0.channel = .previewOnly } == 0)
        #expect(try resin { $0.channel = .uv } == 0)
        #expect(try resin { $0 = RenderProbe.group([$0], opacity: 0.5) } == 0)
        #expect(try resin { $0 = RenderProbe.group([$0]) } == 0xFF_FFFF)
        // Under the resin, it covers nothing.
        let below = RenderProbe.design([P.box(red, over, .color), P.box(.black, frame)])
        #expect(try #require(P.panel(.resinBlack, of: below)).at(25, 15) == 0)
        #expect(try #require(P.page(RenderProbe.design([P.box(.black, frame), P.box(red, over, .color)]))).at(25, 15) == 0xFF_0000)
    }

    @Test func groupedLayersFollowTheGroupUnlessTheySayOtherwise() throws {
        var group = RenderProbe.group([P.box(.black, CGRect(x: 10, y: 10, width: 10, height: 10), .color), P.box(.black, CGRect(x: 30, y: 10, width: 10, height: 10), .uv),
                                       RenderProbe.group([P.box(.black, CGRect(x: 50, y: 10, width: 10, height: 10), .color)])])
        group.channel = .resinBlack
        let design = RenderProbe.design([group])
        let resin = try #require(P.panel(.resinBlack, of: design)), special = try #require(P.panel(.uv, of: design)), page = try #require(P.page(design))
        #expect(resin.at(15, 15) == 0 && resin.at(35, 15) == 0xFF_FFFF && resin.at(55, 15) == 0)
        #expect(special.at(15, 15) == 0xFF_FFFF && special.at(35, 15) == 0)
        #expect(page.at(15, 15) == 0 && page.at(35, 15) == 0xFF_FFFF && page.at(55, 15) == 0)
        // A group for a special panel takes its layers there, with what it says to do without one.
        group.channel = .metallic
        group.fallback = .printInColor
        #expect(try #require(P.page(RenderProbe.design([group]))).at(15, 15) == 0x40_4040)
        group.fallback = .leaveOut
        #expect(try #require(P.page(RenderProbe.design([group]))).at(15, 15) == 0xFF_FFFF)
        #expect(try #require(P.panel(.metallic, of: RenderProbe.design([group]))).at(55, 15) == 0)
    }

    @Test(arguments: [(PrintChannel.uv, Panel.uv), (.overlayMask, .overlay), (.metallic, .metallic)])
    func specialLayersHaveAPanelOfTheirOwnAndFollowTheirFallbackOnAPage(_ channel: PrintChannel, _ panel: Panel) throws {
        for fallback in [ChannelFallback.leaveOut, .printInColor] {
            let design = RenderProbe.design([P.box(red, frame, channel, fallback: fallback)])
            #expect(try #require(P.panel(panel, of: design)).at(20, 15) == 0)
            #expect(try #require(P.panel(.color, of: design)).at(20, 15) == 0xFF_FFFF)
            let shown: UInt32 = fallback == .printInColor ? 0xFF_0000 : 0xFF_FFFF
            #expect(try #require(P.page(design)).at(20, 15) == shown)
            // Exports and other printers do the same, and the screen shows it either way.
            let printed = try #require(RenderProbe.render(design)), onScreen = try #require(RenderProbe.render(design, options: .screen))
            #expect(printed.at(20, 15) == (fallback == .printInColor ? RenderPixel(255, 0, 0) : .white))
            #expect(onScreen.at(20, 15) == RenderPixel(255, 0, 0))
        }
    }

    @Test func layersThatAreNeverPrintedArent() throws {
        var hidden = P.box(.black, frame)
        hidden.isHidden = true
        let design = RenderProbe.design([hidden, P.box(.black, frame, .previewOnly), P.layer(.placeholder(PlaceholderContent(kind: .photo)), frame, .color)])
        for plan in [P.color, P.resinAlone, P.dyeBlack] {
            #expect(try #require(P.page(design, plan)).shades == [0xFF_FFFF])
            #expect(try #require(P.panel(.color, of: design, plan)).shades == [0xFF_FFFF])
        }
    }

    // MARK: One shade

    @Test func lettersAreSolidWhateverTheirColorAndWhiteOnesAreBare() throws {
        let place = CGRect(x: 10, y: 10, width: 40, height: 10)
        func ink(_ change: (inout Layer) -> Void) throws -> Int {
            var layer = P.text("Ana Silva", size: 20, place)
            change(&layer)
            return try #require(P.panel(.resinBlack, of: RenderProbe.design([layer]))).inside(place).count { $0 == 0 }
        }
        let black = try ink { _ in }
        #expect(black > 1000)
        for color in [RGBAColor(white: 0.5), red, RGBAColor(red: 0.9, green: 0.8, blue: 0.2)] { #expect(try ink { $0.text?.color = color } == black) }
        #expect(try ink { $0.opacity = 0.6 } == black)
        #expect(try ink { $0.shadow = Shadow() } == black)
        #expect(try ink { $0.text?.color = .white } == 0)
        let faint = try ink { $0.opacity = 0.2 }
        #expect(faint > black / 10 && faint < black / 3)
    }

    @Test func whiteResinLettersLeaveTheCardBare() throws {
        let place = CGRect(x: 12, y: 10, width: 26, height: 12)
        let design = RenderProbe.design([P.box(blue, frame, .color), P.text("Bo", size: 28, color: .white, place)])
        #expect(try #require(P.panel(.resinBlack, of: design)).shades == [0xFF_FFFF])
        #expect(try #require(P.page(design)).inside(place).count { $0 == 0xFF_FFFF } > 1000)
        // On black resin they're cut out of it.
        let onBlack = RenderProbe.design([P.box(.black, frame), P.text("Bo", size: 28, color: .white, place)])
        let page = try #require(P.page(onBlack))
        #expect(page.shades == [0, 0xFF_FFFF] && page.inside(place).count { $0 == 0xFF_FFFF } > 1000)
    }

    @Test func lightFillsAndGradientsAreDots() throws {
        for (white, share) in [(0.1, 1.0), (0.45, 1), (0.6, 0.4), (0.75, 0.25), (0.9, 0), (1, 0)] {
            let resin = try #require(P.panel(.resinBlack, of: RenderProbe.design([P.box(RGBAColor(white: white), frame)])))
            #expect(abs(resin.black(in: frame) - share) < 0.03, "\(white)")
        }
        let fading = try #require(P.panel(.resinBlack, of: RenderProbe.design([P.gradient(from: .black, to: .white, frame)])))
        let thirds = (0..<3).map { fading.black(in: CGRect(x: 10 + Double($0) * 10, y: 10, width: 10, height: 12)) }
        #expect(thirds[0] > 0.7 && abs(thirds[1] - 0.5) < 0.1 && thirds[2] < 0.3)
        let dark = try #require(P.panel(.resinBlack, of: RenderProbe.design([P.gradient(from: .black, to: RGBAColor(white: 0.3), frame)])))
        #expect(dark.black(in: frame) == 1)
    }

    @Test func picturesInResinAreDotsAndLogosAreCutClean() throws {
        var assets = AssetStore()
        let grays = RenderProbe.pictureData(width: 200, height: 200, left: RGBAColor(white: 0.25), right: RGBAColor(white: 0.75))
        let photo = RenderProbe.design([P.picture(grays, CGRect(x: 10, y: 10, width: 20, height: 20), .resinBlack, in: &assets)])
        let dots = try #require(P.panel(.resinBlack, of: photo, assets: assets))
        #expect(dots.shades == [0, 0xFF_FFFF])
        #expect(abs(dots.black(in: CGRect(x: 10, y: 10, width: 10, height: 20)) - 0.75) < 0.03)
        #expect(abs(dots.black(in: CGRect(x: 20, y: 10, width: 10, height: 20)) - 0.25) < 0.03)

        let twoTone = RenderProbe.pictureData(width: 200, height: 200, left: RGBAColor(white: 0.08), right: .white)
        let logo = RenderProbe.design([P.picture(twoTone, CGRect(x: 10, y: 10, width: 20, height: 20), .resinBlack, in: &assets)])
        let clean = try #require(P.panel(.resinBlack, of: logo, assets: assets))
        #expect(clean.black(in: CGRect(x: 10, y: 10, width: 10, height: 20)) == 1)
        #expect(clean.black(in: CGRect(x: 20, y: 10, width: 10, height: 20)) == 0)
    }

    // MARK: Other ribbons

    @Test func withoutResinItPrintsBlackAndHardWithTheColors() throws {
        let design = RenderProbe.design([P.box(red, frame, .color), P.text("Bo Chen", size: 16, frame), P.box(RGBAColor(white: 0.05), CGRect(x: 50, y: 10, width: 9, height: 9), .color)])
        for plan in [P.colorAlone, P.plan([.color, .resinBlack, .overlay], black: .color)] {
            let page = try #require(P.page(design, plan))
            #expect(Set(page.inside(frame)) == [0, 0xFF_0000])
            // Nothing is taken for resin, so nothing is lifted.
            #expect(page.at(55, 15) == 0x0D_0D0D)
            #expect(try #require(P.panels(design, plan)).others.isEmpty)
        }
        #expect(try #require(P.page(design)).at(55, 15) != 0x0D_0D0D)
    }

    @Test func resinAlonePrintsEverything() throws {
        let light = RGBAColor(red: 0.75, green: 0.85, blue: 0.6)
        let design = RenderProbe.design([P.box(blue, frame, .color), P.box(light, CGRect(x: 50, y: 10, width: 20, height: 12), .color),
                                         P.text("Ana", size: 20, color: .white, frame, .color), P.box(red, CGRect(x: 10, y: 30, width: 20, height: 12), .uv, fallback: .printInColor)])
        let page = try #require(P.page(design, P.resinAlone))
        #expect(page.shades == [0, 0xFF_FFFF])
        let band = page.black(in: frame), pale = page.black(in: CGRect(x: 50, y: 10, width: 20, height: 12))
        #expect(band > 0.6 && band < 0.95 && pale > 0.1 && pale < 0.3)
        #expect(page.black(in: CGRect(x: 10, y: 30, width: 20, height: 12)) == 1)
        #expect(try #require(P.panel(.color, of: design, P.resinAlone)).shades == [0xFF_FFFF])
        #expect(try #require(P.panel(.resinBlack, of: design, P.resinAlone)).black(in: frame) == band)
    }

    @Test func resinAloneKeepsLettersApartFromWhatsBehindThem() throws {
        // Gray and black letters on a red band, which is all ink, and dark ones on the pale card.
        for color in [RGBAColor.white, RGBAColor(white: 0.5), .black] {
            for channel in [PrintChannel.color, .resinBlack] {
                let design = RenderProbe.design([P.box(red, frame, .color), P.text("Ana", size: 20, color: color, frame, channel)])
                let band = try #require(P.page(design, P.resinAlone)).black(in: frame)
                #expect(band > 0.6 && band < 0.95, "\(color) \(channel)")
            }
        }
        let onWhite = RenderProbe.design([P.text("Ana", size: 20, color: RGBAColor(white: 0.6), frame, .color)])
        #expect(try #require(P.page(onWhite, P.resinAlone)).black(in: frame) > 0.05)
    }

    @Test func dyeBlackPrintsShadesOfGray() throws {
        let design = RenderProbe.design([P.box(red, frame, .color), P.box(green, CGRect(x: 50, y: 10, width: 10, height: 10)), P.text("Bo", size: 20, frame)],
                                        background: .solid(RGBAColor(red: 0.8, green: 0.9, blue: 1)))
        let page = try #require(P.page(design, P.dyeBlack))
        #expect(page.all.allSatisfy { $0 >> 16 == $0 & 0xFF && $0 >> 8 & 0xFF == $0 & 0xFF })
        #expect(page.at(11, 11) == 0x35_3535 && page.at(55, 15) == 0)
        // Its own dye has no rule to go by, so black stays black.
        let dark = RenderProbe.design([P.box(RGBAColor(white: 0.05), frame, .color)])
        #expect(try #require(P.page(dark, P.dyeBlack)).at(20, 15) == 0x0D_0D0D)
        let panels = try #require(P.panels(design, P.dyeBlack))
        #expect(panels.others[.dyeBlack] != nil && panels.others[.resinBlack] == nil)
        #expect(try #require(P.panel(.color, of: design, P.dyeBlack)).shades == [0xFF_FFFF])
        #expect(try #require(P.panel(.dyeBlack, of: design, P.dyeBlack)).at(11, 11) == 0x35_3535)
    }

    @Test func aSideWithNoPanelsIsDrawnAllTheSame() throws {
        let design = RenderProbe.design([P.box(red, frame, .color), P.box(.black, CGRect(x: 50, y: 10, width: 10, height: 10))])
        let page = try #require(P.page(design, P.plan([.overlay])))
        #expect(page.at(20, 15) == 0xFF_0000 && page.at(55, 15) == 0)
    }

    // MARK: The page

    @Test(arguments: [0, 20, 55, 128, 254]) func onlyResinIsDarkEnoughForResin(_ threshold: Int) throws {
        var assets = AssetStore()
        let photo = P.picture(P.darkPhoto(), CGRect(x: 5, y: 5, width: 30, height: 30), .color, in: &assets)
        let design = RenderProbe.design([photo, P.gradient(from: .black, to: .white, CGRect(x: 40, y: 5, width: 40, height: 10), .color), P.text("Ana Silva", size: 14, CGRect(x: 8, y: 10, width: 60, height: 10)),
                                         P.text("Bo Chen", size: 14, CGRect(x: 40, y: 20, width: 40, height: 10), .color)])
        let plan = P.plan([.color, .resinBlack, .overlay], resin: ResinRule(threshold: threshold))
        let page = try #require(P.page(design, plan, assets: assets)), resin = try #require(P.panel(.resinBlack, of: design, plan, assets: assets))
        var wrong = 0
        for (index, dot) in page.all.enumerated() where resin.all[index] == 0 ? dot != 0 : P.brightest(dot) <= UInt32(threshold) { wrong += 1 }
        #expect(wrong == 0 && resin.shades.count == 2)
    }

    @Test func nothingIsLiftedWhenTheRuleIsntKnownOrBlackIsColor() throws {
        let design = RenderProbe.design([P.box(RGBAColor(white: 0.1), frame, .color), P.box(.black, CGRect(x: 50, y: 10, width: 10, height: 10))])
        for plan in [P.plan([.color, .resinBlack], resin: nil), P.plan([.color, .resinBlack], black: .color)] {
            let page = try #require(P.page(design, plan))
            #expect(page.at(20, 15) == 0x1A_1A1A && page.at(55, 15) == 0)
        }
        let lifted = try #require(P.page(design)).at(20, 15)
        #expect(lifted > 0x40_4040 && lifted < 0x60_6060)
    }

    @Test func itsWhiteOffTheCard() throws {
        let stock = CardStock.cr80, design = RenderProbe.design([P.box(.black, CGRect(x: -5, y: -5, width: 100, height: 20))], background: .solid(blue), stock: stock)
        let raster = CardRaster(card: design.size, paper: CGSize(width: 400, height: 300), dotsPerInch: 300)
        let page = try #require(P.page(design, raster: raster)), bled = try #require(P.page(design, raster: raster, bleed: 2))
        #expect(page.at(-1, 5) == 0xFF_FFFF && page.at(-1, 40) == 0xFF_FFFF && page.at(40, -1) == 0xFF_FFFF && page.at(0.2, 0.2) == 0xFF_FFFF)
        #expect(page.at(0.1, 40) == 0x00_00FF && page.at(40, 0.1) == 0)
        #expect(bled.at(-1, 5) == 0 && bled.at(-1, 40) == 0x00_00FF && bled.at(-3, 40) == 0xFF_FFFF)
        #expect(page.dot(0, 0) == 0xFF_FFFF && page.dot(page.width - 1, page.height - 1) == 0xFF_FFFF)
        // The edges are on whole dots, with none left pale; only the round corners are soft.
        let row = Int((raster.origin.y + 27) * 300 / 25.4), column = Int((raster.origin.x + 40) * 300 / 25.4)
        #expect(Set((0..<page.width).map { page.dot($0, row) }) == [0x00_00FF, 0xFF_FFFF])
        #expect(Set((0..<page.height).map { page.dot(column, $0) }) == [0, 0x00_00FF, 0xFF_FFFF])
    }

    @Test func everythingFallsOnTheSameDotsOnAnyPage() throws {
        let design = RenderProbe.design([P.text("Ana Silva", size: 9, CGRect(x: 8, y: 8, width: 40, height: 6)),
                                         P.layer(.barcode(BarcodeContent(symbology: .qr, value: "DT-10482")), CGRect(x: 50, y: 20, width: 20, height: 20))])
        let raster = CardRaster(card: design.size, paper: CGSize(width: 400, height: 300), dotsPerInch: 300)
        let alone = try #require(P.page(design)), page = try #require(P.page(design, raster: raster))
        let left = Int((raster.origin.x * 300 / 25.4).rounded()), top = Int((raster.origin.y * 300 / 25.4).rounded())
        var different = 0
        for y in 40..<600 { for x in 40..<960 where alone.dot(x, y) != page.dot(x + left, y + top) { different += 1 } }
        #expect(different == 0)
    }

    @Test func resinCanBePureBlackInAVectorPage() throws {
        var options = RenderOptions.print
        options.drawsResinAsBlack = true
        let design = RenderProbe.design([P.box(RGBAColor(white: 0.2), frame), P.box(RGBAColor(white: 0.2), CGRect(x: 50, y: 10, width: 10, height: 10), .color)])
        let drawn = try #require(RenderProbe.render(design, options: options)), plain = try #require(RenderProbe.render(design))
        #expect(drawn.at(20, 15) == .black && drawn.at(55, 15) == RenderPixel(51, 51, 51) && plain.at(20, 15) == RenderPixel(51, 51, 51))
    }

    @Test func hostileLayersAreDrawnWithoutHarm() throws {
        var assets = AssetStore()
        var layers = [P.box(.black, frame), P.text("Ana", frame), P.picture(P.darkPhoto(), frame, .resinBlack, in: &assets),
                      P.layer(.barcode(BarcodeContent(symbology: .code128, value: "1")), frame), P.gradient(from: .black, to: .white, frame),
                      P.layer(.shape(ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: .black, width: .infinity))), frame)]
        let numbers = [Double.nan, .infinity, -.infinity, 1e300, -1e18, 0]
        for (index, layer) in layers.enumerated() {
            for number in numbers {
                var wide = layer, far = layer, turned = layer, faded = layer
                wide.placement.width = number
                far.placement.x = number
                turned.placement.rotation = number
                faded.opacity = number
                layers += index < 6 ? [wide, far, turned, faded] : []
            }
        }
        let design = RenderProbe.design(layers)
        for plan in [P.color, P.resinAlone, P.dyeBlack] {
            #expect(P.page(design, plan, assets: assets) != nil)
            #expect(P.panels(design, plan, assets: assets) != nil)
        }
        var broken = P.color
        broken.margin = .nan
        #expect(PrintSimulator.image(of: .front, in: design, assets: assets, plan: broken) != nil)
    }
}
