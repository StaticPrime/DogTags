import CoreGraphics
import Foundation
@testable import DogTagsKit

/// Hologram fills for the tests, and what their pictures are compared by.
enum IridescenceProbe {
    static func shape(_ iridescence: Iridescence, _ frame: CGRect, kind: ShapeKind = .rectangle, _ channel: PrintChannel = .color) -> Layer {
        CardProbe.layer(.shape(ShapeContent(kind: kind, fill: .iridescent(iridescence), stroke: nil)), frame, channel)
    }

    /// A card that's a hologram all over.
    static func card(_ iridescence: Iridescence) -> BadgeDesign { RenderProbe.design([], background: .iridescent(iridescence)) }

    static func image(_ design: BadgeDesign, dpi: Double = RenderProbe.dpi, light: RenderLight = .room, bleed: Double = 0) -> RenderProbe.Bitmap? {
        var options = RenderOptions.print
        options.light = light
        options.bleed = bleed
        return RenderProbe.render(design, dpi: dpi, options: options)
    }

    /// How far apart two pictures of the same size are: the average and the most over their pixels, a little in from the edges.
    static func difference(_ one: RenderProbe.Bitmap, _ other: RenderProbe.Bitmap, step: Int = 3) -> (mean: Double, most: Int) {
        var total = 0, most = 0, count = 0
        for y in stride(from: 8, to: min(one.height, other.height) - 8, by: step) {
            for x in stride(from: 8, to: min(one.width, other.width) - 8, by: step) {
                let a = one.pixel(x, y), b = other.pixel(x, y), away = max(abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue))
                total += away
                most = max(most, away)
                count += 1
            }
        }
        return (Double(total) / Double(max(count, 1)), most)
    }

    /// The average colors of a picture's blocks, `columns` by `rows` of them.
    static func blocks(_ image: RenderProbe.Bitmap, columns: Int = 6, rows: Int = 4) -> [Int] {
        (0..<rows).flatMap { row in
            (0..<columns).flatMap { column -> [Int] in
                var sum = (0, 0, 0), count = 0
                for y in row * image.height / rows..<(row + 1) * image.height / rows {
                    for x in column * image.width / columns..<(column + 1) * image.width / columns {
                        let pixel = image.pixel(x, y)
                        guard pixel.alpha == 255 else { continue }
                        sum = (sum.0 + pixel.red, sum.1 + pixel.green, sum.2 + pixel.blue)
                        count += 1
                    }
                }
                return [sum.0, sum.1, sum.2].map { ($0 + count / 2) / max(count, 1) }
            }
        }
    }

    /// Those as two hexadecimal digits each, and back.
    static func text(_ blocks: [Int]) -> String { blocks.map { String(format: "%02x", $0) }.joined() }
    static func blocks(_ text: String) -> [Int] {
        let digits = Array(text)
        return stride(from: 0, to: digits.count - 1, by: 2).compactMap { Int(String(digits[$0...$0 + 1]), radix: 16) }
    }

    /// A checksum that's the same everywhere (64-bit FNV-1a).
    static func checksum<Values: Sequence>(_ values: Values) -> UInt64 where Values.Element: BinaryInteger {
        values.reduce(0xCBF2_9CE4_8422_2325) { sum, value in
            (0..<8).reduce(sum) { ($0 ^ UInt64(truncatingIfNeeded: value) >> UInt64($1 * 8) & 0xFF) &* 0x100_0000_01B3 }
        }
    }
}
