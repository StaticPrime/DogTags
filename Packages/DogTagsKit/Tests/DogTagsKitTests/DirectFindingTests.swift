import Foundation
import Testing
@testable import DogTagsKit

/// Addresses as people type them.
struct PrinterAddressTests {
    @Test(arguments: [
        ("192.168.1.40", "192.168.1.40", 9100), ("  192.168.1.40:9101\n", "192.168.1.40", 9101), ("printer.local", "printer.local", 9100),
        ("Front-Desk.local:515", "front-desk.local", 515), ("printer", "printer", 9100), ("card_printer.example.org.", "card_printer.example.org.", 9100),
        ("fe80::1", "fe80::1", 9100), ("fe80::1%en0", "fe80::1%en0", 9100), ("[fe80::1%en0]:9100", "fe80::1%en0", 9100), ("[::1]:9200", "::1", 9200), ("::1", "::1", 9100),
        ("socket://192.168.1.40:9102/", "192.168.1.40", 9102), ("http://192.168.1.40:8080/index.html?a=b", "192.168.1.40", 9100), ("https://printer.local/", "printer.local", 9100),
        ("192.168.1.40/", "192.168.1.40", 9100), ("3com.local", "3com.local", 9100), ("127.0.0.1:1", "127.0.0.1", 1), ("printer.local:65535", "printer.local", 65535),
    ]) func reads(typed: String, host: String, port: Int) throws {
        let address = try #require(PrinterAddress(typed: typed))
        #expect(address.host == host && Int(address.port) == port)
        #expect(PrinterAddress(typed: address.text) == address, "what's shown can be typed again")
    }

    @Test(arguments: ["", "   ", "192.168.1", "192.168.1.400", "1.2.3.4.5", "192.168.1.40:0", "192.168.1.40:70000", "192.168.1.40:", "192.168.1.40:91a", "printer .local", "-printer", "printer-",
                      "a..b", ".", ":9100", "[fe80::1", "[fe80::1]x", "[printer]:9100", "fe80:::1", "fe80::1%", "fe80::1%../..", "prin\u{0}ter", "prínter.local", "http://", "[]", "%en0", "300.1.1.1",
                      "user@printer", String(repeating: "a", count: 64), String(repeating: "a.", count: 200), String(repeating: "1", count: 100_000)])
    func refuses(typed: String) { #expect(PrinterAddress(typed: typed) == nil) }

    @Test func knowsThisMac() {
        #expect(["localhost", "127.0.0.1", "127.9.9.9:9200", "::1", "[::1]:9200", "LOCALHOST"].allSatisfy { PrinterAddress(typed: $0)?.isThisMac == true })
        #expect(["192.168.1.40", "127.0.0.1.example.org", "127.example.org", "10.0.0.1", "fe80::1"].allSatisfy { PrinterAddress(typed: $0)?.isThisMac == false })
        #expect(PrinterAddress(host: "fe80::1", port: 1).text == "[fe80::1]:1" && PrinterAddress(host: "a.local").text == "a.local")
    }
}

/// Telling printers DogTags drives itself, and telling when two ways lead to the same one.
struct DirectFindingTests {
    /// A maker whose names and numbers are invented.
    static let catalog: PrinterCatalog = {
        func model(_ id: String, _ matches: [String], _ products: [Int]?, brand: String? = nil) -> PrinterModel {
            PrinterModel(id: id, name: id.capitalized, matches: matches, brand: brand, direct: products.map { DirectSupport(driver: "own", usbProducts: $0) })
        }
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], usbVendors: [0x1234],
                                 models: [model("roadster", ["Roadster"], [0x10]), model("roadster-plus", ["Roadster+"], [0x11]), model("bird", ["Bird"], []),
                                          model("twin", ["Twin"], [0x10]), model("closed", ["Closed"], nil), model("resold", ["Runner"], [0x12], brand: "Brandy")],
                                 direct: [PrinterDriver(id: "own", name: "Own", language: .magicard)])
        return PrinterCatalog(makers: [maker, PrinterMaker(id: "other", name: "Other", matches: ["Other"], usbVendors: [0x9999], models: [model("roadster", ["Roadster"], nil)])])
    }()

    /// The catalog as it is has no product numbers for Magicard, since no source is sure of them: a name has to tell.
    @Test func aCatalogWithNoNumbersGoesByMakerAndName() throws {
        let magicard = try #require(PrinterCatalog.standard.makers.first { $0.id == "magicard" }), vendor = try #require(magicard.usbVendors.first)
        let direct = magicard.models.compactMap(\.direct)
        #expect(direct.count > 50 && direct.allSatisfy { $0.usbProducts.isEmpty })
        func found(_ name: String, _ maker: String = "", vendor: Int, product: Int = 0) -> String? {
            PrinterCatalog.standard.direct(vendor: vendor, product: product, name: name, makerName: maker)?.model.id
        }
        #expect(found("Magicard Enduro", vendor: vendor) == "enduro" && found("Rio Pro 360", "Magicard", vendor: vendor) == "rio-pro-360" && found("Magicard 600", vendor: vendor) == "magicard-600")
        // No number stands for one, and a name that says nothing doesn't either.
        for product in [0, 1, 0x3000, 0xFFFF] { #expect(found("USB Printer", vendor: vendor, product: product) == nil && found("", vendor: vendor, product: product) == nil) }
        // Another maker's number isn't Magicard's, whatever the device calls itself.
        #expect(found("Magicard Enduro", "Magicard", vendor: 0x05AC) == nil && found("Enduro", "Magicard", vendor: 0) == nil)
        for maker in PrinterCatalog.standard.makers where maker.id != "magicard" {
            for other in maker.usbVendors where !magicard.usbVendors.contains(other) { #expect(found("Enduro", vendor: other) == nil && found("", vendor: other) == nil) }
        }
        // One that DogTags doesn't print to by itself stays with its maker's driver.
        for model in magicard.models where model.direct == nil { #expect(found(model.matches.first ?? model.name, "Magicard", vendor: vendor) == nil, "\(model.id)") }
    }

    @Test func findsWhatsPluggedIn() {
        func found(_ product: Int, _ name: String, _ maker: String = "Acme", vendor: Int = 0x1234) -> String? { Self.catalog.direct(vendor: vendor, product: product, name: name, makerName: maker)?.model.id }
        #expect(found(0x10, "Acme Roadster") == "roadster" && found(0x11, "Roadster+ Printer") == "roadster-plus")
        #expect(found(0x10, "Twin") == "twin", "its name tells two with one number apart")
        #expect(found(0x77, "Bird 2000") == "bird", "it's found by name when its number isn't known")
        #expect(found(0x10, "Card Printer") == "roadster" && found(0x10, "", "") == "roadster", "and by number when its name says nothing")
        #expect(found(0x10, "Closed") == nil, "one that DogTags doesn't drive isn't taken for another by its number")
        #expect(found(0x55, "Card Printer") == nil && found(0x10, "Acme Roadster", vendor: 0x5678) == nil && found(0x10, "Roadster", "Other", vendor: 0x9999) == nil)
        #expect(found(0x12, "Brandy Runner", "") == "resold")
        #expect(Self.catalog.direct(vendor: 0x1234, product: 0x10, name: "Roadster")?.isNamed == true && Self.catalog.direct(vendor: 0x1234, product: 0x10, name: "x")?.isNamed == false)
        _ = found(Int.max, String(repeating: "Roadster ", count: 100_000))
    }

    @Test func findsWhatAnnouncesItself() {
        func found(_ name: String, _ details: [String: String] = [:]) -> String? { Self.catalog.direct(announced: name, details: details)?.model.id }
        #expect(found("Front Desk", ["usb_MFG": "Acme", "usb_MDL": "Roadster+"]) == "roadster-plus")
        #expect(found("Front Desk", ["USB_mfg": "Acme", "usb_mdl": "Bird"]) == "bird")
        #expect(found("Front Desk", ["ty": "Acme Roadster"]) == "roadster" && found("Front Desk", ["product": "(Acme Bird)"]) == "bird")
        #expect(found("Acme Roadster [12:34]") == "roadster")
        #expect(found("Acme Bird", ["ty": "Acme Roadster"]) == "roadster", "what it is comes before what somebody called it")
        #expect(found("Acme Bird", ["ty": "Acme Closed"]) == nil)
        #expect(found("Front Desk") == nil && found("Roadster") == nil && found("", ["ty": ""]) == nil)
    }

    @Test func tellsTheSamePrinterFromAnother() {
        let plugged = PrinterTraces(pluggedModel: "roadster", serial: "A 1"), nameless = PrinterTraces(pluggedModel: "roadster", serial: "")
        func queue(_ address: String, _ model: String = "roadster") -> PrinterTraces { PrinterTraces(queueAddress: address, model: model) }
        #expect(queue("usb://Acme/Roadster?serial=A%201").isSamePrinter(as: plugged))
        #expect(queue("usb://Acme/Roadster?location=1&serial=A%201").isSamePrinter(as: plugged))
        #expect(!queue("usb://Acme/Roadster?serial=A2").isSamePrinter(as: plugged))
        #expect(queue("usb://Acme/Roadster").isSamePrinter(as: plugged) && queue("usb://Acme/Roadster?serial=A2").isSamePrinter(as: nameless))
        #expect(!queue("usb://Acme/Bird", "bird").isSamePrinter(as: plugged))
        #expect(!queue("socket://192.168.1.40").isSamePrinter(as: plugged))

        let typed = PrinterTraces(hosts: ["Printer.local."]), announced = PrinterTraces(announcedName: "Front Desk", claiming: ["printer.local"])
        #expect(typed.isSamePrinter(as: announced) && queue("socket://PRINTER.local:9100/").isSamePrinter(as: typed) && queue("ipp://me@printer.local/ipp").isSamePrinter(as: typed))
        #expect(queue("dnssd://Front%20Desk._pdl-datastream._tcp.local./?bidi").isSamePrinter(as: announced))
        #expect(!queue("dnssd://Back%20Desk._pdl-datastream._tcp.local./").isSamePrinter(as: announced) && !queue("lpd://192.168.1.41/queue").isSamePrinter(as: typed))
        #expect(!PrinterTraces().isSamePrinter(as: PrinterTraces()), "nothing known isn't the same as nothing known")
        for address in ["", "://", "usb://", "usb://?serial", "dnssd://", "dnssd://%ZZ._x", "x://%%%", "socket://[", String(repeating: "usb://?&", count: 10_000)] { #expect(!queue(address).isSamePrinter(as: typed)) }
    }

    /// Anything on the network can announce that it's at any address.
    @Test func sayingWhereItIsDoesntTakeAnothersPlace() {
        let claiming = PrinterTraces(announcedName: "Front Desk", claiming: ["192.168.1.40"]), queue = PrinterTraces(queueAddress: "socket://192.168.1.40:9100", model: "roadster")
        let typed = PrinterTraces(hosts: ["192.168.1.40"])
        #expect(!claiming.isSamePrinter(as: queue) && !claiming.isSamePrinter(as: typed), "a stranger isn't taken for somebody's own printer")
        #expect(typed.isSamePrinter(as: claiming), "it can only give up its own place")
        #expect(!claiming.isSamePrinter(as: PrinterTraces(announcedName: "Back Desk", claiming: ["192.168.1.40"])), "nor hide another that announces itself")
    }

    /// A box that puts several printers on the network has a port for each.
    @Test func twoPortsOfOneBoxAreTwoPrinters() {
        func queue(_ address: String) -> PrinterTraces { PrinterTraces(queueAddress: address, model: "roadster") }
        #expect(!queue("socket://box.local:9100").isSamePrinter(as: queue("socket://box.local:9101")))
        #expect(queue("socket://box.local").isSamePrinter(as: queue("socket://BOX.local:9100/")) && queue("socket://box.local:9101").isSamePrinter(as: queue("socket://box.local:9101")))
        #expect(queue("socket://box.local:9101").isSamePrinter(as: queue("ipp://box.local:631/ipp")), "another way of printing has a port of its own, which tells nothing")
    }

    @Test func picksTheSettingThatAnswers() {
        func setting(_ number: UInt8, _ way: UInt8, kind: UInt8 = 7) -> USBPrinterSetting { USBPrinterSetting(number: number, kind: kind, way: way) }
        #expect(USBPrinterSetting.best(of: [setting(0, 1), setting(1, 2), setting(2, 4)]) == setting(1, 2))
        #expect(USBPrinterSetting.best(of: [setting(0, 4), setting(1, 1)]) == setting(1, 1))
        #expect(USBPrinterSetting.best(of: [setting(0, 4), setting(1, 3), setting(2, 2, kind: 255)]) == nil && USBPrinterSetting.best(of: []) == nil)
    }
}
