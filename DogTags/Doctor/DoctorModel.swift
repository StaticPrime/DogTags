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

    @ObservationIgnored let actions: DoctorActions
    @ObservationIgnored private let catalog: PrinterCatalog
    @ObservationIgnored private let look: () async -> Sighting

    /// Checks pass a catalog and printers of their own, and actions that do nothing.
    init(catalog: PrinterCatalog = .standard, actions: DoctorActions = DoctorActions(), look: @escaping () async -> Sighting = DoctorModel.lookAtThisMac) {
        self.catalog = catalog
        self.actions = actions
        self.look = look
    }

    /// Asks the registry, so the print panel, the preview and this window go by the same facts.
    static func lookAtThisMac() async -> Sighting {
        let registry = PrinterRegistry.shared
        await registry.refresh()
        // Someone else had it looking already: what that finds is as new.
        while registry.isLooking { try? await Task.sleep(for: .milliseconds(50)) }
        return Sighting(host: registry.host, printers: registry.printers)
    }

    // MARK: Looking

    /// Looks at the printers again. The list stays up meanwhile, and so does the choice.
    func check() async {
        guard !isLooking else { return }
        isLooking = true
        let found = await look()
        host = found.host
        printers = Self.sorted(found.printers, on: found.host, catalog: catalog)
        if !isThere(choice) { choice = firstChoice }
        lastLooked = Date()
        isLooking = false
    }

    private static func sorted(_ found: [PrinterRegistry.Printer], on host: PrinterHost, catalog: PrinterCatalog) -> [DoctorPrinter] {
        var count: [String: Int] = [:]
        let all = found.map { printer in
            count[printer.id, default: 0] += 1
            let number = count[printer.id]!
            return DoctorPrinter(printer, id: number == 1 ? nil : "\(printer.id)#\(number)", on: host, catalog: catalog)
        }
        return DoctorPrinter.Group.allCases.flatMap { group in all.filter { $0.group == group } }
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
