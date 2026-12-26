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
        /// The way DogTags has to print to it by itself, and what it said of itself.
        var direct: DirectPrinter?
        var heard: DirectHearing?

        var sighting: DoctorModel.Sighting { .init(host: host, printers: [printer], direct: direct.map { [$0] } ?? []) }
    }

    static let host = PrinterHost(system: [27, 3], hasRosetta: true)
    static let page = URL(string: "https://example.com/badger/driver")!
    static let folder = "/Library/Printers/Acme"

    static let ribbons = [
        DriverChoice(id: "YMCKO", title: "Color, black and clear coat (YMCKO)", front: [.color, .resinBlack, .overlay], back: []),
        DriverChoice(id: "YMCKOK", title: "Color, with a black back (YMCKOK)", front: [.color, .resinBlack, .overlay], back: [.resinBlack]),
        DriverChoice(id: "KO", title: "Black and clear coat (KO)", front: [.resinBlack, .overlay], back: [.resinBlack, .overlay]),
    ]

    static let sides = [PrinterDescription.Choice(id: "Front", title: "Front Only"), .init(id: "Both", title: "Front and Back")]

    static func driver(_ change: (inout PrinterDriver) -> Void = { _ in }) -> PrinterDriver {
        var driver = PrinterDriver(id: "badger", name: "Acme Badger 5 and 7", page: page, version: "2.10", architectures: [.arm64, .x86_64], minimumSystem: "13", maximumSystem: "27",
                                   evidence: .driver, settings: [DriverSetting(role: .ribbon, keyword: "BadgeRibbon", choices: ribbons), DriverSetting(role: .track1, keyword: "Track1")],
                                   oneSided: ["BadgeSides": "Front"], twoSided: ["BadgeSides": "Both"])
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

    /// The same printer, once DogTags has a driver of its own for it. `notes` are that driver's.
    static func directMatch(notes: [String] = [], driver: PrinterDriver? = driver()) -> CatalogMatch {
        var match = match(driver: driver) { $0.direct = DirectSupport(driver: DirectLanguage.evolis.rawValue, writesStripe: true) }
        match.maker.direct = DirectSamples.maker.direct.map { own in
            var own = own
            own.notes = notes
            return own
        }
        return match
    }

    /// The way to it.
    static func direct(_ match: CatalogMatch = directMatch(), _ way: DirectPrinter.Way = .usb(7)) -> DirectPrinter {
        DirectPrinter(id: "acme:badger", name: "Acme Badger 5", profile: PrinterProfile.direct(match.model!, of: match.maker)!, way: way)
    }

    static func description() -> PrinterDescription {
        var description = PrinterDescription()
        description.manufacturer = "Acme"
        description.modelName = "Acme Badger 5"
        description.nickName = "Acme Badger 5 Card Printer"
        description.version = "2.10.4"
        description.defaultResolution = "300dpi"
        description.options = [.init(keyword: "BadgeRibbon", title: "Ribbon", defaultChoice: "YMCKO", choices: ribbons.map { .init(id: $0.id, title: $0.title) }),
                               .init(keyword: "BadgeSides", title: "Sides", defaultChoice: "Front", choices: sides)]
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
        return registered(report, match)
    }

    /// A card printer DogTags has never heard of.
    static func unknown() -> PrinterRegistry.Printer {
        printer("Corvid Nest 3", match: nil) { report in
            for name in [\PrinterDescription.modelName, \.nickName] { report.description?[keyPath: name] = "Corvid Nest 3" }
            report.description?.manufacturer = "Corvid"
            report.address = "usb://Corvid/Nest%203?serial=N3-000052"
            report.identity = PrinterIdentity(manufacturer: "Corvid", model: "Nest 3", address: report.address)
        }
    }

    /// The printer as the registry would have it, if `match` were all the catalog knew.
    private static func registered(_ report: PrinterReport, _ match: CatalogMatch?) -> PrinterRegistry.Printer {
        let catalog = PrinterCatalog(makers: match.map { [$0.maker] } ?? [])
        return .init(report: report, profile: .make(name: report.name, description: report.description, address: report.address, catalog: catalog))
    }

    /// A printer in the real catalog, set up with a driver that has everything the catalog says of it, or only plugged in.
    static func known(_ maker: PrinterMaker, _ model: PrinterModel, isPluggedIn: Bool = false) -> PrinterRegistry.Printer {
        let driver = maker.drivers.first { $0.id == model.driver }, brand = model.brand ?? maker.matches[0]
        var report = PrinterReport(name: "\(brand) \(model.matches[0])", identity: PrinterIdentity(manufacturer: brand, model: model.matches[0]))
        report.isConnected = true
        if !isPluggedIn {
            var description = PrinterDescription()
            (description.manufacturer, description.modelName, description.nickName) = (brand, model.matches[0], report.name)
            var words: [String: [String]] = [:]
            for setting in driver?.settings ?? [] where !setting.role.isTrack { words[setting.keyword, default: []] += setting.choices.map(\.id) }
            for (keyword, choice) in [driver?.oneSided, driver?.twoSided].compactMap({ $0 }).joined() { words[keyword, default: []].append(choice) }
            description.options = words.sorted { $0.key < $1.key }.map { keyword, choices in
                .init(keyword: keyword, title: keyword, defaultChoice: choices.first, choices: choices.map { .init(id: $0, title: $0) })
            }
            report.queue = report.name.replacingOccurrences(of: " ", with: "_")
            report.description = description
        }
        return .init(report: report, profile: .make(name: report.name, description: report.description))
    }

    /// The card printer plugged in and nothing more.
    static func plugged(_ model: String = "Badger 5", match: CatalogMatch? = match(), hasDriver: Bool = false) -> PrinterRegistry.Printer {
        var report = PrinterReport(name: "Acme \(model)", identity: PrinterIdentity(manufacturer: "Acme", model: model, usbVendor: 0xFFF0))
        report.isConnected = true
        if hasDriver { report.description = description() }
        return registered(report, match)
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
        /// One DogTags prints to by itself, plugged in and nothing more.
        func direct(_ name: String, _ heard: DirectHearing?, _ findings: [String], _ status: String) -> Case {
            Case(name: "direct, \(name)", findings: findings, status: status, printer: plugged(match: directMatch()), direct: self.direct(), heard: heard)
        }
        return [
            Case(name: "ready", findings: ["ready"], status: "Ready", printer: printer()),
            Case(name: "notes", findings: ["driver.note.1", "model.note.1", "ready"], status: "Ready",
                 printer: printer(match: match(driver: driver { $0.notes = ["Its fine setting takes twice as long."] }) { $0.notes = ["It takes cards from 0.5 to 1 mm thick."] })),
            // Setting it up
            Case(name: "plugged", findings: ["driver.missing"], status: "Needs a driver", printer: plugged()),
            Case(name: "plugged, unknown model", findings: ["driver.missing"], status: "Needs a driver", printer: plugged("Weasel 2")),
            Case(name: "plugged, no driver", findings: ["driver.notForMac"], status: "No Mac driver", printer: plugged(match: match(driver: nil))),
            Case(name: "not added", findings: ["queue.none"], status: "Not added", printer: plugged(hasDriver: true)),
            Case(name: "generic", findings: ["driver.generic"], status: "Wrong driver", printer: printer { $0.description = generic }),
            Case(name: "other driver", findings: ["driver.other"], status: "Needs attention", printer: printer { $0.description?.options = [] }),
            Case(name: "a card maker's unknown model", findings: ["driver.generic"], status: "Wrong driver", printer: printer("Badge Printer") {
                $0.description = generic
                $0.address = "usb://Acme/Weasel%202"
                $0.identity = PrinterIdentity(generic, address: $0.address)
            }),
            Case(name: "sold both ways", findings: ["ready"], status: "Ready", printer: printer(match: match { ($0.sides, $0.sidesVary) = (1, true) })),
            Case(name: "unread driver", findings: ["driver.unread"], status: "Needs attention", printer: printer { $0.description = nil }),
            Case(name: "unknown", findings: ["model.unknown", "ready"], status: "Ready", printer: unknown()),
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
            // Printed to by DogTags itself
            direct("ready", .said(DirectStatus(.ready, ribbon: "Color ribbon (YMCKO)", cardsLeft: 120, firmware: "1.4")), ["driver.others", "direct.able", "ready"], "Ready"),
            direct("not asked yet", nil, ["driver.others", "direct.able"], "Found"),
            direct("busy", .said(DirectStatus(.busy)), ["driver.others", "direct.busy", "direct.able"], "Busy"),
            direct("says nothing", .said(DirectStatus()), ["driver.others", "direct.silent", "direct.able"], "Found"),
            direct("not reached", .unreached("Nothing answers there. Check that it’s turned on."), ["direct.unreached", "driver.others", "direct.able"], "Not reached"),
            direct("low ribbon", .said(DirectStatus(.ready, ribbon: "Color ribbon (YMCKO)", cardsLeft: 9)), ["ribbon.low", "driver.others", "direct.able", "ready"], "Running low"),
            direct("wrong ribbon", .said(DirectStatus(.stopped([.wrongRibbon]))), ["ribbon.wrong", "driver.others", "direct.able"], "Wrong ribbon"),
            direct("stripe not written", .said(DirectStatus(.stopped([.stripeNotWritten]))), ["stripe.notWritten", "driver.others", "direct.able"], "Stripe not written"),
            direct("too hot", .said(DirectStatus(.stopped([.headTooHot]))), ["driver.others", "cooling", "direct.able"], "Found"),
            Case(name: "direct, with a note", findings: ["direct.note.1", "driver.others", "direct.able"], status: "Found", printer: plugged(match: directMatch(notes: ["It holds a card back until the next one comes."])),
                 direct: self.direct(directMatch(notes: ["It holds a card back until the next one comes."]))),
            Case(name: "direct, no driver for the Mac", findings: ["driver.others", "direct.able"], status: "Found", printer: plugged(match: directMatch(driver: nil)), direct: self.direct(directMatch(driver: nil))),
            Case(name: "direct, driver installed", findings: ["driver.others", "direct.able"], status: "Found", printer: plugged(match: directMatch(), hasDriver: true), direct: self.direct()),
            Case(name: "direct, only plugged in", findings: ["driver.others", "direct.able"], status: "Plugged in", printer: plugged(match: directMatch())),
            // Set up in macOS as well.
            Case(name: "direct and set up", findings: ["direct.able", "ready"], status: "Ready", printer: printer(match: directMatch()), direct: self.direct(), heard: .said(DirectStatus(.ready))),
            Case(name: "direct and set up, not reached", findings: ["direct.unreached", "direct.able", "ready"], status: "Ready", printer: printer(match: directMatch()), direct: self.direct(),
                 heard: .unreached("The printer is in use.")),
            Case(name: "direct through macOS", findings: ["direct.silent", "direct.able", "ready"], status: "Ready", printer: printer(match: directMatch()),
                 direct: self.direct(directMatch(), .queue("Acme_Badger_5")), heard: .onlySends),
            Case(name: "office", findings: ["model.unknown", "ready"], status: "Ready", printer: office()),
            Case(name: "office without paper", findings: ["cards.empty", "model.unknown"], status: "Out of paper", printer: office { $0.reasons = ["media-empty-error"] }),
        ]
    }

    static var generic: PrinterDescription {
        var description = PrinterDescription()
        description.manufacturer = "Generic"
        description.nickName = "Generic PCL Printer"
        description.programs = ["rastertopclx"]
        description.defaultResolution = "600dpi"
        description.papers = [.init(id: "Letter", title: "US Letter", size: CGSize(width: 612, height: 792))]
        description.defaultPaper = "Letter"
        return description
    }

    /// Notes what Printer Doctor would have opened, copied or printed.
    final class Notes {
        var opened: [URL] = [], copied: [String] = [], printed: [String] = [], saved: [String] = [], direct: [String] = []
        /// Whether there's a badge to print.
        var hasBadge = true

        var actions: DoctorActions {
            DoctorActions(open: { self.opened.append($0) }, copy: { self.copied.append($0) }, printTestCard: { printer, _ in self.printed.append(printer.name) },
                          saveTestCard: { printer, _ in self.saved.append(printer.name) }, hasBadge: { self.hasBadge }, printDirectly: { self.direct.append("badge on \($0.name)") },
                          printTestCardDirectly: { printer, _ in self.direct.append("test card on \(printer.name)") })
        }
    }
}
#endif
