import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct PrintAdviceTests {
    private typealias P = CardProbe
    private let frame = CGRect(x: 10, y: 20, width: 30, height: 12)
    private let red = RGBAColor(red: 1, green: 0, blue: 0)

    private func advice(_ design: BadgeDesign, _ plan: CardPlan? = P.color, printer: PrinterProfile = P.printer(), sides: [SideKind]? = nil) -> [PrintAdvice] {
        design.advice(for: printer, plan: plan, turnsCards: printer.printsBothSides, sides: sides)
    }

    private func named(_ name: String, _ layer: Layer) -> Layer {
        var layer = layer
        layer.name = name
        return layer
    }

    private func zoned(_ kind: ZoneKind, _ layers: [Layer], background: Fill = .solid(.white), frame: Rect? = nil) -> BadgeDesign {
        var design = RenderProbe.design(layers, background: background)
        design.front.zones = [Zone(kind: kind, frame: frame)]
        return design
    }

    // MARK: Templates

    @Test func theAppsOwnBadgesNeedNoAdvice() {
        for template in BadgeTemplates.all {
            for design in [template.design, template.design.merged(with: template.design.data.exampleRecord())] {
                for margin in [0, 1] {
                    let plan = P.plan([.color, .resinBlack, .overlay], margin: Double(margin))
                    let fitting = P.printer(sides: 2, cards: [design.stock.id])
                    #expect(advice(design, plan, printer: fitting).isEmpty, "\(template.id): \(advice(design, plan, printer: fitting).map(\.message))")
                    // One that prints fronts alone says so about the backs, and that's all.
                    let single = advice(design, plan, printer: P.printer(cards: [design.stock.id]))
                    #expect(single.allSatisfy { $0.kind == .needsTurning } && single.count == (design.sides.count > 1 ? 1 : 0), "\(template.id)")
                }
            }
        }
    }

    @Test func aTestCardNeedsNoAdvice() {
        for stock in CardStock.standard {
            let printer = P.printer(sides: 2, cards: [stock.id])
            let design = TestCard.design(for: printer, choices: PrinterChoices(), plan: P.color, stock: stock)
            #expect(advice(design, printer: printer).isEmpty, "\(stock.id): \(advice(design, printer: printer).map(\.message))")
        }
    }

    // MARK: Panels

    @Test func layersForPanelsThatCantBeReached() {
        let seal = named("Seal", P.box(red, frame, .uv)), gloss = named("Gloss", P.box(red, frame, .overlayMask, fallback: .printInColor))
        var foil = named("Foil", RenderProbe.group([P.box(red, frame, .color), P.box(red, frame, .color)]))
        foil.channel = .metallic
        let found = advice(RenderProbe.design([seal, gloss, foil]))
        #expect(found.map(\.kind) == [.panelNotReached(.uv, .leaveOut), .panelNotReached(.overlayMask, .printInColor), .panelNotReached(.metallic, .leaveOut)])
        #expect(found.map(\.layer) == [seal.id, gloss.id, foil.id] && found.allSatisfy { $0.side == .front })
        #expect(found.map(\.message) == [
            "“Seal” is for a UV panel, which this printer can’t print, so it’s left out.",
            "“Gloss” is for the clear coat, which this printer can’t be told to shape, so it prints in color.",
            "“Foil” is for a metallic panel, which this printer can’t print, so it’s left out.",
        ])
    }

    @Test func layersThatArentPrintedAreLeftOutOfIt() {
        var hidden = P.box(red, frame, .uv), faint = P.box(red, frame, .uv), group = RenderProbe.group([P.box(red, frame, .uv)])
        hidden.isHidden = true
        faint.opacity = 0
        group.isHidden = true
        #expect(advice(RenderProbe.design([hidden, faint, group, P.box(red, frame, .previewOnly)])).isEmpty)
        // One hidden by a rule for a person isn't in the merged badge.
        let role = DataField(name: "Role")
        var ruled = P.box(red, frame, .uv)
        ruled.rule = VisibilityRule(conditions: [RuleCondition(field: role.id, test: .equals, value: "Visitor")])
        var design = RenderProbe.design([ruled])
        design.data.fields = [role]
        #expect(advice(design).count == 1)
        #expect(advice(design.merged(with: BadgeRecord(values: [role.id: "Staff"]))).isEmpty)
        #expect(advice(design.merged(with: BadgeRecord(values: [role.id: "Visitor"]))).count == 1)
    }

    @Test func ribbonsThatLackAPanel() {
        let name = named("Name", P.text("Ana Silva", size: 14, frame)), code = named("Code", P.box(.black, CGRect(x: 50, y: 20, width: 9, height: 9)))
        let band = named("Band", P.box(red, CGRect(x: 0, y: 0, width: 85.6, height: 10), .color))
        let design = RenderProbe.design([band, name, code])
        #expect(advice(design).isEmpty)

        let noResin = advice(design, P.colorAlone)
        #expect(noResin.map(\.kind) == [.ribbonLacks(.resinBlack)] && noResin.first?.layer == name.id)
        #expect(noResin.first?.message == "“Name” and “Code” are for resin black, which the ribbon doesn’t have, so they print with the colors: softer, and a brownish black.")

        // The ribbon can have it, and the printer be set to print black with the colors.
        let unused = advice(design, P.plan([.color, .overlay], black: .color)).first
        #expect(unused?.kind == .ribbonLacks(.resinBlack) && unused?.message.contains("resin black, but black is set to print in color, so they print") == true)

        let mono = advice(design, P.resinAlone)
        #expect(mono.map(\.kind) == [.ribbonLacks(.color)] && mono.first?.layer == band.id)
        #expect(mono.first?.message == "The ribbon has no color, so the front prints in black alone, with light colors and pictures made of dots.")

        #expect(advice(design, P.dyeBlack).map(\.kind) == [.ribbonLacks(.color), .ribbonLacks(.resinBlack)])
        let bare = advice(design, P.plan([.color, .resinBlack]))
        #expect(bare.map(\.kind) == [.ribbonLacks(.overlay)] && bare.first?.message == "The front gets no clear coat, so its colors can fade and rub off.")
        #expect(advice(design, P.plan([.overlay])).map(\.kind) == [.ribbonLacks(.color)])
        // Black and white alone lose nothing on a black ribbon, and need no coat: only dyes fade.
        #expect(advice(RenderProbe.design([name, code]), P.plan([.resinBlack])).isEmpty)
        #expect(advice(RenderProbe.design([name], background: .solid(RGBAColor(white: 0.8))), P.resinAlone).map(\.kind) == [.ribbonLacks(.color)])
    }

    @Test func theBackHasItsOwnPanels() {
        var design = RenderProbe.design([P.box(red, frame, .color)])
        design.back = CardSide(layers: [P.box(red, frame, .color)])
        let plan = CardPlan(front: [.color, .resinBlack, .overlay], back: [.resinBlack, .overlay], resin: P.rule), both = P.printer(sides: 2)
        #expect(advice(design, plan, printer: both).map(\.side) == [.back])
        #expect(advice(design, plan, printer: both, sides: [.front]).isEmpty)
        // Turned over by hand, the backs are printed as fronts.
        #expect(advice(design, plan).map(\.kind) == [.needsTurning])
        #expect(advice(design, plan, sides: [.back]).isEmpty)
        design.back = CardSide()
        #expect(advice(design, plan).isEmpty)
    }

    // MARK: Zones

    @Test func artworkOverTheStripeTheChipAndTheSlot() {
        let photo = named("Photo", P.layer(.placeholder(PlaceholderContent(kind: .photo)), CGRect(x: 8, y: 3, width: 20, height: 30), .color))
        let stripe = advice(zoned(.magneticStripe, [photo]))
        #expect(stripe.map(\.kind) == [.coversZone(.magneticStripe)] && stripe.first?.layer == photo.id)
        #expect(stripe.first?.message == "“Photo” covers the magnetic stripe, which has to stay clean to be read.")

        #expect(advice(zoned(.contactChip, [photo])).map(\.kind) == [.coversZone(.contactChip)])
        let slot = Rect(x: 20, y: 2, width: 14, height: 3)
        #expect(advice(zoned(.slotPunch, [photo], frame: slot)).first?.message == "“Photo” is where the slot is punched.")
        // Something beside it, hidden, white, or nothing at all.
        #expect(advice(zoned(.magneticStripe, [P.box(red, CGRect(x: 10, y: 30, width: 20, height: 10), .color)])).isEmpty)
        #expect(advice(zoned(.magneticStripe, [P.box(.white, CGRect(x: 10, y: 3, width: 20, height: 10), .color)])).isEmpty)
        #expect(advice(zoned(.magneticStripe, [P.text(" ", CGRect(x: 10, y: 3, width: 20, height: 10))])).isEmpty)
        // Zones that are only for show.
        #expect(advice(zoned(.signaturePanel, [photo], frame: slot)).isEmpty)
    }

    /// Leaving the clear coat off a stripe doesn't keep the colors off it.
    @Test(arguments: [true, false]) func backgroundsOverTheStripe(_ canLeaveBare: Bool) {
        let band = named("Band", P.box(red, CGRect(x: -1, y: -1, width: 87.6, height: 20), .color))
        let banded = zoned(.magneticStripe, [band]), filled = zoned(.magneticStripe, [], background: .solid(red))
        let printer = P.printer(canLeaveBare: canLeaveBare)
        #expect(advice(banded, printer: printer).map(\.layer) == [band.id])
        let found = advice(filled, printer: printer)
        #expect(found.first?.kind == .coversZone(.magneticStripe) && found.first?.layer == nil)
        #expect(found.first?.message == "The front’s background covers the magnetic stripe, which has to stay clean to be read.")
        // The slot goes through anything, and only words, codes and pictures of its size are missed.
        #expect(advice(zoned(.slotPunch, [band], frame: Rect(x: 36, y: 3, width: 14, height: 3))).isEmpty)
    }

    // MARK: Fineness and edges

    @Test func thingsTooFineForThePrinter() {
        func kinds(_ layer: Layer, dots: Double = 300) -> [PrintAdvice.Kind] {
            var plan = P.color
            plan.dotsPerInch = dots
            return advice(RenderProbe.design([layer]), plan).map(\.kind)
        }
        #expect(kinds(P.text("Ana", size: 4, frame)).isEmpty && kinds(P.text("Ana", size: 3, frame)) == [.tooFine])
        #expect(kinds(P.text("Ana", size: 5, color: red, frame, .color)).isEmpty && kinds(P.text("Ana", size: 4, color: red, frame, .color)) == [.tooFine])
        #expect(kinds(P.text("Ana", size: 3.5, frame), dots: 600).isEmpty && kinds(P.text("Ana", size: 6, frame), dots: 150) == [.tooFine])
        func line(_ width: Double) -> Layer {
            P.layer(.shape(ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: .black, width: width))), CGRect(x: 10, y: 20, width: 30, height: 0))
        }
        #expect(kinds(line(0.25)).isEmpty && kinds(line(0.1)) == [.tooFine])
        let dense = P.layer(.barcode(BarcodeContent(symbology: .pdf417, value: String(repeating: "DOGTAGS", count: 30))), CGRect(x: 10, y: 20, width: 18, height: 6))
        #expect(kinds(dense) == [.tooFine])
        let found = advice(RenderProbe.design([named("Fine Print", P.text("Ana", size: 2, frame)), named("Rule", line(0.1))]))
        #expect(found.map(\.message) == ["“Fine Print” and “Rule” are too fine for this printer to print clearly."])
        #expect(advice(RenderProbe.design([named("Fine Print", P.text("Ana", size: 2, frame))])).first?.message == "“Fine Print” is too small for this printer to print clearly.")
    }

    @Test func thingsInTheBareEdge() {
        let plan = P.plan([.color, .resinBlack, .overlay], margin: 1.5)
        func kinds(_ layer: Layer) -> [PrintAdvice.Kind] { advice(RenderProbe.design([layer]), plan).map(\.kind) }
        let low = P.text("Ana Silva", size: 10, CGRect(x: 0.2, y: 20, width: 40, height: 6))
        #expect(kinds(low) == [.inBareEdge])
        #expect(kinds(P.text("Ana Silva", size: 10, CGRect(x: 2, y: 20, width: 40, height: 6))).isEmpty)
        // The text's box may reach the edge as long as its letters don't.
        #expect(kinds(P.text("Ana", size: 10, CGRect(x: 2, y: 20, width: 83.6, height: 6))).isEmpty)
        #expect(kinds(P.box(red, CGRect(x: 0, y: 0, width: 85.6, height: 10), .color)).isEmpty)
        #expect(advice(RenderProbe.design([low])).isEmpty)
        #expect(advice(RenderProbe.design([named("Name", low)]), plan).first?.message == "“Name” runs into the 1.5 mm at the card’s edge that this printer leaves bare.")
    }

    // MARK: Black left to the colors

    @Test func blackTextPrintedWithTheColors() {
        let name = named("Name", P.text("Ana Silva", size: 14, frame, .color)), below = CGRect(x: 10, y: 34, width: 40, height: 12)
        let found = advice(RenderProbe.design([name]))
        #expect(found.map(\.kind) == [.blackInColor] && found.first?.layer == name.id && found.first?.side == .front)
        #expect(found.first?.message == "“Name” is black but prints with the colors, as a soft dark gray. Print it with Resin Black for solid black and sharp edges.")

        let code = named("Code", P.layer(.barcode(BarcodeContent(symbology: .code128, value: "10482")), below, .color))
        let both = advice(RenderProbe.design([name, code]))
        #expect(both.count == 1 && both.first?.layer == name.id)
        #expect(both.first?.message == "“Name” and “Code” are black but print with the colors, as a soft dark gray. Print them with Resin Black for solid black and sharp edges.")

        // In resin, its own or its group's, there's nothing to say.
        #expect(advice(RenderProbe.design([P.text("Ana Silva", size: 14, frame)])).isEmpty)
        var group = RenderProbe.group([name])
        #expect(advice(RenderProbe.design([group])).map(\.layer) == [name.id])
        group.channel = .resinBlack
        #expect(advice(RenderProbe.design([group])).isEmpty)
        // A special layer that's printed in color is meant for another panel.
        #expect(advice(RenderProbe.design([P.text("Ana Silva", size: 14, frame, .uv)])).map(\.kind) == [.panelNotReached(.uv, .leaveOut)])
    }

    @Test func onlyWhatsBlackAndSolidIsSaidToPrintGray() {
        func isSaid(_ color: RGBAColor, _ change: (inout Layer) -> Void = { _ in }) -> Bool {
            var layer = P.text("Ana Silva", size: 14, color: color, frame, .color)
            change(&layer)
            return advice(RenderProbe.design([layer])).contains { $0.kind == .blackInColor }
        }
        func gray(_ shade: Double) -> RGBAColor { RGBAColor(white: shade / 255) }
        #expect(isSaid(.black) && isSaid(gray(20)) && isSaid(gray(38)))
        // A dark gray, a color of its own, or black faded on purpose is meant to look like that.
        #expect(!isSaid(gray(39)) && !isSaid(.white) && !isSaid(red) && !isSaid(RGBAColor(red: 0, green: 0, blue: 35 / 255)))
        #expect(!isSaid(RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.6)) && !isSaid(.black) { $0.opacity = 0.5 })
        #expect(!isSaid(.black) { $0.blendMode = .overlay } && isSaid(.black) { $0.blendMode = .multiply })
        #expect(!isSaid(.black) { $0.isHidden = true } && !isSaid(.black) { $0.text?.string = " " } && !isSaid(.black) { $0.channel = .previewOnly })
        var faded = RenderProbe.group([P.text("Ana Silva", size: 14, frame, .color)])
        faded.opacity = 0.4
        #expect(advice(RenderProbe.design([faded])).isEmpty)
        // Where the driver takes only the darkest for resin, a page leaves the rest as it is.
        let almost = RenderProbe.design([P.text("Ana Silva", size: 14, color: gray(20), frame, .color)])
        func kinds(_ threshold: Int) -> [PrintAdvice.Kind] { advice(almost, P.plan([.color, .resinBlack, .overlay], resin: ResinRule(threshold: threshold))).map(\.kind) }
        #expect(kinds(20) == [.blackInColor] && kinds(19).isEmpty)
    }

    @Test func photosAndRibbonsWithoutResinGetNoWordOfIt() {
        let text = P.text("Ana Silva", size: 14, frame, .color), place = CGRect(x: 50, y: 10, width: 24, height: 30)
        let photo = P.layer(.placeholder(PlaceholderContent(kind: .photo)), place, .color)
        let picture = P.layer(.image(ImageContent(asset: AssetID(rawValue: "dark.png"), pixelWidth: 200, pixelHeight: 250)), place, .color)
        #expect(advice(RenderProbe.design([photo, picture, P.box(.black, place, .color)])).isEmpty)
        func kinds(_ plan: CardPlan?) -> [PrintAdvice.Kind] { advice(RenderProbe.design([text]), plan).map(\.kind) }
        #expect(kinds(P.colorAlone).isEmpty && kinds(P.resinAlone).isEmpty && kinds(P.dyeBlack).isEmpty && kinds(nil).isEmpty)
        // Black set to print with the colors leaves the resin panel unused, and a driver whose rule isn't known may put it there anyway.
        #expect(kinds(P.plan([.color, .overlay], black: .color)).isEmpty && kinds(P.plan([.color, .resinBlack, .overlay], resin: nil)).isEmpty)
        #expect(kinds(P.plan([.color, .resinBlack, .overlay], black: .resinOnly)) == [.blackInColor])
        let dyed = advice(RenderProbe.design([text]), P.plan([.dyeBlack, .resinBlack, .overlay]))
        #expect(dyed.map(\.kind) == [.blackInColor] && dyed.first?.message.contains("prints in dye, as a soft dark gray") == true)
    }

    @Test func theHintIsTrueOfThePagePrinted() throws {
        // What's sent for black text on the color channel is off the resin panel, and in Resin Black it's on it.
        for channel in [PrintChannel.color, .resinBlack] {
            let design = RenderProbe.design([P.text("MMM", size: 40, CGRect(x: 5, y: 10, width: 70, height: 30), channel)])
            let page = try #require(P.page(design))
            let darkest = Int(page.all.map(P.brightest).min() ?? 255)
            #expect(channel == .resinBlack ? darkest == 0 : darkest > P.rule.threshold, "\(channel): \(darkest)")
            #expect(advice(design).contains { $0.kind == .blackInColor } == (channel == .color))
        }
    }

    // MARK: The card and the printer

    @Test func cardsThePrinterDoesntTake() {
        let design = BadgeDesign.blank(stock: .cr79)
        #expect(advice(design).map(\.message) == ["This printer takes CR80 cards, and the badge is made for CR79 (Adhesive Back), so it won’t fit."])
        #expect(advice(design, printer: P.printer(cards: ["cr80", "cr79"])).isEmpty && advice(design, printer: P.printer(cards: [])).isEmpty)
        #expect(advice(BadgeDesign.blank(stock: .custom(width: 86, height: 54))).isEmpty)
        #expect(advice(BadgeDesign.blank(stock: .custom(width: 90, height: 60))).map(\.message) == ["This printer takes CR80 cards, and the badge is made for 90 × 60 mm, so it won’t fit."])
    }

    @Test func stripesNothingHereCanWrite() {
        var design = RenderProbe.design([])
        design.stripe = MagneticStripe(track2: "10482")
        #expect(advice(design).map(\.kind) == [.stripeNotWritten] && advice(design).first?.side == nil)
        #expect(advice(design, printer: P.printer(writesStripe: true)).isEmpty)
        var partly = P.printer()
        partly.settings.append(.init(role: .track2, keyword: "T2", choices: []))
        #expect(advice(design, printer: partly).isEmpty)
        design.stripe?.track1 = "ANA"
        #expect(advice(design, printer: partly).first?.message.hasPrefix("Track 1 of the magnetic stripe won’t be written") == true)
        design.stripe = MagneticStripe()
        #expect(advice(design).isEmpty)
    }

    /// The catalog's driver writes stripes, but the printer is set up with a general one, which is sent no tracks.
    @Test func aStripeIsntWrittenThroughAnotherDriver() {
        var design = RenderProbe.design([]), printer = P.printer()
        design.stripe = MagneticStripe(track2: "10482")
        printer.match?.driver = PrinterDriver(id: "probe", name: "Probe Driver", settings: [DriverSetting(role: .track2, keyword: "T2", choices: [])])
        printer.settings = []
        var generic = PrinterDescription()
        generic.nickName = "Generic PostScript Printer"
        for description in [nil, generic] {
            printer.description = description
            #expect(!printer.options(for: PrinterChoices([.track2: ";10482?"]), sides: [.front]).values.contains(";10482?"))
            #expect(advice(design, printer: printer).map(\.kind) == [.stripeNotWritten])
        }
    }

    @Test func aPrinterThatIsntKnownGetsLittle() {
        var design = RenderProbe.design([P.box(red, frame, .uv), P.text("Ana", size: 3, frame)], background: .solid(red))
        design.back = CardSide(layers: [P.box(red, frame, .color)])
        let found = design.advice(for: PrinterProfile(name: "Office"), choices: PrinterChoices())
        #expect(found.map(\.kind) == [.panelNotReached(.uv, .leaveOut)])
    }

    @Test func hostileNumbersAndNamesDoNoHarm() {
        var layers: [Layer] = []
        for number in [Double.nan, .infinity, -1e300, 1e300] {
            var text = P.text("Ana", size: number, frame), box = P.box(red, frame, .color)
            text.placement.x = number
            box.placement.width = number
            box.shape?.stroke = Stroke(color: .black, width: number)
            layers += [text, box, P.layer(.barcode(BarcodeContent(symbology: .code128, value: "1")), CGRect(x: 0, y: 0, width: number, height: number))]
        }
        layers.append(named(String(repeating: "Long ", count: 5000), P.box(red, frame, .uv)))
        var design = zoned(.magneticStripe, layers, frame: Rect(x: .nan, y: 0, width: .infinity, height: 1))
        design.stripe = MagneticStripe(track1: "A")
        for dots in [300, Double.nan, 0, .infinity] {
            let found = advice(design, CardPlan(dotsPerInch: dots, resin: P.rule, margin: dots))
            #expect(!found.isEmpty && found.allSatisfy { $0.message.count < 300 })
        }
    }
}
