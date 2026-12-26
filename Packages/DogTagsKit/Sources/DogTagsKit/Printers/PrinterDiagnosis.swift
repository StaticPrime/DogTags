import Foundation

/// Everything that can be found out about a printer without printing: what Printer Doctor goes by. The app gathers these; nothing
/// here looks at the Mac.
public struct PrinterReport: Hashable, Sendable {
    public enum Access: Sendable { case readable, unreadable, missing }

    public struct Supply: Hashable, Sendable {
        public var name: String
        /// From 0 to 100; nil when the printer doesn't say.
        public var level: Int?

        public init(name: String, level: Int?) {
            self.name = name
            self.level = level
        }
    }

    /// The name macOS shows.
    public var name: String
    /// The queue's own name; nil for a printer that's plugged in but has no queue.
    public var queue: String?
    public var address: String?
    public var identity: PrinterIdentity
    /// Its driver; for a printer with no queue, one that's installed for it.
    public var description: PrinterDescription?
    public var isDefault = false
    public var isPaused = false
    /// Whether it's plugged in or answering; nil when that can't be told.
    public var isConnected: Bool?
    /// CUPS's reasons for the state it's in: ["offline-report", "media-empty-error"].
    public var reasons: [String] = []
    /// The printer's own message.
    public var message: String = ""
    public var supplies: [Supply] = []
    /// Whether each of the driver's programs and files can be opened by the printing system, by what the description calls them. One in
    /// a folder that's closed is unreadable, not missing; one that can't be told is left out.
    public var access: [String: Access] = [:]
    /// What the driver's programs run on, for those that could be read.
    public var architectures: [String: Set<PrinterDriver.Architecture>] = [:]
    /// How DogTags' own driver gets to it, and what it answered; nil when it isn't one DogTags drives itself, or no way to it was found.
    public var direct: Direct?

    /// The way DogTags' own driver has to a printer.
    public struct Direct: Hashable, Sendable {
        /// Whether what the printer says comes back that way. A queue macOS has for it only passes cards on.
        public var hearsAnswers: Bool
        /// Whether its driver has anything to ask it. Some models take cards and nothing else.
        public var isAsked: Bool
        /// How it said it is; nil while it hasn't been asked.
        public var status: DirectStatus?
        /// Why it couldn't be reached, in a sentence.
        public var trouble: String?

        public init(hearsAnswers: Bool, isAsked: Bool = true, status: DirectStatus? = nil, trouble: String? = nil) {
            self.hearsAnswers = hearsAnswers
            self.isAsked = isAsked
            self.status = status
            self.trouble = trouble
        }
    }

    public init(name: String, queue: String? = nil, address: String? = nil, identity: PrinterIdentity, description: PrinterDescription? = nil) {
        self.name = name
        self.queue = queue
        self.address = address
        self.identity = identity
        self.description = description
    }
}

/// The Mac the printers are on.
public struct PrinterHost: Hashable, Sendable {
    /// The macOS version, major then minor.
    public var system: [Int]
    public var hasRosetta: Bool

    public init(system: [Int], hasRosetta: Bool) {
        self.system = system
        self.hasRosetta = hasRosetta
    }
}

/// Something Printer Doctor has to say about a printer.
public struct PrinterFinding: Hashable, Identifiable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case good, note, warning, problem
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Remedy: Hashable, Sendable {
        /// Opens the maker's driver page in the browser.
        case openPage(URL)
        case openPrinterSettings
        /// A command for someone to look over and run in Terminal themselves. DogTags never runs it.
        case copyCommand(String)
    }

    /// What was found, the same on every Mac: "driver.intelOnly".
    public var id: String
    public var severity: Severity
    /// "The driver needs Rosetta."
    public var title: String
    /// Why it matters and what to do, in a sentence or two.
    public var detail: String
    public var remedy: Remedy?

    public init(id: String, severity: Severity, title: String, detail: String, remedy: Remedy? = nil) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
        self.remedy = remedy
    }
}

public enum PrinterDiagnosis {
    /// What there is to say about a printer, worst first.
    public static func findings(for printer: PrinterReport, on host: PrinterHost, catalog: PrinterCatalog = .standard) -> [PrinterFinding] {
        findings(for: printer, on: host, match: match(printer, in: catalog))
    }

    /// The same for a printer that has been looked up already; nil for one that isn't in the catalog.
    public static func findings(for printer: PrinterReport, on host: PrinterHost, match: CatalogMatch?) -> [PrinterFinding] {
        var examination = PrinterExamination(printer: printer, host: host, match: match)
        examination.run()
        // Those that matter as much as each other stay in the order they were found.
        return examination.findings.enumerated().sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }.map(\.element)
    }

    /// The printer in the catalog, by what its queue and driver call it. A printer that was set up with a generic driver is only
    /// known by what it calls itself where it's plugged in: "usb://IDP/SMART-21%20Printer".
    static func match(_ printer: PrinterReport, in catalog: PrinterCatalog) -> CatalogMatch? {
        let found = catalog.match(printer.identity)
        if found?.model != nil { return found }
        guard let address = printer.address ?? printer.identity.address, let parts = URLComponents(string: address), parts.scheme?.lowercased() == "usb",
              let plugged = catalog.match(PrinterIdentity(manufacturer: parts.host, model: String(parts.path.drop { $0 == "/" }), address: address,
                                                          usbVendor: printer.identity.usbVendor)) else { return found }
        return found == nil || plugged.model != nil ? plugged : found
    }

    /// What a program runs on, from its first bytes (4 KB is plenty); empty when they aren't a Mac program's.
    public static func architectures(ofProgram start: Data) -> Set<PrinterDriver.Architecture> {
        start.withUnsafeBytes { bytes in
            /// A number as the file has it; nil past the end of what was given.
            func number(at place: Int, swapped: Bool) -> UInt32? {
                guard place <= bytes.count - 4 else { return nil }
                let value = bytes.loadUnaligned(fromByteOffset: place, as: UInt32.self)
                return swapped ? value.littleEndian : value.bigEndian
            }
            func architecture(_ type: UInt32?) -> PrinterDriver.Architecture? {
                switch type {
                case 0x0100_000C: .arm64
                case 0x0100_0007: .x86_64
                default: nil
                }
            }
            guard let magic = number(at: 0, swapped: false) else { return [] }
            switch magic {
            case 0xFEED_FACF, 0xCFFA_EDFE:
                return Set([architecture(number(at: 4, swapped: magic == 0xCFFA_EDFE))].compactMap { $0 })
            case 0xCAFE_BABE, 0xBEBA_FECA, 0xCAFE_BABF, 0xBFBA_FECA:
                // A program for several kinds of Mac: a list of them, each with where its part is and how long that is.
                let swapped = magic == 0xBEBA_FECA || magic == 0xBFBA_FECA, isLong = magic == 0xCAFE_BABF || magic == 0xBFBA_FECA
                // Compiled Java starts the same way, with a version from 45 up here.
                guard let count = number(at: 4, swapped: swapped), (1..<45).contains(count) else { return [] }
                var result: Set<PrinterDriver.Architecture> = []
                for index in 0..<Int(count) {
                    let entry = 8 + index * (isLong ? 32 : 20)
                    let length = isLong ? [entry + 16, entry + 20] : [entry + 12]
                    guard let found = architecture(number(at: entry, swapped: swapped)),
                          length.contains(where: { number(at: $0, swapped: swapped).map { $0 > 0 } ?? false }) else { continue }
                    result.insert(found)
                }
                return result
            default: return []
            }
        }
    }
}
