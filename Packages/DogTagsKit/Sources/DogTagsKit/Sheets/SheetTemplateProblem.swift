import CoreGraphics
import Foundation

/// What's wrong with a sheet someone measured and typed in.
public enum SheetTemplateProblem: Hashable, Sendable {
    /// No places, or more than a sheet can have, across or down.
    case count
    /// A size that isn't one: nothing, or far more than any paper.
    case size
    /// Places on top of each other, across or down.
    case overlap
    /// How far the places run off the paper's right edge, or its left one, in millimeters.
    case tooWide(by: Double)
    /// How far they run off its bottom edge, or its top one.
    case tooTall(by: Double)
}

extension SheetTemplate {
    /// The first thing that's wrong with the sheet; nil when badges can be laid out on it. A tenth of a millimeter over the
    /// paper's edge is let go: that's how closely people measure.
    public var problem: SheetTemplateProblem? {
        guard (1...Self.mostAcross).contains(columns), (1...Self.mostAcross).contains(rows) else { return .count }
        guard isUsable else { return .size }
        let slack = 0.1
        guard columns == 1 || pitchX >= cellWidth - slack, rows == 1 || pitchY >= cellHeight - slack else { return .overlap }
        let cells = cellsFrame
        let wide = max(cells.maxX - paperWidth, -cells.minX), tall = max(cells.maxY - paperHeight, -cells.minY)
        if wide > slack { return .tooWide(by: wide) }
        if tall > slack { return .tooTall(by: tall) }
        return nil
    }
}
