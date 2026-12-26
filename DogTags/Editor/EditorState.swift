import AppKit
import DogTagsKit
import Observation

/// What the canvas shows over the card.
struct CanvasOverlayOptions: Equatable {
    var showsRulers = true
    var showsGuides = true
    var snapsToGuides = true
    /// The line text and anything important should stay inside.
    var showsSafeArea = true
    /// How far edge-to-edge artwork should run past the card's edge.
    var showsBleed = false
    /// The magnetic stripe, chip, slot punch and other zones.
    var showsZones = true

    /// Where the choices are kept from one window, and launch, to the next.
    static let defaultsKey = "CanvasOverlays"
    /// A copy of DogTags that's checked or pictured keeps them here: it begins with the usual ones, and leaves the ones somebody chose alone.
    private static var inMemory: [String: Bool]?

    /// The choices last made (the defaults above for any never made).
    static var saved: CanvasOverlayOptions {
        var options = CanvasOverlayOptions()
        guard let values = KeyStores.isDebugLaunch ? inMemory : UserDefaults.standard.dictionary(forKey: defaultsKey) else { return options }
        func value(_ key: String, _ fallback: Bool) -> Bool { values[key] as? Bool ?? fallback }
        options.showsRulers = value("rulers", options.showsRulers)
        options.showsGuides = value("guides", options.showsGuides)
        options.snapsToGuides = value("snapping", options.snapsToGuides)
        options.showsSafeArea = value("safeArea", options.showsSafeArea)
        options.showsBleed = value("bleed", options.showsBleed)
        options.showsZones = value("zones", options.showsZones)
        return options
    }

    /// Keeps these choices for the next window.
    func save() {
        let values = ["rulers": showsRulers, "guides": showsGuides, "snapping": snapsToGuides, "safeArea": showsSafeArea, "bleed": showsBleed, "zones": showsZones]
        guard !KeyStores.isDebugLaunch else { return Self.inMemory = values }
        UserDefaults.standard.set(values, forKey: Self.defaultsKey)
    }
}

/// How the canvas pictures the card.
enum PreviewMode: String, CaseIterable {
    case design
    /// As the chosen printer will make it (see `PrintSimulator`).
    case printed
    /// In a dark room under a black light, where UV layers glow.
    case blackLight
    /// Held and tilted, so hologram fills and the clear coat move (see `EditorState.tilt`).
    case tilted

    var title: String {
        switch self {
        case .design: "Design"
        case .printed: "As Printed"
        case .blackLight: "Black Light"
        case .tilted: "Tilting"
        }
    }
}

/// The sidebar's lists.
enum SidebarTab: String, CaseIterable {
    case layers, records

    var title: String { self == .layers ? "Layers" : "Records" }
}

/// A window's view of its badge, for the toolbar, the canvas and the panels: what SwiftUI views watch. The design
/// itself lives in the document and changes through `DesignController`.
@Observable
final class EditorState {
    /// Incremented after every change, so panels read the design again.
    var revision = 0
    /// The canvas zoom, where 1 is the card's real size (100%).
    var zoom: CGFloat = 1
    /// Whether the zoom follows the window, keeping the whole card in view.
    var zoomIsFit = true
    var units: LengthUnit = LengthUnit(rawValue: UserDefaults.standard.string(forKey: "Units") ?? "") ?? .millimeters {
        didSet { UserDefaults.standard.set(units.rawValue, forKey: "Units") }
    }
    /// Kept for the next window, as the units are.
    var overlays = CanvasOverlayOptions.saved {
        didSet { if overlays != oldValue { overlays.save() } }
    }
    var previewMode = PreviewMode.design
    /// The one panel shown in the preview as printed; nil for the whole card.
    var previewPanel: Panel?
    /// How far the card is tilted while the preview shows it so: across and down, each from -1 to 1.
    var tilt = CGVector.zero
    var sidebarTab = SidebarTab.layers
    /// The record the card shows; nil shows the design itself. Set with `DesignController.showRecord`.
    var shownRecordID: RecordID?
    /// The record shown last, to go back to after looking at the design.
    @ObservationIgnored var lastShownRecordID: RecordID?
    /// Records selected in the list. Set with `DesignController.selectRecords`.
    var selectedRecordIDs: Set<RecordID> = []
    /// True while text is being typed on the canvas.
    var isEditingText = false
    /// How many times the badge's contents have been read back from its file (Revert). Text typed into a field
    /// before then is dropped, not applied to what was read back.
    var reloads = 0

    var zoomLabel: String { "\(Int((zoom * 100).rounded()))%" }
}
