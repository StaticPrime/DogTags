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
    /// Whether each of the driver's programs and files can be opened by the printing system.
    public var access: [String: Access] = [:]
    /// What the driver's programs run on, for those that could be read.
    public var architectures: [String: Set<PrinterDriver.Architecture>] = [:]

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
    // PLACEHOLDER (drivers worker)
    /// What there is to say about a printer, worst first.
    public static func findings(for printer: PrinterReport, on host: PrinterHost, catalog: PrinterCatalog = .standard) -> [PrinterFinding] { [] }

    // PLACEHOLDER (drivers worker)
    /// What a program runs on, from its first bytes (4 KB is plenty); empty when they aren't a Mac program's.
    public static func architectures(ofProgram start: Data) -> Set<PrinterDriver.Architecture> { [] }
}
