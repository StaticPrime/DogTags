import DogTagsKit
import Foundation

/// A summary of what Printer Doctor found, as plain text to send someone for help. It's made only of DogTags' own words and what
/// drivers and catalogs say, never a printer's name, queue, address, message or supplies: those can hold a serial number, a person's
/// name or a place. What a driver says is cleaned of them too.
struct DoctorReport {
    let printers: [DoctorPrinter]
    let host: PrinterHost
    /// The names of the person using this Mac and of the Mac.
    var names = DoctorPrivacy.namesHere

    var text: String {
        var lines = ["DogTags Printer Doctor", "DogTags \(AboutView.version)", system,
                     "Names, addresses and serial numbers are left out."]
        if printers.isEmpty { lines += ["", "This Mac has no printers."] }
        for (index, printer) in printers.enumerated() {
            lines += ["", "\(index + 1). \(title(of: printer))"] + body(of: printer).map { "   \($0)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private var system: String {
        let version = host.system.map(String.init).joined(separator: ".")
        return "macOS \(version), Rosetta \(host.hasRosetta ? "installed" : "not installed")"
    }

    /// What the catalog calls it, or else its driver.
    private func title(of printer: DoctorPrinter) -> String {
        let kind = switch printer.group {
        case .cards: "card printer"
        case .others: printer.isScanner ? "scanner" : "printer"
        case .notAdded: "plugged in, not added"
        }
        if let match = printer.profile.match, let model = match.model { return "\(match.maker.name) \(model.name) (\(kind))" }
        let description = printer.report.description, privacy = DoctorPrivacy(printer.report, names: names)
        let said = [description?.nickName, description?.modelName, printer.report.identity.model].lazy.compactMap { $0 }.map(privacy.clean).first { !$0.isEmpty }
        return "\(said ?? "Unknown") (\(kind); DogTags doesn’t know this model)"
    }

    private func body(of printer: DoctorPrinter) -> [String] {
        let privacy = DoctorPrivacy(printer.report, names: names)
        var lines = ["Status: \(printer.status.words)"]
        // The titles are DogTags' own words, but the explanations can name the printer or repeat what it says.
        lines += printer.findings.map { "\($0.severity.title): \($0.title) [\($0.id)]" }
        for fact in printer.driverDetails(on: host) where ![DoctorPrinter.reasonsTitle, DoctorPrinter.ribbonTitle].contains(fact.title) {
            // A printer can put its serial number in what it calls its own program.
            let shown = fact.title == DoctorPrinter.firmwareTitle ? fact.lines.filter(Self.isVersion) : fact.lines
            let said = shown.map(privacy.clean).filter { !$0.isEmpty }
            if !said.isEmpty { lines.append("\(fact.title): \(said.joined(separator: "; "))") }
        }
        // Makers add reasons of their own: only ones that are plain words are repeated.
        let reasons = printer.report.reasons.prefix(12).map { $0.count < 80 && $0.allSatisfy { $0.isASCII && $0.isLetter || "-.".contains($0) } ? privacy.clean($0) : "one of its own" }
        if !reasons.isEmpty { lines.append("\(DoctorPrinter.reasonsTitle): \(reasons.joined(separator: "; "))") }
        if printer.report.isDefault { lines.append("It’s the Mac’s default printer.") }
        return lines
    }

    /// Whether words are a version and nothing else: "1.4", "V2.10b".
    static func isVersion(_ text: String) -> Bool { text.wholeMatch(of: /[Vv]?[0-9]{1,4}(\.[0-9]{1,4}){1,3}[A-Za-z]?/) != nil }
}

/// Takes what's private out of words that came from a printer, its driver or its queue.
struct DoctorPrivacy {
    /// The names of whoever is using this Mac, and of the Mac.
    static var namesHere: [String] {
        var host = [CChar](repeating: 0, count: 256)
        let name = gethostname(&host, host.count - 1) == 0 ? String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) : ""
        return [NSUserName(), NSFullUserName(), name, name.components(separatedBy: ".").first ?? ""]
    }

    private let secrets: [String]

    init(_ report: PrinterReport, names: [String]) {
        var secrets = names, places = [report.name, report.queue ?? ""]
        for address in [report.address, report.identity.address].compactMap({ $0 }) {
            let plain = address.removingPercentEncoding ?? address
            secrets += [address, plain]
            guard let parts = URLComponents(string: address) else { continue }
            secrets += (parts.queryItems ?? []).compactMap(\.value) + [parts.user, parts.password].compactMap { $0 }
            // A USB printer's address starts with its maker and model; any other's says where it is.
            if parts.scheme?.lowercased() != "usb" {
                secrets.append(parts.host ?? "")
                places += (parts.host ?? "").split(separator: ".").prefix(1).map(String.init) + parts.path.split(separator: "/").map(String.init)
            }
        }
        // A printer named after its model has no secret in its name, and taking that out would leave nothing of the model's.
        let model = Self.plain([report.description?.nickName, report.description?.modelName, report.identity.manufacturer, report.identity.model].compactMap { $0 }.joined(separator: " "))
        secrets += places.filter { !model.contains(Self.plain($0)) }
        // Longest first, so a name goes whole rather than in part. One or two letters would take pieces out of ordinary words.
        self.secrets = Set(secrets.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter { $0.count > 2 && !Self.ordinary.contains($0.lowercased()) }
            .sorted { ($0.count, $0) > ($1.count, $1) }
    }

    /// Parts of addresses that are the same everywhere.
    private static let ordinary: Set<String> = ["ipp", "print", "printer", "printers", "local", "localhost", "tcp", "_tcp", "_ipp", "_ipps", "queue"]

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The words with every secret replaced by "…", on one line and not too long.
    func clean(_ text: String) -> String {
        var text = String(text.prefix(300))
        for secret in secrets { text = text.replacingOccurrences(of: secret, with: "…", options: [.caseInsensitive, .diacriticInsensitive]) }
        return String(text.components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters)).filter { !$0.isEmpty }.joined(separator: " ").prefix(120))
    }
}
