#if DEBUG
import AppKit
import CoreGraphics
import DogTagsKit

/// Invented printers for Printer Doctor's check and pictures: a card printer by a maker that doesn't exist, in every state there's
/// something to say about, and an office printer.
enum DoctorSamples {
    /// One printer in one state, and what has to be said about it.
    struct Case {
        let name: String
        /// The ids of what's found, worst first.
        let findings: [String]
        let status: String
        let printer: PrinterRegistry.Printer
        var host = DoctorSamples.host
    }

    static let host = PrinterHost(system: [27, 3], hasRosetta: true)
    static let page = URL(string: "https://example.com/badger/driver")!
    static let folder = "/Library/Printers/Acme"

    static let ribbons = [
        DriverChoice(id: "YMCKO", title: "Color, black and clear coat (YMCKO)", front: [.color, .resinBlack, .overlay], back: []),
        DriverChoice(id: "YMCKOK", title: "Color, with a black back (YMCKOK)", front: [.color, .resinBlack, .overlay], back: [.resinBlack]),
        DriverChoice(id: "KO", title: "Black and clear coat (KO)", front: [.resinBlack, .overlay], back: [.resinBlack, .overlay]),
    ]

    static func driver(_ change: (inout PrinterDriver) -> Void = { _ in }) -> PrinterDriver {
        var driver = PrinterDriver(id: "badger", name: "Acme Badger 5 and 7", page: page, version: "2.10", architectures: [.arm64, .x86_64], minimumSystem: "13", maximumSystem: "27",
                                   evidence: .driver, settings: [DriverSetting(role: .ribbon, keyword: "BadgeRibbon", choices: ribbons), DriverSetting(role: .track1, keyword: "Track1")])
        change(&driver)
        return driver
    }

    static func match(driver: PrinterDriver? = driver(), _ change: (inout PrinterModel) -> Void = { _ in }) -> CatalogMatch {
        var model = PrinterModel(id: "badger-5", name: "Badger 5", matches: ["Badger 5"], sides: 2, cards: ["cr80", "cr79"], driver: driver?.id, evidence: .driver)
        change(&model)
        let maker = PrinterMaker(id: "acme", name: "Acme", matches: ["Acme"], usbVendors: [0xFFF0], drivers: driver.map { [$0] } ?? [], models: [model])
        return CatalogMatch(maker: maker, model: model, driver: driver)
    }

    static let catalog = PrinterCatalog(makers: [match().maker])

    static func description() -> PrinterDescription {
        var description = PrinterDescription()
        description.manufacturer = "Acme"
        description.modelName = "Acme Badger 5"
        description.nickName = "Acme Badger 5 Card Printer"
        description.version = "2.10.4"
        description.defaultResolution = "300dpi"
        description.options = [.init(keyword: "BadgeRibbon", title: "Ribbon", defaultChoice: "YMCKO", choices: ribbons.map { .init(id: $0.id, title: $0.title) })]
        description.papers = [.init(id: "CR80", title: "Standard Card", size: CGSize(width: 153, height: 243)), .init(id: "CR79", title: "Smaller Card", size: CGSize(width: 148, height: 238))]
        description.defaultPaper = "CR80"
        description.programs = ["rastertobadger", "commandtobadger"]
        description.files = ["\(folder)/fine.icm", "\(folder)/Badger Panel.plugin"]
        description.colorProfiles = ["\(folder)/fine.icm"]
        return description
    }

    /// The card printer, set up and in order but for `change`. `match` nil is a printer DogTags doesn't know.
    static func printer(_ name: String = "Acme Badger 5", match: CatalogMatch? = match(), _ change: (inout PrinterReport) -> Void = { _ in }) -> PrinterRegistry.Printer {
        let description = description(), address = "usb://Acme/Badger%205?serial=B5-000417"
        var report = PrinterReport(name: name, queue: name.replacingOccurrences(of: " ", with: "_"), address: address, identity: PrinterIdentity(description, address: address),
                                   description: description)
        report.isConnected = true
        for program in description.programs {
            report.access[PrinterScout.programPath(program)] = .readable
            report.architectures[PrinterScout.programPath(program)] = [.arm64, .x86_64]
        }
        for file in description.files { report.access[file] = .readable }
        change(&report)
        var settings: [PrinterProfile.Setting] = []
        if let driver = match?.driver, report.description?.option("BadgeRibbon") != nil {
            settings = driver.settings.map { .init(role: $0.role, keyword: $0.keyword, choices: $0.choices, defaultChoice: $0.choices.first?.id) }
        }
        return .init(report: report, profile: PrinterProfile(name: name, match: match, description: report.description, settings: settings))
    }

    /// The card printer plugged in and nothing more.
    static func plugged(match: CatalogMatch? = match(), hasDriver: Bool = false) -> PrinterRegistry.Printer {
        var report = PrinterReport(name: "Acme Badger 5", identity: PrinterIdentity(manufacturer: "Acme", model: "Badger 5", usbVendor: 0xFFF0))
        report.isConnected = true
        if hasDriver { report.description = description() }
        return .init(report: report, profile: PrinterProfile(name: report.name, match: match, description: report.description))
    }

    /// An office printer that prints with macOS's own driver.
    static func office(_ change: (inout PrinterReport) -> Void = { _ in }) -> PrinterRegistry.Printer {
        var description = PrinterDescription()
        description.manufacturer = "Bolt"
        description.nickName = "Bolt OfficeJet 90 Series-AirPrint"
        description.version = "1.4"
        description.isAirPrint = true
        description.defaultResolution = "600x1200dpi"
        description.papers = [.init(id: "Letter", title: "US Letter", size: CGSize(width: 612, height: 792))]
        description.defaultPaper = "Letter"
        return printer("Front Desk Printer", match: nil) { report in
            report.description = description
            report.address = "ipps://front-desk.example.com:631/ipp/print"
            report.identity = PrinterIdentity(description, address: report.address)
            report.isConnected = nil
            report.isDefault = true
            report.access = [:]
            report.architectures = [:]
            change(&report)
        }
    }

    // MARK: Every state

    /// Something wrong with the card printer for each thing the diagnosis can find.
    static var cases: [Case] {
        let intel = [Set<PrinterDriver.Architecture>.Element.x86_64], raster = PrinterScout.programPath("rastertobadger")
        func reason(_ name: String, _ reason: String, _ id: String, _ status: String) -> Case {
            Case(name: name, findings: [id], status: status, printer: printer { $0.reasons = [reason] })
        }
        var maker = match()
        maker.model = nil
        maker.driver = nil
        return [
            Case(name: "ready", findings: ["ready"], status: "Ready", printer: printer()),
            Case(name: "notes", findings: ["driver.note.1", "model.note.1", "ready"], status: "Ready",
                 printer: printer(match: match(driver: driver { $0.notes = ["Its fine setting takes twice as long."] }) { $0.notes = ["It takes cards from 0.5 to 1 mm thick."] })),
            // Setting it up
            Case(name: "plugged", findings: ["driver.missing"], status: "Needs a driver", printer: plugged()),
            Case(name: "plugged, unknown model", findings: ["driver.missing"], status: "Needs a driver", printer: plugged(match: maker)),
            Case(name: "plugged, no driver", findings: ["driver.notForMac"], status: "No Mac driver", printer: plugged(match: match(driver: nil))),
            Case(name: "not added", findings: ["queue.none"], status: "Not added", printer: plugged(hasDriver: true)),
            Case(name: "generic", findings: ["driver.generic"], status: "Wrong driver", printer: printer { $0.description = generic }),
            Case(name: "other driver", findings: ["driver.other"], status: "Needs attention", printer: printer { $0.description?.options = [] }),
            Case(name: "unread driver", findings: ["driver.unread"], status: "Needs attention", printer: printer { $0.description = nil }),
            Case(name: "unknown", findings: ["model.unknown", "ready"], status: "Ready", printer: printer(match: nil)),
            Case(name: "scanner", findings: ["queue.scannerOnly"], status: "Only a scanner", printer: office { $0.description?.isScannerOnly = true }),
            // Its driver
            Case(name: "Rosetta missing", findings: ["driver.intelOnly"], status: "Needs Rosetta", printer: printer { $0.architectures[raster] = Set(intel) },
                 host: PrinterHost(system: [27, 3], hasRosetta: false)),
            Case(name: "Intel driver", findings: ["driver.intelOnly"], status: "Needs attention", printer: printer { $0.architectures[raster] = Set(intel) }),
            Case(name: "Intel driver on macOS 28", findings: ["driver.intelOnly"], status: "Driver can’t run",
                 printer: printer(match: match(driver: driver { $0.maximumSystem = "28" })) { $0.architectures[raster] = Set(intel) }, host: PrinterHost(system: [28, 0], hasRosetta: false)),
            Case(name: "newer macOS", findings: ["driver.systemNewer"], status: "Needs attention", printer: printer(match: match(driver: driver { $0.maximumSystem = "15" }))),
            Case(name: "older macOS", findings: ["driver.systemOlder"], status: "Needs attention", printer: printer(match: match(driver: driver { $0.minimumSystem = "27.4" }))),
            Case(name: "another version", findings: ["driver.version", "ready"], status: "Ready", printer: printer(match: match(driver: driver { $0.version = "3" }))),
            Case(name: "missing program", findings: ["driver.programsMissing"], status: "Driver incomplete", printer: printer { $0.access[raster] = .missing }),
            Case(name: "closed program", findings: ["driver.programsBlocked"], status: "Driver can’t run", printer: printer {
                $0.description?.programs = ["\(folder)/rastertobadger"]
                $0.access["\(folder)/rastertobadger"] = .unreadable
            }),
            reason("unsafe program", "cups-insecure-filter-warning", "driver.programsUnsafe", "Driver can’t run"),
            Case(name: "closed profiles", findings: ["driver.filesBlocked"], status: "Needs attention", printer: printer { for file in description().files { $0.access[file] = .unreadable } }),
            Case(name: "missing profiles", findings: ["driver.filesMissing"], status: "Needs attention", printer: printer { $0.access["\(folder)/fine.icm"] = .missing }),
            // How it is now
            Case(name: "offline", findings: ["connection.offline"], status: "Not connected", printer: printer { $0.isConnected = false }),
            Case(name: "paused", findings: ["queue.paused"], status: "Paused", printer: printer { $0.isPaused = true }),
            reason("no cards", "media-empty-error", "cards.empty", "Out of cards"),
            reason("few cards", "media-low-warning", "cards.low", "Running low"),
            reason("jam", "media-jam-error", "cards.jam", "Card stuck"),
            reason("no hopper", "input-tray-missing-error", "cards.tray", "Hopper missing"),
            reason("open", "cover-open-error", "cover.open", "Cover open"),
            reason("full", "output-area-full-error", "output.full", "Output full"),
            reason("no ribbon", "marker-print-ribbon-missing-error", "ribbon.missing", "No ribbon"),
            reason("used ribbon", "marker-supply-empty-error", "ribbon.empty", "Out of ribbon"),
            Case(name: "low ribbon", findings: ["supplies.low"], status: "Running low", printer: printer { $0.supplies = [.init(name: "YMCKO Ribbon", level: 6)] }),
            Case(name: "fault", findings: ["printer.fault"], status: "Has a problem", printer: printer { $0.reasons = ["odd-error"]; $0.message = "Head too hot" }),
            // How it's set up
            Case(name: "default", findings: ["queue.default"], status: "Needs attention", printer: printer { $0.isDefault = true }),
            Case(name: "other paper", findings: ["paper.notCard"], status: "Needs attention", printer: printer {
                $0.description?.papers.append(.init(id: "Letter", title: "US Letter", size: CGSize(width: 612, height: 792)))
                $0.description?.defaultPaper = "Letter"
            }),
            Case(name: "many", findings: ["queue.paused", "cover.open", "driver.filesBlocked", "driver.intelOnly", "supplies.low", "queue.default", "driver.note.1"], status: "Paused",
                 printer: printer(match: match(driver: driver { $0.notes = ["Its fine setting takes twice as long."] })) { report in
                     report.isPaused = true
                     report.isDefault = true
                     report.reasons = ["cover-open-error"]
                     report.supplies = [.init(name: "YMCKO Ribbon", level: 6)]
                     report.architectures[raster] = Set(intel)
                     for file in description().files { report.access[file] = .unreadable }
                 }),
            Case(name: "office", findings: ["model.unknown", "ready"], status: "Ready", printer: office()),
            Case(name: "office without paper", findings: ["cards.empty", "model.unknown"], status: "Out of paper", printer: office { $0.reasons = ["media-empty-error"] }),
        ]
    }

    private static var generic: PrinterDescription {
        var description = PrinterDescription()
        description.manufacturer = "Generic"
        description.nickName = "Generic PCL Printer"
        description.programs = ["rastertopclx"]
        return description
    }

    /// Notes what Printer Doctor would have opened, copied or printed.
    final class Notes {
        var opened: [URL] = [], copied: [String] = [], printed: [String] = [], saved: [String] = []

        var actions: DoctorActions {
            DoctorActions(open: { self.opened.append($0) }, copy: { self.copied.append($0) }, printTestCard: { printer, _ in self.printed.append(printer.name) },
                          saveTestCard: { printer, _ in self.saved.append(printer.name) })
        }
    }
}
#endif
