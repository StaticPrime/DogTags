import Foundation

// Telling which printers DogTags can print to by itself, from what they say of themselves before anything is sent to them.

extension PrinterCatalog {
    /// A model DogTags prints to by itself.
    public struct DirectMatch: Hashable, Sendable {
        public var maker: PrinterMaker
        public var model: PrinterModel
        /// False when only its number told, and the printer has another name for itself.
        public var isNamed: Bool
    }

    /// The printer that's plugged in with these numbers and names; nil when DogTags doesn't print to it by itself. What it calls itself
    /// comes first, since makers sell different printers under one number.
    public func direct(vendor: Int, product: Int, name: String, makerName: String = "") -> DirectMatch? {
        for maker in makers where maker.usbVendors.contains(vendor) {
            let named = PrinterCatalog(makers: [maker]).match(PrinterIdentity(manufacturer: makerName, model: name, usbVendor: vendor))?.model
            if let named { return named.direct == nil ? nil : DirectMatch(maker: maker, model: named, isNamed: true) }
            if let numbered = maker.models.first(where: { $0.direct?.usbProducts.contains(product) == true }) {
                return DirectMatch(maker: maker, model: numbered, isNamed: false)
            }
        }
        return nil
    }

    /// The printer that announced itself on the network with this name and these details; nil when DogTags doesn't print to it by itself.
    /// Its name is asked last: people change it to anything.
    public func direct(announced name: String, details: [String: String]) -> DirectMatch? {
        func detail(_ key: String) -> String? { details.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value }
        let maker = detail("usb_MFG")
        for model in [detail("usb_MDL"), detail("ty"), detail("product"), name] {
            guard let model, !model.isEmpty, let match = match(PrinterIdentity(manufacturer: maker, model: model)), let found = match.model else { continue }
            return found.direct == nil ? nil : DirectMatch(maker: match.maker, model: found, isNamed: true)
        }
        return nil
    }

    /// The printer a queue is for; nil when DogTags doesn't print to it by itself.
    public func direct(_ identity: PrinterIdentity) -> DirectMatch? {
        guard let match = match(identity), let model = match.model, model.direct != nil else { return nil }
        return DirectMatch(maker: match.maker, model: model, isNamed: true)
    }
}

/// What a way to a printer gives away about which one it is, to tell whether two ways lead to the same.
public struct PrinterTraces: Hashable, Sendable {
    /// For one that's plugged in: the id of its model, and its serial number when it has one.
    public var pluggedModel: String?
    public var serial: String?
    /// For one on the network.
    public var hosts: Set<String> = []
    /// Which of the printers there, when that's known: a box that puts several on the network has a port for each.
    public var port: UInt16?
    public var announcedName: String?
    /// Where one that announced itself says it is, which can be anywhere: nobody has checked.
    public var claimedHosts: Set<String> = []

    public init() {}

    public init(pluggedModel: String, serial: String?) {
        self.pluggedModel = pluggedModel
        self.serial = serial.flatMap { $0.isEmpty ? nil : $0 }
    }

    public init(hosts: [String], announcedName: String? = nil) {
        self.hosts = Set(hosts.map(Self.plain))
        self.announcedName = announcedName?.lowercased()
    }

    /// For one that announced itself on the network, and where it says it is.
    public init(announcedName: String, claiming hosts: [String]) {
        self.init(hosts: [], announcedName: announcedName)
        claimedHosts = Set(hosts.map(Self.plain))
    }

    /// From where a queue sends: "usb://Maker/Model?serial=1", "socket://192.168.1.40:9100", "dnssd://Name._pdl-datastream._tcp.local./".
    public init(queueAddress: String, model: String) {
        self.init()
        guard queueAddress.utf8.count <= 2000, let scheme = queueAddress.range(of: "://") else { return }
        let rest = queueAddress[scheme.upperBound...], place = rest.prefix { $0 != "/" && $0 != "?" }
        switch queueAddress[..<scheme.lowerBound].lowercased() {
        case "usb":
            let details = rest.split(separator: "?", maxSplits: 1).dropFirst().first?.split(separator: "&") ?? []
            let serial = details.first { $0.lowercased().hasPrefix("serial=") }.map { String($0.dropFirst(7)) }
            self = PrinterTraces(pluggedModel: model, serial: serial.map { $0.removingPercentEncoding ?? $0 })
        case "dnssd":
            let name = place.range(of: "._").map { place[..<$0.lowerBound] } ?? place
            self = PrinterTraces(hosts: [], announcedName: name.removingPercentEncoding ?? String(name))
        default:
            // Whatever comes before an @ is who to sign in as.
            guard let host = PrinterAddress(typed: String(place.split(separator: "@").last ?? "")) else { return }
            self = PrinterTraces(hosts: [host.host])
            if queueAddress[..<scheme.lowerBound].lowercased() == "socket" { port = host.port }
        }
    }

    /// Whether the other leads to the same printer, and this one can take its place. What only says that it's at an address doesn't take the
    /// place of what's known to be there: a stranger could have somebody's cards sent to it.
    public func isSamePrinter(as other: PrinterTraces) -> Bool {
        if let pluggedModel, let model = other.pluggedModel {
            if let serial, let another = other.serial { return serial == another }
            return pluggedModel == model
        }
        let isAnotherPort = port != nil && other.port != nil && port != other.port
        return (!isAnotherPort && !hosts.isDisjoint(with: other.hosts.union(other.claimedHosts))) || (announcedName != nil && announcedName == other.announcedName)
    }

    private static func plain(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }
}

/// One of the ways a printer's USB port can be set to work, from what it says of itself.
public struct USBPrinterSetting: Hashable, Sendable {
    public var number: UInt8
    public var kind: UInt8
    public var way: UInt8

    /// `kind` and `way` are the numbers USB has for them: 7 is a printer, and 2 a printer that answers.
    public init(number: UInt8, kind: UInt8, way: UInt8) {
        self.number = number
        self.kind = kind
        self.way = way
    }

    /// The one to print with: one that answers if there is one, else one that only takes jobs. The others wrap jobs in something else.
    public static func best(of settings: [USBPrinterSetting]) -> USBPrinterSetting? {
        let printers = settings.filter { $0.kind == 7 }
        return printers.first { $0.way == 2 } ?? printers.first { $0.way == 1 }
    }
}
