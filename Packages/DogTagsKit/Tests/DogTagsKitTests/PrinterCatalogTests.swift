import Foundation
import Testing
@testable import DogTagsKit

struct PrinterCatalogReadingTests {
    private func read(_ text: String, file: String = "acme.json") throws -> PrinterMaker {
        try PrinterCatalog.readMaker(Data(text.utf8), file: file)
    }

    /// What reading a file says is wrong with it.
    private func mistake(_ text: String, file: String = "acme.json") -> String {
        do { return "read \(try read(text, file: file).id)" } catch { return "\(error)" }
    }

    @Test func readsTheLeastAFileCanSay() throws {
        let maker = try read(#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "Driver" }], "models": [{ "id": "a1", "name": "A1", "matches": ["A1"] }] }"#)
        #expect(maker == PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], drivers: [PrinterDriver(id: "d", name: "Driver")],
                                      models: [PrinterModel(id: "a1", name: "A1", matches: ["A1"])]))
        #expect(!maker.alsoMakesOtherPrinters)
        #expect(maker.models[0].cards == ["cr80"] && maker.models[0].dotsPerInch == 300 && maker.models[0].sides == 1)
        #expect(maker.drivers[0].evidence == .guide && maker.drivers[0].reportsSupplies == nil)
    }

    @Test func readsEverything() throws {
        let maker = try read(#"""
        { "id": "acme", "name": "Acme", "matches": ["Acme", "Zenith"], "usbVendors": ["0x0C1F", "0xa27"], "alsoMakesOtherPrinters": true,
          "drivers": [{ "id": "d", "name": "Driver", "page": "https://example.com/drivers", "version": "1.2", "architectures": ["arm64", "x86_64"],
            "minimumSystem": "12", "maximumSystem": "15.4", "evidence": "driver", "resin": { "threshold": 55 },
            "settings": [{ "role": "ribbon", "keyword": "Ribbon", "choices": [
                { "id": "YMCKO", "title": "Color", "front": ["color", "resinBlack", "overlay"], "back": [], "also": { "Grade": "Best" } }] },
              { "role": "black", "keyword": "Black", "choices": [{ "id": "K", "title": "Resin", "black": "resinOnly" }] },
              { "role": "backCoat", "keyword": "Coat", "choices": [{ "id": "MS", "title": "Not the stripe", "bare": ["magneticStripe"] }] },
              { "role": "track1", "keyword": "Track1" }],
            "oneSided": { "Side": "Front" }, "twoSided": { "Side": "Both" }, "notes": ["One.", "Two."], "reportsSupplies": false }],
          "models": [{ "id": "a1", "name": "A1", "matches": ["A1", "A-1"], "kind": "inkjetTray", "method": "inkjet", "dotsPerInch": 600, "sides": 2,
            "cards": ["cr80", "cr79"], "margin": 1.5, "driver": "d", "evidence": "printed", "notes": ["Three."] },
            { "id": "z2", "name": "Zenith Z2", "brand": "Zenith", "matches": ["Z2"], "sidesVary": true }] }
        """#)
        #expect(maker.usbVendors == [0x0C1F, 0x0A27])
        #expect(maker.alsoMakesOtherPrinters)
        let driver = maker.drivers[0], model = maker.models[0]
        #expect(driver.page?.absoluteString == "https://example.com/drivers")
        #expect(driver.architectures == [.arm64, .x86_64])
        #expect(driver.reportsSupplies == false && driver.notes == ["One.", "Two."])
        #expect(maker.models[1].brand == "Zenith" && maker.models[1].sidesVary && maker.models[1].sides == 1)
        #expect(model.brand == nil && !model.sidesVary)
        #expect(driver.resin?.threshold == 55 && driver.resin?.lift == 64)
        #expect(driver.settings.map(\.role) == [.ribbon, .black, .backCoat, .track1])
        #expect(driver.settings[0].choices[0].also == ["Grade": "Best"] && driver.settings[0].choices[0].back == [])
        #expect(driver.settings[2].choices[0].bare == [.magneticStripe])
        #expect(model.kind == .inkjetTray && model.method == .inkjet && model.margin == 1.5 && model.evidence == .printed)
    }

    @Test func writesWhatItReads() throws {
        for maker in PrinterCatalog.standard.makers {
            #expect(try PrinterCatalog.readMaker(JSONEncoder().encode(maker), file: "\(maker.id).json") == maker)
        }
    }

    @Test(arguments: [
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "modles": [] }"#,
         "acme.json, modles: isn’t one of the properties here: alsoMakesOtherPrinters, direct, drivers, id, matches, models, name, usbVendors"),
        (#"{ "id": "acme", "matches": ["Acme"] }"#, "acme.json, name: is missing"),
        (#"{ "id": "acme", "name": "Acme", "matches": [] }"#, "acme.json, matches: is missing or empty"),
        (#"{ "id": "acme", "name": "Acme", "matches": "Acme" }"#, "acme.json, matches: should be a list in brackets"),
        (#"{ "id": "other", "name": "Acme", "matches": ["Acme"] }"#, "acme.json, id: should be the file’s name, not “other”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "usbVendors": ["0C1F"] }"#, "acme.json, usbVendors: should be written like “0x0C1F”, not “0C1F”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "usbVendors": ["0x-1"] }"#, "acme.json, usbVendors: should be written like “0x0C1F”, not “0x-1”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "usbVendors": [3103] }"#, "acme.json, usbVendors › number 1: should be text in quotes"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "models": [{ "id": "a1", "name": "A1", "matches": ["A1"] }, { "id": "a2", "name": "A2", "matches": ["A2"], "sides": 3 }] }"#,
         "acme.json, models › a2 › sides: should be from 1 to 2, not 3"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "models": [{ "id": "a1", "name": "A1", "matches": ["A1"], "sides": 2, "sidesVary": true }] }"#,
         "acme.json, models › a1 › sidesVary: is for a printer whose “sides” is 1, or left out"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "models": [{ "id": "a1", "name": "A1", "matches": ["A1"], "dotsPerInch": 1e300 }] }"#,
         "acme.json, models › a1 › dotsPerInch: should be from 100 to 2400, not 1e+300"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "models": [{ "name": "A1", "matches": ["A1"] }] }"#, "acme.json, models › number 1 › id: is missing"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "models": [{ "id": "a1", "name": "A1", "matches": ["A1"], "method": "laser" }] }"#,
         "acme.json, models › a1 › method: should be dyeSublimation, retransfer, resin, rewritable, inkjet, not “laser”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "D", "page": "http://example.com" }] }"#,
         "acme.json, drivers › d › page: should be a web address that starts with https://, not “http://example.com”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "D", "resin": { "threshold": 255 } }] }"#,
         "acme.json, drivers › d › resin › threshold: should be from 0 to 254, not 255"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "D", "maximumSystem": "Sonoma" }] }"#,
         "acme.json, drivers › d › maximumSystem: should be a macOS version like “15” or “15.4”, not “Sonoma”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "D", "settings": [{ "role": "ribon", "keyword": "R" }] }] }"#,
         "acme.json, drivers › d › settings › ribon › role: should be ribbon, backColors, ribbonGrade, black, frontCoat, backCoat, quality, watermark, tray, material, track1, track2, track3, not “ribon”"),
        (#"{ "id": "acme", "name": "Acme", "matches": ["Acme"], "drivers": [{ "id": "d", "name": "D", "settings": [{ "role": "ribbon", "keyword": "R", "choices": [{ "id": "K", "title": "Black", "front": ["black"] }] }] }] }"#,
         "acme.json, drivers › d › settings › ribbon › choices › K › front: should be color, resinBlack, dyeBlack, overlay, uv, metallic, not “black”"),
    ])
    func saysWhatIsWrong(file: String, says: String) {
        #expect(mistake(file) == says)
    }

    @Test func saysWhereJSONIsBroken() {
        #expect(mistake("{ \"id\": \"acme\",\n  \"name\" \"Acme\" }").hasPrefix("acme.json: isn’t written as JSON: "))
        #expect(mistake("").hasPrefix("acme.json: isn’t written as JSON"))
        #expect(mistake("[]").hasPrefix("acme.json: should be"))
        #expect(mistake(String(repeating: " ", count: CatalogLimits.fileSize + 1)) == "acme.json: is too large")
        #expect(mistake(String(repeating: "[", count: 100_000)).hasPrefix("acme.json: "))
    }

    /// A file with a mistake leaves its maker out, and the rest are read.
    @Test func leavesOutAFileWithAMistake() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dogtags-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{ "id": "good", "name": "Good", "matches": ["Good"] }"#.utf8).write(to: folder.appendingPathComponent("good.json"))
        try Data(#"{ "id": "bad", "name": "Bad" }"#.utf8).write(to: folder.appendingPathComponent("bad.json"))
        try Data("Read me".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let (makers, mistakes) = PrinterCatalog.read(folder: folder)
        #expect(makers.map(\.id) == ["good"])
        #expect(mistakes.map(\.description) == ["bad.json, matches: is missing or empty"])
        #expect(PrinterCatalog.read(folder: folder.appendingPathComponent("nowhere")).makers.isEmpty)
    }

    @Test func damagedFilesNeverTrap() throws {
        let folder = try #require(PrinterCatalog.standardFolder)
        let good = try Data(contentsOf: folder.appendingPathComponent("idp.json"))
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var data = good
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let at = Int.random(in: 0..<data.count, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0: data[at] = UInt8.random(in: 0...255, using: &random)
                case 1: data.removeSubrange(at..<min(at + 9, data.count))
                default: data.insert(contentsOf: "9e99,-1".utf8, at: at)
                }
            }
            _ = try? PrinterCatalog.readMaker(data, file: "idp.json")
        }
    }
}

struct PrinterMatchingTests {
    private let catalog = PrinterCatalog(makers: [
        PrinterMaker(id: "idp", name: "IDP", matches: ["IDP"], drivers: [PrinterDriver(id: "smart51", name: "SMART")], models: [
            PrinterModel(id: "smart-21", name: "SMART-21", matches: ["SMART-21"], driver: "smart51"),
            PrinterModel(id: "smart-21s", name: "SMART-21S", matches: ["SMART-21S"], driver: "gone"),
        ]),
        PrinterMaker(id: "magicard", name: "Magicard", matches: ["Magicard"], usbVendors: [0x0C1F], models: [
            PrinterModel(id: "300", name: "Magicard 300", matches: ["Magicard 300"]),
            PrinterModel(id: "enduro", name: "Enduro", matches: ["Enduro"]),
            PrinterModel(id: "enduro-plus", name: "Enduro+", matches: ["Enduro+", "Enduro Plus"]),
            PrinterModel(id: "northwind-pro", name: "Northwind Badges Pro", matches: ["Pro"], brand: "Northwind Badges"),
        ]),
        PrinterMaker(id: "epson", name: "Epson", matches: ["EPSON"], usbVendors: [0x04B8], models: [
            PrinterModel(id: "l8050", name: "L8050", matches: ["L8050"], kind: .inkjetTray),
        ], alsoMakesOtherPrinters: true),
    ])

    private func model(_ manufacturer: String?, _ model: String?, address: String? = nil, usb: Int? = nil) -> String? {
        catalog.match(PrinterIdentity(manufacturer: manufacturer, model: model, address: address, usbVendor: usb)).map { "\($0.maker.id)/\($0.model?.id ?? "-")" }
    }

    @Test func findsWholeWordsHoweverTheyAreWritten() {
        #expect(model("IDP", "SMART-21") == "idp/smart-21")
        #expect(model("idp", "smart 21 card printer") == "idp/smart-21")
        #expect(model("IDP", "IDP_SMART_21_Printer") == "idp/smart-21")
        #expect(model("IDP", "SMART-215") == "idp/-")
        #expect(model("IDP", "OUTSMART-21") == "idp/-")
        #expect(model("IDP", "21 SMART") == "idp/-")
    }

    @Test func theLongestNameWins() {
        #expect(model("IDP", "SMART-21S and SMART-21") == "idp/smart-21s")
        #expect(model("Magicard", "Enduro+") == "magicard/enduro-plus")
        #expect(model("Magicard", "Enduro") == "magicard/enduro")
        #expect(model("Magicard", "Enduro Plus v2") == "magicard/enduro-plus")
    }

    @Test func goesByTheAddressAndTheUSBVendor() {
        #expect(model("Generic", "Generic PCL Laser Printer", address: "usb://IDP/SMART-21%20Printer?serial=300") == "idp/smart-21")
        #expect(model(nil, nil, address: "usb://Magicard/300?serial=1") == "magicard/300")
        #expect(model(nil, nil, address: "dnssd://Magicard%20300._pdl-datastream._tcp.local./?uuid=1") == "magicard/300")
        #expect(model(nil, "Enduro", usb: 0x0C1F) == "magicard/enduro")
        #expect(model(nil, nil, usb: 0x0C1F) == "magicard/-")
        #expect(model(nil, "Enduro") == nil)
        #expect(model(nil, nil, address: "usb://%ZZ/%") == nil)
        #expect(model(nil, nil, address: "://") == nil && model(nil, nil) == nil && model("", "") == nil)
    }

    /// A maker's name isn't enough when it's inside another word, or when a bare number could be anything.
    @Test func isNotFooledByParts() {
        #expect(model("IDPrint", "SMART-21") == nil)
        #expect(model("Magicard", "Card printer, 300 dpi") == "magicard/-")
        #expect(model("Other", "SMART-21") == nil)
    }

    @Test func rebadgedPrintersAreFoundUnderTheirOwnName() {
        #expect(model("Northwind Badges", "Pro") == "magicard/northwind-pro")
        #expect(model(nil, nil, address: "usb://Northwind%20Badges/Pro?serial=1") == "magicard/northwind-pro")
        #expect(model("Magicard", "Northwind Badges Pro") == "magicard/northwind-pro")
        #expect(model(nil, "Pro", usb: 0x0C1F) == "magicard/northwind-pro")
        // The name on it says nothing of its other printers, nor the maker's of a printer called the same.
        #expect(model("Northwind Badges", "Enduro") == nil && model("Magicard", "Pro") == "magicard/-")
    }

    @Test func othersOfAGeneralMakerAreLeftAlone() {
        #expect(model("EPSON", "L8050 Series") == "epson/l8050")
        #expect(model("EPSON", "XP-4200 Series") == nil)
        #expect(model(nil, nil, usb: 0x04B8) == nil)
    }

    @Test func givesTheModelsDriver() {
        #expect(catalog.match(PrinterIdentity(manufacturer: "IDP", model: "SMART-21"))?.driver?.id == "smart51")
        #expect(catalog.match(PrinterIdentity(manufacturer: "IDP", model: "SMART-21S"))?.driver == nil)
    }

    @Test func longNamesAreCutShort() {
        let long = String(repeating: "SMART-2 ", count: 500_000)
        #expect(model("IDP", long, address: "usb://" + long) == "idp/-")
    }
}
