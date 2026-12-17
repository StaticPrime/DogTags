import AppKit
import DogTagsKit

/// Changes to the card itself, shared by the Card menu, the toolbar and the inspector.
extension DesignController {
    func setStock(_ stock: CardStock) {
        guard stock != design.stock else { return }
        perform("Change Card Size", update: [.card, .content]) { $0.stock = stock }
    }

    func setOrientation(_ orientation: Orientation) {
        guard orientation != design.orientation else { return }
        perform("Change Orientation", update: [.card, .content]) { $0.orientation = orientation }
    }

    func setMargins(_ margins: CardMargins) {
        guard margins != design.margins else { return }
        perform("Change Margins", update: [.card, .content]) { $0.margins = margins }
    }

    /// Gives the card an empty back, and shows it; or takes the back away, showing the front.
    func setDoubleSided(_ doubleSided: Bool) {
        guard doubleSided != design.isDoubleSided else { return }
        if doubleSided {
            perform("Add Back Side", update: [.side, .content], showing: .back, selecting: []) { $0.back = CardSide() }
        } else {
            perform("Remove Back Side", update: [.side, .content], showing: .front, selecting: []) { $0.back = nil }
        }
    }

    /// The background of the side shown.
    func setBackground(_ fill: Fill, continuously: Bool = false) {
        let kind = currentSide
        if continuously {
            editContinuously("Change Background", key: "background") { $0[kind].background = fill }
        } else {
            editCurrentSide("Change Background") { $0.background = fill }
        }
    }

    /// Whether the side shown has a zone of this kind.
    func hasZone(_ kind: ZoneKind) -> Bool {
        side.zones.contains { $0.kind == kind }
    }

    /// Adds a zone of this kind to the side shown, or takes it away. Zones placed by hand start where they usually go.
    func toggleZone(_ kind: ZoneKind) {
        if hasZone(kind) {
            editCurrentSide("Remove \(kind.title)") { $0.zones.removeAll { $0.kind == kind } }
        } else {
            let frame = kind.isStandard ? nil : Self.defaultFrame(for: kind, on: design.size)
            editCurrentSide("Add \(kind.title)") { $0.zones.append(Zone(kind: kind, frame: frame.map(Rect.init))) }
        }
    }

    /// Where a hand-placed zone starts: a signature panel across the lower part, a hologram patch at the lower right.
    static func defaultFrame(for kind: ZoneKind, on size: CGSize) -> CGRect {
        switch kind {
        case .signaturePanel:
            let width = min(size.width * 0.6, 55)
            return CGRect(x: (size.width - width) / 2, y: size.height - 14, width: width, height: 9)
        default:
            let side = min(size.width, size.height) * 0.25
            return CGRect(x: size.width - side - 5, y: size.height - side - 5, width: side, height: side)
        }
    }
}
