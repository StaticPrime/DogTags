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

    /// Ribbons, sides, resolution and card sizes, as far as they're known. `choices` has what was said of a printer that's sold with
    /// and without the part that turns cards over.
    func abilities(with choices: PrinterChoices) -> [DoctorFact] {
        if isScanner { return [] }
        guard let model else { return unknownAbilities }
        var facts: [DoctorFact] = []
        if !ribbons.isEmpty { facts.append(DoctorFact("Ribbons", ribbons)) }
        facts.append(DoctorFact("Prints with", Self.words(for: model.method)))
        if model.kind == .card, let sides = sides(of: model, with: choices) { facts.append(DoctorFact("Two-sided badges", sides)) }
        facts.append(DoctorFact("Resolution", Self.resolution(model.dotsPerInch)))
        let sizes = model.cards.compactMap { CardStock.standard(id: $0)?.name }
        if !sizes.isEmpty { facts.append(DoctorFact("Card sizes", sizes)) }
        if model.margin > 0 {
            facts.append(DoctorFact("Edges", "Leaves \(LengthUnit.millimeters.format(model.margin)) bare all round"))
        } else if model.kind == .card {
            facts.append(DoctorFact("Edges", "Prints to the edge of the card"))
        }
        // Until there's a driver, nothing can be said of what goes through it.
        if model.kind == .card, report.description != nil || direct != nil { facts.append(DoctorFact("Magnetic stripe", stripe)) }
        return facts
    }

    /// How it prints the two sides of a card, no surer than DogTags is; nil when nothing is known of it.
    private func sides(of model: PrinterModel, with choices: PrinterChoices) -> String? {
        let oneSide = "One side at a time: the cards go through again for their backs"
        // Before there's a driver, what the printer does by itself is all there is to say.
        guard report.description != nil else {
            if model.sidesVary { return "It’s sold with and without a card turner, so that depends on yours" }
            if model.sides > 1 { return "Both sides at once: it turns each card over" }
            return profile.knowsHowSidesPrint ? oneSide : nil
        }
        if profile.printsBothSides(with: choices) { return "Both sides at once: it turns each card over" }
        if profile.mayPrintBothSides, choices.turnsCards == false { return oneSide }
        if profile.knowsHowSidesPrint, !profile.mayPrintBothSides {
            return model.sides > 1 || model.sidesVary ? "One side at a time: its driver doesn’t offer to turn cards over" : oneSide
        }
        if model.sidesVary { return "It’s sold with and without a card turner, so that depends on yours" }
        // The driver's own settings decide: it isn't known what they are, or another driver is in the maker's place.
        return model.sides > 1 ? "It can turn cards over, if its driver is set to" : "Its driver’s own settings decide"
    }

    /// Whether DogTags can write a magnetic stripe with it, said the way the Magnetic Stripe sheet does.
    private var stripe: String {
        guard let writer = StripeWriter(name: name, profile: profile) else {
            let others = profile.isDirect ? nil : direct.flatMap { StripeWriter(name: name, profile: $0.profile) }
            return others == nil ? "DogTags can’t write it with this \(profile.isDirect ? "printer" : "driver")"
                : "DogTags can write it with Print Directly, if there’s a stripe encoder in the printer"
        }
        let tracks = writer.tracks.map { "\($0.rawValue)" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let what = writer.tracks.count == StripeTrack.allCases.count ? "it" : "\(writer.tracks.count == 1 ? "track" : "tracks") \(tracks)"
        return "DogTags can write \(what) as each card prints, if there’s a stripe encoder in the printer"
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
            // A card printer with nothing but paper to choose from has a driver that isn't made for it.
            guard usesCardPaper else { return [] }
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
        // What DogTags' own driver does is said, and that it's untried, with what was found.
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
        if let direct {
            let status = report.direct?.status
            facts.append(DoctorFact("Print Directly", "DogTags’ own driver, \(Self.words(for: direct.way))"))
            if let ribbon = status.flatMap(DirectWords.ribbon) { facts.append(DoctorFact(Self.ribbonTitle, String(ribbon.prefix(80)))) }
            if let firmware = status?.firmware, !firmware.isEmpty { facts.append(DoctorFact(Self.firmwareTitle, String(firmware.prefix(40)))) }
        }
        if profile.isDirect { return facts }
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

    /// What a printer says of itself.
    static let ribbonTitle = "Ribbon in it", firmwareTitle = "Firmware"

    /// How DogTags gets to a printer by itself, without its address.
    private static func words(for way: DirectPrinter.Way) -> String {
        switch way {
        case .usb: "over USB"
        case .address, .announced: "over the network"
        case .queue: "through the printer macOS has for it"
        }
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
