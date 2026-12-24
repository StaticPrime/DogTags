import CoreGraphics
import Foundation

/// A page of badges: its paper, and where each badge goes on it. Everything is in millimeters from the page's top-left corner,
/// y running down.
public struct SheetTemplate: Identifiable, Hashable, Codable, Sendable {
    /// Kept from one version to the next: the last sheet used is remembered by it.
    public var id: String
    /// "Name Badges, 4 × 3 in (6 per sheet)".
    public var name: String
    /// The label maker's product numbers this fits, for finding it: ["5392", "74459"].
    public var products: [String]
    public var paperWidth: Double
    public var paperHeight: Double
    public var columns: Int
    public var rows: Int
    /// A badge's place on the sheet: the size of the label or card cut from it.
    public var cellWidth: Double
    public var cellHeight: Double
    /// Where the first place's top-left corner is.
    public var left: Double
    public var top: Double
    /// From one place's edge to the next one's same edge, across and down.
    public var pitchX: Double
    public var pitchY: Double

    public init(id: String, name: String, products: [String] = [], paperWidth: Double, paperHeight: Double, columns: Int, rows: Int,
                cellWidth: Double, cellHeight: Double, left: Double, top: Double, pitchX: Double, pitchY: Double) {
        self.id = id
        self.name = name
        self.products = products
        self.paperWidth = paperWidth
        self.paperHeight = paperHeight
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.left = left
        self.top = top
        self.pitchX = pitchX
        self.pitchY = pitchY
    }

    public var capacity: Int { max(columns, 0) * max(rows, 0) }
    public var paperSize: CGSize { CGSize(width: paperWidth, height: paperHeight) }

    /// PLACEHOLDER (sheets worker): the sheets DogTags knows.
    public static let standard: [SheetTemplate] = []

    /// PLACEHOLDER (sheets worker): plain paper with as many cards as fit, to cut out: `spacing` apart, `margin` in from the
    /// paper's edges, and centered.
    public static func filling(_ paper: CGSize, paperName: String, cardSize: CGSize, spacing: Double = 4, margin: Double = 8) -> SheetTemplate {
        SheetTemplate(id: "fit", name: paperName, paperWidth: paper.width, paperHeight: paper.height, columns: 1, rows: 1,
                      cellWidth: cardSize.width, cellHeight: cardSize.height, left: margin, top: margin, pitchX: cardSize.width,
                      pitchY: cardSize.height)
    }
}

/// How far a printer is off, measured from a printed test page: what's added to put the badges where they belong.
public struct SheetCalibration: Hashable, Codable, Sendable {
    /// Millimeters to the right and down.
    public var offsetX: Double
    public var offsetY: Double
    /// 1 is right; 1.002 stretches a page that prints a little small.
    public var scaleX: Double
    public var scaleY: Double
    /// Added for the back of a sheet, which printers feed a little differently.
    public var backOffsetX: Double
    public var backOffsetY: Double

    public init(offsetX: Double = 0, offsetY: Double = 0, scaleX: Double = 1, scaleY: Double = 1, backOffsetX: Double = 0,
                backOffsetY: Double = 0) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.backOffsetX = backOffsetX
        self.backOffsetY = backOffsetY
    }

    public static let none = SheetCalibration()
}
