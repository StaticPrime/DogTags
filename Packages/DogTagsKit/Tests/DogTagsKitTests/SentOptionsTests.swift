import Foundation
import Testing
@testable import DogTagsKit

/// What's put among a print's settings, and taken out again.
@Suite struct SentOptionsTests {
    /// An invented driver whose black ribbon needs another option set with it.
    private func profile() throws -> PrinterProfile {
        let ppd = PrinterSamples.ppd.replacingOccurrences(of: "*CloseGroup: Badge", with: """
        *OpenUI *BadgeMode/Mode: PickOne
        *DefaultBadgeMode: Partial
        *BadgeMode Partial/Partial: ""
        *BadgeMode Standard/Standard: ""
        *CloseUI: *BadgeMode
        *OpenUI *BadgeSides/Sides: PickOne
        *DefaultBadgeSides: Front
        *BadgeSides Front/Front: ""
        *BadgeSides Both/Both: ""
        *CloseUI: *BadgeSides
        *CloseGroup: Badge
        """)
        let driver = PrinterSamples.driver {
            $0.settings = [DriverSetting(role: .ribbon, keyword: "BadgeRibbon", choices: [
                DriverChoice(id: "YMCKO", title: "Color", front: [.color, .resinBlack, .overlay]),
                DriverChoice(id: "KO", title: "Black", front: [.resinBlack, .overlay], also: ["BadgeMode": "Standard"]),
            ])]
            $0.oneSided = ["BadgeSides": "Front"]
            $0.twoSided = ["BadgeSides": "Both"]
        }
        let maker = PrinterSamples.match(driver: driver) { $0.sides = 2 }.maker
        return .make(name: "Badger", description: try PrinterSamples.description(ppd), catalog: PrinterCatalog(makers: [maker]))
    }

    @Test func whatTheLastChoiceNeededIsTakenOut() throws {
        let profile = try profile()
        var settings = ["media": "CR80"], sent = SentOptions()
        sent.change(&settings, to: profile.options(for: PrinterChoices([.ribbon: "KO"]), sides: [.front, .back]))
        #expect(settings == ["media": "CR80", "BadgeRibbon": "KO", "BadgeMode": "Standard", "BadgeSides": "Both"])
        sent.change(&settings, to: profile.options(for: PrinterChoices([.ribbon: "YMCKO"]), sides: [.front]))
        #expect(settings == ["media": "CR80", "BadgeRibbon": "YMCKO", "BadgeSides": "Front"])
        sent.change(&settings, to: [:])
        #expect(settings == ["media": "CR80"])
        #expect(sent == SentOptions())
    }

    @Test func whatWasThereBeforeComesBack() {
        var settings = ["Mode": "Partial", "Own": "1"], sent = SentOptions()
        sent.change(&settings, to: ["Mode": "Standard"])
        sent.change(&settings, to: ["Mode": "Fine"])
        #expect(settings == ["Mode": "Fine", "Own": "1"])
        sent.change(&settings, to: [:])
        #expect(settings == ["Mode": "Partial", "Own": "1"])
    }

    @Test func whatSomeoneSetSinceStays() {
        var settings: [String: String] = [:], sent = SentOptions()
        sent.change(&settings, to: ["Mode": "Standard", "Sides": "Both"])
        settings["Mode"] = "Fine"
        settings["Tray"] = "Lower"
        sent.change(&settings, to: ["Sides": "Front"])
        #expect(settings == ["Mode": "Fine", "Sides": "Front", "Tray": "Lower"])
        // It's theirs now, and stays when it's wanted no more.
        sent.change(&settings, to: [:])
        #expect(settings == ["Mode": "Fine", "Tray": "Lower"])
    }

    @Test func keptWithTheSettings() {
        var settings = ["Mode": "Partial"], sent = SentOptions()
        sent.change(&settings, to: ["Mode": "Standard", "Sides": "Both"])
        #expect(SentOptions(list: sent.list) == sent)
        #expect(SentOptions(list: nil) == SentOptions())
        #expect(SentOptions(list: ["A": "x", "B": [], "C": ["1", "2", "3"], "D": [1], "E": ["on"]] as [String: Any]) == SentOptions(["E": .init(value: "on")]))
    }

    @Test func anotherPrinterGetsNoneOfIt() {
        var settings = ["Tray": "Lower", "Mode": "Partial"], sent = SentOptions()
        sent.change(&settings, to: ["Ribbon": "KO", "Mode": "Standard", "Sides": "Both"])
        // Set by someone since, in the driver's own pane.
        settings["Sides"] = "Front"
        sent.takeOut(of: &settings)
        #expect(settings == ["Tray": "Lower", "Sides": "Front"])
        #expect(sent == SentOptions())
    }
}
