import DogTagsKit
import Foundation

/// What a printer can do and what its driver is made of, in plain words, for Printer Doctor to list.
struct DoctorFact: Identifiable, Equatable {
    let title: String
    /// Each on a line of its own.
    let lines: [String]

    var id: String { title }

    init(_ title: String, _ lines: [String]) {
        self.title = title
        self.lines = lines
    }

    init(_ title: String, _ line: String) { self.init(title, [line]) }
}

extension DoctorPrinter {
    // MARK: What it can do

    /// Ribbons, sides, resolution and card sizes, as far as they're known.
    var abilities: [DoctorFact] {
        if isScanner { return [] }
        guard let model else { return unknownAbilities }
        var facts: [DoctorFact] = []
        if !ribbons.isEmpty { facts.append(DoctorFact("Ribbons", ribbons)) }
        facts.append(DoctorFact("Prints with", Self.words(for: model.method)))
        if model.kind == .card {
            facts.append(DoctorFact("Two-sided badges", profile.printsBothSides ? "Both sides at once: it turns each card over"
                : "One side at a time: the cards go through again for their backs"))
        }
        facts.append(DoctorFact("Resolution", Self.resolution(model.dotsPerInch)))
        let sizes = model.cards.compactMap { CardStock.standard(id: $0)?.name }
        if !sizes.isEmpty { facts.append(DoctorFact("Card sizes", sizes)) }
        if model.margin > 0 {
            facts.append(DoctorFact("Edges", "Leaves \(LengthUnit.millimeters.format(model.margin)) bare all round"))
        } else if model.kind == .card {
            facts.append(DoctorFact("Edges", "Prints to the edge of the card"))
        }
        if model.kind == .card, !profile.settings.isEmpty {
            let writes = [SettingRole.track1, .track2, .track3].contains { profile.setting($0) != nil }
            facts.append(DoctorFact("Magnetic stripe", writes ? "DogTags can write it as the card prints" : "DogTags can’t write it with this driver"))
        }
        return facts
    }

    /// The ribbons that can be chosen, or for a printer with no driver yet, the ones its maker's driver has.
    private var ribbons: [String] {
        if let ribbon = profile.setting(.ribbon) { return ribbon.choices.map(\.title) }
        guard report.description == nil else { return [] }
        return profile.match?.driver?.settings.first { $0.role == .ribbon }?.choices.map(\.title) ?? []
    }

    /// For a printer DogTags doesn't know, what its driver says.
    private var unknownAbilities: [DoctorFact] {
        guard let description = report.description else { return [] }
        var facts: [DoctorFact] = []
        if isCardPrinter {
            let sizes = description.papers.prefix(6).map { $0.title.isEmpty ? $0.id : $0.title }
            if !sizes.isEmpty { facts.append(DoctorFact("Card sizes", sizes)) }
        } else {
            facts.append(DoctorFact("Badges", "On sheets of paper, labels or badge stock: File ▸ Print on Sheets…"))
        }
        if let dots = description.defaultResolution.flatMap(Self.dots) { facts.append(DoctorFact("Resolution", Self.resolution(dots))) }
        return facts
    }

    /// How sure DogTags is of what it says a printer can do; nil when it only repeats the driver.
    var evidence: String? {
        guard let match = profile.match, let model = match.model else { return nil }
        let known = [model.evidence, match.driver?.evidence].compactMap { $0 }
        if known.contains(.guide) { return "From \(match.maker.name)’s own guides. None of this has been checked with the printer itself." }
        if known.contains(.driver) { return "From the printer’s driver. No card has been printed to check it." }
        return "Checked on printed cards."
    }

    private static func words(for method: PrinterModel.Method) -> String {
        switch method {
        case .dyeSublimation: "A ribbon, straight onto the card"
        case .retransfer: "A ribbon, onto a film that’s pressed onto the card"
        case .resin: "A one-color ribbon"
        case .rewritable: "Heat, on rewritable cards"
        case .inkjet: "Ink, on cards made for inkjets"
        }
    }

    private static func resolution(_ dots: Double) -> String { "\(Int(dots.rounded()).formatted()) dots per inch" }

    /// "300dpi" or "600x1200dpi" as a number: the smaller one, when they differ.
    static func dots(_ resolution: String) -> Double? {
        let text = resolution.lowercased()
        guard text.hasSuffix("dpi") else { return nil }
        let numbers = text.dropLast(3).split(separator: "x", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...2).contains(numbers.count), let least = numbers.compactMap({ $0 }).min(), !numbers.contains(nil), (30...10_000).contains(least) else { return nil }
        return Double(least)
    }

    // MARK: Its driver

    /// What the printing system says of it, in its own words.
    static let reasonsTitle = "Reports"

    /// The driver's name, version, programs and what they run on, for the details.
    func driverDetails(on host: PrinterHost) -> [DoctorFact] {
        var facts: [DoctorFact] = []
        // What the catalog says is of the maker's driver, not of another that's in its place.
        let known = has("driver.other") || has("driver.generic") ? nil : profile.match?.driver
        if let description = report.description {
            if let name = [description.nickName, description.modelName, known?.name ?? ""].first(where: { !$0.isEmpty }) {
                facts.append(DoctorFact("Driver", description.isAirPrint ? "\(name), macOS’s own" : name))
            }
            if !description.version.isEmpty { facts.append(DoctorFact("Version", description.version)) }
        } else if let known {
            facts.append(DoctorFact(report.queue == nil ? "Driver to get" : "Driver", known.name))
        }
        if let version = known?.version, !version.isEmpty { facts.append(DoctorFact("Version DogTags knows", version)) }
        if let systems = known.flatMap(Self.systems) { facts.append(DoctorFact("Made for", systems)) }
        let programs = report.description?.programs ?? []
        if !programs.isEmpty {
            facts.append(DoctorFact("Programs", programs.prefix(12).map { "\(($0 as NSString).lastPathComponent): \(condition(ofProgram: $0, on: host))" }))
        } else if let architectures = known?.architectures, !architectures.isEmpty {
            facts.append(DoctorFact("Runs on", Self.words(for: Set(architectures), on: host)))
        }
        if let connection { facts.append(DoctorFact("Connection", connection)) }
        if !report.reasons.isEmpty { facts.append(DoctorFact(Self.reasonsTitle, report.reasons.prefix(12).map { String($0.prefix(80)) })) }
        return facts
    }

    /// The macOS versions a driver's maker lists.
    private static func systems(for driver: PrinterDriver) -> String? {
        switch (driver.minimumSystem, driver.maximumSystem) {
        case let (lowest?, highest?): lowest == highest ? "macOS \(lowest)" : "macOS \(lowest) to \(highest)"
        case let (lowest?, nil): "macOS \(lowest) and later"
        case let (nil, highest?): "macOS up to \(highest)"
        case (nil, nil): nil
        }
    }

    /// Whether a program of the driver's is there, and what it runs on.
    private func condition(ofProgram program: String, on host: PrinterHost) -> String {
        let path = PrinterScout.programPath(program)
        switch report.access[path] ?? report.access[program] {
        case .missing: return "missing"
        case .unreadable: return "closed to macOS"
        case .readable, nil: break
        }
        if let read = report.architectures[path] ?? report.architectures[program], !read.isEmpty { return Self.words(for: read, on: host) }
        if let known = profile.match?.driver?.architectures, !known.isEmpty, !has("driver.other"), !has("driver.generic") {
            return "\(Self.words(for: Set(known), on: host)), by what DogTags knows of it"
        }
        return "DogTags can’t look inside it"
    }

    private static func words(for architectures: Set<PrinterDriver.Architecture>, on host: PrinterHost) -> String {
        if architectures.contains(.arm64) { return architectures.contains(.x86_64) ? "Apple silicon and Intel" : "Apple silicon" }
        if let major = host.system.first, major >= 28 { return "Intel only" }
        return host.hasRosetta ? "Intel only, runs with Rosetta" : "Intel only, needs Rosetta"
    }

    /// How it's connected, without its address.
    var connection: String? {
        guard report.queue != nil else { return "USB" }
        let words: String? = switch report.address?.prefix(while: { $0 != ":" }).lowercased() {
        case "usb": "USB"
        case "ipp", "ipps", "http", "https", "socket", "lpd", "dnssd", "smb": "Network"
        default: nil
        }
        guard let words else { return nil }
        return report.isConnected == false ? "\(words), not there now" : words
    }
}

// MARK: - Remedies

extension PrinterFinding.Remedy {
    /// What its button says. DogTags only opens a page or System Settings, or copies: it never runs a command.
    func title(maker: String?) -> String {
        switch self {
        case .openPage: maker.map { "Open \($0)’s Page" } ?? "Open the Driver’s Page"
        case .openPrinterSettings: "Open Printers & Scanners"
        case .copyCommand: "Copy Command"
        }
    }

    /// Where the button goes.
    var help: String {
        switch self {
        case let .openPage(url): "Opens \(url.host() ?? "the page") in your browser"
        case .openPrinterSettings: "Opens Printers & Scanners in System Settings"
        case .copyCommand: "Copies the command, to paste in Terminal"
        }
    }
}

/// What a command DogTags offers does, for someone to read before they run it.
enum DoctorCommand {
    static func explanation(of command: String) -> String {
        let opens = "sudo chmod -R a+rX "
        if command == "softwareupdate --install-rosetta" {
            return "It downloads Rosetta from Apple and installs it. Terminal shows Apple’s license to agree to, and may ask for an administrator’s password. DogTags never runs it."
        }
        if command.hasPrefix(opens) {
            let folders = command.dropFirst(opens.count).split(separator: "'").map(String.init).filter { $0.hasPrefix("/") }
            return "It lets everyone who uses this Mac open what’s in \(folders.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))), without changing what’s in the files. "
                + "Terminal asks for an administrator’s password, and shows nothing as it’s typed. DogTags never runs it."
        }
        return "Look it over, then paste it in Terminal, which may ask for an administrator’s password. DogTags never runs it."
    }
}
