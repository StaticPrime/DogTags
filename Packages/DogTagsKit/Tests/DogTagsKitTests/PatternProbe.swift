import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Patterns to test with, and what they're made of.
enum PatternProbe {
    static let card = CGSize(width: 85.6, height: 53.98)
    static let lined: [PatternKind] = [.fineLines, .rosette, .ribbon, .frame, .rays]

    static func pattern(_ kind: PatternKind, _ change: (inout PatternContent) -> Void = { _ in }) -> PatternContent {
        var pattern = PatternContent(kind: kind, ink: .solid(.black))
        change(&pattern)
        return pattern
    }

    static func layer(_ pattern: PatternContent, _ frame: CGRect = CGRect(origin: .zero, size: card), _ channel: PrintChannel = .color) -> Layer {
        CardProbe.layer(.pattern(pattern), frame, channel)
    }

    /// A word that's the same with any fonts: a "U" of straight strokes, 0.7 tall and 0.6 wide at type size 1.
    static var word: PatternWord {
        let path = CGMutablePath()
        path.addLines(between: [(0, -0.7), (0.15, -0.7), (0.15, -0.15), (0.45, -0.15), (0.45, -0.7), (0.6, -0.7), (0.6, 0), (0, 0)].map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return PatternWord(outline: path, width: 0.6, capHeight: 0.7, pieces: 9)
    }

    /// Everything a pattern is made of, in millimeters: its lines' points, or where its words or dots are.
    static func numbers(_ pattern: PatternContent, size: CGSize = card, dots: RenderDots? = nil) throws -> [Double] {
        let shape = try #require(PatternShape(pattern, size: size))
        switch pattern.kind {
        case .words:
            let rows = shape.rows(of: word)
            return [rows.typeSize] + rows.middles.flatMap { [$0.x, $0.y] }
        case .copyMark:
            let mark = shape.copyMark(of: word, dots: dots)
            return (mark.coarse + mark.fine).flatMap { [$0.minX, $0.minY, $0.width, $0.height] }
        case .fineLines, .rosette, .ribbon, .frame, .rays:
            return shape.curves.flatMap { curve in zip(curve.points, curve.steps).flatMap { [$0.x, $0.y, $1.x, $1.y] } }
        }
    }

    /// A number for all of those, to a hundredth of a millimeter: FNV-1a, which is the same everywhere.
    static func checksum(_ numbers: [Double]) -> UInt64 {
        var sum: UInt64 = 0xCBF2_9CE4_8422_2325
        for number in numbers {
            // Not round at a half, where a whole number of millimeters could fall either way on another Mac.
            var rest = UInt64(bitPattern: Int64((number * 100 + 0.3137).rounded(.down)))
            for _ in 0..<8 {
                sum = (sum ^ rest & 0xFF) &* 0x100_0000_01B3
                rest >>= 8
            }
        }
        return sum
    }
}
