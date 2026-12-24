import CoreGraphics
import Foundation
@testable import DogTagsKit

/// An invented card printer: its driver's description as a PPD file, and what a catalog might say of it.
enum PrinterSamples {
    static let ppd = """
    *PPD-Adobe: "4.3"
    *% An invented driver, for tests: "
    *FormatVersion: "4.3"
    *FileVersion: "2.10.4"
    *LanguageVersion: English
    *LanguageEncoding: ISOLatin1
    *Product: "(Acme Badger 5)"
    *Manufacturer: "Acme"
    *ModelName: "Acme Badger 5"
    *ShortNickName: "Badger 5"
    *NickName: "Acme Badger 5 Card Printer, 2.10"
    *1284DeviceID: "MANUFACTURER:Acme; MODEL:Badger 5; COMMAND SET:RAW,ACL; CLS:PRINTER;"
    *ColorDevice: True
    *cupsFilter: "application/vnd.cups-raster 100 rastertobadger"
    *cupsFilter: "application/vnd.cups-command 100 commandtobadger"
    *cupsICCProfile Fine../Fine Ribbon: "/Library/Printers/Acme/fine.icm"
    *cupsICCProfile Plain../Plain Ribbon: "/Library/Printers/Acme/plain.icm"
    *APDialogExtension: "/Library/Printers/Acme/Badger Panel.plugin"
    *APPrinterIconPath: "/Library/Printers/Acme/Badger.icns"
    *HWMargins: 3 3 3 3
    *OpenUI *PageSize/Card Size: PickOne
    *OrderDependency: 10 AnySetup *PageSize
    *DefaultPageSize: CR80
    *PageSize CR80/Standard Card: "<</PageSize[153 243]/ImagingBBox null>>setpagedevice"
    *PageSize CR79/Smaller Card: "<</PageSize[148 238]
      /ImagingBBox null>>
    setpagedevice"
    *End
    *CloseUI: *PageSize
    *OpenUI *PageRegion: PickOne
    *DefaultPageRegion: CR80
    *PageRegion CR80: "<</PageSize[153 243]>>setpagedevice"
    *CloseUI: *PageRegion
    *DefaultImageableArea: CR80
    *ImageableArea CR80/Standard Card: "0 0 153 243"
    *DefaultPaperDimension: CR80
    *PaperDimension CR80/Standard Card: "153 243"
    *PaperDimension CR79/Smaller Card: "148 238"
    *DefaultResolution: 300dpi
    *OpenGroup: Badge/Badge Printing
    *OpenUI *BadgeRibbon/Ribbon: PickOne
    *DefaultBadgeRibbon: YMCKO
    *BadgeRibbon None/No Ribbon: ""
    *BadgeRibbon YMCKO/Color Ribbon: ""
    *BadgeRibbon KO/Black Ribbon: ""
    *CloseUI: *BadgeRibbon
    *OpenUI *BadgeCoat/Clear Coat: Boolean
    *DefaultBadgeCoat: True
    *BadgeCoat True/On: ""
    *BadgeCoat False/Off: ""
    *CloseUI: *BadgeCoat
    *CloseGroup: Badge
    *UIConstraints: *BadgeRibbon None *BadgeCoat True
    *UIConstraints: *BadgeCoat True *BadgeRibbon None
    *UIConstraints: *BadgeRibbon None *BadgeCoat True
    *UIConstraints: *PageSize CR79 *BadgeCoat
    *UIConstraints: *PageRegion CR79 *BadgeCoat
    """

    static func description(_ ppd: String = ppd) throws -> PrinterDescription { try PrinterDescription(ppd: Data(ppd.utf8)) }

    /// A description with nothing in it but these lines.
    static func description(lines: String...) throws -> PrinterDescription {
        try description("*PPD-Adobe: \"4.3\"\n" + lines.joined(separator: "\n") + "\n")
    }

    static let page = URL(string: "https://example.com/badger/driver")!

    static func driver(_ change: (inout PrinterDriver) -> Void = { _ in }) -> PrinterDriver {
        var driver = PrinterDriver(id: "badger", name: "Acme Badger", page: page, version: "2.10", architectures: [.arm64, .x86_64], evidence: .printed,
                                   settings: [DriverSetting(role: .ribbon, keyword: "BadgeRibbon")])
        change(&driver)
        return driver
    }

    static func match(driver: PrinterDriver? = driver(), _ change: (inout PrinterModel) -> Void = { _ in }) -> CatalogMatch {
        var model = PrinterModel(id: "badger-5", name: "Badger 5", matches: ["Badger 5"], driver: driver?.id, evidence: .printed)
        change(&model)
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], drivers: driver.map { [$0] } ?? [], models: [model])
        return CatalogMatch(maker: maker, model: model, driver: driver)
    }

    /// The invented printer, plugged in, set up and in order.
    static func report(_ change: (inout PrinterReport) -> Void = { _ in }) throws -> PrinterReport {
        let description = try description(), address = "usb://Acme/Badger%205?serial=0001"
        var report = PrinterReport(name: "Acme Badger 5", queue: "Acme_Badger_5", address: address, identity: PrinterIdentity(description, address: address),
                                   description: description)
        report.isConnected = true
        for file in description.programs + description.files { report.access[file] = .readable }
        for program in description.programs { report.architectures[program] = [.arm64, .x86_64] }
        change(&report)
        return report
    }

    static let host = PrinterHost(system: [27, 3], hasRosetta: true)
}
