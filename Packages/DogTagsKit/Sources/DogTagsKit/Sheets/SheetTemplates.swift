import CoreGraphics
import Foundation

extension SheetTemplate {
    /// US Letter, in millimeters.
    private static let letter = CGSize(width: 215.9, height: 279.4)
    private static let a4 = CGSize(width: 210, height: 297)

    /// The sheets DogTags knows: only ones whose measurements are certain, since a wrong one spoils people's badge stock.
    /// Each one's margins are the same left and right, and top and bottom. The ids are kept from version to version.
    public static let standard: [SheetTemplate] = [
        inches(id: "letter-badge-4x3", name: "Name Badges, 4 × 3 in, 6 per Sheet", products: ["5392"],
               columns: 2, rows: 3, cell: (4, 3), corner: (0.25, 1), pitch: (4, 3)),
        inches(id: "letter-badge-3.5x2.25", name: "Name Badges, 3.5 × 2.25 in, 8 per Sheet", products: ["5390"],
               columns: 2, rows: 4, cell: (3.5, 2.25), corner: (0.75, 1), pitch: (3.5, 2.25)),
        inches(id: "letter-sticker-3.375x2.333", name: "Name Badge Labels, 3⅜ × 2⅓ in, 8 per Sheet", products: ["5395", "8395"],
               columns: 2, rows: 4, cell: (3.375, 7.0 / 3), corner: (0.6875, 7.0 / 12), pitch: (3.75, 2.5)),
        inches(id: "letter-label-4x3.333", name: "Labels, 4 × 3⅓ in, 6 per Sheet", products: ["5164", "8164"],
               columns: 2, rows: 3, cell: (4, 10.0 / 3), corner: (0.15625, 0.5), pitch: (4.1875, 10.0 / 3)),
        inches(id: "letter-card-3.5x2", name: "Business Cards, 3.5 × 2 in, 10 per Sheet", products: ["5371", "8371"],
               columns: 2, rows: 5, cell: (3.5, 2), corner: (0.75, 0.5), pitch: (3.5, 2)),
        SheetTemplate(id: "a4-label-99x68", name: "Labels, 99.1 × 67.7 mm, 8 per Sheet", products: ["L7165", "J8165"],
                      paperWidth: a4.width, paperHeight: a4.height, columns: 2, rows: 4, cellWidth: 99.1, cellHeight: 67.7,
                      left: 4.65, top: 13.1, pitchX: 101.6, pitchY: 67.7),
    ]

    /// A sheet on Letter paper, measured in inches as its maker does.
    private static func inches(id: String, name: String, products: [String], columns: Int, rows: Int, cell: (Double, Double),
                               corner: (Double, Double), pitch: (Double, Double)) -> SheetTemplate {
        let inch = Units.millimetersPerInch
        return SheetTemplate(id: id, name: name, products: products, paperWidth: letter.width, paperHeight: letter.height,
                             columns: columns, rows: rows, cellWidth: cell.0 * inch, cellHeight: cell.1 * inch,
                             left: corner.0 * inch, top: corner.1 * inch, pitchX: pitch.0 * inch, pitchY: pitch.1 * inch)
    }

    /// Plain paper with as many cards as fit, to cut out: `spacing` apart (room for crop marks), at least `margin` in from
    /// the paper's edges, and centered. The cards go whichever way round fits more, upright when it makes no difference. A
    /// card too big for the paper gets one place, the paper inside its margins, and is shrunk to it.
    ///
    /// `paperName` is the paper's own name, "Letter" or "A4". The id goes by the paper's size, so it stays the same when the
    /// card changes.
    public static func filling(_ paper: CGSize, paperName: String, cardSize: CGSize, spacing: Double = 4, margin: Double = 8) -> SheetTemplate {
        func isLength(_ value: Double) -> Bool { value > 0 && DecodingLimits.length.contains(value) }
        func template(columns: Int, rows: Int, cell: CGSize, spacing: Double) -> SheetTemplate {
            func start(_ paper: Double, _ count: Int, _ size: Double) -> Double {
                (paper - Double(count) * size - Double(count - 1) * spacing) / 2
            }
            let known = [paper.width, paper.height].allSatisfy(isLength)
            return SheetTemplate(id: known ? "fit-\(Int(paper.width.rounded()))x\(Int(paper.height.rounded()))" : "fit",
                                 name: "Plain \(paperName) Paper, \(columns * rows) per Sheet", paperWidth: paper.width,
                                 paperHeight: paper.height, columns: columns, rows: rows, cellWidth: cell.width, cellHeight: cell.height,
                                 left: start(paper.width, columns, cell.width), top: start(paper.height, rows, cell.height),
                                 pitchX: cell.width + spacing, pitchY: cell.height + spacing)
        }
        guard [paper.width, paper.height, cardSize.width, cardSize.height].allSatisfy(isLength) else {
            // Nothing can be laid out: a sheet with no places.
            return template(columns: 0, rows: 0, cell: .zero, spacing: 0)
        }
        let spacing = isLength(spacing) ? spacing : 0
        let margin = isLength(margin) && margin * 2 < min(paper.width, paper.height) ? margin : 0
        let room = CGSize(width: paper.width - margin * 2, height: paper.height - margin * 2)
        /// How many cards `size` long, `spacing` apart, go in `room`. The hair added forgives rounding.
        func count(_ size: Double, in room: Double) -> Int {
            Int(min((room + spacing + SheetLayout.tolerance) / (size + spacing), Double(mostAcross)))
        }
        let upright = cardSize, turned = CGSize(width: cardSize.height, height: cardSize.width)
        let (cell, columns, rows) = [upright, turned]
            .map { ($0, count($0.width, in: room.width), count($0.height, in: room.height)) }
            .reduce((upright, 0, 0)) { $1.1 * $1.2 > $0.1 * $0.2 ? $1 : $0 }
        guard columns * rows > 0 else { return template(columns: 1, rows: 1, cell: room, spacing: 0) }
        return template(columns: columns, rows: rows, cell: cell, spacing: spacing)
    }
}
