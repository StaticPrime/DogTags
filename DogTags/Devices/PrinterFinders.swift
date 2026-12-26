import CryptoKit
import DogTagsKit
import Foundation
import IOKit
import IOKit.usb
import Network

/// A printer that one of the finders found.
nonisolated struct FoundPrinter: Hashable, Sendable {
    var printer: DirectPrinter
    /// What tells whether another finder found the same one.
    var traces: PrinterTraces
    /// What's put after its name when another has the same one.
    var detail: String?
}

/// Looks for printers one way.
protocol PrinterFinder: AnyObject {
    /// Tells of all the printers there are: once it knows, and each time that changes. `trouble` is why it can't look, in plain words.
    func start(_ found: @escaping @MainActor (_ printers: [FoundPrinter], _ trouble: String?) -> Void)
    func stop()
    /// Looks again now, if it doesn't get told by itself.
    func again()
}

extension PrinterFinder {
    func again() {}
}

nonisolated enum PrinterNames {
    /// What a printer or a queue calls itself, made fit to show: it can be anything.
    static func shown(_ name: String) -> String {
        let plain = String(name.unicodeScalars.prefix(500).filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) })
        let words = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > 60 ? words.prefix(59) + "…" : words
    }

    static func model(_ match: PrinterCatalog.DirectMatch) -> String { "\(match.maker.name) \(match.model.name)" }

    /// The same model found two ways has to be the same here.
    static func id(_ match: PrinterCatalog.DirectMatch) -> String { "\(match.maker.id)/\(match.model.id)" }
}

// MARK: - USB

/// What's plugged into the Mac, as macOS lists it. The real one is `IOKitList`; checks have one of their own.
protocol PluggedList: AnyObject {
    func devices() -> [PluggedDevice]
    /// Says so each time something is plugged in or unplugged.
    func watch(_ changed: @escaping () -> Void)
    func stopWatching()
}

nonisolated struct PluggedDevice: Hashable, Sendable {
    /// Its place in the list. It has another one each time it's plugged in.
    var id: UInt64
    var vendor: Int
    var product: Int
    var name = ""
    var vendorName = ""
    var serial: String?
    /// Which of the Mac's ports it's in.
    var port: Int?
    /// What its parts do, by USB's numbers: 7 for one that prints. Empty until macOS has looked at them.
    var kinds: Set<Int> = []
}

/// Finds card printers that are plugged in. It only reads macOS's list: no device is opened, or asked anything.
final class USBFinder: PrinterFinder {
    private let list: any PluggedList
    private let catalog: PrinterCatalog

    init(_ list: any PluggedList = IOKitList(), catalog: PrinterCatalog = .standard) {
        self.list = list
        self.catalog = catalog
    }

    func start(_ found: @escaping @MainActor ([FoundPrinter], String?) -> Void) {
        let look = { [list, catalog] in found(Self.printers(among: list.devices(), catalog: catalog), nil) }
        list.watch(look)
        look()
    }

    func stop() { list.stopWatching() }

    nonisolated static func printers(among devices: [PluggedDevice], catalog: PrinterCatalog) -> [FoundPrinter] {
        devices.compactMap { device in
            // A maker's other things have its number too, and can have a printer's name: a card reader inside one, say.
            guard device.kinds.contains(7), let match = catalog.direct(vendor: device.vendor, product: device.product, name: device.name, makerName: device.vendorName),
                  let profile = PrinterProfile.direct(match.model, of: match.maker) else { return nil }
            let own = PrinterNames.shown(device.name), name = match.isNamed || own.isEmpty ? PrinterNames.model(match) : own
            let serial = device.serial.flatMap { $0.isEmpty ? nil : $0 }
            // Some makers give all their printers one serial number, which tells nothing once there are two.
            let isShared = devices.contains { $0.id != device.id && $0.kinds.contains(7) && ($0.vendor, $0.product, $0.serial) == (device.vendor, device.product, device.serial) }
            let port = device.port.map { String($0, radix: 16) }
            // The same whenever it's plugged in, and wherever if it has a serial number, which itself isn't kept anywhere.
            let which = (isShared ? nil : serial).map { SHA256.hash(data: Data($0.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() } ?? port.map { "port-" + $0 } ?? "only"
            return FoundPrinter(printer: DirectPrinter(id: "usb:\(device.vendor):\(device.product):\(which)", name: name, profile: profile, way: .usb(device.id)),
                                traces: PrinterTraces(pluggedModel: PrinterNames.id(match), serial: serial),
                                // The end of the number on its label, or where it's plugged in, as System Information has it.
                                detail: (isShared ? nil : serial).map { "…" + PrinterNames.shown(String($0.suffix(4))) } ?? port.map { "USB at 0x" + $0 })
        }
    }
}

/// macOS's own list of what's plugged in, the IOKit registry. Reading it touches no device.
final class IOKitList: PluggedList {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var changed: (() -> Void)?
    /// A device comes with all its parts, one after another: that's told once.
    private var telling: Task<Void, Never>?

    func devices() -> [PluggedDevice] { Self.read() }

    nonisolated static func read() -> [PluggedDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [PluggedDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() }
            var id: UInt64 = 0, kinds: Set<Int> = []
            IOKitPipes.eachPart(of: service) { _, kind in kinds.insert(kind) }
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS, let vendor = value("idVendor") as? Int, let product = value("idProduct") as? Int else { continue }
            devices.append(PluggedDevice(id: id, vendor: vendor, product: product, name: value("USB Product Name") as? String ?? "", vendorName: value("USB Vendor Name") as? String ?? "",
                                         serial: value("USB Serial Number") as? String, port: value("locationID") as? Int, kinds: kinds))
        }
        return devices
    }

    func watch(_ changed: @escaping () -> Void) {
        stopWatching()
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        self.changed = changed
        IONotificationPortSetDispatchQueue(port, .main)
        // `stopWatching` runs before this goes, and nothing is told after that: both are on the main queue.
        let context = Unmanaged.passUnretained(self).toOpaque()
        // What a device's parts do is known only a moment after the device.
        for (kind, what) in [(kIOFirstMatchNotification, "IOUSBHostInterface"), (kIOFirstMatchNotification, "IOUSBHostDevice"), (kIOTerminatedNotification, "IOUSBHostDevice")] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, kind, IOServiceMatching(what), { context, iterator in
                // Each has to be taken off, or the next isn't told.
                while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
                guard let context else { return }
                MainActor.assumeIsolated { Unmanaged<IOKitList>.fromOpaque(context).takeUnretainedValue().tell() }
            }, context, &iterator)
            guard result == KERN_SUCCESS else { continue }
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            iterators.append(iterator)
        }
    }

    private func tell() {
        guard telling == nil else { return }
        telling = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil, let self else { return }
            telling = nil
            changed?()
        }
    }

    /// Whether macOS agreed to tell of changes.
    var isWatching: Bool { iterators.count == 3 }

    func stopWatching() {
        telling?.cancel()
        telling = nil
        iterators.forEach { _ = IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        changed = nil
    }

    isolated deinit { stopWatching() }
}

// MARK: - The network

/// What announces itself on the network. The real one is `BonjourList`; checks have one of their own.
protocol AnnouncedList: AnyObject {
    func browse(_ changed: @escaping @MainActor (_ services: [AnnouncedService], _ trouble: String?) -> Void)
    func stopBrowsing()
}

nonisolated struct AnnouncedService: Hashable, Sendable {
    var name: String
    var type = "_pdl-datastream._tcp"
    var domain = "local."
    /// What it says of itself: "ty", "product", "usb_MFG", "usb_MDL".
    var details: [String: String] = [:]
}

/// Finds card printers that announce themselves on the network.
final class NetworkFinder: PrinterFinder {
    private let list: any AnnouncedList
    private let catalog: PrinterCatalog
    /// What each one that announced itself is, so a network with hundreds isn't gone through again each time one comes or goes.
    private var known: [AnnouncedService: FoundPrinter?] = [:]

    init(_ list: any AnnouncedList = BonjourList(), catalog: PrinterCatalog = .standard) {
        self.list = list
        self.catalog = catalog
    }

    func start(_ found: @escaping @MainActor ([FoundPrinter], String?) -> Void) {
        list.browse { [weak self] services, trouble in
            guard let self else { return }
            found(Self.printers(among: services, catalog: catalog, known: &known), trouble)
        }
    }

    func stop() { list.stopBrowsing() }

    /// Anything on the network can announce anything, as often as it likes. Only this many are looked at.
    static let most = 500

    static func printers(among services: [AnnouncedService], catalog: PrinterCatalog) -> [FoundPrinter] {
        var known: [AnnouncedService: FoundPrinter?] = [:]
        return printers(among: services, catalog: catalog, known: &known)
    }

    private static func printers(among services: [AnnouncedService], catalog: PrinterCatalog, known: inout [AnnouncedService: FoundPrinter?]) -> [FoundPrinter] {
        let services = services.prefix(most), before = known
        known = [:]
        for service in services { known[service] = .some(before[service] ?? printer(for: service, catalog: catalog)) }
        // Heard over Wi-Fi and over a cable, it's still one.
        var ids: Set<String> = []
        return services.compactMap { known[$0] ?? nil }.filter { ids.insert($0.printer.id).inserted }
    }

    private static func printer(for service: AnnouncedService, catalog: PrinterCatalog) -> FoundPrinter? {
        let details = service.details.mapValues { String($0.prefix(200)) }
        guard let match = catalog.direct(announced: String(service.name.prefix(200)), details: details), let profile = PrinterProfile.direct(match.model, of: match.maker) else { return nil }
        let own = PrinterNames.shown(service.name)
        // Its settings page is on the printer itself, if it's what it says.
        let page = details.first { $0.key.caseInsensitiveCompare("adminurl") == .orderedSame }.flatMap { PrinterAddress(typed: $0.value)?.host }
        return FoundPrinter(printer: DirectPrinter(id: "network:\(service.name).\(service.type).\(service.domain)", name: own.isEmpty ? PrinterNames.model(match) : own, profile: profile,
                                                   way: .announced(name: service.name, type: service.type, domain: service.domain)),
                            traces: PrinterTraces(announcedName: service.name, claiming: page.map { [$0] } ?? []),
                            detail: match.model.name)
    }
}

/// Listens for printers with Bonjour. macOS asks the person about that the first time, so it's only made when they've asked for it.
final class BonjourList: AnnouncedList {
    private var browser: NWBrowser?
    private var retry: Task<Void, Never>?

    func browse(_ changed: @escaping @MainActor ([AnnouncedService], String?) -> Void) {
        stopBrowsing()
        // Never in a check: macOS would ask the owner.
        guard DeviceAccess.isAllowed else { return changed([], nil) }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_pdl-datastream._tcp", domain: nil), using: NWParameters())
        self.browser = browser
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready: changed(Self.services(browser.browseResults), nil)
                case let .waiting(error): changed([], Self.trouble(error))
                case let .failed(error):
                    changed([], Self.trouble(error))
                    // As when the Mac's own Bonjour is started again.
                    self.retry = Task { [weak self] in
                        guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }
                        self?.browse(changed)
                    }
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                changed(Self.services(results), nil)
            }
        }
        browser.start(queue: .main)
    }

    func stopBrowsing() {
        retry?.cancel()
        retry = nil
        browser?.cancel()
        browser = nil
    }

    nonisolated static func trouble(_ error: NWError) -> String? {
        // When there's just no network, there's nothing to say: it goes on once there is one.
        error.isPolicy ? NetworkTrouble.denied : nil
    }

    private static func services(_ results: Set<NWBrowser.Result>) -> [AnnouncedService] {
        results.compactMap { result in
            guard case let .service(name, type, domain, _) = result.endpoint else { return nil }
            var service = AnnouncedService(name: name, type: type, domain: domain)
            if case let .bonjour(details) = result.metadata { service.details = details.dictionary }
            return service
        }.sorted { $0.name < $1.name }
    }
}

// MARK: - Queues

/// Finds card printers that macOS has a queue for. Queues are only read.
final class QueueFinder: PrinterFinder {
    typealias Look = () async -> [PrinterRegistry.Printer]

    private let look: Look
    private let catalog: PrinterCatalog
    /// macOS doesn't tell when somebody adds a printer, so it's looked at now and then.
    private let every: Duration
    private var looking: Task<Void, Never>?
    private var found: (@MainActor ([FoundPrinter], String?) -> Void)?

    init(_ look: @escaping Look = QueueFinder.registry, catalog: PrinterCatalog = .standard, every: Duration = .seconds(20)) {
        self.look = look
        self.catalog = catalog
        self.every = every
    }

    /// The queues as they are now.
    static func registry() async -> [PrinterRegistry.Printer] {
        let registry = PrinterRegistry.shared
        // Somebody else's look, begun a moment ago, does as well.
        for _ in 0..<100 where registry.isLooking { try? await Task.sleep(for: .milliseconds(50)) }
        await registry.refresh()
        return registry.printers
    }

    func start(_ found: @escaping @MainActor ([FoundPrinter], String?) -> Void) {
        self.found = found
        again()
    }

    func again() {
        guard let found else { return }
        looking?.cancel()
        looking = Task { [look, catalog, every] in
            while !Task.isCancelled {
                let printers = await look()
                guard !Task.isCancelled else { return }
                found(Self.printers(among: printers, catalog: catalog), nil)
                try? await Task.sleep(for: every)
            }
        }
    }

    func stop() {
        looking?.cancel()
        looking = nil
        found = nil
    }

    nonisolated static func printers(among printers: [PrinterRegistry.Printer], catalog: PrinterCatalog) -> [FoundPrinter] {
        printers.compactMap { printer in
            guard let queue = printer.report.queue, let match = catalog.direct(printer.report.identity), let profile = PrinterProfile.direct(match.model, of: match.maker) else { return nil }
            let own = PrinterNames.shown(printer.report.name)
            return FoundPrinter(printer: DirectPrinter(id: "queue:\(queue)", name: own.isEmpty ? PrinterNames.model(match) : own, profile: profile, way: .queue(queue)),
                                traces: PrinterTraces(queueAddress: printer.report.address ?? "", model: PrinterNames.id(match)),
                                detail: PrinterNames.shown(queue))
        }
    }
}
