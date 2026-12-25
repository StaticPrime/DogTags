import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The card under a black light and tilted in the light: what shows and what doesn't, and that none of it is ever printed.
struct RenderLightTests {
    private typealias P = CardProbe
    private typealias I = IridescenceProbe
    private static let dark = RGBAColor(red: 0.1, green: 0.16, blue: 0.3)
    private static let frame = CGRect(x: 20, y: 15, width: 30, height: 20)
    private static let tilts: [RenderLight] = [(0.0, 0.0), (0.3, 0.1), (-0.4, 0.2), (0.9, -0.9)].map { .tilted(across: $0.0, down: $0.1) }

    private static func seen(_ design: BadgeDesign, _ light: RenderLight = .room, assets: AssetStore = AssetStore(), dpi: Double = RenderProbe.dpi,
                             changing: (inout RenderOptions) -> Void = { _ in }) throws -> RenderProbe.Bitmap {
        var options = RenderOptions.screen
        options.light = light
        changing(&options)
        return try #require(RenderProbe.render(design, assets: assets, dpi: dpi, options: options))
    }

    /// Whether two pictures are the same to the last pixel.
    private static func same(_ one: RenderProbe.Bitmap, _ other: RenderProbe.Bitmap) -> Bool {
        one.width == other.width && one.height == other.height
            && (0..<one.height).allSatisfy { y in (0..<one.width).allSatisfy { one.pixel($0, y) == other.pixel($0, y) } }
    }

    private static func ellipse(_ frame: CGRect, _ channel: PrintChannel, _ color: RGBAColor = .black) -> Layer {
        P.layer(.shape(ShapeContent(kind: .ellipse, fill: .solid(color), stroke: nil)), frame, channel)
    }

    private static func turned(_ layer: Layer, _ rotation: Double, opacity: Double = 1) -> Layer {
        var layer = layer
        layer.placement.rotation = rotation
        layer.opacity = opacity
        return layer
    }

    private static func group(_ layers: [Layer], _ channel: PrintChannel, opacity: Double = 1) -> Layer {
        var group = RenderProbe.group(layers, opacity: opacity)
        group.channel = channel
        return group
    }

    /// A badge with a layer or two for every panel, no two alike.
    private static func badge(background: Fill = .solid(RGBAColor(red: 0.9, green: 0.94, blue: 1))) -> BadgeDesign {
        RenderProbe.design([
            P.gradient(from: dark, to: .white, CGRect(x: 0, y: 0, width: 85.6, height: 12), .color),
            P.text("Ana Silva", size: 16, CGRect(x: 30, y: 14, width: 50, height: 9), .resinBlack),
            turned(ellipse(CGRect(x: 40, y: 25, width: 20, height: 12), .uv, RGBAColor(white: 0.3)), 30),
            group([P.text("GENUINE", size: 14, CGRect(x: 6, y: 40, width: 40, height: 8), .color), P.box(.black, CGRect(x: 6, y: 48, width: 20, height: 2), .color)], .uv),
            P.box(.black, CGRect(x: 64, y: 16, width: 14, height: 14), .metallic),
            P.text("7", size: 20, color: .white, CGRect(x: 68, y: 18, width: 10, height: 9), .metallic),
            turned(P.text("VALID", size: 30, CGRect(x: 10, y: 20, width: 50, height: 14), .overlayMask), -15),
        ], background: background)
    }

    // MARK: In the room

    /// In ordinary light a layer for a special panel looks as it always has: like the same layer in color.
    @Test func inTheRoomNothingIsDifferent() throws {
        let design = Self.badge()
        var plain = design
        func recolored(_ layers: [Layer]) -> [Layer] {
            layers.map { layer in
                var layer = layer
                layer.channel = .color
                if var content = layer.group {
                    content.layers = recolored(content.layers)
                    layer.content = .group(content)
                }
                return layer
            }
        }
        plain.front.layers = recolored(design.front.layers)
        #expect(Self.same(try Self.seen(design), try Self.seen(plain)))
        #expect(RenderOptions.print.light == .room && RenderOptions.screen.light == .room)
    }

    /// Nothing about ordinary ink depends on how the card is held.
    @Test func ordinaryInkStaysPut() throws {
        var design = Self.badge(background: .linearGradient(Gradient(from: Self.dark, to: .white)))
        design.front.layers.removeAll { $0.channel.isSpecial }
        let room = try Self.seen(design)
        for tilt in Self.tilts { #expect(Self.same(room, try Self.seen(design, tilt))) }
    }

    // MARK: Black light

    @Test func uvInkGlowsAndColorDoesNot() throws {
        for background in [Fill.solid(.white), .solid(Self.dark), .iridescent(Iridescence())] {
            for color in [RGBAColor.black, Self.dark, RGBAColor(red: 0.6, green: 0, blue: 0)] {
                func place(_ channel: PrintChannel) throws -> RenderPixel {
                    try Self.seen(RenderProbe.design([P.box(color, Self.frame, channel)], background: background), .blackLight).at(35, 25)
                }
                let lit = try place(.uv)
                #expect(lit.blue > 200 && lit.green > 120 && lit.blue >= lit.green && lit.green >= lit.red, "\(lit)")
                for other in PrintChannel.allCases where other != .uv {
                    let unlit = try place(other)
                    #expect(max(unlit.red, unlit.green, unlit.blue) < 64, "\(other) \(unlit)")
                }
            }
        }
    }

    /// What's in a group that isn't printed has no ink of any panel, so nothing in it glows or shines, whatever else is on the card.
    @Test func whatIsNotPrintedDoesNotCatchTheLight() throws {
        for (channel, lights) in [(PrintChannel.uv, [RenderLight.blackLight]), (.metallic, Self.tilts), (.overlayMask, Self.tilts)] {
            let unprinted = Self.group([P.box(Self.dark, Self.frame, channel)], .previewOnly)
            for light in lights {
                let places = try (0...2).map { count in
                    let printed = (0..<count).map { P.box(.black, CGRect(x: 60 + Double($0) * 12, y: 40, width: 8, height: 8), channel) }
                    return try Self.seen(RenderProbe.design([unprinted] + printed, background: .solid(RGBAColor(white: 0.5))), light).at(35, 25)
                }
                #expect(places.allSatisfy { $0 == places[0] }, "\(channel) \(light)")
                // Metal is as it looks in the room; the others can't be seen.
                if channel == .metallic { #expect(places[0].isClose(to: RenderPixel(26, 41, 77), tolerance: 3), "\(channel) \(places[0])") }
            }
        }
    }

    /// The room is dark, but the card can still be made out: violet, the paper a little lighter than the ink on it.
    @Test func theRestIsNearlyDark() throws {
        let words = RenderProbe.design([P.box(.black, CGRect(x: 10, y: 10, width: 20, height: 20), .color), P.gradient(from: .black, to: .white, CGRect(x: 40, y: 10, width: 40, height: 20), .color)])
        let card = try Self.seen(words, .blackLight), ink = card.at(20, 20), paper = card.at(35, 40)
        #expect(paper.blue >= ink.blue + 25 && paper.blue < 80 && ink.blue < 30)
        for y in stride(from: 0, to: card.height, by: 5) {
            for x in stride(from: 0, to: card.width, by: 5) where card.pixel(x, y).alpha == 255 {
                let pixel = card.pixel(x, y)
                #expect(pixel.blue >= pixel.red && pixel.red >= pixel.green && pixel.blue <= paper.blue)
            }
        }
        // The corners stay cut off.
        #expect(card.pixel(0, 0) == .clear)
    }

    /// Dot for dot, what glows is what the UV panel prints: as much, and nowhere else.
    @Test func theGlowIsWhatThePanelPrints() throws {
        var assets = AssetStore()
        let photo = assets.add(P.darkPhoto(), fileExtension: "png")
        let picture = P.layer(.image(ImageContent(asset: photo, pixelWidth: 200, pixelHeight: 200, mask: .ellipse)), CGRect(x: 4, y: 4, width: 18, height: 18), .uv)
        let design = RenderProbe.design([
            P.box(Self.dark, CGRect(x: 0, y: 0, width: 85.6, height: 30), .color),
            picture,
            P.gradient(from: .black, to: .white, CGRect(x: 26, y: 4, width: 30, height: 10), .uv),
            Self.turned(P.text("GENUINE", size: 14, CGRect(x: 26, y: 20, width: 34, height: 8), .uv), -20),
            Self.ellipse(CGRect(x: 60, y: 5, width: 20, height: 20), .uv),
            P.box(.white, CGRect(x: 65, y: 10, width: 10, height: 10), .uv),
            Self.turned(P.box(.black, CGRect(x: 5, y: 34, width: 20, height: 8), .uv), 10, opacity: 0.4),
            Self.group([P.box(RGBAColor(red: 0.8, green: 0.2, blue: 0.2), CGRect(x: 32, y: 34, width: 14, height: 14), .color), Self.ellipse(CGRect(x: 40, y: 38, width: 12, height: 12), .color)], .uv, opacity: 0.8),
            Self.group([P.box(.black, CGRect(x: 60, y: 34, width: 8, height: 14), .overlayMask), P.box(.black, CGRect(x: 72, y: 34, width: 8, height: 14), .uv)], .metallic),
        ], stock: .custom(width: 101.6, height: 63.5))
        // That's a whole number of dots each way, so both are drawn on the very same ones.
        let raster = CardRaster(card: design.size, dotsPerInch: 300), panels = CardComposer.panels(.front, of: design, assets: assets, plan: P.color, raster: raster)
        let panel = try #require(panels?.others[.uv].flatMap { P.Dots($0, raster) }), card = try Self.seen(design, .blackLight, assets: assets, dpi: 300)
        try #require(panel.width == card.width && panel.height == card.height)
        var wrong = 0, count = 0, solid = 0, bare = 0
        for y in 4..<card.height - 4 {
            for x in 4..<card.width - 4 {
                let ink = 255 - Int(panel.dot(x, y) & 0xFF), pixel = card.pixel(x, y)
                count += 1
                if ink == 255 { solid += 1 }
                if ink == 0 { bare += 1 }
                // The halo adds at most this much beside the ink, and less on it.
                let glow = 255 * pow(Double(ink) / 255, 0.75), red = 206 * pow(Double(ink) / 255, 1.45)
                if Double(pixel.blue) < glow - 6 || Double(pixel.red) > red + 82 || (ink == 255 && !pixel.isClose(to: RenderPixel(206, 238, 255), tolerance: 2)) { wrong += 1 }
            }
        }
        #expect(solid > 20_000 && bare > 200_000, "\(solid) \(bare)")
        #expect(wrong * 1000 < count, "\(wrong) of \(count)")
    }

    /// On a printer without the panel the layer may be left out or printed in color. A black light shows the panel.
    @Test func whatBecomesOfItWithoutThePanelIsNoMatter() throws {
        let frame = Self.frame
        func card(_ fallback: ChannelFallback, _ options: RenderOptions) throws -> RenderProbe.Bitmap {
            var options = options
            options.light = .blackLight
            return try #require(RenderProbe.render(RenderProbe.design([P.box(.black, frame, .uv, fallback: fallback)]), options: options))
        }
        let left = try card(.leaveOut, .screen)
        #expect(left.at(35, 25).blue == 255)
        for options in [RenderOptions.screen, .print] {
            for fallback in [ChannelFallback.printInColor, .leaveOut] {
                let other = try card(fallback, options)
                #expect(Self.same(left, other))
            }
        }
    }

    @Test func whatIsNotThereDoesNotGlow() throws {
        let layer = P.box(.black, Self.frame, .uv), none = try Self.seen(RenderProbe.design([]), .blackLight)
        var hidden = layer, faded = layer, preview = layer
        hidden.isHidden = true
        faded.opacity = 0
        preview.channel = .previewOnly
        for layers in [[hidden], [faded], [Self.group([hidden], .uv)], [P.box(.white, Self.frame, .uv)], [Self.group([], .uv)]] {
            #expect(Self.same(none, try Self.seen(RenderProbe.design(layers), .blackLight)))
        }
        #expect(Self.same(none, try Self.seen(RenderProbe.design([layer]), .blackLight) { $0.omittedLayers = [layer.id] }))
        #expect(try Self.seen(RenderProbe.design([Self.group([preview], .uv)]), .blackLight).at(35, 25).blue < 64)
        // On the other side of the card it's no use either.
        var back = RenderProbe.design([])
        back.back = CardSide(layers: [layer])
        #expect(Self.same(none, try Self.seen(back, .blackLight)))
    }

    /// The glow turns with its layer, fades with it and is cut by white ones above it.
    @Test func itGlowsWhereItIsAndAsMuch() throws {
        let long = CGRect(x: 25, y: 24, width: 36, height: 6)
        let across = try Self.seen(RenderProbe.design([P.box(.black, long, .uv)]), .blackLight), up = try Self.seen(RenderProbe.design([Self.turned(P.box(.black, long, .uv), 90)]), .blackLight)
        #expect(across.at(28, 27).blue == 255 && across.at(43, 12).blue < 64 && up.at(43, 12).blue == 255 && up.at(28, 27).blue < 64)
        let levels = try [1, 0.75, 0.5, 0.25, 0].map { try Self.seen(RenderProbe.design([Self.turned(P.box(.black, long, .uv), 0, opacity: $0)]), .blackLight).at(43, 27).green }
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $0 > $1 + 20 }, "\(levels)")
        let cut = try Self.seen(RenderProbe.design([P.box(.black, Self.frame, .uv), P.box(.white, Self.frame.insetBy(dx: 7, dy: 7), .uv)]), .blackLight)
        #expect(cut.at(22, 17).blue == 255 && cut.at(35, 25).blue < 64)
        // White in color doesn't cover it, and neither does black: it's another panel's.
        for color in [RGBAColor.white, .black] {
            let covered = try Self.seen(RenderProbe.design([P.box(.black, Self.frame, .uv), P.box(color, Self.frame, .color)]), .blackLight).at(35, 25)
            #expect(covered.isClose(to: RenderPixel(206, 238, 255)), "\(covered)")
        }
    }

    /// A soft halo, a couple of millimeters wide and no more.
    @Test func theHaloIsSoft() throws {
        let card = try Self.seen(RenderProbe.design([P.box(.black, Self.frame, .uv)]), .blackLight), far = card.at(80, 50).blue
        let beside = [50.15, 50.65, 51.15, 51.65].map { card.at($0, 25).blue }
        #expect(beside[0] > far + 30 && zip(beside, beside.dropFirst()).allSatisfy { $0 >= $1 } && card.at(54.5, 25).blue == far, "\(beside)")
    }

    @Test func theClearCoatIsClearInTheDark() throws {
        var design = Self.badge()
        let coated = try Self.seen(design, .blackLight)
        design.front.layers.removeAll { $0.channel == .overlayMask }
        #expect(Self.same(coated, try Self.seen(design, .blackLight)))
    }

    // MARK: Tilted

    /// Nobody sees UV ink without a black light.
    @Test func uvInkIsNotSeenInOrdinaryLight() throws {
        var design = Self.badge()
        let tilted = try Self.seen(design, Self.tilts[1])
        design.front.layers.removeAll { $0.channel == .uv }
        #expect(Self.same(tilted, try Self.seen(design, Self.tilts[1])))
    }

    /// Held still the clear coat is all but invisible. As the card tilts it lights up, along with the light, and only where it is.
    @Test func theCoatCatchesTheLight() throws {
        for (color, least) in [(Self.dark, 50), (RGBAColor(red: 0.4, green: 0.6, blue: 0.8), 22)] {
            let bare = RenderProbe.design([], background: .solid(color)), room = try Self.seen(bare)
            let band = P.box(.black, CGRect(x: 0, y: 20, width: 85.6, height: 12), .overlayMask), coated = RenderProbe.design([band], background: .solid(color))
            let still = I.difference(room, try Self.seen(coated, .tilted(across: 0, down: 0)))
            #expect(still.most > 0 && still.most < 40 && still.mean < 6, "\(still)")
            var places: [Double] = []
            for across in [-0.6, 0, 0.6] {
                let card = try Self.seen(coated, .tilted(across: across, down: across == 0 ? 0.3 : 0))
                let brightness = stride(from: 3.0, to: 83, by: 1).map { (x: $0, light: card.at($0, 26).green - room.at($0, 26).green) }
                let most = brightness.map(\.light).max() ?? 0
                #expect(most > least && brightness.allSatisfy { $0.light >= 0 }, "\(across): \(most)")
                places.append(brightness.filter { $0.light > most * 9 / 10 }.map(\.x).reduce(0, +) / Double(brightness.count { $0.light > most * 9 / 10 }))
                // Well away from it the card is untouched.
                for x in stride(from: 5.0, to: 80, by: 5) { #expect(card.at(x, 8) == room.at(x, 8) && card.at(x, 45) == room.at(x, 45)) }
            }
            #expect(places[0] + 10 < places[1] && places[1] + 10 < places[2], "\(places)")
        }
    }

    /// The coat goes over everything, whatever the order of the layers; on white card its edge gives it away.
    @Test func theCoatIsOnTop() throws {
        let coat = Self.ellipse(Self.frame, .overlayMask), ink = P.box(Self.dark, CGRect(x: 10, y: 10, width: 60, height: 35), .color), light = Self.tilts[1]
        #expect(Self.same(try Self.seen(RenderProbe.design([coat, ink]), light), try Self.seen(RenderProbe.design([ink, coat]), light)))
        let white = I.difference(try Self.seen(RenderProbe.design([]), light), try Self.seen(RenderProbe.design([coat]), light), step: 1)
        #expect(white.most > 12)
    }

    /// Metallic ink is gray metal whatever its color, its light and dark move, and what isn't inked isn't metal.
    @Test func metalShines() throws {
        let plate = P.box(RGBAColor(red: 0.4, green: 0, blue: 0), Self.frame, .metallic), hole = P.box(.white, CGRect(x: 30, y: 22, width: 8, height: 6), .metallic)
        let design = RenderProbe.design([plate, hole], background: .solid(RGBAColor(red: 0.5, green: 0.7, blue: 0.9)))
        let bare = try Self.seen(RenderProbe.design([], background: design.front.background))
        let still = try Self.seen(design, .tilted(across: 0, down: 0)), tilted = try Self.seen(design, .tilted(across: 0.3, down: 0.1))
        var moved = 0
        for x in stride(from: 21.0, to: 29, by: 0.5) {
            for card in [still, tilted] {
                let pixel = card.at(x, 18)
                #expect(max(pixel.red, pixel.green, pixel.blue) - min(pixel.red, pixel.green, pixel.blue) < 25 && (90...235).contains(pixel.green), "\(pixel)")
            }
            moved = max(moved, abs(still.at(x, 18).green - tilted.at(x, 18).green))
        }
        #expect(moved > 25, "\(moved)")
        for card in [still, tilted] { #expect(card.at(34, 25) == bare.at(34, 25) && card.at(10, 10) == bare.at(10, 10) && card.at(60, 40) == bare.at(60, 40)) }
        // Color printed over it hides it, as it does in the room.
        let over = RenderProbe.design([plate, P.box(Self.dark, Self.frame, .color)])
        let hidden = try Self.seen(over, Self.tilts[1]).at(35, 25), inTheRoom = try Self.seen(over).at(35, 25)
        #expect(hidden == inTheRoom)
        // Half there, it's half metal.
        let half = try Self.seen(RenderProbe.design([Self.turned(plate, 0, opacity: 0.5)]), .tilted(across: 0, down: 0)), whole = try Self.seen(RenderProbe.design([plate]), .tilted(across: 0, down: 0))
        #expect(abs(half.at(25, 18).green - (255 + whole.at(25, 18).green) / 2) < 12)
    }

    @Test func aSmallStepIsASmallChange() throws {
        let design = Self.badge(background: .solid(Self.dark))
        for (across, down) in [(0.0, 0.0), (0.05, 0), (0.4, -0.3), (-0.9, 0.9)] {
            let here = try Self.seen(design, .tilted(across: across, down: down))
            for (stepAcross, stepDown) in [(0.01, 0.0), (0, -0.01)] {
                let moved = I.difference(here, try Self.seen(design, .tilted(across: across + stepAcross, down: down + stepDown)), step: 1)
                #expect(moved.mean < 1.5 && moved.most < 45, "\(across), \(down): \(moved)")
            }
        }
    }

    // MARK: Never printed

    /// Whatever light was asked for, a file is the card itself.
    @Test func filesAreTheCardItself() throws {
        let design = Self.badge(background: .iridescent(Iridescence(palette: .pastel)))
        func pixels(_ light: RenderLight, _ options: RenderOptions) throws -> RenderProbe.Bitmap {
            var options = options
            options.light = light
            let data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore(), options: options)
            return try #require(SheetProbe.raster(data, pixels: 500).flatMap { RenderProbe.Bitmap($0, dpi: 300) })
        }
        for options in [RenderOptions.print, .screen] {
            let room = try pixels(.room, options)
            for light in [RenderLight.blackLight, Self.tilts[1]] { #expect(Self.same(room, try pixels(light, options))) }
        }
        let sheet = SheetProbe.lopsided(paper: CGSize(width: 200, height: 150), columns: 2, rows: 2, cell: CGSize(width: 85.6, height: 53.98))
        func paper(_ light: RenderLight) throws -> RenderProbe.Bitmap {
            var options = RenderOptions.print
            options.light = light
            let layout = SheetLayout(template: sheet, cardSize: design.size)
            return try #require(SheetProbe.render(layout.pages(count: 1, sides: [.front])[0], layout, design: design, options: options))
        }
        let room = try paper(.room)
        for light in [RenderLight.blackLight, Self.tilts[1]] { #expect(Self.same(room, try paper(light))) }
    }

    // MARK: Limits

    /// Turned, mirrored, tiny, far away or with nothing to draw in: it's drawn where it belongs, or not at all.
    @Test func anyPlaceToDrawIsFine() throws {
        let design = Self.badge()
        for light in [RenderLight.blackLight, Self.tilts[1]] {
            let upright = try Self.seen(design, light)
            // On its side, and back to front.
            let turned = try #require(Self.bitmap(540, 856) { $0.concatenate(CGAffineTransform(a: 0, b: 10, c: 10, d: 0, tx: 0, ty: 0)) })
            var options = RenderOptions.screen
            options.light = light
            CardRenderer.draw(.front, of: design, assets: AssetStore(), in: turned, options: options)
            let picture = try #require(turned.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 254) })
            var away = 0, count = 0
            for x in stride(from: 3.05, to: 82, by: 0.7) {
                for y in stride(from: 3.05, to: 50, by: 0.7) {
                    // That puts x up the bitmap and y across it.
                    let one = upright.at(x, y), other = picture.pixel(Int(y * 10), 856 - 1 - Int(x * 10))
                    away += abs(one.red - other.red) + abs(one.green - other.green) + abs(one.blue - other.blue)
                    count += 3
                }
            }
            #expect(Double(away) / Double(count) < 4, "\(light): \(Double(away) / Double(count))")
            for transform in [CGAffineTransform(scaleX: 1e-7, y: 1e-7), CGAffineTransform(scaleX: 1e7, y: 1e7), CGAffineTransform(a: 1, b: 1, c: 1, d: 1, tx: 0, ty: 0),
                              CGAffineTransform(translationX: 1e12, y: 0), CGAffineTransform(a: 3, b: 1, c: -0.4, d: 2, tx: 5, ty: 5)] {
                let context = try #require(Self.bitmap(60, 40) { $0.concatenate(transform) })
                CardRenderer.draw(.front, of: design, assets: AssetStore(), in: context, options: options)
                context.clip(to: .zero)
                CardRenderer.draw(.front, of: design, assets: AssetStore(), in: context, options: options)
                options.clipsToCard.toggle()
            }
        }
    }

    private static func bitmap(_ width: Int, _ height: Int, _ setUp: (CGContext) -> Void) -> CGContext? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo)
        context.map(setUp)
        return context
    }

    /// Damaged files have cards and layers of any size.
    @Test func theWorstCardsAreDrawn() {
        let numbers = [-1e300, 1e300, .nan, .infinity, 1e-300]
        for light in [RenderLight.blackLight, .tilted(across: .nan, down: -.infinity), .tilted(across: 1e300, down: -1e300)] {
            for stock in [CardStock.custom(width: 100_000, height: 100_000), .custom(width: 0.01, height: 0.01), .cr80] {
                var options = RenderOptions.screen
                options.light = light
                for number in numbers {
                    let layers = [PrintChannel.uv, .metallic, .overlayMask].map { P.box(.black, CGRect(x: number, y: 0, width: 1e5, height: 1e5), $0) }
                        + [PrintChannel.uv, .metallic, .overlayMask].map { Self.turned(Self.ellipse(CGRect(x: 0, y: 0, width: 1e5, height: 0.01), $0), number, opacity: number) }
                    let design = RenderProbe.design(layers, stock: stock), size = max(design.size.width, 0.001)
                    #expect(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 200 * 25.4 / size, options: options) != nil)
                }
            }
        }
    }

    @Test func manyThreadsSeeTheSame() throws {
        let design = Self.badge(background: .iridescent(Iridescence(texture: .sparkle))), lights = [RenderLight.room, .blackLight] + Self.tilts.dropFirst()
        @Sendable func sum(_ index: Int) -> UInt64? {
            var options = RenderOptions.screen
            options.light = lights[index % lights.count]
            return CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 120, options: options)?.dataProvider?.data.map { IridescenceProbe.checksum($0 as Data) }
        }
        let alone = lights.indices.map(sum)
        try #require(alone.allSatisfy { $0 != nil } && Set(alone).count == lights.count)
        let lock = NSLock()
        nonisolated(unsafe) var wrong = 0
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            if sum(index) != alone[index % lights.count] { lock.withLock { wrong += 1 } }
        }
        #expect(wrong == 0)
    }

    /// Following a slider: a badge with something on every panel, in a window. A frame takes about 6 to 8 ms on a quiet Mac (M4 Max); here the limit
    /// is for the whole work, since other tests may keep this thread from sharing it.
    @Test func followingTheLightIsQuick() throws {
        let context = try #require(Self.bitmap(1200, 760) {
            $0.translateBy(x: 0, y: 760)
            $0.scaleBy(x: 1200 / 85.6, y: -760 / 53.98)
        })
        let design = Self.badge()
        var options = RenderOptions.screen
        for name in ["black light", "tilted"] {
            let times = (0..<10).map { step in
                options.light = name == "tilted" ? .tilted(across: Double(step) / 20, down: 0.1) : .blackLight
                return WorkTimer.seconds { CardRenderer.draw(.front, of: design, assets: AssetStore(), in: context, options: options) }
            }
            #if DEBUG
            #expect(times.min()! < 1.5, "\(name): \(times)")
            #else
            #expect(times.min()! < 0.05, "\(name): \(times)")
            #endif
        }
    }
}
