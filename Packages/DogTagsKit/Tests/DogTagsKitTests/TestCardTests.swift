import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct TestCardTests {
    private typealias P = CardProbe

    private func design(_ stock: CardStock = .cr80, plan: CardPlan? = P.color, sides: Int = 1) -> BadgeDesign {
        TestCard.design(for: P.printer(sides: sides), choices: PrinterChoices(), plan: plan, stock: stock)
    }

    private func leaves(_ layers: [Layer]) -> [Layer] { layers.flatMap { $0.group == nil ? [$0] : leaves($0.children) } }
    private func words(_ design: BadgeDesign) -> [String] { leaves(design.front.layers).compactMap { $0.text?.string } }

    @Test(arguments: CardStock.standard) func everythingFitsOnAnyCard(_ stock: CardStock) throws {
        for plan in [P.color, P.colorAlone, P.resinAlone] {
            let design = design(stock, plan: plan, sides: 2), card = design.bounds
            #expect(design.stock == stock && design.sides == [.front, .back])
            for side in design.sides {
                for layer in leaves(design[side].layers) {
                    #expect(card.contains(layer.placement.boundingBox), "\(layer.name)")
                    guard let text = layer.text else { continue }
                    // No words are cut off. A line that wraps has a space past its end.
                    let lines = CardRenderer.textLayout(of: text, width: layer.placement.width, height: layer.placement.height).bounds
                    #expect(lines.width <= layer.placement.width + 0.6 && lines.height <= layer.placement.height + 0.6, "\(text.string)")
                }
            }
        }
        let design = design(stock)
        let page = CardComposer.page(.front, of: design, assets: AssetStore(), plan: P.color, raster: CardRaster(card: design.size, dotsPerInch: 300))
        #expect(page != nil)
    }

    @Test(arguments: CardStock.standard) func nothingIsOnAnythingElse(_ stock: CardStock) {
        let shown = leaves(design(stock).front.layers)
        // Shapes and bars by their frames, and words by their letters.
        let boxes = shown.map { layer -> CGRect in
            guard let text = layer.text else { return layer.placement.boundingBox }
            return CardRenderer.textLayout(of: text, width: layer.placement.width, height: layer.placement.height).bounds.applying(layer.placement.transform)
        }
        for first in shown.indices {
            for second in shown.indices where second > first {
                let shared = boxes[first].intersection(boxes[second])
                // Lines of type have room over and under their letters.
                #expect(shared.isNull || shared.width < 0.2 || shared.height < 0.7, "\(shown[first].name) and \(shown[second].name)")
            }
        }
    }

    @Test func itSaysWhichPrinterAndChoices() {
        var profile = P.printer()
        profile.settings.append(.init(role: .quality, keyword: "Q", choices: [DriverChoice(id: "F", title: "Fast"), DriverChoice(id: "B", title: "Best")], defaultChoice: "F"))
        profile.settings.append(.init(role: .track1, keyword: "T", choices: []))
        let words = words(TestCard.design(for: profile, choices: PrinterChoices([.quality: "B", .track1: "SECRET"]), plan: P.color, stock: .cr80))
        #expect(words.first == "Front Desk")
        #expect(words[1].contains("Ribbon: Color, black and clear coat (YMCKO)") && words[1].contains("Quality: Best") && words[1].contains("300 dots to the inch"))
        #expect(!words.contains { $0.contains("SECRET") })
        #expect(words.contains("From 55 down, these should be resin black."))
        // A printer nothing is known of still gets one.
        let plain = TestCard.design(for: PrinterProfile(name: " "), choices: PrinterChoices())
        #expect(self.words(plain).first == "Printer" && plain.sides == [.front] && self.words(plain)[1].hasPrefix("The driver’s own settings"))
    }

    /// What it says of its dark steps is what this ribbon and these settings do with them.
    @Test func whatItSaysOfTheDarkStepsIsTrueOnAnyRibbon() throws {
        let last: (CardPlan) -> String? = { plan in words(design(plan: plan)).first { $0.contains("resin") || $0.contains("solid black") } }
        #expect(last(P.color) == "From 55 down, these should be resin black.")
        #expect(last(P.plan([.color, .resinBlack], resin: nil)) == "The ones in solid black are resin.")
        // Black set to colors, a ribbon with no black, and one whose black is a dye.
        for plan in [P.plan([.color, .overlay], black: .color), P.colorAlone, P.dyeBlack] { #expect(last(plan) == "None of these should be resin black.") }
        // Black alone has solid ink and dots.
        #expect(last(P.resinAlone) == "From 127 down, these should be solid black.")
        let design = design(plan: P.plan([.resinBlack], resin: ResinRule(threshold: 120))), page = try #require(P.page(design, P.resinAlone))
        for step in leaves(design.front.layers) where step.name.hasPrefix("Dark ") || step.name.hasPrefix("Gray ") {
            let value = try #require(Int(step.name.dropFirst(5)))
            #expect((page.black(in: step.placement.boundingBox) == 1) == (value <= 127), "\(value)")
        }
        // Each side says it of its own panels.
        var plan = P.color
        plan.back = [.resinBlack]
        let both = self.design(plan: plan, sides: 2)
        #expect(leaves(both.back?.layers ?? []).contains { $0.text?.string == "From 127 down, these should be solid black." })
    }

    @Test func itNamesOnlyWhatIsSent() {
        var profile = P.printer(sides: 2)
        profile.settings.append(.init(role: .quality, keyword: "Q", choices: [DriverChoice(id: "F", title: "Fast"), DriverChoice(id: "B", title: "Best")], defaultChoice: "F"))
        profile.settings.append(.init(role: .backColors, keyword: "C", choices: [DriverChoice(id: "C", title: "Color", back: [.color])], defaultChoice: "C"))
        let sides = { (profile: PrinterProfile, choices: PrinterChoices) in words(TestCard.design(for: profile, choices: choices, plan: P.color, stock: .cr80))[1] }
        // A choice the driver doesn't have any more isn't sent, so its default prints.
        let gone = sides(profile, PrinterChoices([.quality: "Photo2", .ribbon: "Old"]))
        #expect(gone.contains("Quality: Fast") && gone.contains("(YMCKO)") && !gone.contains("Photo2") && !gone.contains("Old"))
        #expect(gone.contains("Colors, Back: Color") && gone.contains("Clear Coat, Back: Whole Card"))
        // A card with no back says nothing of it.
        profile.match?.model?.sides = 1
        let one = sides(profile, PrinterChoices())
        #expect(!one.contains("Back") && one.contains("Quality: Fast"))
    }

    @Test func twoSidesOnlyOnAPrinterThatDoesBoth() {
        #expect(design(sides: 1).back == nil && design(sides: 2).back != nil)
        let both = design(sides: 2)
        #expect(Set(both.sides.flatMap { leaves(both[$0].layers).map(\.id) }).count == both.sides.flatMap { leaves(both[$0].layers) }.count)
    }

    @Test(arguments: [0, 1, 3, 12, 55, 128, 253, 254]) func theDarkStepsAreAroundTheThreshold(_ threshold: Int) {
        let shades = TestCardSide(size: CGSize(width: 85.6, height: 54), plan: P.plan([.color, .resinBlack], resin: ResinRule(threshold: threshold))).darkShades
        #expect(shades.count == 7 && shades[0] == 0 && shades == shades.sorted() && shades.last! <= 255)
        #expect(shades.contains(threshold) && shades.contains(threshold + 1))
        if threshold < 240 { #expect(Set(shades).count == 7) }
    }

    @Test func theStepsReachThePrinterAsTheyreLabeled() throws {
        let design = design(), page = try #require(P.page(design))
        let steps = leaves(design.front.layers).filter { TestCard.isExact($0) }
        #expect(steps.count == 32)
        for step in steps {
            guard case let .solid(color)? = step.shape?.fill else { Issue.record("no color"); continue }
            func byte(_ value: Double) -> UInt32 { UInt32((value * 255).rounded()) }
            let wanted = byte(color.red) << 16 | byte(color.green) << 8 | byte(color.blue)
            #expect(Set(page.inside(step.placement.boundingBox)) == [wanted], "\(step.name)")
        }
        // The black that's to print in color is lifted like anyone's.
        let sample = try #require(leaves(design.front.layers).first { $0.kind == .barcode && $0.channel == .color })
        #expect(page.inside(sample.placement.boundingBox).allSatisfy { P.brightest($0) >= 64 })
    }

    /// Steps with a photo over them, or not drawn at all, keep none of its shadows for the resin.
    @Test(arguments: [false, true]) func aPhotoOverTheStepsIsLikeAnyOther(_ isHidden: Bool) throws {
        var design = design(), assets = AssetStore()
        for index in design.front.layers.indices { design.front.layers[index].isHidden = isHidden }
        design.front.layers.append(P.picture(P.darkPhoto(), design.bounds, .color, in: &assets))
        let page = try #require(P.page(design, assets: assets))
        #expect(page.inside(design.bounds.insetBy(dx: 5, dy: 5)).allSatisfy { P.brightest($0) >= 64 })
    }

    @Test func itsStillATestCardOnceItsSavedAndOpened() throws {
        let design = design(sides: 2)
        let opened = try JSONDecoder().decode(BadgeDesign.self, from: JSONEncoder().encode(design))
        #expect(opened == design)
        #expect(leaves(opened.back?.layers ?? []).count { TestCard.isExact($0) } == 32)
        #expect(!TestCard.isExact(P.box(.black, CGRect(x: 0, y: 0, width: 5, height: 5), .color)))
    }

    @Test func linesAreAsManyDotsAsTheySay() throws {
        for dots in [300.0, 600] {
            var plan = P.color
            plan.dotsPerInch = dots
            let design = design(plan: plan), raster = CardRaster(card: design.size, dotsPerInch: dots)
            let resin = try #require(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: plan, raster: raster)?.others[.resinBlack].flatMap { P.Dots($0, raster) })
            for wide in 1...4 {
                let lines = leaves(design.front.layers).filter { $0.name == "\(wide) Down" }
                #expect(lines.count == 3)
                for line in lines {
                    let box = line.placement.boundingBox, y = Int(box.midY * dots / 25.4), x = Int((box.minX * dots / 25.4).rounded())
                    #expect((x - 1...x + wide).map { resin.dot($0, y) } == [0xFF_FFFF] + Array(repeating: 0, count: wide) + [0xFF_FFFF])
                }
            }
        }
    }

    @Test func itHasTypeFrom4To8PointsAndRulersFromEachEdge() {
        let design = design(), shown = leaves(design.front.layers)
        for size in 4...8 {
            let sample = shown.first { $0.text?.string.hasPrefix("\(size) pt") == true }
            #expect(sample?.text.map { CardRenderer.fittedFontSize(for: $0, width: sample!.placement.width, height: sample!.placement.height) } == Double(size))
        }
        for edge in ["Left", "Right", "Top", "Bottom"] {
            for millimeter in 1...5 {
                guard let box = shown.first(where: { $0.name == "\(edge) \(millimeter)" })?.placement.boundingBox else { Issue.record("no \(edge) \(millimeter)"); continue }
                let distance = switch edge {
                case "Left": box.minX
                case "Right": design.bounds.maxX - box.maxX
                case "Top": box.minY
                default: design.bounds.maxY - box.maxY
                }
                // To the nearest dot.
                #expect(abs(distance - Double(millimeter)) <= 0.06)
            }
        }
    }

    @Test func numbersNoPrinterHasGiveACardAllTheSame() {
        for dots in [Double.nan, 0, -5, .infinity, 1e300] {
            let design = design(plan: CardPlan(dotsPerInch: dots, resin: P.rule))
            #expect(leaves(design.front.layers).allSatisfy { $0.placement.x.isFinite && $0.placement.width.isFinite })
        }
        #expect(!design(CardStock.custom(width: 20, height: 10)).front.layers.isEmpty)
    }
}
