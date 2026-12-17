import CoreGraphics
import Foundation

/// Where zones fall on a card.
///
/// PLACEHOLDER (format worker): the standard zones' real ISO geometry, in both orientations, lands with the library.
public enum ZoneGeometry {
    /// Where a zone is on a side of the card, in millimeters; nil when it has no place on this card.
    public static func rect(for zone: Zone, in design: BadgeDesign, side: SideKind) -> CGRect? {
        if let frame = zone.frame { return frame.cgRect }
        let size = design.size
        switch zone.kind {
        case .magneticStripe: return CGRect(x: 0, y: 0, width: size.width, height: 15.82)
        case .magneticStripeTwoTrack: return CGRect(x: 0, y: 0, width: size.width, height: 11.89)
        case .contactChip: return CGRect(x: 10.25, y: 19.23, width: 9.62, height: 9.32)
        case .slotPunch: return CGRect(x: size.width / 2 - 6.35, y: 3, width: 12.7, height: 3.18)
        case .signaturePanel, .holoPatch: return nil
        }
    }
}
