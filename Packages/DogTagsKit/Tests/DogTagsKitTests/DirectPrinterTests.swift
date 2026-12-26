import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What's said of a printer DogTags drives itself, and what prints where on one. The drivers' own bytes are tested beside them.
@Suite struct DirectPrinterTests {
    private typealias P = CardProbe
    private let frame = CGRect(x: 10, y: 10, width: 30, height: 12)
    private let red = RGBAColor(red: 1, green: 0, blue: 0)

    /// An invented printer spoken to in a language that takes a picture for the clear coat, or with `.magicard` one that doesn't.
    private func printer(_ language: DirectLanguage = .evolis, sides: Int = 1, sidesVary: Bool = false, stripe: Bool = true, evidence: PrinterEvidence = .guide,
                         backCoat: Bool = false, hasMakersDriver: Bool = false) -> (maker: PrinterMaker, model: PrinterModel, profile: PrinterProfile) {
        func coats(_ role: SettingRole) -> DriverSetting {
            DriverSetting(role: role, keyword: role.rawValue, choices: [DriverChoice(id: "all", title: "Whole card", bare: []), DriverChoice(id: "stripe", title: "All but the stripe", bare: [.magneticStripe]),
                                                                      DriverChoice(id: "none", title: "None", bare: [.everything])])
        }
        let own = PrinterDriver(id: "own", name: "DogTags", settings: [
            DriverSetting(role: .ribbon, keyword: "ribbon", choices: [
                DriverChoice(id: "ymcko", title: "Color, black and clear coat (YMCKO)", front: [.color, .resinBlack, .overlay], back: [.color, .resinBlack, .overlay]),
                DriverChoice(id: "k", title: "Black (K)", front: [.resinBlack], back: [.resinBlack]),
            ]),
            DriverSetting(role: .black, keyword: "black", choices: [DriverChoice(id: "over", title: "Resin over color", black: .resinOverColor), DriverChoice(id: "only", title: "Resin only", black: .resinOnly)]),
            coats(.frontCoat),
        ] + (backCoat ? [coats(.backCoat)] : []), notes: ["Use it with the printer’s own cleaning cards."], language: language)
        let model = PrinterModel(id: "badger-7", name: "Badger 7", matches: ["Badger 7"], sides: sides, driver: hasMakersDriver ? "badger" : nil, sidesVary: sidesVary,
                                 direct: DirectSupport(driver: "own", writesStripe: stripe, evidence: evidence))
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], drivers: [PrinterSamples.driver()], models: [model], direct: [own])
        return (maker, model, PrinterProfile.direct(model, of: maker)!)
    }

    // MARK: The profile

    @Test func aPrinterDogTagsDrivesItselfIsKnownThroughAndThrough() {
        let one = printer().profile, both = printer(sides: 2).profile, either = printer(sidesVary: true).profile
        #expect(one.isDirect && one.knowsHowSidesPrint && !one.printsBothSides && both.printsBothSides && either.mayPrintBothSides)
        #expect(either.printsBothSides(with: PrinterChoices(turnsCards: true)) && !either.printsBothSides(with: PrinterChoices()))
        #expect(!PrinterProfile(name: "", match: PrinterSamples.match()).isDirect)
    }

    @Test func itsStripeIsWrittenByTheDriver() {
        #expect(StripeTrack.allCases.allSatisfy(printer().profile.writes) && !StripeTrack.allCases.contains(where: printer(stripe: false).profile.writes))
        // A maker's driver writes the tracks it has settings for.
        let maker = PrinterProfile(name: "", settings: [.init(role: .track2, keyword: "T2", choices: [])])
        #expect(StripeTrack.allCases.filter(maker.writes) == [.two])
        var design = RenderProbe.design([])
        design.stripe = MagneticStripe(track2: "1234")
        #expect(design.advice(for: printer().profile, choices: PrinterChoices()).isEmpty)
        #expect(design.advice(for: printer(stripe: false).profile, choices: PrinterChoices()).map(\.kind) == [.stripeNotWritten])
    }

    @Test func aBackByItselfGetsItsOwnClearCoat() {
        let profile = printer(backCoat: true).profile, choices = PrinterChoices([.frontCoat: "stripe", .backCoat: "none"])
        #expect(profile.plan(for: choices, sides: [.back])?.back == [.color, .resinBlack])
        // The driver's usual one, when that's what the back has.
        let usual = profile.plan(for: PrinterChoices([.frontCoat: "stripe"]), sides: [.back])
        #expect(usual?.back.contains(.overlay) == true && usual?.gaps(on: .back) == [])
    }

    @Test func itSaysThatNobodyHasTriedIt() {
        #expect(printer().profile.untried == "DogTags’ own driver for the Badger 7 hasn’t been tried on a real one yet. Print one card and look at it before a batch.")
        #expect(printer(evidence: .driver).profile.untried != nil && printer(evidence: .printed).profile.untried == nil)
        #expect(PrinterProfile(name: "", match: PrinterSamples.match()).untried == nil)
    }

    @Test func theCatalogSaysWhatDogTagsDrivesItself() {
        let own = printer()
        var second = own.model
        (second.id, second.name) = ("badger-9", "Badger 9")
        var maker = own.maker
        maker.models += [second, PrinterSamples.match().model!]
        let found = PrinterCatalog(makers: [maker, PrinterSamples.match().maker]).direct
        #expect(found.map(\.words) == ["Acme Badger 7 and Badger 9"])
        // Naming dozens would fill the screen.
        maker.models = (1...9).map { number in
            var model = own.model
            (model.id, model.name) = ("badger-\(number)", "Badger \(number)")
            return model
        }
        #expect(PrinterCatalog(makers: [maker]).direct.map(\.words) == ["9 Acme models"])
    }

    @Test func aModelsNameHasItsMakersOnce() {
        let own = printer()
        var model = own.model
        #expect(own.maker.title(of: model) == "Acme Badger 7" && CatalogMatch(maker: own.maker, model: model).title == "Acme Badger 7" && CatalogMatch(maker: own.maker).title == nil)
        model.name = "ACME 300"
        #expect(own.maker.title(of: model) == "ACME 300")
        model.name = "Acmeon"
        #expect(own.maker.title(of: model) == "Acme Acmeon")
        (model.name, model.brand) = ("Bolt 5", "Bolt")
        #expect(own.maker.title(of: model) == "Bolt 5")
    }

    // MARK: What prints where

    @Test func theClearCoatIsShapedWhereTheDriverTakesAPicture() throws {
        let profile = printer().profile, plan = try #require(profile.plan(for: PrinterChoices()))
        #expect(plan.shapes == [.overlay] && plan.shaped(on: .front) == [.overlay] && plan.reaches(.overlayMask) && !plan.reaches(.uv) && !plan.reaches(.color))
        #expect(plan.prints(.overlayMask, fallback: .leaveOut) && !plan.prints(.uv, fallback: .leaveOut) && plan.prints(.uv, fallback: .printInColor))
        // Not with a ribbon that has none, or one that's turned off.
        #expect(profile.plan(for: PrinterChoices([.ribbon: "k"]))?.reaches(.overlayMask) == false && profile.plan(for: PrinterChoices([.frontCoat: "none"]))?.reaches(.overlayMask) == false)
        #expect(printer(.magicard).profile.plan(for: PrinterChoices())?.shapes == [])
        // A maker's driver has no say in it.
        let maker = try #require(PrinterProfile(name: "", match: PrinterSamples.match()).plan(for: PrinterChoices()))
        #expect(maker.shapes == nil && !maker.reaches(.overlayMask) && !maker.prints(.overlayMask, fallback: .leaveOut) && maker.prints(.overlayMask, fallback: .printInColor))
    }

    @Test func layersGoToTheClearCoatOrWhereTheirFallbackSays() throws {
        let gloss = P.box(red, frame, .overlayMask, fallback: .printInColor), glow = P.box(red, CGRect(x: 50, y: 10, width: 20, height: 12), .uv, fallback: .printInColor)
        let secret = P.box(red, CGRect(x: 50, y: 30, width: 20, height: 12), .uv), design = RenderProbe.design([gloss, glow, secret])
        func look(_ plan: CardPlan) throws -> (color: P.Dots, panels: Set<Panel>, coat: P.Dots?) {
            let panels = try #require(P.panels(design, plan))
            return (try #require(P.Dots(panels.color, P.raster)), Set(panels.others.keys), panels.others[.overlay].flatMap { P.Dots($0, P.raster) })
        }
        let shaped = try look(try #require(printer().profile.plan(for: PrinterChoices())))
        #expect(shaped.panels == [.resinBlack, .overlay] || shaped.panels == [.overlay])
        #expect(shaped.coat?.at(20, 15) != 0xFF_FFFF && shaped.coat?.at(5, 5) == 0xFF_FFFF)
        #expect(shaped.color.at(20, 15) == 0xFF_FFFF && shaped.color.at(60, 15) == 0xFF_0000 && shaped.color.at(60, 35) == 0xFF_FFFF)
        // A language with no picture for the coat, and a ribbon with none.
        for plan in [printer(.magicard).profile.plan(for: PrinterChoices()), printer().profile.plan(for: PrinterChoices([.frontCoat: "none"]))] {
            let whole = try look(try #require(plan))
            #expect(whole.coat == nil && whole.color.at(20, 15) == 0xFF_0000 && whole.color.at(60, 15) == 0xFF_0000 && whole.color.at(60, 35) == 0xFF_FFFF)
        }
        // For a plan that says nothing of them, each has its own, as it always was.
        let apart = try look(P.color)
        #expect(apart.panels.isSuperset(of: [.overlay, .uv]) && apart.color.at(20, 15) == 0xFF_FFFF && apart.color.at(60, 15) == 0xFF_FFFF)
    }

    @Test func thePreviewIsMadeOfThePanelsThatAreSent() throws {
        let design = RenderProbe.design([P.box(red, frame, .color), P.box(.black, CGRect(x: 45, y: 10, width: 12, height: 12)), P.box(.black, CGRect(x: 10, y: 30, width: 30, height: 12), .overlayMask)])
        let plan = try #require(printer().profile.plan(for: PrinterChoices())), assets = AssetStore()
        func card(_ panel: Panel? = nil, _ raster: CardRaster? = nil, _ plan: CardPlan) throws -> RenderProbe.Bitmap {
            let image = try #require(PrintSimulator.image(of: .front, in: design, assets: assets, plan: plan, panel: panel, raster: raster))
            return try #require(RenderProbe.Bitmap(image, dpi: 300))
        }
        let whole = try card(nil, nil, plan)
        #expect(whole.width == 1011 && whole.height == 638 && whole.at(50, 15) == .black && whole.at(20, 15).red > 230 && whole.at(20, 15).green < 80 && whole.at(70, 40) == .white)
        // The coat's shape is a faint tint on the card, and all there is of its panel.
        let coat = try card(.overlay, nil, plan)
        #expect(whole.at(20, 36) != .white && whole.at(20, 36).red > 225 && coat.at(20, 36).red < 245 && coat.at(20, 15) == .white && coat.at(70, 40) == .white)
        #expect(try card(.resinBlack, nil, plan).at(20, 15) == .white && card(.resinBlack, nil, plan).at(50, 15) == .black && card(.color, nil, plan).at(20, 15).red > 230)
        // Where the printer has the card among its dots makes no difference to where things are on it.
        let shifted = CardRaster(width: 1036, height: 660, dotsPerInch: 300, origin: CGPoint(x: 12 * 25.4 / 300, y: 9 * 25.4 / 300)), moved = try card(nil, shifted, plan)
        #expect(moved.width == 1011 && moved.height == 638)
        for (x, y) in [(20.0, 15.0), (50, 15), (45.3, 10.3), (44.6, 15), (56.7, 21.7), (57.3, 22.3), (20, 36), (70, 40)] {
            let here = whole.at(x, y), there = moved.at(x, y)
            #expect(abs(here.red - there.red) <= 3 && abs(here.green - there.green) <= 3 && abs(here.blue - there.blue) <= 3, "\(x), \(y): \(here) \(there)")
        }
        // Black in resin alone has no color under it either way.
        var only = plan
        only.black = .resinOnly
        #expect(try card(.color, nil, only).at(50, 15) == .white)
    }

    @Test func artworkThatRunsPastTheCardLeavesNoPaleEdge() throws {
        var design = RenderProbe.design([])
        design.front.background = .solid(red)
        let plan = try #require(printer().profile.plan(for: PrinterChoices()))
        // As a printer has it: a few more dots than the card, all round.
        let raster = CardRaster(width: 1016, height: 648, dotsPerInch: 300, origin: CGPoint(x: 2.5 * 25.4 / 300, y: 5 * 25.4 / 300))
        /// How far apart the shades are along the card's own round corner.
        func fringe(_ bleed: Double) throws -> Int {
            let image = try #require(PrintSimulator.image(of: .front, in: design, assets: AssetStore(), plan: plan, raster: raster, bleed: bleed))
            let card = try #require(RenderProbe.Bitmap(image, dpi: 300))
            let shades = (0..<40).flatMap { y in (0..<40).map { card.pixel($0, y) } }.filter { $0.alpha == 255 }.map(\.green)
            return try #require(shades.max()) - shades.min()!
        }
        #expect(try fringe(design.margins.bleed) <= 6)
        #expect(try fringe(0) > 20)

        // And what's sent goes past the round edge as far as the bleed does: with enough of it, into every corner of the printer's dots.
        func dots(_ bleed: Double) throws -> P.Dots {
            try #require(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: plan, raster: raster, bleed: bleed).flatMap { P.Dots($0.color, raster) })
        }
        let usual = try dots(design.margins.bleed), wide = try dots(2), bare = try dots(0)
        // Half a millimeter past the edge, on the way to the corner.
        let place = design.stock.cornerRadius - (design.stock.cornerRadius + 0.5) / 2.0.squareRoot()
        #expect(usual.at(place, place) == 0xFF_0000 && bare.at(place, place) == 0xFF_FFFF)
        #expect(usual.dot(508, 0) == 0xFF_0000 && usual.dot(0, 324) == 0xFF_0000 && bare.dot(508, 0) == 0xFF_FFFF)
        for (x, y) in [(0, 0), (1015, 0), (0, 647), (1015, 647)] { #expect(wide.dot(x, y) == 0xFF_0000 && bare.dot(x, y) == 0xFF_FFFF) }
    }

    @Test func aTestCardSaysNothingIsTakenForResin() throws {
        let card = TestCard.design(for: printer().profile, choices: PrinterChoices())
        #expect(card.front.allLayers.contains { $0.text?.string == "None of these should be resin black." })
        #expect(TestCard.design(for: printer().profile, choices: PrinterChoices([.ribbon: "k"])).front.allLayers.contains { $0.text?.string == "From 127 down, these should be solid black." })
        #expect(card.advice(for: printer(sides: 2).profile, choices: PrinterChoices()).isEmpty)
    }

    // MARK: Advice

    private func messages(_ layers: [Layer], _ choices: PrinterChoices = PrinterChoices(), language: DirectLanguage = .evolis, zones: [ZoneKind] = []) -> [String] {
        var design = RenderProbe.design(layers)
        design.front.zones = zones.map { Zone(kind: $0) }
        return design.advice(for: printer(language).profile, choices: choices).map(\.message)
    }

    private func named(_ name: String, _ layer: Layer) -> Layer {
        var layer = layer
        layer.name = name
        return layer
    }

    @Test func adviceAboutAShapedClearCoat() {
        let gloss = named("Gloss", P.box(.black, frame, .overlayMask)), all = named("All", P.box(.black, CGRect(x: 0, y: 0, width: 85.6, height: 54), .overlayMask))
        #expect(messages([gloss]) == ["The clear coat goes only where “Gloss” marks it. Colors on the rest of the front get none, so they can fade and rub off."])
        #expect(messages([gloss, named("Seal", gloss.copyWithNewID())]) == ["The clear coat goes only where “Gloss” and “Seal” mark it. Colors on the rest of the front get none, so they can fade and rub off."])
        #expect(messages([all]).isEmpty && messages([all, gloss]).isEmpty)
        #expect(messages([gloss], PrinterChoices([.frontCoat: "none"])).first == "“Gloss” is for the clear coat, which is turned off, so it’s left out.")
        #expect(messages([gloss], PrinterChoices([.ribbon: "k"])) == ["“Gloss” is for the clear coat, which the ribbon doesn’t have, so it’s left out."])
        #expect(messages([gloss], language: .magicard) == ["“Gloss” is for the clear coat, which this printer can’t be told to shape, so it’s left out."])
        #expect(messages([named("Seal", P.box(.black, frame, .uv))]) == ["“Seal” is for a UV panel, which this printer can’t print, so it’s left out."])
    }

    /// On a printer that doesn't turn cards, the back still has a clear coat of its own to be right about.
    @Test func eachSidesOwnClearCoat() {
        var design = RenderProbe.design([P.box(red, frame, .color)])
        design.back = design.front
        func bare(_ front: String, _ back: String) -> [SideKind?] {
            design.advice(for: printer(backCoat: true).profile, choices: PrinterChoices([.frontCoat: front, .backCoat: back])).filter { $0.kind == .ribbonLacks(.overlay) }.map(\.side)
        }
        #expect(bare("none", "all") == [.front] && bare("all", "none") == [.back] && bare("none", "none") == [.front, .back] && bare("all", "all") == [])
    }

    @Test func aClearCoatOnTheStripe() {
        let all = named("All", P.box(.black, CGRect(x: 0, y: 0, width: 85.6, height: 54), .overlayMask))
        #expect(messages([all], zones: [.magneticStripe]) == ["“All” covers the magnetic stripe, which has to stay clean to be read."])
        // Left bare by the driver.
        #expect(messages([all], PrinterChoices([.frontCoat: "stripe"]), zones: [.magneticStripe]).isEmpty)
    }

    @Test func blackInColorIsAlwaysKnown() {
        let name = named("Name", P.text("Ana Silva", size: 14, frame, .color)), coat = named("Mark", P.text("Ana Silva", size: 14, frame, .overlayMask))
        #expect(messages([name]) == ["“Name” is black but prints with the colors, as a soft dark gray. Print it with Resin Black for solid black and sharp edges."])
        // What's for the clear coat isn't black at all.
        #expect(messages([coat]).count == 1 && messages([coat])[0].hasPrefix("The clear coat"))
        #expect(!messages([named("Band", P.box(red, frame, .overlayMask))], PrinterChoices([.ribbon: "k"])).contains { $0.contains("no color") })
    }

    // MARK: Printer Doctor

    private func findings(_ direct: PrinterReport.Direct? = nil, isQueued: Bool = false, hasMakersDriver: Bool = false, evidence: PrinterEvidence = .guide,
                          _ change: (inout PrinterReport) -> Void = { _ in }) throws -> [PrinterFinding] {
        let match = printer(evidence: evidence, hasMakersDriver: hasMakersDriver)
        var report = try PrinterSamples.report()
        if !isQueued { (report.queue, report.description) = (nil, nil) }
        report.direct = direct
        change(&report)
        return PrinterDiagnosis.findings(for: report, on: PrinterSamples.host, match: CatalogMatch(maker: match.maker, model: match.model, driver: nil))
    }

    @Test func aPrinterThatNeedsNothingInstalled() throws {
        let found = try findings()
        #expect(found.map(\.id) == ["direct.note.1", "driver.others", "direct.able"] && found.allSatisfy { $0.severity <= .note })
        let able = found.last
        #expect(able?.title == "DogTags prints to it by itself, with nothing to install." && able?.severity == .good)
        #expect(able?.detail == "Choose Print Directly in the File menu. DogTags’ own driver for the Badger 7 hasn’t been tried on a real one yet. Print one card and look at it before a batch.")
        #expect(try findings(evidence: .printed).last?.detail == "Choose Print Directly in the File menu.")
        // Other apps still need a driver, if there's one to be had.
        #expect(found[1].title == "Only DogTags can print to it from this Mac." && found[1].remedy == nil)
        let others = try findings(hasMakersDriver: true)[1]
        #expect(others.title == "Other apps need Acme’s driver." && others.remedy == .openPage(PrinterSamples.page))
        #expect(others.detail == "DogTags doesn’t. For other apps, or Print Badges, get the driver from Acme’s page and install it, then add the printer in System Settings.")
        let installed = try findings { $0.description = try? PrinterSamples.description() }
        #expect(installed.contains { $0.title == "Other apps can’t print to it yet." && $0.remedy == .openPrinterSettings })
    }

    @Test func oneWithAQueueSaysItToo() throws {
        let found = try findings(.init(hearsAnswers: true, status: DirectStatus(.ready)), isQueued: true)
        #expect(found.contains { $0.id == "direct.able" } && found.contains { $0.id == "ready" } && !found.contains { $0.id == "driver.others" })
        // Nothing about it for a printer DogTags has no driver for.
        let other = PrinterDiagnosis.findings(for: try PrinterSamples.report(), on: PrinterSamples.host, match: PrinterSamples.match())
        #expect(!other.contains { $0.id.hasPrefix("direct") })
    }

    @Test func whatItSaysOfItself() throws {
        func said(_ state: DirectStatus.State, cardsLeft: Int? = nil) throws -> [PrinterFinding] {
            try findings(.init(hearsAnswers: true, status: DirectStatus(state, cardsLeft: cardsLeft))).filter { !["direct.note.1", "driver.others", "direct.able"].contains($0.id) }
        }
        #expect(try said(.ready).map(\.title) == ["Ready to print."] && said(.ready).first?.severity == .good)
        #expect(try said(.busy).map(\.title) == ["It’s busy."] && said(.unknown).map(\.title) == ["It doesn’t say how it is."])
        // A Magicard with an error's number still says what ribbon it has.
        #expect(try said(.unknown).first?.detail.hasPrefix("DogTags got no answer from it that could be read.") == true)
        #expect(try said(.unknown, cardsLeft: 187).first?.detail == "It answers, but nothing DogTags knows says whether it’s ready. Look at its own screen or lights while it prints.")
        let problems: [DirectProblem] = [.noCards, .coverOpen, .cardStuck, .ribbonOut, .ribbonMissing, .wrongRibbon, .stripeNotWritten, .other("E 21\u{7}\u{202E} door")]
        let all = try said(.stopped(problems))
        #expect(all.map(\.id) == ["cards.empty", "cover.open", "cards.jam", "ribbon.empty", "ribbon.missing", "ribbon.wrong", "stripe.notWritten", "printer.fault"])
        #expect(all.allSatisfy { $0.severity == .problem && !$0.detail.isEmpty } && all.last?.detail == "It says “E 21   door”. Its own screen or lights may say more.")
        #expect(try said(.stopped([.headTooHot])).map(\.severity) == [.note])
        #expect(try said(.ready, cardsLeft: 12).first?.detail == "It says there’s enough for about 12 cards. Have a new one ready before a batch.")
        #expect(try said(.ready, cardsLeft: 1).first?.detail.contains("1 card.") == true && said(.ready, cardsLeft: 21).count == 1 && said(.stopped([.ribbonOut]), cardsLeft: 0).count == 1)
        #expect(try said(.ready, cardsLeft: -4).count == 1)
    }

    @Test func oneThatCantAnswerOrCantBeReached() throws {
        let queued = try findings(.init(hearsAnswers: false), isQueued: true)
        #expect(queued.first { $0.id == "direct.silent" }?.title == "It can’t tell DogTags how it is.")
        let gone = try findings(.init(hearsAnswers: true, trouble: "Nothing answers at that address."))
        #expect(gone.first?.id == "direct.unreached" && gone.first?.severity == .problem && gone.first?.detail == "Nothing answers at that address.")
        #expect(gone.first?.title == "DogTags can’t reach it by itself just now.")
        // One macOS has as well may only be busy with what that sends it: it can still print, and isn't called broken.
        let busy = try findings(.init(hearsAnswers: true, trouble: "Something else is using it."), isQueued: true)
        #expect(busy.first { $0.id == "direct.unreached" }?.severity == .note && busy.contains { $0.id == "ready" })
        // Through a queue it's for macOS to say.
        #expect(try !findings(.init(hearsAnswers: false, trouble: "No."), isQueued: true).contains { $0.id == "direct.unreached" })
        // macOS said the same first, and it isn't said twice.
        let empty = try findings(.init(hearsAnswers: true, status: DirectStatus(.stopped([.noCards]))), isQueued: true) { $0.reasons = ["media-empty-error"] }
        #expect(empty.count { $0.id == "cards.empty" } == 1 && !empty.contains { $0.id == "ready" })
    }
}

private extension Layer {
    func copyWithNewID() -> Layer {
        var copy = self
        copy.id = LayerID()
        return copy
    }
}
