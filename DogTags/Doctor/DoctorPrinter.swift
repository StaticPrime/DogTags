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

    var name: String { printer.name }
    var report: PrinterReport { printer.report }
    var profile: PrinterProfile { printer.profile }
    var model: PrinterModel? { profile.match?.model }

    /// - Parameter id: One no other printer in the list has: two of a kind that are only plugged in go by one name.
    init(_ printer: PrinterRegistry.Printer, id: String? = nil, on host: PrinterHost, catalog: PrinterCatalog) {
        self.id = id ?? printer.id
        self.printer = printer
        // What the print panel goes by, when it knows the printer, so the two agree.
        if let match = printer.profile.match, match.model != nil {
            findings = PrinterDiagnosis.findings(for: printer.report, on: host, match: match)
        } else {
            findings = PrinterDiagnosis.findings(for: printer.report, on: host, catalog: catalog)
        }
    }

    /// What was last chosen for it in the print panel.
    var choices: PrinterChoices { report.queue.map { PrinterRegistry.shared.choices(forQueue: $0) } ?? PrinterChoices() }

    // MARK: What kind it is

    var group: Group {
        if report.queue == nil { return .notAdded }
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
        guard let worst = findings.first(where: { $0.severity >= .warning }) else { return Status(words: "Ready", severity: .good) }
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
        default: return isProblem ? "Has a problem" : "Needs attention"
        }
    }

    // MARK: What it is

    /// The maker and model, when they say more than its name: "IDP SMART-21".
    var kind: String? {
        guard let match = profile.match, let model = match.model else { return nil }
        let kind = "\(match.maker.name) \(model.name)"
        return kind.caseInsensitiveCompare(name) == .orderedSame ? nil : kind
    }

    var symbolName: String {
        if isScanner { return "scanner" }
        if group == .notAdded { return "cable.connector" }
        return isCardPrinter ? "person.text.rectangle" : "printer"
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
