import DogTagsKit
import Foundation

/// A printer in Printer Doctor: what was found out about it, and what there is to say.
struct DoctorPrinter: Identifiable, Equatable {
    /// Where it's listed, in this order.
    enum Group: CaseIterable {
        case cards, others, notAdded

        var title: String {
            switch self {
            case .cards: "Card Printers"
            case .others: "Other Printers"
            case .notAdded: "Plugged In, Not Added"
            }
        }
    }

    /// How a printer is, in a word or two.
    struct Status: Equatable {
        var words: String
        var severity: PrinterFinding.Severity
    }

    let id: String
    let printer: PrinterRegistry.Printer
    /// What there is to say, worst first.
    let findings: [PrinterFinding]
    /// The way DogTags has to print to it by itself; nil when it has none.
    let direct: DirectPrinter?

    var name: String { printer.name }
    var report: PrinterReport { printer.report }
    var profile: PrinterProfile { printer.profile }
    var model: PrinterModel? { profile.match?.model }

    /// - Parameters:
    ///   - id: One no other printer in the list has: two of a kind that are only plugged in go by one name.
    ///   - heard: What it said of itself, when DogTags prints to it by itself.
    init(_ printer: PrinterRegistry.Printer, id: String? = nil, on host: PrinterHost, catalog: PrinterCatalog, direct: DirectPrinter? = nil, heard: DirectHearing? = nil) {
        self.id = id ?? printer.id
        self.direct = direct
        var printer = printer
        if let direct {
            var report = printer.report
            report.direct = Self.report(of: direct, heard)
            // With no driver of its maker's on this Mac, DogTags' own is all it can be printed to with.
            printer = .init(report: report, profile: report.queue == nil ? direct.profile : printer.profile)
        }
        self.printer = printer
        // What the print panel goes by, when it knows the printer, so the two agree.
        if let match = printer.profile.match, match.model != nil {
            findings = PrinterDiagnosis.findings(for: printer.report, on: host, match: match)
        } else {
            findings = PrinterDiagnosis.findings(for: printer.report, on: host, catalog: catalog)
        }
    }

    /// What was last chosen for it in the print panel, or in Print Directly for one that macOS doesn't have.
    var choices: PrinterChoices {
        (report.queue ?? direct.map(PrintDirectlyModel.queue)).map { PrinterRegistry.shared.choices(forQueue: $0) } ?? PrinterChoices()
    }

    // MARK: What kind it is

    var group: Group {
        if report.queue == nil, direct == nil { return .notAdded }
        return isCardPrinter ? .cards : .others
    }

    /// Whether it prints on cards: one the catalog knows, one by a maker of nothing but card printers, or one whose usual paper is
    /// the size of a card.
    var isCardPrinter: Bool {
        // A card printer that was set up with a generic driver may only be known by where it's plugged in, which the diagnosis looks at.
        if model != nil { return profile.isCardPrinter }
        return profile.match != nil || has("driver.generic") || usesCardPaper
    }

    var usesCardPaper: Bool {
        guard let description = report.description, let paper = description.papers.first(where: { $0.id == description.defaultPaper }) else { return false }
        let long = Units.millimeters(fromPoints: max(paper.size.width, paper.size.height)), short = Units.millimeters(fromPoints: min(paper.size.width, paper.size.height))
        return [CardStock.cr80, .cr79].contains { abs($0.width - long) <= 3 && abs($0.height - short) <= 3 }
    }

    var isScanner: Bool { report.description?.isScannerOnly == true }

    func has(_ finding: String) -> Bool { findings.contains { $0.id == finding } }

    // MARK: The test card

    /// Why no test card can come out of it, in a sentence; nil when one can. A printer that's only switched off or out of cards prints
    /// it once that's put right, so it isn't stopped here.
    var noTestCard: String? {
        if report.queue == nil { return "It can print one once it’s been added to this Mac." }
        if isScanner { return "It can’t print." }
        let isStopped = findings.contains { $0.severity == .problem && $0.id.hasPrefix("driver.") }
        return isStopped ? "Its driver has a problem that stops it printing. Put that right first." : nil
    }

    // MARK: In a word or two

    var status: Status {
        guard let worst = findings.first(where: { $0.severity >= .warning }) else {
            if has("direct.busy") { return Status(words: "Busy", severity: .good) }
            // One that macOS doesn't have is only called ready when it says so itself.
            return Status(words: report.queue != nil || has("ready") ? "Ready" : direct == nil ? "Plugged in" : "Found", severity: .good)
        }
        return Status(words: Self.words(for: worst, isCardPrinter: isCardPrinter || group == .notAdded), severity: worst.severity)
    }

    private static func words(for finding: PrinterFinding, isCardPrinter: Bool) -> String {
        let isProblem = finding.severity == .problem
        switch finding.id {
        case "queue.scannerOnly": return "Only a scanner"
        case "queue.none": return "Not added"
        case "queue.paused": return "Paused"
        case "connection.offline": return "Not connected"
        case "driver.missing": return "Needs a driver"
        case "driver.notForMac": return "No Mac driver"
        case "driver.generic": return "Wrong driver"
        case "driver.programsMissing": return "Driver incomplete"
        case "driver.programsBlocked", "driver.programsUnsafe": return "Driver can’t run"
        case "driver.intelOnly" where isProblem:
            if case .copyCommand = finding.remedy { return "Needs Rosetta" }
            return "Driver can’t run"
        case "cards.empty": return isCardPrinter ? "Out of cards" : "Out of paper"
        case "cards.low", "supplies.low": return "Running low"
        case "cards.jam": return isCardPrinter ? "Card stuck" : "Paper stuck"
        case "cards.tray": return isCardPrinter ? "Hopper missing" : "Tray missing"
        case "cover.open": return "Cover open"
        case "output.full": return "Output full"
        case "ribbon.missing": return isCardPrinter ? "No ribbon" : "No ink"
        case "ribbon.empty": return isCardPrinter ? "Out of ribbon" : "Out of ink"
        case "ribbon.low": return "Running low"
        case "ribbon.wrong": return "Wrong ribbon"
        case "stripe.notWritten": return "Stripe not written"
        case "direct.unreached": return "Not reached"
        default: return isProblem ? "Has a problem" : "Needs attention"
        }
    }

    // MARK: What it is

    /// The maker and model, when they say more than its name: "IDP SMART-21".
    var kind: String? {
        guard let kind = profile.match?.title else { return nil }
        return kind.caseInsensitiveCompare(name) == .orderedSame ? nil : kind
    }

    var symbolName: String {
        if isScanner { return "scanner" }
        if group == .notAdded { return "cable.connector" }
        return isCardPrinter ? "person.text.rectangle" : "printer"
    }
}

// MARK: - Printers DogTags prints to by itself

extension DoctorPrinter {
    /// The way DogTags has to each printer macOS knows of, by its place among them, and the printers macOS doesn't know of.
    ///
    /// A printer can be found in several ways. The one it can answer by goes first. Of two that are the same model, the one that's plugged in
    /// without having been added is there for certain, and one that was added may not be.
    static func ways(to printers: [PrinterRegistry.Printer], among direct: [DirectPrinter]) -> (found: [Int: DirectPrinter], others: [DirectPrinter]) {
        var found: [Int: DirectPrinter] = [:], others: [DirectPrinter] = []
        func isQueue(_ way: DirectPrinter.Way) -> Bool { if case .queue = way { true } else { false } }
        for way in direct.filter({ !isQueue($0.way) }) + direct.filter({ isQueue($0.way) }) {
            func isThere(_ place: Int) -> Bool { printers[place].report.queue == nil }
            let alike = printers.indices.filter { isSame(printers[$0], as: way) }, same = alike.filter(isThere) + alike.filter { !isThere($0) }
            if let place = same.first(where: { found[$0] == nil }) {
                found[place] = way
            } else if same.isEmpty, !isQueue(way.way) {
                others.append(way)
            }
        }
        return (found, others)
    }

    private static func isSame(_ printer: PrinterRegistry.Printer, as direct: DirectPrinter) -> Bool {
        if case let .queue(queue) = direct.way { return printer.report.queue == queue }
        guard let match = printer.profile.match, let own = direct.profile.match, match.maker.id == own.maker.id, let model = match.model, model.id == own.model?.id else { return false }
        let address = printer.report.address.map { $0.removingPercentEncoding ?? $0 }?.lowercased() ?? "", scheme = address.prefix { $0 != ":" }
        return switch direct.way {
        case .usb: printer.report.queue == nil || scheme == "usb"
        case let .address(host, _): !host.isEmpty && URLComponents(string: address)?.host == host.lowercased()
        case let .announced(name, _, _): !name.isEmpty && scheme == "dnssd" && address.contains(name.lowercased())
        case .queue: false
        }
    }

    /// A printer only DogTags knows of, as the registry would have it.
    static func onlyDirect(_ direct: DirectPrinter) -> PrinterRegistry.Printer {
        let match = direct.profile.match
        return .init(report: PrinterReport(name: direct.name, identity: PrinterIdentity(manufacturer: match?.maker.name, model: match?.model?.name ?? direct.name)), profile: direct.profile)
    }

    fileprivate static func report(of direct: DirectPrinter, _ heard: DirectHearing?) -> PrinterReport.Direct {
        let isQueue = if case .queue = direct.way { true } else { false }
        return switch heard {
        case nil: .init(hearsAnswers: !isQueue)
        case .onlySends: .init(hearsAnswers: !isQueue, isAsked: isQueue)
        case let .said(status): .init(hearsAnswers: true, status: status)
        case let .unreached(why): .init(hearsAnswers: !isQueue, trouble: why)
        }
    }
}

extension PrinterFinding.Severity {
    var symbolName: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .note: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        }
    }

    /// What its symbol says, for VoiceOver.
    var title: String {
        switch self {
        case .good: "Good"
        case .note: "Note"
        case .warning: "Warning"
        case .problem: "Problem"
        }
    }
}
