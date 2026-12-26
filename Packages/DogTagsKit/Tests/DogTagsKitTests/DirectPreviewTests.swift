import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The pictures of a card that a driver of DogTags' own prints, held against the dots of a finished job, read back from its bytes.
@Suite struct DirectPreviewTests {
    #if DEBUG
    private static let isQuick = true
    #else
    private static let isQuick = false
    #endif

    struct Way: Sendable, CustomTestStringConvertible {
        var maker: String, model: String, isUpright = false, isSmall = false, sides: [SideKind] = [.front], turnsCards = false, values: [SettingRole: String] = [:]
        var testDescription: String {
            let chosen = values.sorted { $0.key.rawValue < $1.key.rawValue }.map(\.value).joined(separator: ", ")
            return "\(model), \(isUpright ? "upright" : "lying down")\(isSmall ? ", CR79" : ""), \(sides.map(\.rawValue).joined(separator: " and "))\(turnsCards ? ", turned over" : ""), \(chosen)"
        }
        var choices: PrinterChoices { PrinterChoices(values, turnsCards: turnsCards) }
        var language: DirectLanguage { DirectLanguage(rawValue: maker)! }
        var profile: PrinterProfile {
            let maker = PrinterCatalog.standard.makers.first { $0.id == self.maker }!
            return PrinterProfile.direct(maker.models.first { $0.id == model }!, of: maker)!
        }
        var stock: CardStock { isSmall ? .cr79 : .cr80 }
        var orientation: DogTagsKit.Orientation { isUpright ? .portrait : .landscape }

        /// A panel of a side that was read back, turned the way the side is designed.
        func upright(_ dots: PanelDots?, _ side: SideKind) -> PanelDots? { isUpright ? dots?.turned(quarters: side == .back && turnsCards ? 3 : 1) : dots }
    }

    /// Both languages with their variations, both ways up, and every way sides go through a printer.
    private static func ways(_ all: [Way] = [Way(maker: "evolis", model: "quantum"), Way(maker: "magicard", model: "enduro"), Way(maker: "magicard", model: "magicard-600")]) -> [Way] {
        all.flatMap { way in
            [false, true].flatMap { isUpright in
                [([SideKind.front], false), ([.back], false), ([.front, .back], true)].map { sides, turnsCards in
                    var way = way
                    (way.isUpright, way.sides, way.turnsCards) = (isUpright, sides, turnsCards)
                    return way
                }
            }
        }
    }

    // MARK: Where the clear coat is left out

    private static let coats: [Way] = {
        let all = ways().flatMap { way in
            (way.maker == "magicard" ? [false, true] : [false]).flatMap { isSmall in
                way.profile.setting(.frontCoat)!.choices.map(\.id).filter { !["whole", "none"].contains($0) }.map { coat in
                    var way = way
                    (way.isSmall, way.values) = (isSmall, [.frontCoat: coat, .backCoat: coat, .backColors: "black-coat"])
                    return way
                }
            }
        }
        return isQuick ? all.enumerated().filter { $0.offset % 5 == 0 }.map(\.element) : all
    }()

    /// The very dots, whatever the design says of its stripe and chip.
    @Test(arguments: coats) func theClearCoatIsLeftOutWhereItsSaid(way: Way) throws {
        let profile = way.profile, driver = try #require(profile.directDriver), card = way.stock.size(in: way.orientation), raster = try driver.raster(for: card)
        let isEvolis = way.language == .evolis, bare = isEvolis ? EvolisProbe.panels(way.orientation) : MagicardProbe.panels(raster.width, raster.height)
        let sides = way.sides, job = try driver.job(for: DirectCard(front: sides.contains(.front) ? bare : nil, back: sides.contains(.back) ? bare : nil), choices: way.choices)
        let read = try #require(JobReading.read(job, as: way.language)?.job)
        #expect(read.sides.count == sides.count && read.problems.isEmpty)
        let dot = 25.4 / 300
        for (side, got) in zip(sides, read.sides) {
            let places = try #require(driver.barePlaces(on: side, of: card, choices: way.choices, printedWith: sides)), coat = try #require(way.upright(got.overlay, side))
            // The back of a Magicard has no place for a chip.
            #expect(places.isEmpty == (side == .back && !isEvolis && way.values[.backCoat]!.contains("chip")))
            // A smaller card is in one corner of the page, turned as the page is.
            let isFirstCorner = !way.isSmall || way.isUpright && side == .back && way.turnsCards
            let left = isFirstCorner ? 0 : coat.width - raster.width, top = isFirstCorner || !way.isUpright ? 0 : coat.height - raster.height
            var wrong = 0
            for y in 0..<raster.height {
                for x in 0..<raster.width {
                    let point = CGPoint(x: (Double(x) + 0.5) * dot - raster.origin.x, y: (Double(y) + 0.5) * dot - raster.origin.y)
                    if (coat[x + left, y + top] == 0) != places.contains(where: { $0.contains(point) }) { wrong += 1 }
                }
            }
            #expect(wrong == 0, "\(side): \(wrong) dots, of \(places)")
        }
    }

    // MARK: The whole card

    private static let cards: [Way] = {
        let ribbons = [("evolis", "quantum", ["ymcko", "ymckok", "ko"], ["over", "only", "color"], ["whole", "stripe", "chip", "none"]),
                       ("magicard", "enduro", ["color", "black", "black-coat"], ["resin", "color"], ["wide-stripe", "chip", "whole"]),
                       ("magicard", "magicard-600", ["color", "black", "black-coat"], ["resin", "color"], ["stripe", "whole", "large-chip"])]
        let all = ribbons.flatMap { maker, model, ribbons, blacks, coats in
            ways([Way(maker: maker, model: model)]).enumerated().flatMap { place, way in
                ribbons.indices.map { index in
                    var way = way
                    let coat = coats[(place + index) % coats.count]
                    way.values = [.ribbon: ribbons[index], .black: blacks[(place + index) % blacks.count], .frontCoat: coat, .backCoat: coat]
                    return way
                }
            }
        }
        return isQuick ? all.enumerated().filter { $0.offset % 9 == 1 }.map(\.element) : all
    }()

    /// A badge with something on every panel, and nothing the same on any two edges.
    private static func badge(_ orientation: DogTagsKit.Orientation) -> BadgeDesign {
        var design = BadgeDesign.blank(orientation: orientation)
        let size = design.size
        for side in SideKind.allCases {
            let shift = side == .front ? 0.0 : 3, mark = CGRect(x: 10 + shift, y: 12, width: 20, height: 25)
            var faint = CardProbe.box(.black, mark.offsetBy(dx: 14, dy: 12), .overlayMask)
            faint.opacity = 0.4
            let layers = [CardProbe.box(RGBAColor(red: 1, green: 0.2, blue: 0), CGRect(x: 4 + shift, y: 6, width: 14, height: 9), .color),
                          CardProbe.box(.black, CGRect(x: size.width - 12, y: 22 + shift, width: 8, height: 5)),
                          CardProbe.text("Ana Silva \(side.rawValue)", size: 11, CGRect(x: 5, y: size.height - 16, width: size.width - 8, height: 8)),
                          CardProbe.box(.black, mark, .overlayMask), faint]
            let content = CardSide(background: .solid(RGBAColor(red: 0.2, green: 0.5, blue: 0.9)), layers: layers)
            if side == .front { design.front = content } else { design.back = content }
        }
        return design
    }

    /// The clear coat and resin black, dot for dot, and the colors as dyes show them.
    @Test(arguments: cards) func thePictureHasTheDotsOfTheJob(way: Way) throws {
        let profile = way.profile, driver = try #require(profile.directDriver), design = Self.badge(way.orientation), assets = AssetStore(), bleed = design.margins.bleed
        let raster = try driver.raster(for: design.size), plan = try #require(profile.plan(for: way.choices, sides: way.sides))
        var card = DirectCard()
        for side in way.sides {
            let panels = CardComposer.panels(side, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed)
            if side == .front { card.front = panels } else { card.back = panels }
        }
        let read = try #require(JobReading.read(try driver.job(for: card, choices: way.choices), as: way.language)?.job)
        #expect(read.sides.count == way.sides.count && read.problems.isEmpty)
        let left = Int((raster.origin.x / 25.4 * 300).rounded()), top = Int((raster.origin.y / 25.4 * 300).rounded())
        for (side, got) in zip(way.sides, read.sides) {
            let places = driver.barePlaces(on: side, of: design.size, choices: way.choices, printedWith: way.sides)
            func picture(_ panel: Panel) throws -> RenderProbe.Bitmap {
                let image = try #require(PrintSimulator.image(of: side, in: design, assets: assets, plan: plan, panel: panel, raster: raster, bleed: bleed, bare: places))
                return try #require(RenderProbe.Bitmap(image, dpi: 300))
            }
            func difference(_ panel: Panel, _ ink: PanelDots?, _ shows: (RenderPixel) -> Bool) throws -> Int {
                let picture = try picture(panel)
                var wrong = 0
                for y in 0..<picture.height {
                    for x in 0..<picture.width where picture.pixel(x, y).alpha == 255 {
                        if shows(picture.pixel(x, y)) != ((ink?[x + left, y + top] ?? 0) >= 128) { wrong += 1 }
                    }
                }
                return wrong
            }
            let resin = try difference(.resinBlack, way.upright(got.resinBlack, side)) { $0.red < 128 }, coat = try difference(.overlay, way.upright(got.overlay, side)) { $0.red < 246 }
            // The edge of a bare place can be partway along one of the picture's dots.
            #expect(resin == 0 && coat <= 1_100, "\(side): \(resin) of resin, \(coat) of the clear coat")
            let color = try picture(.color), dyes = [got.yellow, got.magenta, got.cyan].map { way.upright($0, side) }
            func light(_ dye: PanelDots?, _ x: Int, _ y: Int) -> Int { 255 - Int(dye?[x + left, y + top] ?? 0) }
            // In the middle of the red box and of the bare background, where nothing's softened into anything else.
            for (x, y) in [(120, 120), (400, 100)] {
                let shown = color.pixel(x, y)
                #expect(abs(shown.red - light(dyes[2], x, y)) < 48 && abs(shown.green - light(dyes[1], x, y)) < 48 && abs(shown.blue - light(dyes[0], x, y)) < 48, "\(side) \(x), \(y): \(shown)")
            }
        }
    }

    // MARK: Watermarks

    /// One is spoken of only when the job has one.
    @Test(arguments: ["enduro", "rio-pro", "magicard-600"]) func theWatermarkIsSaidWhenItsPrinted(model: String) throws {
        let profile = MagicardProbe.profile(model), driver = MagicardProbe.driver(model), size = try driver.raster(for: CardStock.cr80.size(in: .landscape)), mark = try #require(profile.setting(.watermark)?.choices[1])
        for (ribbon, coat, watermark, isMarked) in [("color", "whole", mark.id, true), ("black-coat", "stripe", mark.id, true), ("color", "none", mark.id, false), ("black", "whole", mark.id, false), ("color", "whole", "none", false)] {
            let choices = PrinterChoices([.ribbon: ribbon, .frontCoat: coat, .watermark: watermark])
            let job = try #require(JobReading.read(try driver.job(for: DirectCard(front: MagicardProbe.corner(size.width, size.height)), choices: choices), as: .magicard)?.job)
            #expect(job.commands.contains { $0.hasPrefix("HKT") || $0.contains("watermark-index") } == isMarked)
            #expect(profile.watermark(in: choices, sides: [.front])?.title == (isMarked ? mark.title : nil), "\(ribbon), \(coat), \(watermark)")
        }
    }

    // MARK: One-color ribbons

    /// A ribbon that isn't black prints what's black on the design in its own color, and the picture and the advice say so.
    @Test func aRibbonsOwnColor() throws {
        let profile = EvolisProbe.profile("quantum"), design = RenderProbe.design([CardProbe.box(.black, CGRect(x: 20, y: 15, width: 30, height: 20))])
        func look(_ ribbon: String) throws -> (dot: RenderPixel, advice: [String]) {
            let choices = PrinterChoices([.ribbon: ribbon]), plan = try #require(profile.plan(for: choices))
            let image = try #require(PrintSimulator.image(of: .front, in: design, assets: AssetStore(), plan: plan))
            return (try #require(RenderProbe.Bitmap(image, dpi: 300)).at(35, 25), design.advice(for: profile, choices: choices, sides: [.front]).map(\.message))
        }
        let black = try look("kb"), red = try look("kr"), white = try look("kw")
        #expect(black.dot == .black && black.advice.isEmpty)
        #expect(red.dot.red > 170 && red.dot.green < 60 && red.dot.blue < 80)
        #expect(red.advice == ["The ribbon has one color, so the front prints in that alone, with light colors and pictures made of dots."])
        // It would be lost on the picture's white card.
        #expect((200..<240).contains(white.dot.red) && white.advice.first?.hasSuffix("White can’t be seen on a white card.") == true)
        // Every such ribbon says its color, and no other does.
        for maker in PrinterCatalog.standard.makers {
            for ribbon in maker.direct.flatMap(\.settings).filter({ $0.role == .ribbon }).flatMap(\.choices) {
                let isOther = ["White", "Red", "Blue", "Green", "Gold", "Silver", "Scratch-off"].contains(ribbon.title)
                #expect((ribbon.ink.flatMap(RGBAColor.init(hex:)) != nil) == isOther && (ribbon.ink == nil) == !isOther, "\(ribbon.title)")
            }
        }
        func rule(_ ribbon: String) -> Bool { TestCard.design(for: profile, choices: PrinterChoices([.ribbon: ribbon])).front.allLayers.contains { $0.text?.string == "From 127 down, these should be solid." } }
        #expect(rule("kr") && !rule("kb"))
    }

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
