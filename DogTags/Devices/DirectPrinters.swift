import DogTagsKit
import Foundation
import Observation

/// A card printer DogTags can print to by itself, and the way to it.
nonisolated struct DirectPrinter: Identifiable, Hashable, Sendable {
    enum Way: Hashable, Sendable {
        /// Plugged in, by its place in the Mac's list of devices.
        case usb(UInt64)
        /// On the network, as somebody typed it.
        case address(String, port: UInt16)
        /// On the network, as it announced itself.
        case announced(name: String, type: String, domain: String)
        /// Through a queue the Mac already has for it, whose own driver is passed by. The printer can't answer this way.
        case queue(String)
    }

    /// The same each time the printer's found the same way.
    var id: String
    var name: String
    var profile: PrinterProfile
    var way: Way
}

/// The card printers DogTags can print to by itself: the ones plugged in, the ones on the network, and the ones with a queue.
///
/// Nothing is looked for until `look()`, and the network only when `looksOnNetwork`: macOS asks the person about that the first time.
/// A launch with a `-DT…` flag finds nothing real, opens nothing but this Mac's own ports, and remembers nothing.
@Observable
final class DirectPrinters {
    static let shared = KeyStores.isDebugLaunch ? DirectPrinters(store: nil, usb: nil, network: nil, queues: nil) : DirectPrinters()

    /// The printers there are, each once, by the way that hears what it says when there's one.
    var printers: [DirectPrinter] {
        #if DEBUG
        _ = standInRevision
        if let standIn = Self.standIn { return standIn.printers + added.compactMap { printer(for: $0)?.printer } }
        #endif
        return listed
    }

    /// Whether it's still finding out what's there, a moment after `look()`. Printers that come later are listed all the same.
    private(set) var isLooking = false
    /// Whether printers on the network are looked for too. Remembered; false to begin with.
    var looksOnNetwork: Bool {
        didSet {
            guard looksOnNetwork != oldValue else { return }
            store?.set(looksOnNetwork, forKey: Self.networkKey)
            if isStarted { looksOnNetwork ? start(.network) : stop(.network) }
        }
    }
    /// Why the network can't be looked at, in plain words: the person said no when macOS asked.
    private(set) var networkTrouble: String?

    private var listed: [DirectPrinter] = []
    private var added: [Added]
    /// Goes up when `standIn` changes, for views that show the printers. (Inside an `#if`, it wouldn't be observed.)
    private var standInRevision = 0

    @ObservationIgnored private let store: UserDefaults?
    @ObservationIgnored private let catalog: PrinterCatalog
    @ObservationIgnored private let finders: [Kind: any PrinterFinder]
    @ObservationIgnored private let opening: PrinterOpening
    @ObservationIgnored private var found: [Kind: [FoundPrinter]] = [:]
    /// The finders that have said what's there since the look began. Until one has, what it found the last time counts.
    @ObservationIgnored private var haveTold: Set<Kind> = []
    @ObservationIgnored private var lookers = 0
    @ObservationIgnored private var isStarted = false
    /// Which start each finder is on. What one says of an earlier start came too late.
    @ObservationIgnored private var starts: [Kind: Int] = [:]
    @ObservationIgnored private var firstLook: Task<Void, Never>?

    /// The ways printers are found, the ones that hear answers first.
    private enum Kind: CaseIterable { case usb, network, queues }

    /// `store` is where what's chosen here is remembered; nil remembers it only until DogTags quits.
    init(store: UserDefaults? = .standard, catalog: PrinterCatalog = .standard, usb: (any PrinterFinder)? = USBFinder(), network: (any PrinterFinder)? = NetworkFinder(),
         queues: (any PrinterFinder)? = QueueFinder(), opening: PrinterOpening = PrinterOpening()) {
        self.store = store
        self.catalog = catalog
        self.opening = opening
        var finders: [Kind: any PrinterFinder] = [:]
        (finders[.usb], finders[.network], finders[.queues]) = (usb, network, queues)
        self.finders = finders
        looksOnNetwork = store?.bool(forKey: Self.networkKey) ?? false
        added = store?.data(forKey: Self.addedKey).flatMap { try? JSONDecoder().decode([Added].self, from: $0) } ?? []
        list()
    }

    // MARK: Looking

    /// Starts keeping `printers` up to date, until `stop()` has been called as many times.
    func look() {
        lookers += 1
        #if DEBUG
        guard Self.standIn == nil else { return }
        #endif
        guard !isStarted else { return finders[.queues]?.again() ?? () }
        isStarted = true
        haveTold = []
        isLooking = !finders.isEmpty
        firstLook = Task { [weak self] in
            // A network with no card printers on it never says so.
            guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            self?.isLooking = false
        }
        for kind in Kind.allCases where kind != .network || looksOnNetwork { start(kind) }
    }

    func stop() {
        guard lookers > 0 else { return }
        lookers -= 1
        guard lookers == 0, isStarted else { return }
        isStarted = false
        firstLook?.cancel()
        isLooking = false
        // The list stays as it was: somebody may still print to one of them.
        finders.values.forEach { $0.stop() }
    }

    private func start(_ kind: Kind) {
        let start = starts[kind, default: 0] + 1
        starts[kind] = start
        finders[kind]?.start { [weak self] printers, trouble in
            guard let self, isStarted, starts[kind] == start else { return }
            if kind == .network { networkTrouble = trouble }
            let isNews = haveTold.contains(kind) && found[kind] != printers
            haveTold.insert(kind)
            found[kind] = printers
            list()
            // Whether a queue's printer is there has changed too.
            if kind == .usb, isNews { finders[.queues]?.again() }
            if finders.keys.allSatisfy({ self.haveTold.contains($0) || ($0 == .network && !self.looksOnNetwork) }) { isLooking = false }
        }
    }

    private func stop(_ kind: Kind) {
        finders[kind]?.stop()
        starts[kind, default: 0] += 1
        found[kind] = nil
        haveTold.remove(kind)
        if kind == .network { networkTrouble = nil }
        list()
    }

    /// Puts together what the finders found.
    private func list() {
        let printers = Self.listed([found[.usb] ?? [], added.compactMap(printer), found[.network] ?? [], found[.queues] ?? []])
        if printers != listed { listed = printers }
    }

    /// Each printer once, by the first way it was found, with names that tell them apart. One that announces itself and only says that it's at
    /// the address of a queue's printer is listed next to that: nobody has checked that it is.
    nonisolated static func listed(_ ways: [[FoundPrinter]]) -> [DirectPrinter] {
        var kept: [FoundPrinter] = []
        for way in ways {
            // Two of the same found one way are two printers.
            let others = kept
            for printer in way where !others.contains(where: { $0.traces.isSamePrinter(as: printer.traces) }) && !kept.contains(where: { $0.printer.id == printer.printer.id }) { kept.append(printer) }
        }
        let names = Dictionary(grouping: kept, by: \.printer.name)
        return kept.map { found in
            var printer = found.printer
            if names[printer.name, default: []].count > 1, let detail = found.detail, detail != printer.name { printer.name += " (\(detail))" }
            return printer
        }.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    // MARK: Printers added by address

    /// One that somebody added, as it's remembered.
    private struct Added: Codable, Hashable {
        var address: PrinterAddress
        var maker: String
        var model: String
    }

    private static let addedKey = "DirectPrinterAddresses", networkKey = "LooksForNetworkPrinters"
    static let mostAdded = 100

    /// Adds a printer by its network address ("192.168.1.40", "printer.local:9100"), for a model from the catalog. Remembered.
    func add(address: String, model: PrinterModel, of maker: PrinterMaker) throws -> DirectPrinter {
        guard let place = PrinterAddress(typed: address) else {
            throw DirectError.notReached("That isn’t a printer’s address. It looks like 192.168.1.40 or printer.local, and the printer’s own screen or settings page has it.")
        }
        let new = Added(address: place, maker: maker.id, model: model.id)
        guard let printer = Self.printer(at: place, model: model, of: maker) else { throw DirectError.notReached("DogTags can’t print to the \(maker.title(of: model)) by itself.") }
        var all = added.filter { $0.address != place }
        guard all.count < Self.mostAdded else { throw DirectError.notReached("There are \(Self.mostAdded) printers already. Remove one first.") }
        all.append(new)
        remember(all)
        return printer.printer
    }

    /// Forgets a printer that was added by its address. Others are there as long as they're found.
    func remove(_ printer: DirectPrinter) {
        guard case let .address(host, port) = printer.way else { return }
        remember(added.filter { $0.address != PrinterAddress(host: host, port: port) })
    }

    private func remember(_ all: [Added]) {
        guard all != added else { return }
        added = all
        store?.set(all.isEmpty ? nil : try? JSONEncoder().encode(all), forKey: Self.addedKey)
        list()
    }

    /// Nil for a model that isn't in the catalog any more.
    private func printer(for added: Added) -> FoundPrinter? {
        guard let maker = catalog.makers.first(where: { $0.id == added.maker }), let model = maker.models.first(where: { $0.id == added.model }) else { return nil }
        return Self.printer(at: added.address, model: model, of: maker)
    }

    private nonisolated static func printer(at address: PrinterAddress, model: PrinterModel, of maker: PrinterMaker) -> FoundPrinter? {
        guard let profile = PrinterProfile.direct(model, of: maker) else { return nil }
        let printer = DirectPrinter(id: "address:\(address.host):\(address.port)", name: "\(maker.title(of: model)) at \(address.text)", profile: profile, way: .address(address.host, port: address.port))
        var traces = PrinterTraces(hosts: [address.host])
        traces.port = address.port
        return FoundPrinter(printer: printer, traces: traces)
    }

    // MARK: Connecting

    /// Opens the way to a printer. Throws `DirectError.notReached` with what to do in plain words.
    func connect(to printer: DirectPrinter) async throws -> any DirectConnection {
        #if DEBUG
        if let standIn = Self.standIn { return try await standIn.connect(printer) }
        #endif
        return try await opening.open(printer)
    }

    #if DEBUG
    /// What checks print to in place of any real printer. While it's set, nothing is looked for or opened.
    static var standIn: (printers: [DirectPrinter], connect: (DirectPrinter) async throws -> any DirectConnection)? {
        didSet { shared.standInRevision += 1 }
    }
    #endif
}
