import CoreGraphics
import Foundation

/// Where zones fall on a card.
///
/// The standard zones sit where the standards put them on an ID-1 (CR80) card, measured from its edges. Other stocks
/// keep the same distances from the same edges; a zone that doesn't fit on the card has no place (nil).
///
/// The geometry is worked out on the card as the standards draw it: landscape, seen from the front. From there:
///
/// - **Portrait:** a portrait design is the landscape card turned a quarter turn clockwise, so the landscape left edge
///   becomes the portrait top edge (and the landscape top edge the portrait right edge).
/// - **The back:** the card turned over like a page, about the vertical line through its middle as the design is shown,
///   so the back is the front mirrored left to right and keeps the same top edge. A zone on the back shows where the
///   thing physically is: a chip zone added to the back sits behind the chip.
///
/// The slot punch is the exception: it's placed on the top edge as the design is shown, in either orientation, since
/// that's where the badge hangs from. It's centered, so it's in the same place on both sides.
///
/// Signature panels and hologram patches are placed by hand, so they use their own `frame`.
public enum ZoneGeometry {
    /// Where a zone is on a side of the card, in millimeters; nil when it has no place on this card.
    ///
    /// A zone with a `frame` is wherever its frame says, whatever its kind.
    public static func rect(for zone: Zone, in design: BadgeDesign, side: SideKind) -> CGRect? {
        if let frame = zone.frame { return frame.cgRect }
        return standardRect(for: zone.kind, stock: design.stock, orientation: design.orientation, side: side)
    }

    /// Where a standard zone of this kind goes on a side of a card, in millimeters; nil for the kinds placed by hand,
    /// and when the zone doesn't fit on the card.
    public static func standardRect(for kind: ZoneKind, stock: CardStock, orientation: Orientation, side: SideKind) -> CGRect? {
        let rect: CGRect
        switch kind {
        case .magneticStripe, .magneticStripeTwoTrack, .contactChip:
            // On the card as the standards draw it (landscape, from the front), then turned and flipped to the side shown.
            let landscape = CGRect(x: 0, y: 0, width: stock.width, height: stock.height)
            let reference: CGRect
            switch kind {
            case .magneticStripe: reference = CGRect(x: 0, y: 0, width: stock.width, height: threeTrackStripeDepth)
            case .magneticStripeTwoTrack: reference = CGRect(x: 0, y: 0, width: stock.width, height: twoTrackStripeDepth)
            default: reference = chipContactArea.insetBy(dx: -chipKeepOutMargin, dy: -chipKeepOutMargin)
            }
            guard fits(reference, in: landscape) else { return nil }
            rect = place(reference, onStock: stock, orientation: orientation, side: side)
        case .slotPunch:
            let width = stock.size(in: orientation).width
            rect = CGRect(x: (width - slotPunchSize.width) / 2, y: slotPunchInset, width: slotPunchSize.width,
                          height: slotPunchSize.height)
        case .signaturePanel, .holoPatch:
            return nil
        }
        return fits(rect, in: CGRect(origin: .zero, size: stock.size(in: orientation))) ? rect : nil
    }

    // MARK: The standards

    /// How far a three-track magnetic stripe reaches in from its edge (ISO/IEC 7811-2 and -6): its tracks lie 5.66 to
    /// 8.46 mm (track 1), 8.97 to 11.76 mm (track 2) and 12.52 to 15.32 mm (track 3) from the edge, and the stripe runs
    /// the full length of the card.
    static let threeTrackStripeDepth = 15.82
    /// How far a two-track stripe (tracks 1 and 2 only) reaches in from its edge.
    static let twoTrackStripeDepth = 11.89
    /// The area a contact chip's eight contacts lie in (ISO/IEC 7816-2), from the left and top edges of the front in
    /// landscape: 10.25 to 19.87 mm across and 19.23 to 28.55 mm down.
    static let chipContactArea = CGRect(x: 10.25, y: 19.23, width: 19.87 - 10.25, height: 28.55 - 19.23)
    /// How far printing keeps away from the contacts all round: 1/16 in, which also covers the chip module around them.
    static let chipKeepOutMargin = Units.millimetersPerInch / 16
    /// A badge-clip slot: 1/2 × 1/8 in.
    static let slotPunchSize = CGSize(width: Units.millimetersPerInch / 2, height: Units.millimetersPerInch / 8)
    /// How far the slot's near edge is from the top edge: 1/8 in, about where slot punches put it.
    static let slotPunchInset = Units.millimetersPerInch / 8

    // MARK: Turning and flipping

    /// A rectangle given on the card as the standards draw it (landscape, from the front), as it falls on `side` of a
    /// design in `orientation`.
    static func place(_ rect: CGRect, onStock stock: CardStock, orientation: Orientation, side: SideKind) -> CGRect {
        var placed = rect
        if orientation == .portrait {
            // A quarter turn clockwise: (x, y) goes to (height − y, x), the landscape left edge becoming the top.
            placed = CGRect(x: stock.height - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
        }
        if side == .back {
            // Turned over like a page: mirrored left to right as the design is shown.
            placed.origin.x = stock.size(in: orientation).width - placed.maxX
        }
        return placed
    }

    /// Whether `rect` lies on `card`, allowing for rounding in the last digits.
    private static func fits(_ rect: CGRect, in card: CGRect) -> Bool {
        card.insetBy(dx: -1e-9, dy: -1e-9).contains(rect)
    }
}
