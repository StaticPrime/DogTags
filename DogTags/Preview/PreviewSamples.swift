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

/// Layers that answer to the light, for the previews' check and pictures.
enum LitSamples {
    static func hologram(at frame: CGRect) -> Layer {
        Layer(name: "Hologram", content: .shape(ShapeContent(kind: .roundedRectangle, fill: .iridescent(Iridescence()))),
              placement: Placement(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height))
    }

    static func words(_ words: String, at frame: CGRect, on channel: PrintChannel) -> Layer {
        Layer(name: words, content: .text(TextContent(string: words, font: .bold.withSize(12))),
              placement: Placement(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height), channel: channel)
    }

    /// The badge with a hologram, words on the UV panel and words in the clear coat, on its front.
    static func lit(_ design: BadgeDesign) -> BadgeDesign {
        var design = design
        design.front.layers += [hologram(at: CGRect(x: 46, y: 44, width: 18, height: 7)), words("UV WORDS", at: CGRect(x: 5, y: 47, width: 34, height: 6), on: .uv),
                                words("CLEAR COAT", at: CGRect(x: 33, y: 34, width: 40, height: 6), on: .overlayMask)]
        return design
    }
}

extension CanvasViewController {
    /// Sets the preview as printed up to be pictured: `-DTPreview` with the printers there are (`PreviewSamples.named`,
    /// or `registry` for this Mac's own),
    /// `-DTPreviewPanel resinBlack` for one panel, `-DTPreviewDetails YES` with its details open, `-DTPreviewKeys YES`
    /// with the keyboard on the panel.
    ///
    /// `-DTPreview blackLight` or `tilted` is the card in that light, `-DTTilt "0.6 -0.4"` tilts it that far across and down,
    /// `-DTPreviewLit YES` gives it layers that answer to the light, and `-DTPreviewKeys YES` puts the keyboard on its control.
    func previewForPictureIfRequested() {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: "DTPreview") else { return }
        if let mode = PreviewMode(rawValue: name), mode == .blackLight || mode == .tilted {
            if defaults.bool(forKey: "DTPreviewLit") { controller.perform("Add Layers") { $0 = LitSamples.lit($0) } }
            setPreview(mode)
            let tilt = (defaults.string(forKey: "DTTilt") ?? "").split(separator: " ").compactMap { Double($0) }
            if tilt.count == 2 {
                canvas.light.reducesMotion = { true }
                canvas.light.tilt(to: CGVector(dx: tilt[0], dy: tilt[1]))
                canvas.light.reducesMotion = { false }
                canvas.needsDisplay = true
            }
            if defaults.bool(forKey: "DTPreviewKeys"), let first = floatingButtons.first { view.window?.makeFirstResponder(first) }
            return
        }
        if name != "registry" { canvas.preview.source = PreviewSamples.named(name) }
        setPreviewOn(true)
        if let panel = defaults.string(forKey: "DTPreviewPanel").flatMap(Panel.init(rawValue:)) { canvas.preview.show(panel) }
        if defaults.bool(forKey: "DTPreviewKeys") { view.window?.makeFirstResponder(previewControl.panelButton) }
        if defaults.bool(forKey: "DTPreviewDetails") { previewControl.detailsButton.performClick(nil) }
    }
}
#endif
