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
}

/// How the canvas pictures the card. Later previews (black light, a hologram's tilt, a printer's output) join these.
enum PreviewMode: String, CaseIterable {
    case design

    var title: String {
        switch self {
        case .design: "Design"
        }
    }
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
    var overlays = CanvasOverlayOptions()
    var previewMode = PreviewMode.design
    /// True while text is being typed on the canvas.
    var isEditingText = false

    var zoomLabel: String { "\(Int((zoom * 100).rounded()))%" }
}
