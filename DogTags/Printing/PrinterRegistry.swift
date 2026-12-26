import AppKit
import DogTagsKit
import Observation

/// The printers this Mac has, as DogTags prints to them, and what's been chosen for each. The print panel, the preview as printed
/// and Printer Doctor all ask here, so they agree.
@Observable
final class PrinterRegistry {
    static let shared = PrinterRegistry()

    /// A printer, everything found out about it, and what DogTags makes of that.
    struct Printer: Identifiable, Equatable {
        let report: PrinterReport
        let profile: PrinterProfile

        /// The queue's name, or the printer's own when it has no queue.
        var id: String { report.queue ?? "usb:\(report.name)" }
        var name: String { report.name }
    }

    /// Every printer found by the last `refresh()`, and card printers that are plugged in without a queue.
    private(set) var printers: [Printer] = []
    private(set) var host = PrinterScout.host
    private(set) var isLooking = false
    /// Goes up when a printer's choices change, for views that show them.
    private(set) var choicesRevision = 0

    /// Checks use ones of their own.
    @ObservationIgnored var store = UserDefaults.standard
    /// Profiles by queue, until its description changes.
    @ObservationIgnored private var known: [String: (stamp: Date?, profile: PrinterProfile)] = [:]

    // MARK: Looking

    /// Looks at the printers again, away from the main thread: a printer can be slow to answer.
    func refresh() async {
        guard !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        let found = await Task.detached(priority: .userInitiated) {
            (host: PrinterScout.host, printers: PrinterScout.reports().map { report in
                Printer(report: report, profile: PrinterProfile.make(name: report.name, description: report.description, address: report.address))
            })
        }.value
        host = found.host
        printers = found.printers
        known = [:]
    }

    /// How DogTags prints to the printer a print is set to; nil when there's no printer.
    func profile(for info: NSPrintInfo) -> PrinterProfile? {
        guard let printer = PrinterFacts.printer(of: info), let queue = PrinterFacts.id(of: info) else { return nil }
        let url = PrinterScout.descriptionURL(queue: queue)
        let stamp = url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        if let kept = known[queue], kept.stamp == stamp { return kept.profile }
        var address: Unmanaged<CFURL>?
        let uri = PMPrinterCopyDeviceURI(printer, &address) == noErr ? (address?.takeRetainedValue()).map { CFURLGetString($0) as String } : nil
        let profile = PrinterProfile.make(name: info.printer.name, description: PrinterScout.description(of: printer, queue: queue), address: uri)
        known[queue] = (stamp, profile)
        return profile
    }

    // MARK: What's been chosen

    private static let choicesKey = "PrinterChoices", previewKey = "PreviewPrinter"

    /// What was last chosen for a printer, by its queue: nothing the first time, which leaves its driver's defaults.
    func choices(forQueue queue: String) -> PrinterChoices {
        _ = choicesRevision
        return savedChoices[queue] ?? PrinterChoices()
    }

    func choose(_ choices: PrinterChoices, forQueue queue: String) {
        var all = savedChoices
        guard all[queue] ?? PrinterChoices() != choices else { return }
        all[queue] = choices == PrinterChoices() ? nil : choices
        store.set(try? JSONEncoder().encode(all), forKey: Self.choicesKey)
        choicesRevision += 1
    }

    private var savedChoices: [String: PrinterChoices] {
        store.data(forKey: Self.choicesKey).flatMap { try? JSONDecoder().decode([String: PrinterChoices].self, from: $0) } ?? [:]
    }

    // MARK: The printer previewed

    /// The printers the preview can picture: this Mac's, and after them the ones DogTags prints to by itself, under a name that says so.
    var previewPrinters: [Printer] {
        printers + DirectReach.finder.printers.map { direct in
            var report = PrinterReport(name: "\(direct.name) (Print Directly)", identity: PrinterIdentity(model: direct.name)), profile = direct.profile
            report.queue = PrintDirectlyModel.queue(of: direct)
            profile.name = report.name
            return Printer(report: report, profile: profile)
        }
    }

    /// The queue the preview as printed pictures: the one chosen for it, else the first card printer, else none.
    var previewQueue: String? {
        get {
            _ = choicesRevision
            let cards = previewPrinters.filter { $0.profile.isCardPrinter && $0.report.queue != nil }
            if let kept = store.string(forKey: Self.previewKey), cards.contains(where: { $0.id == kept }) { return kept }
            return cards.first?.id
        }
        set {
            store.set(newValue, forKey: Self.previewKey)
            choicesRevision += 1
        }
    }
}
