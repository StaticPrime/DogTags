import CoreGraphics
import Foundation

/// Looks at one printer and gathers what there is to say about it.
struct PrinterExamination {
    let printer: PrinterReport
    let host: PrinterHost
    let match: CatalogMatch?
    private(set) var findings: [PrinterFinding] = []

    /// The maker's driver for the printer, in the catalog.
    private let driver: PrinterDriver?
    /// DogTags' own.
    private let direct: PrinterDriver?
    private let description: PrinterDescription?
    /// The printer's name in a sentence, and its maker's.
    private let name: String, maker: String
    /// Whether it prints on cards: a model that does, or one that isn't known by a maker of nothing but card printers.
    private let isCardPrinter: Bool

    init(printer: PrinterReport, host: PrinterHost, match: CatalogMatch?) {
        self.printer = printer
        self.host = host
        self.match = match
        description = printer.description
        // A match that came with DogTags' own driver says nothing of the maker's.
        driver = match?.driver.flatMap { $0.language == nil ? $0 : nil } ?? match?.model?.driver.flatMap { id in match?.maker.drivers.first { $0.id == id } }
        direct = match.flatMap { match in match.model?.direct.flatMap { use in match.maker.direct.first { $0.id == use.driver } } }
        name = match?.model?.name ?? Self.short(printer.name)
        maker = match?.maker.name ?? "its maker"
        isCardPrinter = match.map { $0.model.map { $0.kind == .card } ?? !$0.maker.alsoMakesOtherPrinters } ?? false
    }

    mutating func run() {
        if description?.isScannerOnly == true {
            add("queue.scannerOnly", .problem, "This is a scanner, not a printer.",
                "macOS keeps this entry for scanning, so nothing can be printed with it. "
                    + "Choose the printer’s other entry, or add the printer in System Settings.", .openPrinterSettings)
            return
        }
        checkDirect()
        guard printer.queue != nil else {
            if direct == nil { checkUnaddedPrinter() } else { checkOtherApps() }
            addNotes(driver: direct == nil ? driver : nil)
            return
        }
        checkDriver()
        checkState()
        checkSupplies()
        checkQueue()
        if !findings.contains(where: { $0.severity >= .warning }) { add("ready", .good, "Ready to print.", readiness) }
    }

    /// Adds a finding, unless the same has been said.
    private mutating func add(_ id: String, _ severity: PrinterFinding.Severity, _ title: String, _ detail: String = "",
                              _ remedy: PrinterFinding.Remedy? = nil) {
        guard !has(id) else { return }
        findings.append(PrinterFinding(id: id, severity: severity, title: title, detail: detail, remedy: remedy))
    }

    private func has(_ id: String) -> Bool { findings.contains { $0.id == id } }

    /// Words from a printer or its driver, short enough for a sentence.
    private static func short(_ text: String, to length: Int = 80) -> String {
        let text = PPDEncoding.shown(text)
        return text.count > length ? text.prefix(length - 1) + "…" : text
    }

    // MARK: DogTags' own driver

    private mutating func checkDirect() {
        guard let direct else { return }
        add("direct.able", .good, "DogTags prints to it by itself, with nothing to install.",
            ["Choose Print Directly in the File menu.", match?.model?.untried].compactMap { $0 }.joined(separator: " "))
        for (index, note) in direct.notes.enumerated() where !note.isEmpty { add("direct.note.\(index + 1)", .note, note) }
        guard let way = printer.direct else { return }
        if let trouble = way.trouble {
            // Through a queue it's macOS that can't reach it, and that's said with the queue.
            guard way.hearsAnswers else { return }
            // One that macOS has too can be busy with what that sends.
            add("direct.unreached", printer.queue == nil ? .problem : .note, "DogTags can’t reach it by itself just now.", Self.short(trouble, to: 200))
            return
        }
        guard way.hearsAnswers else {
            add("direct.silent", .note, "It can’t tell DogTags how it is.",
                "DogTags prints to it through the printer macOS has for it, and nothing comes back that way. Look at its own screen or lights while it prints.")
            return
        }
        guard way.isAsked else {
            add("direct.silent", .note, "It can’t tell DogTags how it is.", "DogTags has nothing it can ask this model. Look at its own screen or lights while it prints.")
            return
        }
        guard let status = way.status else { return }
        checkAnswer(status)
    }

    /// What the printer itself says. The same thing is said once, whether macOS or the printer had it first.
    private mutating func checkAnswer(_ status: DirectStatus) {
        switch status.state {
        case .ready:
            if printer.queue == nil { add("ready", .good, "Ready to print.", "The printer answers, and says nothing is wrong.") }
        case .busy: add("direct.busy", .note, "It’s busy.", "It’s printing, or getting ready to.")
        case .unknown:
            // One can answer with what's in it, and a number for how it is that nobody knows the meaning of.
            let answer = status == DirectStatus() ? "DogTags got no answer from it that could be read." : "It answers, but nothing DogTags knows says whether it’s ready."
            add("direct.silent", .note, "It doesn’t say how it is.", answer + " Look at its own screen or lights while it prints.")
        case let .stopped(problems): for problem in problems.prefix(20) { add(problem) }
        }
        if let left = status.cardsLeft, left >= 0, left <= Self.fewCards, !has("ribbon.empty"), !has("ribbon.missing") {
            let cards = left == 1 ? "1 card" : "\(left) cards"
            add("ribbon.low", .warning, "Its ribbon is nearly used up.", "It says there’s enough for about \(cards). Have a new one ready before a batch.")
        }
    }

    /// From how many cards left on a ribbon it's time for another.
    private static let fewCards = 20

    private mutating func add(_ problem: DirectProblem) {
        switch problem {
        case .noCards: add("cards.empty", .problem, "It’s out of cards.", "Put more in its hopper, holding them by their edges.")
        case .coverOpen: add("cover.open", .problem, "Its cover is open.", "Close it until it clicks.")
        case .cardStuck: add("cards.jam", .problem, "A card is stuck.", "Open the printer and take it out gently. A card that jammed isn’t printed again by itself.")
        case .ribbonOut: add("ribbon.empty", .problem, "It’s out of ribbon.", "Put in a new one, of the kind that’s chosen for it in DogTags.")
        case .ribbonMissing: add("ribbon.missing", .problem, "There’s no ribbon in it.", "Put in the ribbon that’s chosen for it in DogTags.")
        case .wrongRibbon: add("ribbon.wrong", .problem, "Its ribbon isn’t the one that’s chosen.", "Put in the ribbon that’s chosen for it in DogTags, or choose the one that’s in it.")
        case .stripeNotWritten:
            add("stripe.notWritten", .problem, "It couldn’t write a magnetic stripe.", "Check that the cards have one, that it’s the right kind, and that they’re in the right way up.")
        case .headTooHot: add("cooling", .note, "It’s cooling down.", "It goes on by itself.")
        case let .other(said):
            let said = Self.short(said)
            add("printer.fault", .problem, "The printer reports a problem.",
                said.isEmpty ? "Look at its own screen or lights." : "It says “\(said)”. Its own screen or lights may say more.")
        }
    }

    /// What a printer with no queue, that DogTags prints to by itself, can't be used for.
    private mutating func checkOtherApps() {
        if description != nil {
            add("driver.others", .note, "Other apps can’t print to it yet.",
                "DogTags needs nothing more. For other apps, or Print Badges, add the printer in System Settings: the driver for the \(name) is installed.", .openPrinterSettings)
        } else if driver != nil {
            add("driver.others", .note, "Other apps need \(maker)’s driver.",
                "DogTags doesn’t. For other apps, or Print Badges, \(whereToGetDriver.prefix(1).lowercased() + whereToGetDriver.dropFirst()) and install it, then add the printer in System Settings.", pageRemedy)
        } else {
            add("driver.others", .note, "Only DogTags can print to it from this Mac.",
                "DogTags knows of no macOS driver for the \(name), so other apps can’t print to it, and Print Badges can’t either.")
        }
    }

    // MARK: Plugged in, not added

    /// The page to get a driver from, when there's only one it can be.
    private var page: URL? {
        if let page = driver?.page { return page }
        guard match?.model == nil, let pages = match.map({ Set($0.maker.drivers.compactMap(\.page)) }), pages.count == 1 else { return nil }
        return pages.first
    }

    private var pageRemedy: PrinterFinding.Remedy? { page.map { .openPage($0) } }

    private var noDriverForMac: String {
        "DogTags knows of no macOS driver for the \(name), so it can’t print from this Mac. Ask \(maker) before buying cards or ribbons for it."
    }

    private var whereToGetDriver: String { page == nil ? "Get the driver from \(maker)" : "Get the driver from \(maker)’s page" }

    private mutating func checkUnaddedPrinter() {
        if description != nil {
            add("queue.none", .problem, "It hasn’t been added to this Mac.",
                "The driver for the \(name) is installed, but macOS has no printer set up with it. Add the printer in System Settings.", .openPrinterSettings)
        } else if let model = match?.model, let driver {
            add("driver.missing", .problem, "It needs \(maker)’s driver.",
                "The \(model.name) is plugged in, but macOS has no printer set up for it. "
                    + "\(whereToGetDriver) and install it, then add the printer in System Settings.", pageRemedy)
            checkArchitecture(of: driver, installed: nil)
            checkSystem(of: driver)
        } else if match?.model != nil, isCardPrinter {
            add("driver.notForMac", .problem, "There’s no driver for macOS.", noDriverForMac)
        } else if match != nil, match?.model == nil {
            add("driver.missing", .problem, "It needs \(maker)’s driver.",
                "DogTags doesn’t know this model, and macOS has no printer set up for it. "
                    + "Look for its macOS driver with \(maker), install it, then add the printer in System Settings.", pageRemedy)
        } else {
            add("queue.none", .problem, "It hasn’t been added to this Mac.",
                "macOS has no printer set up for the \(name). Add it in System Settings. If it isn’t listed there, install its maker’s driver first.", .openPrinterSettings)
        }
    }

    // MARK: Driver

    /// Whether the printer was set up with a driver that's for no printer in particular.
    private var isGeneric: Bool {
        guard let description else { return false }
        return [description.manufacturer, description.modelName, description.nickName].contains { name in
            let name = name.lowercased()
            return name.hasPrefix("generic") || name.hasPrefix("raw ") || name.contains("local raw") || name.hasPrefix("postscript printer")
        }
    }

    /// Whether the printer's driver is the one the catalog knows: it has at least one of the settings, or the maker's name where none
    /// are known.
    private func isKnown(_ driver: PrinterDriver) -> Bool {
        guard let description, !description.isAirPrint, var match else { return false }
        match.driver = driver
        return PrinterProfile(name: "", match: match, description: description).usesMakersDriver
    }

    private mutating func checkDriver() {
        guard let description else {
            add("driver.unread", .warning, "DogTags can’t read this printer’s driver.",
                "It prints with the driver’s own settings, and nothing here says whether they suit cards. Print one card and look at it before a batch.")
            addNotes(driver: driver)
            return
        }
        if isCardPrinter, isGeneric {
            let setUpAgain = "install it, then remove this printer in System Settings and add it again."
            let detail = if driver != nil {
                "The \(name) only prints with \(maker)’s own driver. With this one nothing prints, or garbage does. \(whereToGetDriver) and \(setUpAgain)"
            } else if match?.model != nil {
                "A generic driver prints nothing on a card printer, or garbage. " + noDriverForMac
            } else {
                "A generic driver prints nothing on a card printer, or garbage. DogTags doesn’t know this model: look for its macOS driver with \(maker), \(setUpAgain)"
            }
            add("driver.generic", .problem, "It’s set up with a generic driver.", detail, pageRemedy ?? .openPrinterSettings)
            if let driver { checkArchitecture(of: driver, installed: nil) }
            addNotes(driver: driver)
            return
        }
        checkParts(of: description)
        if let driver, isKnown(driver) {
            checkArchitecture(of: driver, installed: description)
            checkSystem(of: driver)
            checkVersion(of: driver, installed: description)
            addNotes(driver: driver)
        } else {
            checkArchitecture(of: nil, installed: description)
            if driver != nil {
                add("driver.other", isCardPrinter ? .warning : .note,
                    description.isAirPrint ? "It uses macOS’s own driver." : "It uses a driver DogTags doesn’t know.",
                    "What DogTags knows of the \(name) is for \(maker)’s driver, so its settings can’t be chosen here. "
                        + "Print one card and look at it before a batch.", pageRemedy)
            }
            addNotes(driver: nil)
        }
        if match?.model == nil {
            add("model.unknown", .note, "DogTags doesn’t know this \(match == nil ? "printer" : "model").",
                "It prints with its driver’s own settings. \(isCardPrinter ? "Print one card" : "If it prints on cards, print one") and look at it before a batch.")
        }
    }

    /// What a driver's program runs on, or whether it can be opened: under its name, or where macOS keeps it.
    private func fact<Fact>(_ facts: [String: Fact], _ file: String) -> Fact? {
        facts[file] ?? (file.hasPrefix("/") ? nil : facts["/usr/libexec/cups/filter/" + file])
    }

    private mutating func checkArchitecture(of driver: PrinterDriver?, installed: PrinterDescription?) {
        let read = (installed?.programs ?? []).compactMap { fact(printer.architectures, $0) }.filter { !$0.isEmpty }
        let isIntelOnly = read.isEmpty ? driver?.architectures.map { !$0.isEmpty && !$0.contains(.arm64) } ?? false : read.contains { !$0.contains(.arm64) }
        guard isIntelOnly else { return }
        // Without having read the programs, it's only known of the version that was looked at.
        let isSure = !read.isEmpty || driver?.version == nil || installed.map { Self.isSameVersion($0.version, as: driver?.version ?? "") } == true
        let version = isSure ? "It" : "Version \(driver?.version ?? "")", this = installed == nil ? "the one you install" : "this one"
        if let major = host.system.first, major >= 28 {
            add("driver.intelOnly", isSure ? .problem : .warning, "The driver \(isSure ? "can’t" : "may not") run on this version of macOS.",
                "\(version) was made for Intel Macs, and macOS no longer runs Intel drivers from version 28. "
                    + (isSure ? "Nothing prints without one for Apple silicon: ask \(maker) for it." : "Check with \(maker) that there’s one for Apple silicon."), pageRemedy)
        } else if !host.hasRosetta {
            add("driver.intelOnly", isSure ? .problem : .warning, "The driver \(isSure ? "needs" : "may need") Rosetta.",
                (isSure ? "It was made for Intel Macs, and Rosetta, the part of macOS that runs Intel software, isn’t installed here, so nothing prints."
                    : "\(version) was made for Intel Macs. If \(this) is too, nothing prints until Rosetta, the part of macOS that runs Intel software, is installed.")
                    + " This command installs it: look it over, then run it in Terminal.", .copyCommand("softwareupdate --install-rosetta"))
        } else {
            add("driver.intelOnly", .warning, "The driver \(isSure ? "stops" : "may stop") working in macOS 28.",
                "\(version) was made for Intel Macs and runs with Rosetta, which macOS 28 won’t have for drivers. "
                    + "Look for one for Apple silicon from \(maker) before updating this Mac.", pageRemedy)
        }
    }

    /// "15.4" as numbers; nil when it isn't a version.
    private static func version(_ text: String?) -> [Int]? {
        guard let parts = text?.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false).map({ Int($0) }),
              !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }

    /// Whether an installed driver is the version the catalog has, which may leave out its last numbers: "1.25.353" is "1.25".
    private static func isSameVersion(_ installed: String, as known: String) -> Bool {
        let installed = installed.trimmingCharacters(in: .whitespaces), known = known.trimmingCharacters(in: .whitespaces)
        guard let first = version(installed), let second = version(known) else { return installed.caseInsensitiveCompare(known) == .orderedSame }
        let count = max(first.count, second.count)
        // "2" is "2.0".
        let padded = first + Array(repeating: 0, count: count - first.count)
        return padded.starts(with: second)
    }

    private mutating func checkSystem(of driver: PrinterDriver) {
        guard !host.system.isEmpty else { return }
        let system = host.system.map(String.init).joined(separator: ".")
        // "15" takes in 15.7.
        if let highest = Self.version(driver.maximumSystem), highest.lexicographicallyPrecedes(host.system.prefix(highest.count)) {
            add("driver.systemNewer", .warning, "This macOS is newer than the driver’s maker lists.",
                "\(maker) lists the driver up to macOS \(driver.maximumSystem ?? ""), and this Mac has \(system). "
                    + "It may still work: print one card before a batch, or look for a newer driver.", pageRemedy)
        }
        if let lowest = Self.version(driver.minimumSystem),
           (host.system + Array(repeating: 0, count: max(lowest.count - host.system.count, 0))).lexicographicallyPrecedes(lowest) {
            add("driver.systemOlder", .warning, "The driver is for a newer macOS.",
                "\(maker) lists the driver from macOS \(driver.minimumSystem ?? ""), and this Mac has \(system).", pageRemedy)
        }
    }

    private mutating func checkVersion(of driver: PrinterDriver, installed: PrinterDescription) {
        guard let known = driver.version, !known.isEmpty, !installed.version.isEmpty, !Self.isSameVersion(installed.version, as: known) else { return }
        add("driver.version", .note, "DogTags knows another version of this driver.",
            "What it knows comes from version \(known), and this Mac has \(Self.short(installed.version)). Print one card and look at it before a batch.")
    }

    // MARK: Driver's files

    private mutating func checkParts(of description: PrinterDescription) {
        func files(_ list: [String], _ access: PrinterReport.Access) -> [String] { list.filter { fact(printer.access, $0) == access } }
        let reasons = Set(printer.reasons.map { Self.reading($0).name })
        let missing = files(description.programs, .missing), blocked = files(description.programs, .unreadable)
        if !missing.isEmpty || reasons.contains("cups-missing-filter") {
            let which = missing.isEmpty ? "a program" : Self.list(missing.map { "“\(Self.short(($0 as NSString).lastPathComponent))”" })
            add("driver.programsMissing", .problem, "Part of the driver is missing.",
                "macOS can’t find \(which) that the driver prints with, so nothing prints. Install the driver again.", pageRemedy)
        }
        let blockedFiles = files(description.files, .unreadable), command = Self.command(opening: blocked + blockedFiles)
        let how = command == nil ? "Installing the driver again may put that right." : "This command opens them: look it over, then run it in Terminal."
        if !blocked.isEmpty {
            add("driver.programsBlocked", .problem, "macOS can’t open part of the driver.",
                "The driver’s files are closed to the printing system, so nothing prints. \(how)", command ?? pageRemedy)
        } else if reasons.contains("cups-insecure-filter") {
            add("driver.programsUnsafe", .problem, "macOS won’t run the driver.",
                "Others who use this Mac could change its files, so macOS doesn’t trust them and nothing prints. Install the driver again.", pageRemedy)
        }
        let profiles = Set(description.colorProfiles)
        // The command for its programs opens these too, and installing the driver again brings them back.
        guard blocked.isEmpty, !has("driver.programsMissing") else { return }
        if blockedFiles.contains(where: profiles.contains) {
            add("driver.filesBlocked", .warning, "Colors aren’t corrected for this printer.",
                "macOS can’t open the driver’s color profiles: they’re closed to the printing system. It still prints, with colors a little off, and cards printed once that’s put right look a little different. \(how)", command)
        } else if files(description.files, .missing).contains(where: profiles.contains) {
            add("driver.filesMissing", .warning, "Colors aren’t corrected for this printer.",
                "The driver’s color profiles are missing. It still prints, with colors a little off. "
                    + "Installing the driver again may bring them back.", pageRemedy)
        } else if !blockedFiles.isEmpty {
            add("driver.filesBlocked", .note, "Some of the driver’s own settings can’t be shown.",
                "macOS can’t open the part of the driver that shows them. \(how)", command)
        } else if !files(description.files, .missing).isEmpty {
            add("driver.filesMissing", .note, "Some of the driver’s own settings can’t be shown.",
                "The part of the driver that shows them is missing. Installing the driver again may bring it back.", pageRemedy)
        }
    }

    /// The command that lets everyone read the folders these files are in; nil unless every one of them is a maker's own folder in
    /// `/Library/Printers` with an ordinary name, so nothing in a driver's description can make it do anything else.
    static func command(opening files: [String]) -> PrinterFinding.Remedy? {
        let root = "/Library/Printers/"
        var folders: [String] = []
        for file in files {
            let parts = file.dropFirst(root.count).split(separator: "/", omittingEmptySubsequences: false)
            guard file.hasPrefix(root), parts.count > 1, let folder = parts.first, !folder.isEmpty,
                  parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasPrefix(" ") && !$0.hasSuffix(" ") }),
                  file.utf8.allSatisfy(isPlain) else { return nil }
            let path = "'\(root)\(folder)'"
            if !folders.contains(path) { folders.append(path) }
        }
        return folders.isEmpty || folders.count > 5 ? nil : .copyCommand("sudo chmod -R a+rX " + folders.joined(separator: " "))
    }

    private static func isPlain(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"): true
        default: " /._-+".utf8.contains(byte)
        }
    }

    private static func list(_ items: [String]) -> String {
        let shown = items.prefix(3)
        guard items.count == shown.count else { return shown.joined(separator: ", ") + " and \(items.count - shown.count) more" }
        return shown.count > 1 ? shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1] : shown.joined()
    }

    // MARK: State

    /// CUPS's reason and how bad it is: "media-empty-error".
    private static func reading(_ reason: String) -> (name: String, severity: PrinterFinding.Severity, isError: Bool) {
        let reason = reason.lowercased()
        for (ending, severity) in [("-error", PrinterFinding.Severity.problem), ("-warning", .warning), ("-report", .warning)] where reason.hasSuffix(ending) {
            return (String(reason.dropLast(ending.count)), severity, severity == .problem)
        }
        return (reason, .problem, false)
    }

    /// Whether a reason is about the ribbon, ink or toner, rather than another part that wears out.
    private static func isAboutSupplies(_ reason: String) -> Bool {
        (reason.hasPrefix("marker-") || reason.hasPrefix("toner-")) && !["waste", "cleaner", "developer", "fuser", "opc"].contains { reason.contains($0) }
    }

    private mutating func checkState() {
        let reasons = printer.reasons.prefix(100).map(Self.reading).sorted { $0.severity > $1.severity }
        let items = isCardPrinter ? "cards" : "paper", item = isCardPrinter ? "card" : "sheet"
        // What the printer said before it was plugged in again doesn't count.
        let isAway = printer.isConnected == false
            || (printer.isConnected == nil && reasons.contains { ["offline", "shutdown", "timed-out"].contains($0.name) })
        if isAway {
            add("connection.offline", .problem, "It isn’t connected.", "Check that it’s switched on and its cable is in. What’s printed now waits until it’s back.")
        }
        if printer.isPaused || reasons.contains(where: { $0.name == "paused" || $0.name == "moving-to-paused" }) {
            add("queue.paused", .problem, "It’s paused.",
                "What’s printed waits until it’s resumed. Open the printer in System Settings to see what’s waiting and resume it.", .openPrinterSettings)
        }
        var hasUnknownError = false
        for (reason, severity, isError) in reasons {
            let isSupply = Self.isAboutSupplies(reason)
            switch reason {
            case "media-empty", "media-needed", "input-media-supply-empty":
                add("cards.empty", severity, "It’s out of \(items).",
                    isCardPrinter ? "Put more in its hopper, holding them by their edges." : "Put more in its tray.")
            case "media-jam":
                add("cards.jam", severity, "A \(item) is stuck.", "Open the printer and take it out gently. A \(item) that jammed isn’t printed again by itself.")
            case "input-tray-missing", "input-media-tray-missing":
                add("cards.tray", severity, "Its \(isCardPrinter ? "hopper" : "tray") isn’t in place.", "Put it back in until it clicks.")
            case "cover-open", "door-open", "interlock-open", "input-media-cover-open":
                add("cover.open", severity, "Its cover is open.", "Close it until it clicks.")
            case "output-area-full", "output-tray-missing":
                add("output.full", severity, "There’s no room for finished \(items).", "Take out the ones that are done, and check that the tray they fall into is in place.")
            case _ where isSupply && reason.hasSuffix("-missing"):
                add("ribbon.missing", severity, isCardPrinter ? "There’s no ribbon in it." : "Its ink or toner isn’t in place.",
                    isCardPrinter ? "Put in the ribbon that’s chosen for it in DogTags." : "Put it back in until it clicks.")
            case _ where isSupply && reason.hasSuffix("-empty") && !reason.hasSuffix("almost-empty"):
                add("ribbon.empty", severity, isCardPrinter ? "It’s out of ribbon." : "It’s out of ink or toner.",
                    isCardPrinter ? "Put in a new one, of the kind that’s chosen for it in DogTags." : "Put in a new cartridge.")
            case _ where isError && !["offline", "shutdown", "timed-out", "paused", "cups-missing-filter", "cups-insecure-filter"].contains(reason):
                hasUnknownError = true
            default: break
            }
        }
        if reasons.contains(where: { $0.name == "media-low" || $0.name == "input-media-supply-low" }), !has("cards.empty") {
            add("cards.low", .warning, "It’s running low on \(items).", "Add more before a batch.")
        }
        if hasUnknownError, !isAway {
            let message = Self.short(printer.message)
            add("printer.fault", .problem, "The printer reports a problem.",
                message.isEmpty ? "It doesn’t say more to macOS: look at its own screen or lights." : "It says “\(message)”. Its own screen or lights may say more.")
        }
    }

    private mutating func checkSupplies() {
        // A ribbon that's used up or out was said, and some drivers make their levels up.
        guard driver?.reportsSupplies != false, !(isCardPrinter && (has("ribbon.empty") || has("ribbon.missing"))) else { return }
        let low = printer.supplies.prefix(50).compactMap { supply -> String? in
            guard let level = supply.level, (0...10).contains(level), !(level == 0 && has("ribbon.empty")) else { return nil }
            let name = Self.short(supply.name)
            return "\(name.isEmpty ? "one supply" : name) at \(level)%"
        }
        let isSaidLow = printer.reasons.prefix(100).map { Self.reading($0).name }.contains { reason in
            Self.isAboutSupplies(reason) && (reason.hasSuffix("-low") || reason.hasSuffix("-almost-empty"))
        }
        guard !low.isEmpty || isSaidLow else { return }
        let ahead = isCardPrinter ? "Have a new ribbon ready before a batch." : "Have new ones ready before a batch."
        add("supplies.low", .warning, "Supplies are running low.",
            (low.isEmpty ? "The printer says its \(isCardPrinter ? "ribbon" : "ink or toner") is nearly used up. " : "The printer reports \(Self.list(low)). ") + ahead)
    }

    // MARK: Queue

    private mutating func checkQueue() {
        guard isCardPrinter else { return }
        if printer.isDefault {
            add("queue.default", .warning, "It’s the Mac’s default printer.",
                "A document printed from another app without choosing a printer comes out on cards. Choose another default printer in System Settings.",
                .openPrinterSettings)
        }
        if !has("driver.generic"), let paper = description?.papers.first(where: { $0.id == description?.defaultPaper }), !isCard(paper.size) {
            add("paper.notCard", .warning, "Its usual paper isn’t a card.",
                "It’s set to “\(Self.short(paper.title))”. DogTags asks for the card’s own size each time, but other apps print at this one.")
        }
    }

    /// Whether a paper is the size of a card the printer takes, either way up, give or take what drivers add for printing past the edge.
    private func isCard(_ size: CGSize) -> Bool {
        let long = Units.millimeters(fromPoints: max(size.width, size.height)), short = Units.millimeters(fromPoints: min(size.width, size.height))
        let taken = (match?.model?.cards ?? []).compactMap(CardStock.standard(id:)) + [.cr80, .cr79]
        return taken.contains { abs($0.width - long) <= 3 && abs($0.height - short) <= 3 }
    }

    // MARK: Notes

    /// What the catalog says is worth knowing, but for what's been looked at here: its files and what it runs on.
    private mutating func addNotes(driver: PrinterDriver?) {
        var said: Set<String> = []
        func isNews(_ note: String) -> Bool {
            if note.localizedCaseInsensitiveContains("Rosetta"), has("driver.intelOnly") { return false }
            let hasProfilesLookedAt = description?.colorProfiles.contains { printer.access[$0] != nil } == true
            if note.localizedCaseInsensitiveContains("color profile"), hasProfilesLookedAt { return false }
            return !note.isEmpty && said.insert(note).inserted
        }
        for (index, note) in (driver?.notes ?? []).enumerated() where isNews(note) { add("driver.note.\(index + 1)", .note, note) }
        for (index, note) in (match?.model?.notes ?? []).enumerated() where isNews(note) { add("model.note.\(index + 1)", .note, note) }
    }

    /// What "ready" rests on.
    private var readiness: String {
        let start = "Nothing looks wrong, as far as can be told without printing."
        guard let model = match?.model, let driver, let description, isKnown(driver), !description.isAirPrint else { return start }
        switch (model.evidence, driver.evidence) {
        case (.printed, .printed): return start
        case (.guide, _), (_, .guide): return start + " What DogTags knows of this printer is from its maker’s own guides, so print a test card before a batch."
        default: return start + " What DogTags knows of this printer is from its driver, not from printed cards, so print a test card before a batch."
        }
    }
}
