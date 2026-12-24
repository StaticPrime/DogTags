#if DEBUG
import AppKit
import DogTagsKit
import Observation

/// Invented printers for the preview's check and pictures, with what's chosen for them kept only as long as it runs.
@Observable
final class PreviewSamples: PreviewPrinterSource {
    var printers: [PrinterRegistry.Printer]
    var isLooking = false
    private(set) var saved: [String: PrinterChoices] = [:]
    /// How often the preview had the printers looked at again.
    @ObservationIgnored private(set) var refreshes = 0
    private var chosen: String?

    init(_ printers: [PrinterRegistry.Printer]) { self.printers = printers }

    /// As the registry has it: the one chosen, else the first card printer, else none.
    var previewQueue: String? {
        get {
            let cards = printers.filter { $0.profile.isCardPrinter && $0.report.queue != nil }
            return cards.first { $0.id == chosen }?.id ?? cards.first?.id
        }
        set { chosen = newValue }
    }

    func refresh() async { refreshes += 1 }
    func choices(forQueue queue: String) -> PrinterChoices { saved[queue] ?? PrinterChoices() }
    func choose(_ choices: PrinterChoices, forQueue queue: String) { saved[queue] = choices }

    private static func match(_ change: (inout PrinterModel) -> Void = { _ in }) -> CatalogMatch {
        DoctorSamples.match(driver: DoctorSamples.driver { $0.resin = ResinRule(threshold: 55) }, change)
    }

    /// One with a choice of ribbons, that prints both sides.
    static let badger = DoctorSamples.printer(match: match())
    /// One that starts with a black ribbon, sold with a card turner and without.
    static let weasel = DoctorSamples.printer("Acme Weasel 2", match: match { ($0.sides, $0.sidesVary) = (1, true) }) { report in
        report.description?.options[0].defaultChoice = "KO"
    }
    /// One that's plugged in and not set up.
    static let plugged = DoctorSamples.plugged()

    private static var looking: PreviewSamples {
        let samples = PreviewSamples([])
        samples.isLooking = true
        return samples
    }

    /// `-DTPreview badger` (one printer), `several`, `turns` (the one that may turn cards), `plugged`, `looking` (while the printers are
    /// looked for), or anything else for none.
    static func named(_ name: String) -> PreviewSamples {
        switch name {
        case "badger": PreviewSamples([badger])
        case "several": PreviewSamples([DoctorSamples.office(), badger, weasel])
        case "turns": PreviewSamples([weasel])
        case "plugged": PreviewSamples([plugged])
        case "looking": looking
        default: PreviewSamples([])
        }
    }
}

extension CanvasViewController {
    /// Sets the preview as printed up to be pictured: `-DTPreview` with the printers there are (`PreviewSamples.named`,
    /// or `registry` for this Mac's own),
    /// `-DTPreviewPanel resinBlack` for one panel, `-DTPreviewDetails YES` with its details open, `-DTPreviewKeys YES`
    /// with the keyboard on the panel.
    func previewForPictureIfRequested() {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: "DTPreview") else { return }
        if name != "registry" { canvas.preview.source = PreviewSamples.named(name) }
        setPreviewOn(true)
        if let panel = defaults.string(forKey: "DTPreviewPanel").flatMap(Panel.init(rawValue:)) { canvas.preview.show(panel) }
        if defaults.bool(forKey: "DTPreviewKeys") { view.window?.makeFirstResponder(previewControl.panelButton) }
        if defaults.bool(forKey: "DTPreviewDetails") { previewControl.detailsButton.performClick(nil) }
    }
}
#endif
