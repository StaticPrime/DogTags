import DogTagsKit
import Foundation
import Observation

/// What Printer Doctor shows: the printers it found the last time it looked, and the one that's chosen.
@Observable
final class DoctorModel {
    /// What a look at the Mac finds.
    struct Sighting {
        var host: PrinterHost
        var printers: [PrinterRegistry.Printer]
        /// The ones DogTags can print to by itself, some of which are among `printers` too.
        var direct: [DirectPrinter] = []
    }

    /// What's chosen in the list.
    enum Choice: Hashable {
        case printer(String)
        /// The line that stands where card printers would be when there are none.
        case noCardPrinter
    }

    /// Card printers first, then the others, then ones that are only plugged in.
    private(set) var printers: [DoctorPrinter] = []
    private(set) var host = PrinterHost(system: [], hasRosetta: true)
    private(set) var isLooking = false
    /// When it last looked; nil until the first look is done.
    private(set) var lastLooked: Date?
    var choice: Choice?

    /// Whether there was a badge open to print when it last looked.
    private(set) var hasBadge = false
    @ObservationIgnored let actions: DoctorActions
    @ObservationIgnored private let catalog: PrinterCatalog
    @ObservationIgnored private let look: () async -> Sighting
    /// Asks a printer DogTags prints to by itself how it is.
    @ObservationIgnored private let ask: (DirectPrinter) async -> DirectHearing?

    /// Checks pass a catalog and printers of their own, and actions that do nothing.
    init(catalog: PrinterCatalog = DirectReach.catalog, actions: DoctorActions = DoctorActions(), look: @escaping () async -> Sighting = DoctorModel.lookAtThisMac,
         ask: @escaping (DirectPrinter) async -> DirectHearing? = DirectReach.ask) {
        self.catalog = catalog
        self.actions = actions
        self.ask = ask
        self.look = look
    }

    /// Asks the registry, so the print panel, the preview and this window go by the same facts.
    static func lookAtThisMac() async -> Sighting {
        let registry = PrinterRegistry.shared
        await registry.refresh()
        // Someone else had it looking already: what that finds is as new.
        while registry.isLooking { try? await Task.sleep(for: .milliseconds(50)) }
        return Sighting(host: registry.host, printers: registry.printers, direct: DirectReach.finder.printers)
    }

    // MARK: Looking

    /// Looks at the printers again. The list stays up meanwhile, and so does the choice. What a printer says of itself comes in once the
    /// others are listed, since one that's asleep takes a while to answer.
    func check() async {
        hasBadge = actions.hasBadge()
        guard !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        let found = await look()
        // What was heard last time stands until there's something newer.
        list(found)
        if !isThere(choice) { choice = firstChoice }
        lastLooked = Date()
        heard = heard.filter { id, _ in found.direct.contains { $0.id == id } }
        let asking = found.direct.map { printer in
            Task {
                guard let hearing = await ask(printer) ?? (DirectReach.isPrinting(to: printer) ? .said(DirectStatus(.busy)) : nil) else { return }
                heard[printer.id] = hearing
                list(found)
            }
        }
        for asked in asking { await asked.value }
    }

    /// What each printer DogTags prints to by itself has said, by its id.
    @ObservationIgnored private var heard: [String: DirectHearing] = [:]

    private func list(_ found: Sighting) {
        host = found.host
        let ways = DoctorPrinter.ways(to: found.printers, among: found.direct)
        var all = found.printers.enumerated().map { place, printer in (printer: printer, direct: ways.found[place]) }
        // Ones on the network, say, that macOS knows nothing of.
        all += ways.others.map { (printer: DoctorPrinter.onlyDirect($0), direct: $0) }
        var count: [String: Int] = [:]
        let printers = all.map { printer, direct in
            count[printer.id, default: 0] += 1
            let number = count[printer.id]!
            return DoctorPrinter(printer, id: number == 1 ? nil : "\(printer.id)#\(number)", on: found.host, catalog: catalog, direct: direct, heard: direct.flatMap { heard[$0.id] })
        }
        let sorted = DoctorPrinter.Group.allCases.flatMap { group in printers.filter { $0.group == group } }
        if sorted != self.printers { self.printers = sorted }
    }

    private func isThere(_ choice: Choice?) -> Bool {
        switch choice {
        case let .printer(id): printers.contains { $0.id == id }
        case .noCardPrinter: hasNoCardPrinter
        case nil: false
        }
    }

    /// A card printer, or one that's waiting to be added; with neither, what to do about that.
    private var firstChoice: Choice? {
        if let card = printers.first(where: { $0.group != .others }) { return .printer(card.id) }
        return hasNoCardPrinter ? .noCardPrinter : nil
    }

    // MARK: What's shown

    func printers(in group: DoctorPrinter.Group) -> [DoctorPrinter] { printers.filter { $0.group == group } }

    /// Whether there are printers, but none of them for cards.
    var hasNoCardPrinter: Bool { !printers.isEmpty && printers.allSatisfy { $0.group == .others } }

    var shown: DoctorPrinter? {
        guard case let .printer(id) = choice else { return nil }
        return printers.first { $0.id == id }
    }

    /// How it all stands, in a sentence for VoiceOver once it has looked again.
    var summary: String {
        guard !printers.isEmpty else { return "No printers found." }
        let count = printers.count == 1 ? "1 printer checked." : "\(printers.count) printers checked."
        let troubled = printers.count { $0.status.severity >= .warning }
        return "\(count) " + (troubled == 0 ? "Nothing looks wrong." : troubled == 1 ? "1 needs attention." : "\(troubled) need attention.")
    }

    var report: String { DoctorReport(printers: printers, host: host).text }
}
