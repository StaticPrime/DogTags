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

    @Test func backgroundsAreFineWhereTheDriverCanLeaveTheStripeBare() {
        let band = named("Band", P.box(red, CGRect(x: -1, y: -1, width: 87.6, height: 20), .color))
        let banded = zoned(.magneticStripe, [band]), filled = zoned(.magneticStripe, [], background: .solid(red))
        #expect(advice(banded).isEmpty && advice(filled).isEmpty)
        let plain = P.printer(canLeaveBare: false)
        #expect(advice(banded, printer: plain).map(\.layer) == [band.id])
        let found = advice(filled, printer: plain)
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
        #expect(kinds(P.text("Ana", size: 5, frame, .color)).isEmpty && kinds(P.text("Ana", size: 4, frame, .color)) == [.tooFine])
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
