import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct PrinterDiagnosisTests {
    private typealias Samples = PrinterSamples

    /// The findings about a printer. No printer may have the same thing said twice, or anything unfit for the screen.
    private func findings(_ report: PrinterReport, _ match: CatalogMatch? = PrinterSamples.match(), host: PrinterHost = PrinterSamples.host) -> [PrinterFinding] {
        let findings = PrinterDiagnosis.findings(for: report, on: host, match: match)
        #expect(!findings.isEmpty)
        #expect(Set(findings.map(\.id)).count == findings.count && Set(findings.map(\.title)).count == findings.count)
        #expect(findings.map(\.severity) == findings.map(\.severity).sorted(by: >), "worst first")
        #expect(findings.contains { $0.id == "ready" } == (report.queue != nil && !findings.contains { $0.severity >= .warning }))
        for finding in findings {
            #expect(finding.title.hasSuffix("."), "\(finding.title)")
            #expect(finding.detail.isEmpty || finding.detail.hasSuffix("."), "\(finding.detail)")
            for word in ["PPD", "CUPS", "queue", "'", "  ", "nil", "Optional"] { #expect(!(finding.title + finding.detail).contains(word), "\(finding.title) \(finding.detail)") }
        }
        return findings
    }

    private func ids(_ findings: [PrinterFinding]) -> [String] { findings.map(\.id) }

    /// The ids of what's found about the invented printer with something changed.
    private func ids(_ match: CatalogMatch? = PrinterSamples.match(), host: PrinterHost = PrinterSamples.host, _ change: (inout PrinterReport) -> Void) throws -> [String] {
        ids(findings(try Samples.report(change), match, host: host))
    }

    @Test func nothingWrong() throws {
        let found = findings(try Samples.report())
        #expect(ids(found) == ["ready"] && found[0].severity == .good && found[0].remedy == nil)
        #expect(!found[0].detail.contains("test card"))
        // How sure it is depends on how it's known.
        #expect(findings(try Samples.report(), Samples.match { $0.evidence = .driver })[0].detail.contains("not from printed cards"))
        #expect(findings(try Samples.report(), Samples.match(driver: Samples.driver { $0.evidence = .guide }))[0].detail.contains("guides"))
    }

    // MARK: Setting it up

    @Test func pluggedInWithNoDriver() throws {
        var report = PrinterReport(name: "Badger 5", identity: PrinterIdentity(manufacturer: "Acme", model: "Badger 5", usbVendor: 0x1234))
        report.isConnected = true
        var found = findings(report)
        #expect(ids(found) == ["driver.missing"] && found[0].severity == .problem && found[0].remedy == .openPage(Samples.page))
        #expect(found[0].detail.contains("Acme’s page"))

        found = findings(report, Samples.match(driver: nil))
        #expect(ids(found) == ["driver.notForMac"] && found[0].severity == .problem && found[0].remedy == nil)

        // Its driver has no page: the maker is all there is to go by.
        found = findings(report, Samples.match(driver: Samples.driver { $0.page = nil }))
        #expect(ids(found) == ["driver.missing"] && found[0].remedy == nil && !found[0].detail.contains("page"))

        // The driver's there, but no printer uses it.
        var installed = report
        installed.description = try Samples.description()
        found = findings(installed)
        #expect(ids(found) == ["queue.none"] && found[0].remedy == .openPrinterSettings)

        // Not one the catalog knows, and one of a maker it does.
        #expect(ids(findings(report, nil)) == ["queue.none"])
        var maker = Samples.match()
        maker.model = nil
        maker.driver = nil
        found = findings(report, maker)
        #expect(ids(found) == ["driver.missing"] && found[0].remedy == .openPage(Samples.page) && found[0].detail.contains("doesn’t know this model"))

        // An inkjet with a card tray works with macOS's own driver.
        #expect(ids(findings(report, Samples.match(driver: nil) { $0.kind = .inkjetTray })) == ["queue.none"])
    }

    /// What a driver needs is said before anyone installs it, as something known of the version that was looked at.
    @Test func whatADriverNeedsIsSaidBeforeInstalling() {
        let report = PrinterReport(name: "Badger 5", identity: PrinterIdentity())
        let intel = Samples.match(driver: Samples.driver { $0.architectures = [.x86_64]; $0.maximumSystem = "15"; $0.notes = ["It’s slow."] })
        let found = findings(report, intel, host: PrinterHost(system: [27, 0], hasRosetta: false))
        #expect(ids(found) == ["driver.missing", "driver.intelOnly", "driver.systemNewer", "driver.note.1"])
        #expect(found[1].severity == .warning && found[1].title.contains("may need") && found[1].detail.contains("the one you install"))
    }

    @Test(arguments: ["Generic PCL Printer", "Generic PostScript Printer", "Generic Printer", "Local Raw Printer", "Raw Queue"])
    func genericDriver(_ name: String) throws {
        let change = { (report: inout PrinterReport) in
            report.description = try! Samples.description(lines: "*NickName: \"\(name)\"", "*FileVersion: \"1.0\"", "*OpenUI *PageSize: PickOne", "*DefaultPageSize: Letter",
                                                          "*PageSize Letter: \"\"", "*CloseUI: *PageSize", "*PaperDimension Letter: \"612 792\"")
        }
        // Its version, paper and options aren't worth a word: it's the wrong driver.
        var found = findings(try Samples.report(change))
        #expect(ids(found) == ["driver.generic"] && found[0].severity == .problem && found[0].remedy == .openPage(Samples.page))
        found = findings(try Samples.report(change), Samples.match(driver: nil))
        #expect(ids(found) == ["driver.generic"] && found[0].remedy == .openPrinterSettings && found[0].detail.contains("no macOS driver"))
        // It's fine for a printer that isn't a card printer.
        #expect(try ids(nil, change) == ["model.unknown", "ready"])
    }

    @Test func otherDrivers() throws {
        let airPrint: (inout PrinterReport) -> Void = { $0.description?.isAirPrint = true }
        var found = findings(try Samples.report(airPrint))
        #expect(ids(found) == ["driver.other"] && found[0].severity == .warning && found[0].title.contains("macOS’s own"))
        #expect(try ids(Samples.match { $0.kind = .inkjetTray }, airPrint) == ["driver.other", "ready"])
        // One with none of the settings the catalog knows isn't the driver the catalog knows, so nothing it says applies.
        let unknown = Samples.match(driver: Samples.driver { $0.settings = [DriverSetting(role: .ribbon, keyword: "Else")]; $0.version = "9"; $0.maximumSystem = "11"; $0.notes = ["Hm."] })
        found = findings(try Samples.report(), unknown)
        #expect(ids(found) == ["driver.other"] && found[0].title.contains("doesn’t know"))
        // A track's option isn't in a driver's description, so its absence says nothing.
        #expect(try ids(Samples.match(driver: Samples.driver { $0.settings = [DriverSetting(role: .track1, keyword: "Track")] })) { _ in } == ["ready"])
    }

    /// Of most drivers the catalog has no settings to know them by. Another maker's driver isn't one of those for that.
    @Test func anotherMakersDriverWhereNoSettingsAreKnown() throws {
        let match = Samples.match(driver: Samples.driver { $0.settings = [] })
        #expect(try !ids(match) { _ in }.contains("driver.other"))
        let other: (inout PrinterReport) -> Void = {
            $0.description?.manufacturer = "Office"
            $0.description?.modelName = "Office Jet 40"
            $0.description?.nickName = "Office Jet 40"
        }
        let found = findings(try Samples.report(other), match)
        #expect(ids(found) == ["driver.other"] && found[0].severity == .warning && found[0].title.contains("doesn’t know"))
        #expect(!PrinterProfile(name: "Front Desk", match: match, description: try Samples.report(other).description).usesMakersDriver)
    }

    @Test func unreadDriverAndUnknownModel() throws {
        #expect(try ids { $0.description = nil } == ["driver.unread"])
        #expect(try ids(nil) { _ in } == ["model.unknown", "ready"])
        var maker = Samples.match()
        maker.model = nil
        maker.driver = nil
        #expect(findings(try Samples.report(), maker)[0].title.contains("this model"))
    }

    @Test func scanner() throws {
        let found = findings(try Samples.report {
            $0.description?.isScannerOnly = true
            $0.isConnected = false
            $0.isPaused = true
        })
        #expect(ids(found) == ["queue.scannerOnly"] && found[0].severity == .problem)
    }

    // MARK: Driver

    @Test func intelOnly() throws {
        let intel = { (report: inout PrinterReport) in report.architectures["rastertobadger"] = [.x86_64] }
        var found = findings(try Samples.report(intel))
        #expect(ids(found) == ["driver.intelOnly"] && found[0].severity == .warning && found[0].title.contains("macOS 28") && found[0].remedy == .openPage(Samples.page))
        found = findings(try Samples.report(intel), host: PrinterHost(system: [26, 1], hasRosetta: false))
        #expect(found[0].severity == .problem && found[0].title == "The driver needs Rosetta." && found[0].remedy == .copyCommand("softwareupdate --install-rosetta"))
        for hasRosetta in [true, false] {
            found = findings(try Samples.report(intel), host: PrinterHost(system: [28, 0], hasRosetta: hasRosetta))
            #expect(ids(found) == ["driver.intelOnly"] && found[0].severity == .problem && found[0].title.contains("can’t run"))
        }
        // Whoever made the driver.
        #expect(try ids(nil, intel) == ["driver.intelOnly", "model.unknown"])
    }

    @Test func intelOnlyByTheCatalog() throws {
        let intel = Samples.match(driver: Samples.driver { $0.architectures = [.x86_64] }), host = PrinterHost(system: [27, 0], hasRosetta: false)
        // The programs couldn't be read, but they're the version that was looked at.
        var found = findings(try Samples.report { $0.architectures = [:] }, intel, host: host)
        #expect(ids(found) == ["driver.intelOnly"] && found[0].severity == .problem)
        // They're another version, so it's less sure.
        found = findings(try Samples.report { $0.architectures = [:]; $0.description?.version = "3.0" }, intel, host: host)
        #expect(ids(found) == ["driver.intelOnly", "driver.version"] && found[0].severity == .warning && found[0].title.contains("may need"))
        // What the programs say themselves comes first.
        #expect(try ids(intel, host: host) { _ in } == ["ready"])
        // Scripts say nothing.
        #expect(try ids(intel, host: host) { $0.architectures = ["rastertobadger": []] } == ["driver.intelOnly"])
    }

    @Test func missingAndClosedPrograms() throws {
        var found = findings(try Samples.report { $0.access["rastertobadger"] = .missing; $0.access["/Library/Printers/Acme/fine.icm"] = .missing })
        #expect(ids(found) == ["driver.programsMissing"] && found[0].severity == .problem && found[0].detail.contains("“rastertobadger”"))
        #expect(try ids { $0.access = ["/usr/libexec/cups/filter/commandtobadger": .missing] } == ["driver.programsMissing"])
        // macOS says so itself, and it's said once.
        #expect(try ids { $0.reasons = ["cups-missing-filter-warning"] } == ["driver.programsMissing"])
        #expect(try ids { $0.reasons = ["cups-missing-filter-warning"]; $0.access["rastertobadger"] = .missing } == ["driver.programsMissing"])
        #expect(try ids { $0.reasons = ["cups-insecure-filter-warning"] } == ["driver.programsUnsafe"])

        // Closed programs and profiles are one finding, with one command.
        found = findings(try Samples.report {
            $0.description?.programs = ["/Library/Printers/Acme/Filters/raster to badger"]
            $0.access["/Library/Printers/Acme/Filters/raster to badger"] = .unreadable
            for file in $0.description?.files ?? [] { $0.access[file] = .unreadable }
        })
        #expect(ids(found) == ["driver.programsBlocked"] && found[0].severity == .problem)
        #expect(found[0].remedy == .copyCommand("sudo chmod -R a+rX '/Library/Printers/Acme'"))
        // Not somewhere a command is offered for.
        found = findings(try Samples.report { $0.access["rastertobadger"] = .unreadable })
        #expect(ids(found) == ["driver.programsBlocked"] && found[0].remedy == .openPage(Samples.page))
    }

    @Test func closedAndMissingFiles() throws {
        let fine = "/Library/Printers/Acme/fine.icm", panel = "/Library/Printers/Acme/Badger Panel.plugin"
        var found = findings(try Samples.report { $0.access[fine] = .unreadable; $0.access[panel] = .unreadable })
        #expect(ids(found) == ["driver.filesBlocked"] && found[0].severity == .warning && found[0].title.hasPrefix("Colors aren’t corrected"))
        #expect(found[0].remedy == .copyCommand("sudo chmod -R a+rX '/Library/Printers/Acme'"))
        #expect(try ids { $0.access[fine] = .missing } == ["driver.filesMissing"])
        // The driver's own part of the print panel isn't needed here.
        found = findings(try Samples.report { $0.access[panel] = .unreadable })
        #expect(ids(found) == ["driver.filesBlocked", "ready"] && found[0].severity == .note)
        #expect(try ids { $0.access[panel] = .missing } == ["driver.filesMissing", "ready"])
        // Nothing's known about a file nobody looked at.
        #expect(try ids { $0.access = [:] } == ["ready"])
    }

    @Test func commandsAreOnlyForOrdinaryFolders() {
        func command(_ files: String...) -> String? {
            guard case .copyCommand(let text) = PrinterExamination.command(opening: files) else { return nil }
            return text
        }
        #expect(command("/Library/Printers/Acme/fine.icm", "/Library/Printers/Acme/Sub/plain.icm") == "sudo chmod -R a+rX '/Library/Printers/Acme'")
        #expect(command("/Library/Printers/Acme Cards_2.0+/a.icm", "/Library/Printers/Bo-Co/b") == "sudo chmod -R a+rX '/Library/Printers/Acme Cards_2.0+' '/Library/Printers/Bo-Co'")
        for file in ["", "/", "/Library/Printers", "/Library/Printers/", "/Library/Printers/a.icm", "/Library/Printers//a", "/Library/Printers/../../etc/x", "/Library/Printers/A/../../x",
                     "/Library/Printers/./x", "/Library/Printers/.hidden/x", "/Library/Printers/A/", "/Library/PrintersX/A/x", "/etc/cups/x", "x/Library/Printers/A/x",
                     "/Library/Printers/A'; rm -rf ~; '/x", "/Library/Printers/$(x)/x", "/Library/Printers/A`x`/x", "/Library/Printers/A\n/x", "/Library/Printers/A\"/x",
                     "/Library/Printers/A\\/x", "/Library/Printers/É/x", "/Library/Printers/A\u{202E}/x", "/Library/Printers/A /x", "/Library/Printers/A/x;y", "/Library/Printers/A\0/x"] {
            #expect(command(file) == nil, "\(file)")
            #expect(command("/Library/Printers/Acme/fine.icm", file) == nil, "\(file)")
        }
        #expect(command() == nil)
    }

    @Test func systemsAndVersions() throws {
        func ids(_ system: [Int], _ change: (inout PrinterDriver) -> Void) throws -> [String] {
            try self.ids(Samples.match(driver: Samples.driver(change)), host: PrinterHost(system: system, hasRosetta: true)) { _ in }
        }
        for (system, listed) in [([27, 3], "26"), ([15, 5], "15.4"), ([15], "14.9.9"), ([26, 0], "15")] { #expect(try ids(system) { $0.maximumSystem = listed } == ["driver.systemNewer"]) }
        for (system, listed) in [([27, 3], "27"), ([15, 4], "15.4"), ([15, 4, 1], "15.4"), ([15], "15.4"), ([], "11"), ([27, 3], "Sequoia"), ([27, 3], "")] {
            #expect(try ids(system) { $0.maximumSystem = listed } == ["ready"])
        }
        #expect(try ids([14, 2]) { $0.minimumSystem = "15" } == ["driver.systemOlder"])
        #expect(try ids([15]) { $0.minimumSystem = "15.0" } == ["ready"])

        // The sample's driver is 2.10.4.
        for known in ["2.10", "2.10.4", "2", " 2.10 ", ""] { #expect(try ids([27]) { $0.version = known } == ["ready"], "\(known)") }
        for known in ["2.1", "2.11", "3", "2.10.4.1", "2.10b", "99999999999999999999"] { #expect(try ids([27]) { $0.version = known } == ["driver.version", "ready"], "\(known)") }
        #expect(try self.ids { $0.description?.version = "" } == ["ready"])
    }

    @Test func notes() throws {
        let match = Samples.match(driver: Samples.driver { $0.notes = ["It’s slow.", "The driver needs Rosetta.", "Its color profiles are closed.", ""] }) { $0.notes = ["It’s slow.", "It’s loud."] }
        var found = findings(try Samples.report(), match)
        // What was looked at here isn't said from the catalog too: these profiles open.
        #expect(ids(found) == ["driver.note.1", "driver.note.2", "model.note.2", "ready"])
        #expect(found[0].title == "It’s slow." && found[0].detail.isEmpty && found[0].severity == .note)
        found = findings(try Samples.report { $0.architectures = ["rastertobadger": [.x86_64]]; $0.access["/Library/Printers/Acme/fine.icm"] = .unreadable }, match)
        #expect(ids(found) == ["driver.filesBlocked", "driver.intelOnly", "driver.note.1", "model.note.2"])
        #expect(try ids(match) { $0.access = [:] } == ["driver.note.1", "driver.note.2", "driver.note.3", "model.note.2", "ready"])
    }

    // MARK: State

    @Test func connectionAndPause() throws {
        #expect(try ids { $0.isConnected = false } == ["connection.offline"])
        #expect(try ids { $0.isConnected = false; $0.reasons = ["offline-report"] } == ["connection.offline"])
        #expect(try ids { $0.isConnected = nil; $0.reasons = ["offline-report"] } == ["connection.offline"])
        #expect(try ids { $0.isConnected = nil } == ["ready"])
        // What it said before it was plugged in again.
        #expect(try ids { $0.reasons = ["offline-report"] } == ["ready"])
        #expect(try ids { $0.isPaused = true } == ["queue.paused"])
        #expect(try ids { $0.isPaused = true; $0.reasons = ["paused", "none"] } == ["queue.paused"])
    }

    @Test(arguments: [
        ("media-empty-error", "cards.empty", .problem), ("media-empty", "cards.empty", .problem), ("MEDIA-EMPTY-WARNING", "cards.empty", .warning),
        ("media-needed-error", "cards.empty", .problem), ("media-low-warning", "cards.low", .warning), ("media-jam-error", "cards.jam", .problem),
        ("input-tray-missing-error", "cards.tray", .problem), ("cover-open-error", "cover.open", .problem), ("door-open-report", "cover.open", .warning),
        ("interlock-open-error", "cover.open", .problem), ("marker-supply-empty-error", "ribbon.empty", .problem), ("marker-print-ribbon-empty-error", "ribbon.empty", .problem),
        ("marker-print-ribbon-missing-error", "ribbon.missing", .problem), ("marker-supply-low-warning", "supplies.low", .warning),
        ("marker-print-ribbon-almost-empty-report", "supplies.low", .warning), ("output-area-full-error", "output.full", .problem),
        ("com.example.on-fire-error", "printer.fault", .problem), ("marker-waste-full-error", "printer.fault", .problem),
    ] as [(String, String, PrinterFinding.Severity)])
    func reasons(_ reason: String, _ id: String, _ severity: PrinterFinding.Severity) throws {
        for match in [Samples.match(), Samples.match { $0.kind = .inkjetTray }] {
            let found = findings(try Samples.report { $0.reasons = ["none", reason, reason, "connecting-to-device"] }, match)
            #expect(ids(found) == [id] && found[0].severity == severity)
        }
    }

    @Test func reasonsTogether() throws {
        // The worst way it was said counts, and what's empty isn't low too.
        let found = findings(try Samples.report { $0.reasons = ["media-low-warning", "media-empty-warning", "media-empty-error", "marker-supply-low-report", "marker-supply-empty-error"] })
        #expect(ids(found) == ["cards.empty", "ribbon.empty"] && found[0].severity == .problem)
        #expect(try ids { $0.reasons = ["com.example.busy-warning", "cups-ipp-conformance-failure-report"] } == ["ready"])
        #expect(try ids { $0.reasons = (0..<10_000).map { "reason-\($0)-error" } } == ["printer.fault"])
    }

    @Test func thePrintersOwnWords() throws {
        func detail(_ message: String) throws -> String { findings(try Samples.report { $0.reasons = ["odd-error"]; $0.message = message })[0].detail }
        #expect(try detail("Head too hot").contains("“Head too hot”"))
        #expect(try detail("A\u{202E}B\nC").contains("“A B C”"))
        #expect(try detail(String(repeating: "word ", count: 1_000)).count < 200)
        #expect(try !detail("  ").contains("“"))
    }

    @Test func supplies() throws {
        func low(_ levels: [Int?], _ match: CatalogMatch = PrinterSamples.match(), reasons: [String] = []) throws -> [PrinterFinding] {
            findings(try Samples.report {
                $0.supplies = levels.enumerated().map { .init(name: "Panel \($0.offset + 1)", level: $0.element) }
                $0.reasons = reasons
            }, match)
        }
        #expect(ids(try low([50, 50, nil, -1, -3, 11, 400])) == ["ready"])
        let found = try low([50, 10, 3], reasons: ["marker-supply-low-warning"])
        #expect(ids(found) == ["supplies.low"] && found[0].severity == .warning && found[0].detail.contains("Panel 2 at 10% and Panel 3 at 3%"))
        #expect(try low([1, 2, 3, 4, 5])[0].detail.contains("Panel 3 at 3% and 2 more"))
        // A ribbon that's used up isn't running low as well; an inkjet's other colors may be.
        #expect(ids(try low([0, 0], reasons: ["marker-supply-empty-error"])) == ["ribbon.empty"])
        let inkjet = Samples.match { $0.kind = .inkjetTray }
        #expect(ids(try low([0, 0], inkjet, reasons: ["marker-supply-empty-error"])) == ["ribbon.empty"])
        #expect(ids(try low([0, 5], inkjet, reasons: ["marker-supply-empty-error"])) == ["ribbon.empty", "supplies.low"])
        // Levels a driver makes up are no news.
        #expect(ids(try low([5, 5], Samples.match(driver: Samples.driver { $0.reportsSupplies = false }), reasons: ["marker-supply-low-warning"])) == ["ready"])
    }

    // MARK: Queue

    @Test func defaultPrinterAndPaper() throws {
        let found = findings(try Samples.report { $0.isDefault = true })
        #expect(ids(found) == ["queue.default"] && found[0].severity == .warning && found[0].remedy == .openPrinterSettings)
        #expect(try ids(Samples.match { $0.kind = .inkjetTray }) { $0.isDefault = true } == ["ready"])
        #expect(try ids(nil) { $0.isDefault = true } == ["model.unknown", "ready"])

        func paper(_ width: Double, _ height: Double, _ match: CatalogMatch = PrinterSamples.match()) throws -> [String] {
            try ids(match) { $0.description?.papers = [.init(id: "CR80", title: "Paper", size: CGSize(width: width, height: height))] }
        }
        // The size of a card, either way up, and with what drivers add for printing past the edge.
        for (width, height) in [(153, 243), (243, 153), (155.52, 243.84), (148, 238)] { #expect(try paper(width, height) == ["ready"]) }
        for (width, height) in [(612.0, 792.0), (153, 400), (1, 1)] { #expect(try paper(width, height) == ["paper.notCard"]) }
        #expect(try paper(612, 792, Samples.match { $0.kind = .inkjetTray }) == ["ready"])
        #expect(try paper(190, 279) == ["paper.notCard"])
        #expect(try paper(190, 279, Samples.match { $0.cards = ["cr100"] }) == ["ready"])
    }

    @Test func manyThingsWorstFirst() throws {
        let found = findings(try Samples.report {
            $0.isDefault = true
            $0.isPaused = true
            $0.reasons = ["cover-open-error", "marker-supply-low-warning"]
            $0.architectures = ["rastertobadger": [.x86_64]]
        }, Samples.match(driver: Samples.driver { $0.notes = ["It’s slow."] }))
        #expect(ids(found) == ["queue.paused", "cover.open", "driver.intelOnly", "supplies.low", "queue.default", "driver.note.1"])
    }

    // MARK: Which printer it is

    private static let catalog = PrinterCatalog(makers: [PrinterSamples.match().maker])

    /// With the catalog's own matching, once it finds a printer by its name.
    @Test(.enabled(if: catalog.match(PrinterIdentity(manufacturer: "Acme", model: "Badger 5"))?.model != nil))
    func throughTheCatalog() throws {
        let catalog = Self.catalog
        #expect(ids(PrinterDiagnosis.findings(for: try Samples.report(), on: Samples.host, catalog: catalog)) == ["ready"])
        // A generic driver says nothing of the printer, but where it's plugged in does.
        let description = try Samples.description(lines: "*Manufacturer: \"Generic\"", "*NickName: \"Generic PCL Printer\"")
        for address in ["usb://Acme/Badger%205?serial=0001", "USB://ACME/BADGER%205"] {
            let report = PrinterReport(name: "Card", queue: "Card", address: address, identity: PrinterIdentity(description), description: description)
            #expect(ids(PrinterDiagnosis.findings(for: report, on: Samples.host, catalog: catalog)) == ["driver.generic"])
        }
        let other = PrinterReport(name: "Office", queue: "Office", address: "ipp://office.local/print", identity: PrinterIdentity(description), description: description)
        #expect(ids(PrinterDiagnosis.findings(for: other, on: Samples.host, catalog: catalog)) == ["model.unknown", "ready"])
    }

    /// A model that isn't known, by a maker of nothing but card printers, is a card printer all the same.
    @Test func unknownModelByAMakerOfCardPrinters() throws {
        var match = Samples.match(driver: nil)
        match.model = nil
        let generic = { (report: inout PrinterReport) in
            report.description = try! Samples.description(lines: "*Manufacturer: \"Generic\"", "*NickName: \"Generic PCL Printer\"")
        }
        let found = findings(try Samples.report(generic), match)
        #expect(ids(found) == ["driver.generic"] && found[0].severity == .problem)
        #expect(found[0].detail.contains("doesn’t know this model") && !found[0].detail.contains("knows of no"))
        // With a driver of its own it prints, on cards and not on paper.
        #expect(try ids(match) { _ in } == ["model.unknown", "ready"])
        let empty = findings(try Samples.report { $0.reasons = ["media-empty-error"] }, match)
        #expect(empty.first { $0.id == "cards.empty" }?.title.contains("cards") == true)
        // A maker of other printers too says nothing of what this one is.
        match.maker.alsoMakesOtherPrinters = true
        #expect(try ids(match, generic) == ["model.unknown", "ready"])
    }

    @Test func catalogWithNothingInIt() throws {
        let report = try Samples.report()
        #expect(ids(PrinterDiagnosis.findings(for: report, on: Samples.host, catalog: PrinterCatalog(makers: []))) == ["model.unknown", "ready"])
    }

    /// Any mix of facts gives sound findings: `findings` checks them.
    @Test(arguments: 0..<4) func anyMixOfFacts(_ seed: UInt64) throws {
        var random = SeededRandom(seed)
        let reasons = ["none", "offline-report", "paused", "media-empty-error", "media-low-warning", "marker-supply-empty-error", "marker-supply-low-report", "cover-open", "-error", "",
                       "x-error", "cups-missing-filter-warning", "cups-insecure-filter-warning", "shutdown", "toner-low-warning"]
        for _ in 0..<300 {
            let access: [PrinterReport.Access] = [.readable, .unreadable, .missing]
            let report = try Samples.report { report in
                for file in report.access.keys.sorted() { report.access[file] = Bool.random(using: &random) ? access.randomElement(using: &random)! : nil }
                for program in report.architectures.keys.sorted() where Bool.random(using: &random) { report.architectures[program] = [.x86_64] }
                report.reasons = (0..<Int.random(in: 0...4, using: &random)).map { _ in reasons.randomElement(using: &random)! }
                report.supplies = (0..<Int.random(in: 0...3, using: &random)).map { _ in .init(name: ["", "Black", "\0"].randomElement(using: &random)!, level: Int.random(in: -3...30, using: &random)) }
                report.isDefault = Bool.random(using: &random)
                report.isPaused = Bool.random(using: &random)
                report.isConnected = [true, false, nil].randomElement(using: &random)!
                if Int.random(in: 0..<4, using: &random) == 0 { report.queue = nil }
                if Int.random(in: 0..<4, using: &random) == 0 { report.description = nil }
                if Int.random(in: 0..<6, using: &random) == 0 { report.description?.nickName = "Generic PCL Printer" }
            }
            let driver = Samples.driver {
                $0.maximumSystem = ["15", "28", nil].randomElement(using: &random)!
                $0.version = ["2.10", "1", nil].randomElement(using: &random)!
                $0.architectures = [[.x86_64], [.arm64], [], nil].randomElement(using: &random)!
                $0.page = Bool.random(using: &random) ? Samples.page : nil
                $0.notes = ["It needs Rosetta.", "It’s slow."]
            }
            let match = [Samples.match(driver: driver), Samples.match(driver: nil), Samples.match(driver: driver) { $0.kind = .inkjetTray }, nil].randomElement(using: &random)!
            _ = findings(report, match, host: PrinterHost(system: [[27, 3], [28], [14, 0], []].randomElement(using: &random)!, hasRosetta: Bool.random(using: &random)))
        }
    }
}

@Suite struct ProgramArchitectureTests {
    private static let arm: UInt32 = 0x0100_000C, intel: UInt32 = 0x0100_0007, oldIntel: UInt32 = 7, powerPC: UInt32 = 0x0100_0012

    /// Numbers one after another, either way round.
    private func data(_ numbers: [UInt32], little: Bool) -> Data {
        var data = Data()
        for number in numbers { withUnsafeBytes(of: little ? number.littleEndian : number.bigEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func thin(_ type: UInt32, magic: UInt32 = 0xFEED_FACF, little: Bool = true) -> Data { data([magic, type, 0, 2, 20, 2_000, 0, 0], little: little) }

    private func universal(_ types: [UInt32], little: Bool = false, isLong: Bool = false, count: UInt32? = nil, size: UInt32 = 5_000) -> Data {
        var numbers: [UInt32] = [isLong ? 0xCAFE_BABF : 0xCAFE_BABE, count ?? UInt32(types.count)]
        for type in types { numbers += isLong ? [type, 0, 0, 16_384, 0, size, 14, 0] : [type, 0, 16_384, size, 14] }
        return data(numbers, little: little)
    }

    @Test func programsForOneKindOfMac() {
        #expect(PrinterDiagnosis.architectures(ofProgram: thin(Self.arm)) == [.arm64])
        #expect(PrinterDiagnosis.architectures(ofProgram: thin(Self.intel)) == [.x86_64])
        #expect(PrinterDiagnosis.architectures(ofProgram: thin(Self.intel, little: false)) == [.x86_64])
        #expect(PrinterDiagnosis.architectures(ofProgram: thin(Self.powerPC, little: false)).isEmpty)
        #expect(PrinterDiagnosis.architectures(ofProgram: thin(Self.oldIntel, magic: 0xFEED_FACE)).isEmpty)
    }

    @Test func programsForSeveral() {
        for little in [false, true] {
            for isLong in [false, true] {
                #expect(PrinterDiagnosis.architectures(ofProgram: universal([Self.intel, Self.arm], little: little, isLong: isLong)) == [.arm64, .x86_64])
                #expect(PrinterDiagnosis.architectures(ofProgram: universal([Self.oldIntel, Self.intel, Self.powerPC], little: little, isLong: isLong)) == [.x86_64])
            }
        }
    }

    @Test func thingsThatArentPrograms() {
        for data in [Data(), Data([0xCF]), Data([0xCF, 0xFA, 0xED, 0xFE]), Data("#!/bin/sh\necho".utf8), Data(repeating: 0, count: 4_096), Data(repeating: 0xFF, count: 4_096),
                     // Compiled Java, version 52.
                     data([0xCAFE_BABE, 52, Self.intel, 0, 1, 1, 1], little: false)] {
            #expect(PrinterDiagnosis.architectures(ofProgram: data).isEmpty)
        }
    }

    @Test func headersThatLie() {
        for count: UInt32 in [0, 45, 1_000_000, .max] { #expect(PrinterDiagnosis.architectures(ofProgram: universal([Self.intel], count: count)).isEmpty) }
        // More parts than there are: the ones that are there count, and ones with nothing in them don't.
        #expect(PrinterDiagnosis.architectures(ofProgram: universal([Self.intel], count: 44)) == [.x86_64])
        #expect(PrinterDiagnosis.architectures(ofProgram: universal([Self.intel, Self.arm], size: 0)).isEmpty)
        let whole = universal([Self.intel, Self.arm])
        for length in 0...whole.count { _ = PrinterDiagnosis.architectures(ofProgram: whole.prefix(length)) }
        // A part of a larger piece of data starts somewhere else than 0.
        #expect(PrinterDiagnosis.architectures(ofProgram: (Data([1, 2, 3]) + whole).dropFirst(3)) == [.arm64, .x86_64])
        var random = SeededRandom(7)
        for _ in 0..<2_000 {
            var bytes = Array([whole, thin(Self.arm), universal([Self.arm], isLong: true)].randomElement(using: &random)!)
            for _ in 0..<3 { bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = PrinterDiagnosis.architectures(ofProgram: Data(bytes.prefix(Int.random(in: 0...bytes.count, using: &random))))
        }
    }

    /// macOS's own programs, on any Mac, run on both.
    @Test func realPrograms() throws {
        let file = try #require(FileHandle(forReadingAtPath: "/bin/ls"))
        #expect(PrinterDiagnosis.architectures(ofProgram: try #require(try file.read(upToCount: 4_096))).contains(.arm64))
    }
}
