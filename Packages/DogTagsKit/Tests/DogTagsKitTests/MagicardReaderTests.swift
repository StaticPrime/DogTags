import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Jobs read back: what was drawn is what the printer would print, however the card is turned and whatever's chosen.
struct MagicardReaderTests {
    #if DEBUG
    private static let isQuick = true
    #else
    private static let isQuick = false
    #endif

    struct Way: Sendable, CustomTestStringConvertible {
        var model: String, isUpright: Bool, isSmall: Bool, sides: [SideKind], turnsCards: Bool
        var testDescription: String { "\(model), \(isUpright ? "upright" : "lying down"), \(isSmall ? "CR79" : "CR80"), \(sides.map(\.rawValue).joined(separator: " and "))\(turnsCards ? ", turned over" : "")" }
    }

    /// Every language, both ways up, both sizes, and every way sides go through a printer. The slower debug tests take some of them.
    private static let ways: [Way] = {
        let sides: [([SideKind], Bool)] = [([.front], false), ([.back], false), ([.back], true), ([.front, .back], true)]
        let all = ["enduro", "rio-pro", "magicard-600"].flatMap { model in
            [false, true].flatMap { isUpright in [false, true].flatMap { isSmall in sides.map { Way(model: model, isUpright: isUpright, isSmall: isSmall, sides: $0, turnsCards: $1) } } }
        }
        return isQuick ? all.enumerated().filter { $0.offset % 7 == 0 }.map(\.element) : all
    }()

    /// Shades and blocks of black with nothing the same on any two edges.
    private static func side(_ width: Int, _ height: Int, _ seed: Int) -> CardPanels {
        MagicardProbe.panels(width, height, black: { x, y in (x / 90 + y / 70 + seed) % 5 == 0 || x < 3 && y < 9 }) { x, y in
            (UInt8(truncatingIfNeeded: x / 3 + seed), UInt8(truncatingIfNeeded: y / 2), UInt8(truncatingIfNeeded: (x + y) / 5 + seed * 40))
        }
    }

    @Test(arguments: ways) func whatWasDrawnIsWhatPrints(way: Way) throws {
        let driver = MagicardProbe.driver(way.model), isXML = way.model == "magicard-600"
        let page = isXML ? 1013 : 1016, (long, short) = way.isSmall ? (991, 615) : (page, 642)
        let drawn = Dictionary(uniqueKeysWithValues: way.sides.map { ($0, Self.side(way.isUpright ? short : long, way.isUpright ? long : short, $0 == .front ? 1 : 2)) })
        let choices = PrinterChoices([.backColors: "color"], turnsCards: way.turnsCards)
        let data = try driver.job(for: DirectCard(front: drawn[.front], back: drawn[.back], copies: 7), choices: choices)
        let (job, length) = try #require(JobReading.read(data, as: .magicard))
        #expect(length == data.count && job.problems == [] && job.copies == 7 && job.tracks.isEmpty)
        #expect(job.sides.map(\.side) == (way.turnsCards ? way.sides : [.front]))
        for (side, read) in zip(way.sides, job.sides) {
            let panels = try #require(drawn[side]), dyes = try #require(PanelDots.dyes(of: panels.color)), black = try #require(panels.others[.resinBlack].flatMap(PanelDots.init))
            // An upright front lies with its top to the left. The printer turns it over like a page, so the back's top is to the right.
            let quarters = way.isUpright ? side == .back && way.turnsCards ? 1 : -1 : 0
            func laid(_ dots: PanelDots) -> PanelDots? { dots.turned(quarters: quarters).part(x: long - page, y: 0, width: page, height: 642) }
            #expect(read.resinBlack == laid(black))
            let resin = try #require(read.resinBlack)
            for (dye, got) in [(dyes.yellow, read.yellow), (dyes.magenta, read.magenta), (dyes.cyan, read.cyan)] {
                let want = try #require(laid(dye)), got = try #require(got)
                // The older printers take 64 shades, and the newer ones 256.
                let same = zip(zip(want.values, got.values), resin.values).allSatisfy { pair, resin in resin != 0 || (isXML ? pair.0 == pair.1 : pair.0 >> 2 == pair.1 >> 2) }
                #expect(same)
            }
        }
    }

    /// An upright card's zones land where the printer's own places for them are.
    @Test(arguments: ["enduro", "magicard-300"], [Orientation.landscape, .portrait]) func theStripeIsWhereThePrinterTakesItToBe(model: String, orientation: Orientation) throws {
        let driver = MagicardProbe.driver(model), stock = CardStock.cr80
        func side(_ side: SideKind, _ kind: ZoneKind) throws -> (panels: CardPanels, driver: MagicardDriver) {
            let zone = try #require(ZoneGeometry.standardRect(for: kind, stock: stock, orientation: orientation, side: side))
            let raster = try driver.raster(for: orientation == .portrait ? CGSize(width: stock.height, height: stock.width) : CGSize(width: stock.width, height: stock.height))
            let dots = 300 / 25.4, card = stock.size(in: orientation)
            // A stripe's zone starts at the card's edge, and its tracks more than 5 mm in. A chip's has some room around its contacts.
            let inside = kind == .contactChip ? zone.insetBy(dx: 1.6, dy: 1.6) : zone.intersection(CGRect(origin: .zero, size: card).insetBy(dx: 5, dy: 5))
            let place = inside.offsetBy(dx: raster.origin.x, dy: raster.origin.y).applying(CGAffineTransform(scaleX: dots, y: dots))
            return (MagicardProbe.panels(raster.width, raster.height, black: { place.contains(CGPoint(x: Double($0) + 0.5, y: Double($1) + 0.5)) }), driver)
        }
        func read(_ card: DirectCard, _ choices: PrinterChoices) throws -> JobReading {
            let (job, _) = try #require(try JobReading.read(driver.job(for: card, choices: choices), as: .magicard))
            #expect(job.problems == [])
            return job
        }
        /// The dots with both ink and a clear coat, out of those with ink.
        func coated(_ side: JobReading.Side) throws -> (coated: Int, inked: Int) {
            let ink = try #require(side.resinBlack), coat = try #require(side.overlay)
            return (zip(ink.values, coat.values).count { $0 != 0 && $1 != 0 }, ink.values.count { $0 != 0 })
        }
        // The chip on the front, and the stripe on the back: turned over by the printer, and by hand.
        let chip = try side(.front, .contactChip).panels, stripe = try side(.back, .magneticStripe).panels
        let both = try read(DirectCard(front: chip, back: stripe), PrinterChoices([.frontCoat: "large-chip", .backCoat: "stripe", .backColors: "color"], turnsCards: true))
        let alone = try read(DirectCard(back: stripe), PrinterChoices([.backCoat: "stripe"]))
        for side in both.sides + alone.sides {
            let (coated, inked) = try coated(side)
            #expect(inked > 5_000 && coated == 0, "\(coated) of \(inked)")
        }
        // With the other side's place, most of it is coated.
        let wrong = try read(DirectCard(front: chip, back: stripe), PrinterChoices([.frontCoat: "stripe", .backCoat: "whole", .backColors: "color"], turnsCards: true))
        #expect(try coated(wrong.sides[1]).coated == coated(wrong.sides[1]).inked)
    }

    /// Every choice of every setting, one at a time, and a few by chance.
    @Test(arguments: ["enduro", "alphacard-compass", "rio-pro", "pridento-pro", "magicard-600", "magicard-300", "pronto-100"]) func everyChoice(model: String) throws {
        let profile = MagicardProbe.profile(model), driver = MagicardProbe.driver(model), isXML = driver.use.dialect == "360"
        let width = isXML ? 1013 : 1016, drawn = Self.side(width, 642, 1)
        var tries = [PrinterChoices(turnsCards: true)]
        for setting in profile.settings { tries += setting.choices.map { PrinterChoices([setting.role: $0.id], turnsCards: true) } }
        var random = SeededRandom(UInt64(model.utf8.reduce(0) { $0 + Int($1) }))
        for _ in 0..<6 {
            tries.append(PrinterChoices(Dictionary(uniqueKeysWithValues: profile.settings.map { ($0.role, $0.choices.randomElement(using: &random)!.id) }), turnsCards: true))
        }
        tries.append(PrinterChoices(Dictionary(uniqueKeysWithValues: SettingRole.allCases.map { ($0, "nothing anybody has") }), turnsCards: true))
        // The slower debug tests take different ones for each model.
        if Self.isQuick { tries = tries.enumerated().filter { $0.offset % 11 == model.utf8.count % 11 }.map(\.element) + tries.suffix(1) }
        // One side at a time where there's one, so a wrong one can't hide behind the other.
        for (index, choices) in tries.enumerated() {
            let sides: [SideKind] = profile.mayPrintBothSides ? [[.front, .back], [.front], [.back]][index % 3] : [.front]
            let card = DirectCard(front: sides.contains(.front) ? drawn : nil, back: sides.contains(.back) ? drawn : nil, stripe: index.isMultiple(of: 2) ? MagneticStripe(track1: "BO CHEN", track3: "77") : nil)
            let data = try driver.job(for: card, choices: choices)
            let (job, length) = try #require(JobReading.read(data, as: .magicard)), said = "\(choices.values)"
            #expect(length == data.count && job.problems == [], "\(said): \(job.problems)")
            #expect(job.tracks == (index.isMultiple(of: 2) ? [.one: "BO CHEN", .three: "77"] : [:]))
            #expect(job.sides.count == sides.count)
            let plan = try #require(profile.plan(for: choices, sides: sides)), ribbon = profile.choice(.ribbon, in: choices)?.front ?? []
            for (side, read) in zip(sides, job.sides) {
                let panels = plan.panels(on: side)
                #expect((read.yellow != nil) == panels.contains(.color) && (read.resinBlack != nil) == panels.contains(.resinBlack), "\(said), \(side)")
                let coat = try #require(read.overlay), hasCoat = panels.contains(.overlay) && ribbon.contains(.overlay)
                #expect(coat.isEmpty == !hasCoat, "\(said), \(side)")
                // The middle of the stripe and of the chip.
                if hasCoat {
                    let gaps = plan.gaps(on: side)
                    #expect((coat[800, 137] == 0) == gaps.contains(.magneticStripe) && (coat[174, 270] == 0) == gaps.contains(.chip), "\(said), \(side)")
                }
            }
            // The watermark only goes with a coat, on each side that has one.
            let mark = profile.choice(.watermark, in: choices)?.id, coats = job.sides.count { $0.overlay?.isEmpty == false }
            #expect(job.commands.count { $0.hasPrefix("HKT") || $0.contains("watermark-index") } == (mark == nil || mark == "none" ? 0 : coats), "\(said)")
        }
    }

    /// A real design, drawn as cards are for printers, comes out where it was put.
    @Test(arguments: ["enduro", "magicard-600"]) func aDesignedCard(model: String) throws {
        let driver = MagicardProbe.driver(model), choices = PrinterChoices()
        let blue = RGBAColor(red: 0, green: 0, blue: 1), photo = CGRect(x: 10, y: 20, width: 20, height: 25), bar = CGRect(x: 40, y: 5, width: 30, height: 4)
        let design = RenderProbe.design([CardProbe.box(blue, photo, .color), CardProbe.box(.black, bar)])
        let raster = try driver.raster(for: design.size), plan = try #require(driver.profile.plan(for: choices, sides: [.front]))
        let panels = try #require(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: plan, raster: raster))
        let job = try #require(try JobReading.read(driver.job(for: DirectCard(front: panels), choices: choices), as: .magicard)).job
        let side = try #require(job.sides.first), cyan = try #require(side.cyan), black = try #require(side.resinBlack)
        func place(_ dots: PanelDots, _ x: Double, _ y: Double) -> UInt8 { dots[Int((x + raster.origin.x) * 300 / 25.4), Int((y + raster.origin.y) * 300 / 25.4)] }
        #expect(job.problems == [] && side.yellow == nil && side.magenta != nil)
        for (x, y, isIn) in [(10.2, 20.2, true), (29.8, 44.8, true), (9.8, 20.2, false), (30.2, 30, false), (20, 45.2, false), (20, 19.8, false)] { #expect((place(cyan, x, y) == 255) == isIn, "\(x), \(y)") }
        for (x, y, isIn) in [(40.2, 5.2, true), (69.8, 8.8, true), (39.8, 7, false), (70.2, 7, false), (50, 9.2, false)] { #expect((place(black, x, y) == 255) == isIn, "\(x), \(y)") }
        #expect(side.picture() != nil)
    }

    // MARK: Colors

    /// Black in resin has no color under it but along its edges on the older printers, and none at all on the newer ones.
    @Test func colorUnderBlack() throws {
        // A block of black on solid blue, 100 to 299 across and to the card's top edge.
        for (model, width) in [("enduro", 1016), ("magicard-600", 1013)] {
            let front = MagicardProbe.panels(width, 642, black: { (100..<300).contains($0) && $1 < 200 }) { _, _ in (0, 200, 252) }
            func read(_ black: String) throws -> JobReading.Side {
                try #require(try JobReading.read(MagicardProbe.driver(model).job(for: DirectCard(front: front), choices: PrinterChoices([.black: black])), as: .magicard)).job.sides[0]
            }
            let cyan = try #require(try read("resin").cyan)
            let reach = model == "enduro" ? 25 : 0
            #expect(cyan[99, 100] >= 252 && cyan[300, 100] >= 252 && cyan[200, 200] >= 252)
            #expect((cyan[100 + reach - 1, 100] >= 252) && cyan[100 + reach, 100] == 0 && cyan[299 - reach, 100] == 0 && cyan[300 - reach, 100] >= 252)
            #expect((cyan[200, 200 - reach] >= 252) && cyan[200, 199 - reach] == 0)
            // The card's edge isn't an edge of the black.
            #expect(cyan[200, 0] == 0)
            // With black in color, there's no resin, and all of the color is there.
            let color = try read("color")
            #expect(color.resinBlack == nil && color.cyan?.values.allSatisfy { $0 >= 252 } == true)
        }
    }

    /// Grays get the same of each dye, white none, and darker shades never less.
    @Test func graysStayGray() throws {
        let front = MagicardProbe.panels(1016, 642)
        #expect(PanelDots.dyes(of: front.color)?.cyan.isEmpty == true)
        for gamma in [0.5, 1, 1.8, 2.2] {
            let tables = MagicardColors(gamma: gamma).tables
            #expect(tables.count == 3 && Set(tables).count == 1 && tables[0].count == 256)
            #expect(tables[0][0] == 0 && tables[0][255] == 255 && zip(tables[0], tables[0].dropFirst()).allSatisfy { $0 <= $1 })
        }
        #expect(MagicardColors.standard.tables[0] == (0...255).map { UInt8($0) })
        #expect(MagicardColors(gamma: 2.2).tables[0][64] > 128)
        let ramp = MagicardProbe.panels(1016, 642, dyes: { x, _ in (UInt8(x / 4), UInt8(x / 4), UInt8(x / 4)) })
        let side = try #require(try JobReading.read(MagicardProbe.driver("enduro").job(for: DirectCard(front: ramp), choices: PrinterChoices()), as: .magicard)).job.sides[0]
        #expect(side.yellow == side.magenta && side.magenta == side.cyan && side.cyan?[0, 0] == 0 && side.cyan?[1015, 0] == 255)
    }
}
