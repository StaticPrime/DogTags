import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Hologram fills: how they look, move and print, and that nothing in a file can make them slow or huge.
struct IridescenceTests {
    private typealias I = IridescenceProbe
    private typealias P = CardProbe
    private static let some: [Iridescence] = IridescenceTexture.allCases.enumerated().map { index, texture in
        Iridescence(palette: IridescencePalette.allCases[index], texture: texture, angle: 30 + Double(index) * 40, bands: 2, strength: 0.6, seed: index)
    }

    // MARK: Looks

    /// Foil under a lamp has bright streaks and duller parts, and metals only a breath of color.
    @Test(arguments: IridescencePalette.allCases)
    func itLooksLikeFoil(_ palette: IridescencePalette) throws {
        let card = try #require(I.image(I.card(Iridescence(palette: palette)), dpi: 100))
        var lightest = 0, darkest = 255, colorful = 0
        for y in stride(from: 10, to: card.height - 10, by: 4) {
            for x in stride(from: 10, to: card.width - 10, by: 4) {
                let pixel = card.pixel(x, y), least = min(pixel.red, pixel.green, pixel.blue), most = max(pixel.red, pixel.green, pixel.blue)
                lightest = max(lightest, least)
                darkest = min(darkest, most)
                colorful = max(colorful, most - least)
            }
        }
        #expect(lightest > 215 && darkest < 235 && darkest > 120, "\(lightest) \(darkest)")
        switch palette {
        case .rainbow: #expect(colorful > 90)
        case .pastel: #expect((40...90).contains(colorful))
        case .silver: #expect(colorful < 25)
        case .gold: #expect((70...150).contains(colorful))
        case .ice: #expect((15...80).contains(colorful))
        }
        #expect(palette != .gold || card.at(40, 25).red > card.at(40, 25).blue + 30)
    }

    /// No color's too dark for a dye panel: none is near what a driver takes for resin, whatever the settings.
    @Test func nothingInItIsTakenForBlack() throws {
        for palette in IridescencePalette.allCases {
            for texture in IridescenceTexture.allCases {
                let design = I.card(Iridescence(palette: palette, texture: texture, bands: 5, strength: 1))
                let page = try #require(P.page(design))
                #expect(page.all.allSatisfy { P.brightest($0) > 70 }, "\(palette) \(texture)")
            }
        }
    }

    /// Everything on it is as large on the card however many pixels there are, and a PDF's gradients and pictures come to the same.
    @Test(arguments: some)
    func itIsTheSameAtEverySize(_ shine: Iridescence) throws {
        let design = I.card(shine), fine = I.blocks(try #require(I.image(design, dpi: 600)), columns: 20, rows: 12)
        for dpi in [300, 150, 60] {
            let coarse = I.blocks(try #require(I.image(design, dpi: Double(dpi))), columns: 20, rows: 12)
            let most = zip(fine, coarse).map { abs($0 - $1) }.max() ?? 255
            #expect(most <= (dpi >= 150 ? 6 : 12), "\(dpi): \(most)")
        }
        let page = try #require(Self.page(of: CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())))
        let drawn = I.blocks(page, columns: 20, rows: 12), most = zip(fine, drawn).map { abs($0 - $1) }.max() ?? 255
        #expect(most <= 8, "PDF: \(most)")
    }

    /// A PDF's first page at 300 dpi.
    private static func page(of data: Data) -> RenderProbe.Bitmap? {
        guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox), width = Int((box.width * 300 / 72).rounded()), height = Int((box.height * 300 / 72).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: Double(width) / box.width, y: Double(height) / box.height)
        context.drawPDFPage(page)
        return context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 300) }
    }

    @Test(arguments: some)
    func filesStaySmall(_ shine: Iridescence) {
        let size = CardRenderer.pdfData(of: [.front], in: I.card(shine), assets: AssetStore()).count
        #expect(size < (shine.texture == .smooth ? 60_000 : 1_500_000), "\(size)")
    }

    // MARK: Where it goes

    @Test func itFillsShapesAndLinesAndNothingElse() throws {
        let shine = Iridescence(palette: .gold)
        var turned = I.shape(shine, CGRect(x: 50, y: 10, width: 20, height: 10))
        turned.placement.rotation = 90
        let card = try #require(I.image(RenderProbe.design([I.shape(shine, CGRect(x: 10, y: 10, width: 20, height: 20), kind: .ellipse),
                                                            I.shape(shine, CGRect(x: 10, y: 40, width: 60, height: 2), kind: .line), turned])))
        #expect(card.at(20, 20) != .white && card.at(11, 11) == .white && card.at(29, 29) == .white)
        #expect(card.at(40, 41) != .white && card.at(40, 40.2) == .white && card.at(9, 41) == .white)
        #expect(card.at(60, 6) != .white && card.at(60, 24) != .white && card.at(51, 15) == .white)
    }

    /// It fades and blends as one, whether it's worked out pixel by pixel or painted in parts.
    @Test(arguments: [80.0, 300])
    func itFadesAsOne(_ dpi: Double) throws {
        for shine in Self.some {
            var layer = I.shape(shine, CGRect(x: 0, y: 0, width: 85.6, height: 53.98))
            let whole = try #require(I.image(RenderProbe.design([layer]), dpi: dpi))
            layer.opacity = 0.5
            let faded = try #require(I.image(RenderProbe.design([layer]), dpi: dpi))
            for x in stride(from: 5.0, to: 80, by: 3) {
                let full = whole.at(x, 27), half = faded.at(x, 27)
                #expect(half.isClose(to: RenderPixel((full.red + 255) / 2, (full.green + 255) / 2, (full.blue + 255) / 2), tolerance: 3), "\(full) \(half)")
            }
        }
    }

    /// The colors run across the card itself and on into the bleed.
    @Test(arguments: some)
    func aBleedChangesNothingOnTheCard(_ shine: Iridescence) throws {
        let design = I.card(shine), dpi = 254.0
        let bare = try #require(I.image(design, dpi: dpi)), bled = try #require(I.image(design, dpi: dpi, bleed: 3))
        #expect(bled.at(-2.5, 20).alpha == 255 && bled.at(40, 56).alpha == 255 && bled.at(-2.5, 20) != bled.at(20, 20))
        var most = 0
        for x in stride(from: 4.05, to: 80, by: 1.3) {
            for y in stride(from: 4.05, to: 50, by: 1.3) {
                let one = bare.at(x, y), other = bled.at(x, y)
                most = max(most, abs(one.red - other.red), abs(one.green - other.green), abs(one.blue - other.blue))
            }
        }
        // Part of a pixel is between the two.
        #expect(most <= 60, "\(most)")
        let blocks = zip(I.blocks(bare), I.blocks(try #require(I.image(design, dpi: dpi)))).map { abs($0 - $1) }.max()
        #expect(blocks == 0)
    }

    // MARK: Tilting

    @Test(arguments: some)
    func heldStillItIsAsItPrints(_ shine: Iridescence) throws {
        let design = RenderProbe.design([I.shape(shine, CGRect(x: 10, y: 5, width: 50, height: 40), kind: .star)], background: .iridescent(shine))
        let room = try #require(I.image(design))
        for still in [RenderLight.tilted(across: 0, down: 0), .tilted(across: -0.0, down: -0.0), .tilted(across: .nan, down: .infinity)] {
            #expect(I.difference(room, try #require(I.image(design, light: still)), step: 1).most == 0)
        }
    }

    @Test(arguments: some)
    func tiltingMovesItSmoothly(_ shine: Iridescence) throws {
        let design = I.card(shine)
        for (across, down) in [(0.0, 0.0), (0.4, -0.3), (-0.98, 0.98)] {
            let here = try #require(I.image(design, dpi: 200, light: .tilted(across: across, down: down)))
            for (stepAcross, stepDown) in [(0.01, 0.0), (0, 0.01), (-0.01, -0.01)] {
                let moved = I.difference(here, try #require(I.image(design, dpi: 200, light: .tilted(across: across + stepAcross, down: down + stepDown))))
                #expect(moved.mean < 9 && moved.most < 45, "\(moved)")
            }
            let far = I.difference(here, try #require(I.image(design, dpi: 200, light: .tilted(across: across + (across > 0 ? -0.5 : 0.5), down: down))))
            #expect(far.mean > (shine.palette == .silver ? 6 : 10), "\(far)")
        }
    }

    /// Specks and mirrors light up one after another.
    @Test func otherSpecksCatchTheLight() {
        let start = IridescenceMarks.start(1, .sparkle)
        func bright(_ tilt: CGVector) -> Set<Int> {
            Set((0..<2500).filter { IridescenceMarks.Specks.speck(start, $0 % 50, $0 / 50, strength: 1, tilt: tilt).glint > 0.6 })
        }
        let still = bright(.zero), tilted = bright(CGVector(dx: 0.7, dy: 0))
        #expect(still.count > 60 && tilted.count > 60 && still.intersection(tilted).count < still.count / 8)
        #expect(bright(CGVector(dx: 0.02, dy: 0)).intersection(still).count > still.count * 3 / 4)
    }

    // MARK: Panels

    /// One shade of ink has no colors to show: a layer that's for the panel is there whole.
    @Test func aPanelOfOneInkPrintsItSolid() throws {
        let frame = CGRect(x: 10, y: 10, width: 30, height: 20)
        for shine in Self.some {
            for (channel, panel) in [(PrintChannel.resinBlack, Panel.resinBlack), (.uv, .uv), (.metallic, .metallic), (.overlayMask, .overlay)] {
                let design = RenderProbe.design([I.shape(shine, frame, channel)]), dots = try #require(P.panel(panel, of: design))
                #expect(dots.black(in: frame.insetBy(dx: 0.5, dy: 0.5)) == 1, "\(panel)")
                #expect(dots.at(50, 40) == 0xFF_FFFF)
            }
            // Resin prints on the bare card, with nothing pale around it.
            #expect(P.page(RenderProbe.design([I.shape(shine, frame, .resinBlack)]))?.shades == [0, 0xFF_FFFF])
        }
    }

    /// With nothing but resin for the whole card, it's as light as white: words on it are crisp, not on a mess of dots.
    @Test func resinAloneLeavesItBare() throws {
        for shine in Self.some {
            let words = P.text("Bo Chen", size: 16, CGRect(x: 12, y: 12, width: 40, height: 10), .color)
            let plain = try #require(P.page(RenderProbe.design([words]), P.resinAlone))
            let design = RenderProbe.design([I.shape(shine, CGRect(x: 5, y: 5, width: 60, height: 30)), words], background: .iridescent(shine))
            #expect(try #require(P.page(design, P.resinAlone)).all == plain.all)
            // It still hides what's under it, and a line of it is ink like any line.
            let hidden = [P.box(.black, CGRect(x: 20, y: 20, width: 10, height: 5), .color), I.shape(shine, CGRect(x: 5, y: 5, width: 60, height: 30))]
            #expect(try #require(P.page(RenderProbe.design(hidden), P.resinAlone)).shades == [0xFF_FFFF])
            let line = RenderProbe.design([I.shape(shine, CGRect(x: 10, y: 30, width: 40, height: 1), kind: .line)])
            #expect(try #require(P.page(line, P.resinAlone)).shades == [0, 0xFF_FFFF])
        }
    }

    /// Over a resin layer it covers it, and in the color panels it's a color like any other.
    @Test func inColorItIsOrdinary() throws {
        let shine = Iridescence(texture: .facets), frame = CGRect(x: 10, y: 10, width: 30, height: 20)
        let covered = RenderProbe.design([P.box(.black, frame.insetBy(dx: 5, dy: 5)), I.shape(shine, frame)])
        #expect(try #require(P.panel(.resinBlack, of: covered)).shades == [0xFF_FFFF])
        #expect(try #require(P.page(covered)).inside(frame).allSatisfy { P.brightest($0) > 70 })
        let gray = try #require(P.page(covered, P.dyeBlack)).inside(frame)
        #expect(gray.allSatisfy { $0 >> 16 == $0 & 0xFF } && Set(gray).count > 20)
        for plan in [P.color, P.resinAlone, P.dyeBlack] {
            #expect(PrintSimulator.image(of: .front, in: covered, assets: AssetStore(), plan: plan) != nil)
        }
    }

    /// It counts as printed on for advice: under the magnetic stripe it's as bad as any color.
    @Test func adviceKnowsItIsThere() {
        for shine in Self.some {
            var design = I.card(shine)
            design.front.zones = [Zone(kind: .magneticStripe)]
            #expect(design.advice(for: P.printer(), plan: P.color, turnsCards: false).contains { $0.kind == .coversZone(.magneticStripe) })
            design.front.background = .solid(.white)
            design.front.layers = [I.shape(shine, design.bounds)]
            #expect(design.advice(for: P.printer(), plan: P.color, turnsCards: false).contains { $0.kind == .coversZone(.magneticStripe) })
        }
    }

    // MARK: Limits

    /// Whatever a file has in it, it's drawn in a moment, and in no more memory than its pixels take.
    @Test func theWorstSettingsAreDrawn() throws {
        let numbers = [0, -1e300, 1e300, .nan, .infinity, 1e-300, 359.999]
        let seconds = WorkTimer.seconds {
            for (index, number) in numbers.enumerated() {
                for texture in IridescenceTexture.allCases {
                    let shine = Iridescence(palette: .rainbow, texture: texture, angle: number, bands: numbers[(index + 1) % numbers.count],
                                            strength: numbers[(index + 2) % numbers.count], seed: index.isMultiple(of: 2) ? .min : .max)
                    for frame in [CGRect(x: 5, y: 5, width: 1e-9, height: 40), CGRect(x: -5e4, y: -5e4, width: 1e5, height: 1e5), CGRect(x: 10, y: 10, width: 1e5, height: 0.01)] {
                        #expect(I.image(RenderProbe.design([I.shape(shine, frame)]), dpi: 200) != nil)
                    }
                }
            }
        }
        #expect(seconds < 60, "\(seconds) s")
    }

    @Test func hugeCardsAreDrawn() {
        for texture in IridescenceTexture.allCases {
            let shine = Iridescence(texture: texture, bands: 20, strength: 1)
            for stock in [CardStock.custom(width: 100_000, height: 100_000), .custom(width: 100_000, height: 1), .custom(width: 0.01, height: 0.01)] {
                let design = RenderProbe.design([], background: .iridescent(shine), stock: stock)
                // One as thin as a thread has no pixels in a small picture.
                let picture = CardRenderer.thumbnail(of: .front, in: design, assets: AssetStore(), maxPixelSize: 300)
                #expect(picture != nil || stock.height * 300 < stock.width)
                #expect(CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore()).count < 60_000_000)
            }
        }
    }

    /// Bands finer than a pixel run together into their average, with no pattern of their own.
    @Test func bandsTooFineToSeeRunTogether() throws {
        let tiny = I.shape(Iridescence(bands: 20), CGRect(x: 10, y: 10, width: 1, height: 1))
        let card = try #require(I.image(RenderProbe.design([tiny]), dpi: 250))
        let colors = stride(from: 10.3, to: 10.8, by: 0.1).map { card.at($0, 10.5) }
        #expect(colors.allSatisfy { max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) < 45 }, "\(colors)")
    }

    @Test func manyThreadsDrawTheSame() throws {
        let design = RenderProbe.design([I.shape(Self.some[1], CGRect(x: 5, y: 5, width: 30, height: 30), kind: .star), I.shape(Self.some[2], CGRect(x: 40, y: 5, width: 30, height: 40)),
                                         I.shape(Self.some[3], CGRect(x: 20, y: 25, width: 50, height: 20), kind: .ellipse)], background: .iridescent(Self.some[0]))
        @Sendable func sum(_ index: Int) -> UInt64? {
            let light = index % 4 == 0 ? RenderLight.room : .tilted(across: Double(index % 4) / 5, down: -0.2)
            var options = RenderOptions.screen
            options.light = light
            return CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 120, options: options)?.dataProvider?.data.map { IridescenceProbe.checksum($0 as Data) }
        }
        let alone = (0..<4).map(sum)
        try #require(alone.allSatisfy { $0 != nil } && Set(alone).count == 4)
        let lock = NSLock()
        nonisolated(unsafe) var wrong = 0
        DispatchQueue.concurrentPerform(iterations: 48) { index in
            if sum(index) != alone[index % 4] { lock.withLock { wrong += 1 } }
        }
        #expect(wrong == 0)
    }

    @Test func onlySoMuchIsKept() throws {
        let cache = IridescenceCache()
        func raster(_ seed: Int, side: Int) -> IridescenceRaster {
            let shine = Iridescence(texture: .smooth, seed: seed), frame = CGRect(x: 0, y: 0, width: 10, height: 10)
            return IridescenceRaster(iridescence: shine, layout: IridescenceLayout(shine, frame: frame, light: .room), part: .whole, width: side, height: side,
                                     transform: CGAffineTransform(scaleX: 10 / Double(side), y: 10 / Double(side)))
        }
        for seed in 0..<100 { #expect(cache.image(raster(seed, side: 8)) != nil) }
        #expect(cache.count == IridescenceCache.mostImages)
        let kept = try #require(cache.image(raster(99, side: 8)))
        #expect(cache.image(raster(99, side: 8)) === kept)
        for seed in 0..<6 { _ = cache.image(raster(seed, side: 3000)) }
        #expect(cache.byteCount <= IridescenceCache.mostBytes)
        // One that's too large isn't kept at all.
        let count = cache.count
        #expect(cache.image(raster(0, side: 5000)) != nil && cache.count == count)
    }

    // MARK: Speed

    /// Two of them the size of a card in a window, tilted a little more every time. Several processors share the work, and a frame takes about 2 to
    /// 4 ms on a quiet Mac (M4 Max). With other tests on those, this thread does all of it itself, so the limit is for the whole work.
    @Test func tiltingIsQuick() throws {
        let context = try #require(CGContext(data: nil, width: 1200, height: 760, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
        context.translateBy(x: 0, y: 760)
        context.scaleBy(x: 1200 / 85.6, y: -760 / 53.98)
        for texture in IridescenceTexture.allCases {
            let frame = CGRect(x: 0, y: 0, width: 85.6, height: 53.98)
            let design = RenderProbe.design([I.shape(Iridescence(texture: texture), frame), I.shape(Iridescence(palette: .gold, texture: texture), frame, kind: .ellipse)])
            var options = RenderOptions.screen
            let times = (0..<12).map { step in
                options.light = .tilted(across: Double(step) / 20, down: 0.1)
                return WorkTimer.seconds { CardRenderer.draw(.front, of: design, assets: AssetStore(), in: context, options: options) }
            }
            #if DEBUG
            #expect(times.min()! < 3, "\(texture): \(times)")
            #else
            #expect(times.min()! < 0.035, "\(texture): \(times)")
            #endif
        }
    }
}
