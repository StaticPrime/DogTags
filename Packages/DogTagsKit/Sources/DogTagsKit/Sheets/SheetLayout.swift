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

    /// PLACEHOLDER (sheets worker): how much smaller than designed cards are drawn to fit the template's places, either way
    /// round: 1 when they fit as they are.
    public var scale: Double { 1 }

    /// PLACEHOLDER (sheets worker): the pages `count` badges take, printed on `sides`. With both, each sheet's front is
    /// followed by its back, laid out so every back lands behind its front.
    public func pages(count: Int, sides: [SideKind]) -> [Page] { [] }

    /// PLACEHOLDER (sheets worker): from the page's millimeters to where the printer has to be told to print them, by the
    /// calibration.
    public func calibrationTransform(for side: SideKind) -> CGAffineTransform { .identity }
}
