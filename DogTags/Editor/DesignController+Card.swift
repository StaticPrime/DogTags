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
    /// A card has one magnetic stripe, so adding one kind of stripe takes the other away, in the same undo step.
    func toggleZone(_ kind: ZoneKind) {
        if hasZone(kind) {
            editCurrentSide("Remove \(kind.title)") { $0.zones.removeAll { $0.kind == kind } }
        } else {
            let frame = kind.isStandard ? nil : Self.defaultFrame(for: kind, on: design.size)
            let other = Self.otherStripe(kind)
            editCurrentSide("Add \(kind.title)") { side in
                if let other { side.zones.removeAll { $0.kind == other } }
                side.zones.append(Zone(kind: kind, frame: frame.map(Rect.init)))
            }
        }
    }

    /// For a magnetic stripe, the other kind of stripe.
    static func otherStripe(_ kind: ZoneKind) -> ZoneKind? {
        switch kind {
        case .magneticStripe: .magneticStripeTwoTrack
        case .magneticStripeTwoTrack: .magneticStripe
        default: nil
        }
    }

    /// Where a hand-placed zone starts: a hologram patch at the lower right, and a signature panel along the bottom
    /// from the left, clear of where the patch starts (on a card too small for both, across the middle).
    static func defaultFrame(for kind: ZoneKind, on size: CGSize) -> CGRect {
        let side = min(size.width, size.height) * 0.25
        let patch = CGRect(x: size.width - side - 5, y: size.height - side - 5, width: side, height: side)
        switch kind {
        case .signaturePanel:
            let width = min(size.width * 0.6, 55)
            // Enough room to sign in, 2 mm short of the patch.
            let room = patch.minX - 2 - 5
            if room >= 20 { return CGRect(x: 5, y: size.height - 14, width: min(width, room), height: 9) }
            return CGRect(x: (size.width - width) / 2, y: size.height - 14, width: width, height: 9)
        default:
            return patch
        }
    }
}
