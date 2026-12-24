import Foundation
import Testing
@testable import DogTagsKit

struct PrinterProfileTests {
    /// A made-up maker with every kind of setting.
    private static func maker(sides: Int = 2, method: PrinterModel.Method = .dyeSublimation) -> PrinterMaker {
        PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], drivers: [
            PrinterDriver(id: "d", name: "Driver", evidence: .driver, settings: [
                DriverSetting(role: .ribbon, keyword: "Ribbon", choices: [
                    DriverChoice(id: "YMCKO", title: "Color", front: [.color, .resinBlack, .overlay], back: [.color, .resinBlack, .overlay]),
                    DriverChoice(id: "YMCKOK", title: "Color, black back", front: [.color, .resinBlack, .overlay], back: [.resinBlack]),
                    DriverChoice(id: "K", title: "Black", front: [.resinBlack], back: [.resinBlack]),
                    DriverChoice(id: "Gold", title: "Gold", front: [.metallic], back: [.metallic]),
                ]),
                DriverSetting(role: .ribbonGrade, keyword: "Grade", choices: [
                    DriverChoice(id: "Best", title: "Best", also: ["Profile": "BestProfile", "Missing": "Yes"]),
                    DriverChoice(id: "Plain", title: "Plain", also: ["Profile": "Nowhere"]),
                ]),
                DriverSetting(role: .black, keyword: "Black", choices: [
                    DriverChoice(id: "Over", title: "Over", black: .resinOverColor),
                    DriverChoice(id: "Only", title: "Only", black: .resinOnly),
                    DriverChoice(id: "Colors", title: "Colors", black: .color),
                ]),
                DriverSetting(role: .frontCoat, keyword: "FrontCoat", choices: [
                    DriverChoice(id: "All", title: "All", bare: []),
                    DriverChoice(id: "Stripe", title: "Not the stripe", bare: [.magneticStripe]),
                    DriverChoice(id: "None", title: "None", bare: [.everything]),
                ]),
                DriverSetting(role: .backCoat, keyword: "BackCoat", choices: [
                    DriverChoice(id: "BAll", title: "All", bare: []),
                    DriverChoice(id: "BStripe", title: "Not the stripe", bare: [.magneticStripe]),
                    DriverChoice(id: "BNone", title: "None", bare: [.everything]),
                ]),
                DriverSetting(role: .watermark, keyword: "NotInTheDriver", choices: [DriverChoice(id: "On", title: "On")]),
                DriverSetting(role: .track2, keyword: "Magtrack2"),
            ], resin: ResinRule(threshold: 55), oneSided: ["Side": "Front", "Gone": "1"], twoSided: ["Side": "Both"]),
        ], models: [PrinterModel(id: "a1", name: "A1", matches: ["A1"], method: method, dotsPerInch: 600, sides: sides, margin: 1, driver: "d")])
    }

    private static func option(_ keyword: String, _ choices: [String], default first: String? = nil) -> PrinterDescription.Option {
        PrinterDescription.Option(keyword: keyword, title: keyword, defaultChoice: first ?? choices.first, choices: choices.map { .init(id: $0, title: $0) })
    }

    private static func description(_ change: (inout PrinterDescription) -> Void = { _ in }) -> PrinterDescription {
        var description = PrinterDescription()
        description.manufacturer = "Acme"
        description.nickName = "Acme A1 Card Printer"
        description.options = [
            option("Ribbon", ["YMCKO", "YMCKOK", "K", "Holographic"]), option("Grade", ["Best", "Plain"], default: "Plain"),
            option("Profile", ["BestProfile", "PlainProfile"]), option("Black", ["Over", "Only", "Colors"]), option("FrontCoat", ["All", "Stripe", "None"]),
            option("BackCoat", ["BAll", "BStripe", "BNone"]), option("Side", ["Front", "Both"]),
        ]
        change(&description)
        return description
    }

    private func profile(sides: Int = 2, method: PrinterModel.Method = .dyeSublimation, address: String? = nil,
                         _ change: (inout PrinterDescription) -> Void = { _ in }) -> PrinterProfile {
        PrinterProfile.make(name: "Front desk", description: Self.description(change), address: address,
                            catalog: PrinterCatalog(makers: [Self.maker(sides: sides, method: method)]))
    }

    // MARK: Settings

    @Test func offersOnlyWhatTheDriverAndTheCatalogBothHave() {
        let profile = profile()
        #expect(profile.name == "Front desk" && profile.match?.model?.id == "a1" && profile.isCardPrinter && profile.printsBothSides)
        #expect(profile.settings.map(\.role) == [.ribbon, .ribbonGrade, .black, .frontCoat, .backCoat, .track2])
        #expect(profile.setting(.ribbon)?.choices.map(\.id) == ["YMCKO", "YMCKOK", "K"])
        #expect(profile.setting(.ribbon)?.defaultChoice == "YMCKO" && profile.setting(.ribbonGrade)?.defaultChoice == "Plain")
        #expect(profile.setting(.watermark) == nil)
    }

    @Test func aDefaultOutsideTheCatalogIsNotOne() {
        let profile = profile { $0.options[0].defaultChoice = "Holographic" }
        #expect(profile.setting(.ribbon)?.defaultChoice == nil)
        #expect(profile.choice(.ribbon, in: PrinterChoices()) == nil)
        #expect(profile.choice(.ribbon, in: PrinterChoices([.ribbon: "K"]))?.id == "K")
    }

    /// A printer set up with a general driver is still known, but nothing is sent that its driver doesn't have.
    @Test func aGeneralDriverGetsNoSettings() {
        let general = profile(address: "usb://Acme/A1?serial=1") {
            $0.manufacturer = "Generic"
            $0.nickName = "Generic PCL Laser Printer"
            $0.options = [Self.option("Duplex", ["None", "DuplexNoTumble"])]
        }
        #expect(general.match?.model?.id == "a1" && general.isCardPrinter)
        #expect(!general.usesMakersDriver && !general.printsBothSides && general.settings.isEmpty)
        #expect(general.options(for: PrinterChoices([.ribbon: "K", .track2: ";1?"]), sides: [.front, .back]).isEmpty)
        #expect(general.plan(for: PrinterChoices())?.resin == nil)
    }

    @Test func anUnknownPrinterIsLeftAlone() {
        let unknown = PrinterProfile.make(name: "Office", description: Self.description { $0.manufacturer = "Other"; $0.nickName = "Other LaserBeam" },
                                          catalog: PrinterCatalog(makers: [Self.maker()]))
        #expect(unknown.match == nil && unknown.settings.isEmpty && !unknown.isCardPrinter && !unknown.printsBothSides)
        #expect(unknown.options(for: PrinterChoices([.ribbon: "K"]), sides: [.front]).isEmpty)
        #expect(unknown.plan(for: PrinterChoices()) == nil)
        #expect(unknown.choices(from: ["Ribbon": "K"]) == PrinterChoices())
    }

    /// With no description to read, the queue's name and address still say which printer it is, but there's nothing to set.
    @Test func withoutADescriptionThereIsNothingToSet() {
        let catalog = PrinterCatalog(makers: [Self.maker()])
        for profile in [PrinterProfile.make(name: "Acme_A1_Card_Printer", description: nil, catalog: catalog),
                        PrinterProfile.make(name: "Desk", description: nil, address: "usb://Acme/A1", catalog: catalog)] {
            #expect(profile.match?.model?.id == "a1" && profile.settings.isEmpty)
            #expect(profile.options(for: PrinterChoices([.ribbon: "K"]), sides: [.front]).isEmpty)
            #expect(profile.plan(for: PrinterChoices())?.dotsPerInch == 600)
        }
    }

    @Test func triesEveryNameTheDescriptionGives() {
        let profile = profile { $0.nickName = "Card Printer"; $0.manufacturer = ""; $0.deviceID = ["MFG": "Acme", "MDL": "A1 Printer"] }
        #expect(profile.match?.model?.id == "a1")
    }

    // MARK: The makers' own files

    /// The SMART driver sends a dye black ribbon nothing unless its print mode is changed too.
    @Test(arguments: ["B", "BO"]) func dyeBlackRibbonsBringThePrintModeTheyNeed(_ ribbon: String) {
        var description = PrinterDescription()
        description.manufacturer = "IDP"
        description.nickName = "IDP SMART-21 Card Printer"
        description.options = [Self.option("SmartRibbon", ["YMCKO", "B", "BO"]), Self.option("SmartMode", ["Partial", "Standard"]), Self.option("SmartSide", ["Front", "Both"])]
        let profile = PrinterProfile.make(name: "Desk", description: description), choices = PrinterChoices([.ribbon: ribbon])
        #expect(profile.options(for: choices, sides: [.front]) == ["SmartRibbon": ribbon, "SmartMode": "Standard", "SmartSide": "Front"])
        #expect(profile.options(for: PrinterChoices([.ribbon: "YMCKO"]), sides: [.front])["SmartMode"] == nil)
        #expect(profile.plan(for: choices)?.front == (ribbon == "BO" ? [.dyeBlack, .overlay] : [.dyeBlack]))
    }

    // MARK: Printers sold both ways

    /// A printer sold with and without the part that turns cards over, under one name.
    private func eitherWay(_ change: (inout PrinterDescription) -> Void = { _ in }) -> PrinterProfile {
        var maker = Self.maker(sides: 1)
        maker.models[0].sidesVary = true
        return PrinterProfile.make(name: "Desk", description: Self.description(change), catalog: PrinterCatalog(makers: [maker]))
    }

    @Test func aPrinterSoldBothWaysTurnsCardsWhenSomeoneSaysSo() {
        let profile = eitherWay(), says = PrinterChoices(turnsCards: true)
        #expect(profile.mayPrintBothSides && !profile.printsBothSides)
        #expect(!profile.printsBothSides(with: PrinterChoices()) && !profile.printsBothSides(with: PrinterChoices(turnsCards: false)))
        #expect(profile.printsBothSides(with: says) && profile.knowsHowSidesPrint)
        #expect(profile.options(for: PrinterChoices(), sides: [.front, .back]) == ["Side": "Front"])
        #expect(profile.options(for: says, sides: [.front, .back]) == ["Side": "Both"])
        #expect(profile.options(for: says, sides: [.back]) == ["Side": "Front"])
        #expect(profile.choices(from: ["Side": "Both"]) == says && profile.choices(from: ["Side": "Front"]) == PrinterChoices())
        let ribbon = PrinterChoices([.ribbon: "YMCKOK"], turnsCards: true)
        #expect(profile.plan(for: ribbon)?.back == [.resinBlack])
        #expect(profile.plan(for: PrinterChoices([.ribbon: "YMCKOK"]))?.back == [.color, .resinBlack, .overlay])
    }

    @Test func nobodyIsAskedWhenTheAnswerIsKnown() {
        let says = PrinterChoices(turnsCards: true)
        #expect(!profile().mayPrintBothSides && profile().printsBothSides(with: PrinterChoices(turnsCards: false)))
        #expect(!profile(sides: 1).mayPrintBothSides && !profile(sides: 1).printsBothSides(with: says))
        // Nor when the driver has no way to print both sides.
        let without = eitherWay { $0.options.removeAll { $0.keyword == "Side" } }
        #expect(!without.mayPrintBothSides && !without.printsBothSides(with: says) && without.knowsHowSidesPrint)
    }

    /// With nothing in the catalog about it, how a driver prints both sides is left to its own settings.
    @Test func howSidesPrintCanBeUnknown() {
        var maker = Self.maker()
        maker.drivers[0].twoSided = [:]
        let profile = PrinterProfile.make(name: "Desk", description: Self.description(), catalog: PrinterCatalog(makers: [maker]))
        #expect(!profile.knowsHowSidesPrint && !profile.printsBothSides && !profile.mayPrintBothSides)
    }

    // MARK: Drivers that ask about the back's colors

    private func askingAboutBacks() -> PrinterProfile {
        var maker = Self.maker()
        maker.drivers[0].settings.append(DriverSetting(role: .backColors, keyword: "BackColors", choices: [
            DriverChoice(id: "Full", title: "Color", back: [.color, .resinBlack, .overlay]), DriverChoice(id: "Mono", title: "Black", back: [.resinBlack]),
        ]))
        return PrinterProfile.make(name: "Desk", description: Self.description { $0.options.append(Self.option("BackColors", ["Full", "Mono"], default: "Mono")) },
                                   catalog: PrinterCatalog(makers: [maker]))
    }

    @Test func aBacksColorsAreItsOwn() {
        let profile = askingAboutBacks(), full = PrinterChoices([.backColors: "Full"])
        #expect(profile.plan(for: PrinterChoices())?.back == [.resinBlack])
        #expect(profile.plan(for: full)?.back == [.color, .resinBlack, .overlay])
        #expect(profile.options(for: full, sides: [.front, .back]) == ["Side": "Both", "BackColors": "Full"])
        // A side printed by itself is the front to the printer.
        #expect(profile.options(for: full, sides: [.front]) == ["Side": "Front"] && profile.options(for: full, sides: [.back]) == ["Side": "Front"])
    }

    @Test func aRibbonWithNoColorPrintsNoneOnTheBack() {
        let profile = askingAboutBacks(), choices = PrinterChoices([.ribbon: "K", .backColors: "Full"])
        #expect(profile.plan(for: choices)?.back == [.resinBlack])
        #expect(profile.options(for: choices, sides: [.front, .back]) == ["Side": "Both", "Ribbon": "K"])
    }

    // MARK: Options

    @Test func sendsChoicesAndWhatTheyNeed() {
        let profile = profile()
        #expect(profile.options(for: PrinterChoices(), sides: [.front]) == ["Side": "Front"])
        #expect(profile.options(for: PrinterChoices([.ribbon: "K", .ribbonGrade: "Best"]), sides: [.front])
            == ["Side": "Front", "Ribbon": "K", "Grade": "Best", "Profile": "BestProfile"])
        #expect(profile.options(for: PrinterChoices([.ribbonGrade: "Plain"]), sides: [.front]) == ["Side": "Front", "Grade": "Plain"])
        // Neither a choice the driver lacks nor one that's only the driver's is sent.
        #expect(profile.options(for: PrinterChoices([.ribbon: "Gold", .black: "Holographic", .watermark: "On"]), sides: [.front]) == ["Side": "Front"])
    }

    @Test func sendsWhatEachSideNeeds() {
        #expect(profile().options(for: PrinterChoices(), sides: [.front, .back]) == ["Side": "Both"])
        #expect(profile().options(for: PrinterChoices(), sides: [.back]) == ["Side": "Front"])
        #expect(profile(sides: 1).options(for: PrinterChoices(), sides: [.front, .back]) == ["Side": "Front"])
    }

    /// A model that can turn cards over doesn't when its driver has no way to say so.
    @Test func printsOneSideWhenTheDriverCannotTurnCards() {
        let profile = profile { $0.options.removeAll { $0.keyword == "Side" } }
        #expect(!profile.printsBothSides)
        #expect(profile.options(for: PrinterChoices(), sides: [.front, .back]).isEmpty)
    }

    /// Printed by itself, a back is what the printer takes for the front, so the back's clear coat goes on that.
    @Test func aBackByItselfTakesItsCoatWithIt() {
        let profile = profile(sides: 1), choices = PrinterChoices([.frontCoat: "None", .backCoat: "BStripe"])
        #expect(profile.options(for: choices, sides: [.front])["FrontCoat"] == "None")
        #expect(profile.options(for: choices, sides: [.back])["FrontCoat"] == "Stripe")
        #expect(profile.options(for: PrinterChoices([.frontCoat: "None"]), sides: [.back])["FrontCoat"] == nil)
        #expect(self.profile().options(for: choices, sides: [.front, .back])["FrontCoat"] == "None")
    }

    /// A coat that leaves a wide stripe bare isn't the one for a narrow stripe, though both are for stripes.
    @Test func aBackByItselfTakesTheVeryCoatThatWasChosen() throws {
        let drivers = PrinterCatalog.standard.makers.flatMap { maker in maker.drivers.map { (maker, $0) } }
        var count = 0
        for (maker, driver) in drivers {
            guard let front = driver.settings.first(where: { $0.role == .frontCoat }), let back = driver.settings.first(where: { $0.role == .backCoat }) else { continue }
            let match = CatalogMatch(maker: maker, model: maker.models.first { $0.driver == driver.id }, driver: driver)
            let profile = PrinterProfile(name: "Front Desk", match: match, settings: driver.settings.map { PrinterProfile.Setting(role: $0.role, keyword: $0.keyword, choices: $0.choices) })
            for choice in back.choices {
                let sent = profile.options(for: PrinterChoices([.backCoat: choice.id]), sides: [.back])[front.keyword]
                #expect(front.choices.first { $0.id == sent }?.title == choice.title, "\(driver.id) \(choice.id)")
                count += 1
            }
        }
        #expect(count > 0)
    }

    /// With no such coat for the side the printer takes for the front, the whole card is coated, and that's what's said of it.
    @Test func aBackByItselfClaimsNoGapItsPrinterCannotLeave() throws {
        var profile = profile(sides: 1)
        let front = try #require(profile.settings.firstIndex { $0.role == .frontCoat }), choices = PrinterChoices([.backCoat: "BStripe"])
        #expect(profile.plan(for: choices, sides: [.back])?.backGaps == [.magneticStripe])
        profile.settings[front].choices.removeAll { $0.id == "Stripe" }
        #expect(profile.options(for: choices, sides: [.back])["FrontCoat"] == nil)
        #expect(profile.plan(for: choices, sides: [.back])?.backGaps == [])
        #expect(profile.plan(for: choices)?.backGaps == [])
    }

    @Test func sendsATracksTextOnlyWhenThereIsSome() {
        #expect(profile().options(for: PrinterChoices([.track2: ";123?"]), sides: [.front])["Magtrack2"] == ";123?")
        #expect(profile().options(for: PrinterChoices([.track2: "", .track1: "%A?"]), sides: [.front]) == ["Side": "Front"])
    }

    @Test func readsChoicesBackFromOptions() {
        let profile = profile()
        for choices in [PrinterChoices(), PrinterChoices([.ribbon: "YMCKOK", .ribbonGrade: "Best", .black: "Only", .frontCoat: "Stripe", .backCoat: "BNone", .track2: ";1?"])] {
            #expect(profile.choices(from: profile.options(for: choices, sides: [.front, .back])) == choices)
        }
        #expect(profile.choices(from: ["Ribbon": "Holographic", "Grade": "", "Side": "Both", "Magtrack2": ""]) == PrinterChoices())
    }

    // MARK: Plans

    @Test func plansFromTheRibbonOrItsDefault() throws {
        let profile = profile()
        let plan = try #require(profile.plan(for: PrinterChoices()))
        #expect(plan.dotsPerInch == 600 && plan.margin == 1 && plan.resin?.threshold == 55 && plan.black == .resinOverColor)
        #expect(plan.front == [.color, .resinBlack, .overlay] && plan.back == plan.front)
        let backed = try #require(profile.plan(for: PrinterChoices([.ribbon: "YMCKOK"])))
        #expect(backed.front == [.color, .resinBlack, .overlay] && backed.back == [.resinBlack])
    }

    /// Black in colors leaves the resin panel out, except on a side that has no color.
    @Test func blackInColorsKeepsResinWhereThereIsNoColor() throws {
        let plan = try #require(profile().plan(for: PrinterChoices([.ribbon: "YMCKOK", .black: "Colors"])))
        #expect(plan.black == .color && plan.front == [.color, .overlay] && plan.back == [.resinBlack])
        #expect(profile().plan(for: PrinterChoices([.ribbon: "K", .black: "Colors"]))?.front == [.resinBlack])
    }

    @Test func plansTheClearCoat() throws {
        let plan = try #require(profile().plan(for: PrinterChoices([.frontCoat: "Stripe", .backCoat: "BNone"])))
        #expect(plan.frontGaps == [.magneticStripe] && plan.front.contains(.overlay))
        #expect(plan.backGaps == [.everything] && !plan.back.contains(.overlay))
    }

    /// Backs printed in a second pass get the panels a front does.
    @Test func backsInASecondPassGetTheFrontsPanels() {
        let choices = PrinterChoices([.ribbon: "YMCKOK"])
        #expect(profile(sides: 1).plan(for: choices)?.back == [.color, .resinBlack, .overlay])
        #expect(profile().plan(for: choices, sides: [.back])?.back == [.color, .resinBlack, .overlay])
    }

    @Test func plansForARibbonNobodyKnows() {
        let change: (inout PrinterDescription) -> Void = { $0.options[0].defaultChoice = "Holographic" }
        #expect(profile(change).plan(for: PrinterChoices())?.front == [.color, .resinBlack, .overlay])
        #expect(profile(method: .retransfer, change).plan(for: PrinterChoices())?.front == [.color, .resinBlack])
        #expect(profile(method: .resin, change).plan(for: PrinterChoices())?.front == [.resinBlack])
    }

    @Test func inkjetsHaveNoPlan() {
        var maker = Self.maker()
        maker.models[0].kind = .inkjetTray
        let profile = PrinterProfile.make(name: "Ink", description: Self.description(), catalog: PrinterCatalog(makers: [maker]))
        #expect(!profile.isCardPrinter && profile.plan(for: PrinterChoices()) == nil && !profile.settings.isEmpty)
    }

    // MARK: Saving choices

    @Test func savedChoicesFromANewerVersionKeepWhatIsKnown() throws {
        let choices = PrinterChoices([.ribbon: "K", .black: "Only"])
        #expect(try JSONDecoder().decode(PrinterChoices.self, from: JSONEncoder().encode(choices)) == choices)
        let answered = PrinterChoices([.ribbon: "K"], turnsCards: true)
        #expect(try JSONDecoder().decode(PrinterChoices.self, from: JSONEncoder().encode(answered)) == answered)
        let newer = Data(#"{"values":{"ribbon":"K","sparkle":"Lots"},"turnsCards":null}"#.utf8)
        #expect(try JSONDecoder().decode(PrinterChoices.self, from: newer) == PrinterChoices([.ribbon: "K"]))
    }
}
