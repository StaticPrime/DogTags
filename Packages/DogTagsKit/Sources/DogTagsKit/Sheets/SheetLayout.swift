import CoreGraphics
import Foundation

/// Which way a two-sided sheet is turned over, so backs land behind their fronts.
public enum SheetFlip: String, Codable, CaseIterable, Sendable {
    /// Over its long edge, as a book's pages turn.
    case longEdge
    /// Over its short edge, as a notepad's do.
    case shortEdge

    public var title: String { self == .longEdge ? "Flip on Long Edge" : "Flip on Short Edge" }
}

/// Badges laid out on sheets.
///
/// Each page is laid out as it's seen: a front from the front, a back from the back. Turning a sheet over swaps its left and
/// right, or its top and bottom, so a back's place is its front's seen in a mirror. The card is turned over too, about its own
/// upright edge as a book's page is, so its top still points the way it did on the front. That settles which way up the back is
/// drawn:
///
///     The sheet turns over    An upright card's back     A turned card's back
///     left to right           upright                    turned the other way
///     top to bottom           upside down                turned the same way
public struct SheetLayout: Hashable, Sendable {
    public var template: SheetTemplate
    /// The card's size as it's designed.
    public var cardSize: CGSize
    /// The first place to use, counting across then down from 0, for a sheet that's been started.
    public var startCell: Int
    public var flip: SheetFlip
    public var showsCropMarks: Bool
    public var calibration: SheetCalibration

    public init(template: SheetTemplate, cardSize: CGSize, startCell: Int = 0, flip: SheetFlip = .longEdge, showsCropMarks: Bool = false,
                calibration: SheetCalibration = .none) {
        self.template = template
        self.cardSize = cardSize
        self.startCell = startCell
        self.flip = flip
        self.showsCropMarks = showsCropMarks
        self.calibration = calibration
    }

    /// Where a badge goes on a page.
    public struct Place: Hashable, Sendable {
        /// Which badge, counting from 0.
        public var badge: Int
        /// Which of the template's places, counting across then down from 0, as seen from the front.
        public var cell: Int
        /// The card's rectangle on the page, in millimeters, before calibration. A turned card's is as it lies on the page.
        public var frame: CGRect
        /// Whether the card is turned a quarter turn clockwise to fit its place.
        public var isTurned: Bool
        /// Whether the card, as it lies on the page, is upside down: a back on a sheet turned over its other edge.
        public var isUpsideDown: Bool

        public init(badge: Int, cell: Int, frame: CGRect, isTurned: Bool = false, isUpsideDown: Bool = false) {
            self.badge = badge
            self.cell = cell
            self.frame = frame
            self.isTurned = isTurned
            self.isUpsideDown = isUpsideDown
        }
    }

    public struct Page: Hashable, Sendable {
        public var side: SideKind
        public var places: [Place]

        public init(side: SideKind, places: [Place]) {
            self.side = side
            self.places = places
        }
    }

    /// How much smaller than designed cards are drawn to fit the template's places, either way round: 1 when they fit as they
    /// are.
    public var scale: Double { fit?.scale ?? 1 }

    /// How far past its place, in millimeters, a card can be and still count as fitting: sizes in inches and in millimeters
    /// are rounded differently (a CR80 card's short edge is 53.98 mm, or 2.125 in, which is 53.975).
    static let tolerance = 0.01

    /// How a card goes in its place: a quarter turn clockwise or not, and how much smaller.
    private struct Fit {
        var isTurned: Bool
        var scale: Double
    }

    /// Upright if that fits, then turned, then whichever has to be shrunk less. Nil when the numbers can't be laid out.
    private var fit: Fit? {
        guard template.isUsable, [cardSize.width, cardSize.height].allSatisfy({ $0 > 0 && DecodingLimits.length.contains($0) }) else { return nil }
        func scale(_ width: Double, _ height: Double) -> Double {
            if width <= template.cellWidth + Self.tolerance, height <= template.cellHeight + Self.tolerance { return 1 }
            return min(template.cellWidth / width, template.cellHeight / height)
        }
        let upright = scale(cardSize.width, cardSize.height), turned = scale(cardSize.height, cardSize.width)
        return turned > upright ? Fit(isTurned: true, scale: turned) : Fit(isTurned: false, scale: upright)
    }

    /// The most badges laid out at once: more than a badge file can hold people. Past it, `pages` stops.
    public static let mostBadges = 1_000_000

    /// The pages `count` badges take, printed on `sides`. With both, each sheet's front is followed by its back, laid out so
    /// every back lands behind its front. Backs alone are laid out the same way, to print on sheets whose fronts are done.
    public func pages(count: Int, sides: [SideKind]) -> [Page] {
        let sides = SideKind.allCases.filter(sides.contains)
        guard !sides.isEmpty, let fit else { return [] }
        let count = min(count, Self.mostBadges), capacity = template.capacity
        var pages: [Page] = []
        var badge = 0, cell = min(max(startCell, 0), capacity - 1)
        while badge < count {
            let used = min(capacity - cell, count - badge)
            for side in sides {
                pages.append(Page(side: side, places: (0..<used).map { place(badge: badge + $0, cell: cell + $0, side: side, fit: fit) }))
            }
            badge += used
            cell = 0
        }
        return pages
    }

    private func place(badge: Int, cell: Int, side: SideKind, fit: Fit) -> Place {
        let place = template.cellFrame(cell)
        let width = (fit.isTurned ? cardSize.height : cardSize.width) * fit.scale
        let height = (fit.isTurned ? cardSize.width : cardSize.height) * fit.scale
        let front = CGRect(x: place.midX - width / 2, y: place.midY - height / 2, width: width, height: height)
        // On a front, cards are the right way up. On a back, see the table at the top.
        return Place(badge: badge, cell: cell, frame: onPage(front, side: side), isTurned: fit.isTurned,
                     isUpsideDown: side == .back && fit.isTurned == turnsLeftToRight)
    }

    // MARK: Turning the sheet over

    /// Whether the sheet's left and right swap when it's turned over, rather than its top and bottom: over its long edge
    /// when the paper is upright, over its short edge when it's on its side.
    var turnsLeftToRight: Bool { (flip == .longEdge) == (template.paperHeight >= template.paperWidth) }

    /// Where a rectangle of the sheet, as seen from the front, is on a page: the same on a front, and on a back where it's
    /// seen once the sheet is turned over.
    public func onPage(_ rect: CGRect, side: SideKind) -> CGRect {
        guard side == .back else { return rect }
        return turnsLeftToRight ? CGRect(x: template.paperWidth - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
            : CGRect(x: rect.minX, y: template.paperHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Something for each edge of a card as it lies on the page.
    struct Edges: Hashable {
        var left: Double
        var right: Double
        var top: Double
        var bottom: Double

        /// The same for every edge, from what's there.
        func map(_ change: (Double) -> Double) -> Edges {
            Edges(left: change(left), right: change(right), top: change(top), bottom: change(bottom))
        }

        var largest: Double { max(left, right, top, bottom) }
    }

    /// How far it is from each edge of a card to the next card, in millimeters: 0 for cards that touch, infinite where the
    /// sheet has no more places. Places with nothing in them count: a sheet that's been started has badges to come there.
    func gaps(around place: Place, on side: SideKind) -> Edges {
        guard template.isUsable else { return Edges(left: 0, right: 0, top: 0, bottom: 0) }
        let column = place.cell % template.columns, row = place.cell / template.columns
        let across = max(template.pitchX - place.frame.width, 0), down = max(template.pitchY - place.frame.height, 0)
        var gaps = Edges(left: column > 0 ? across : .infinity, right: column < template.columns - 1 ? across : .infinity,
                         top: row > 0 ? down : .infinity, bottom: row < template.rows - 1 ? down : .infinity)
        guard side == .back else { return gaps }
        if turnsLeftToRight { swap(&gaps.left, &gaps.right) } else { swap(&gaps.top, &gaps.bottom) }
        return gaps
    }

    // MARK: Calibration

    /// From the page's millimeters to where the printer has to be told to print them, by the calibration: stretched from the
    /// page's top-left corner, then moved right and down. Numbers that aren't any use count as no correction.
    public func calibrationTransform(for side: SideKind) -> CGAffineTransform {
        func offset(_ value: Double) -> Double { value.isFinite ? value : 0 }
        func stretch(_ value: Double) -> Double { value.isFinite && value > 0 ? value : 1 }
        let isBack = side == .back
        return CGAffineTransform(a: stretch(calibration.scaleX), b: 0, c: 0, d: stretch(calibration.scaleY),
                                 tx: offset(calibration.offsetX) + (isBack ? offset(calibration.backOffsetX) : 0),
                                 ty: offset(calibration.offsetY) + (isBack ? offset(calibration.backOffsetY) : 0))
    }
}
