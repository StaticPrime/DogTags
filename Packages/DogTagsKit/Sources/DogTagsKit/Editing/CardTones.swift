import CoreGraphics
import Foundation

/// A small picture of a side of a card, to look up how light it is in a place, and where it differs from another.
struct Tones {
    private let pixels: [UInt32]
    private let width: Int
    private let height: Int
    /// Pixels to a millimeter.
    private let across: Double
    private let down: Double

    /// Half a millimeter to a pixel, and at most so many along the card's longer edge.
    private static let most = 256.0

    init?(_ design: BadgeDesign, _ side: SideKind, assets: AssetStore) {
        let size = design.size, long = max(size.width, size.height)
        guard long > 0, long.isFinite else { return nil }
        let options = RenderOptions(clipsToCard: false, includesPreviewOnly: false, screenSizedPictures: true)
        guard let image = CardRenderer.image(of: side, in: design, assets: assets, dpi: min(2, Self.most / long) * Units.millimetersPerInch, options: options),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo), let data = context.data else { return nil }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // On a white card.
        context.setFillColor(RenderPaint.color(.white))
        context.fill(frame)
        context.draw(image, in: frame)
        (width, height) = (image.width, image.height)
        pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt32.self), count: width * height))
        (across, down) = (Double(width) / size.width, Double(height) / size.height)
    }

    /// Calls something with each pixel in a part of the card, by its place in the picture. At least one, for a part that's on the card.
    func forEach(in part: CGRect, _ body: (Int) -> Void) {
        guard !part.isNull, [part.minX, part.minY, part.width, part.height].allSatisfy(\.isFinite), part.maxX > 0, part.maxY > 0,
              part.minX * across < Double(width), part.minY * down < Double(height) else { return }
        let left = Int(max(part.minX * across, 0)), top = Int(max(part.minY * down, 0))
        let right = min(max(Int(min(part.maxX * across, Double(width)).rounded(.up)), left + 1), width), bottom = min(max(Int(min(part.maxY * down, Double(height)).rounded(.up)), top + 1), height)
        for row in top..<bottom {
            for column in left..<right { body(row * width + column) }
        }
    }

    /// How much of a part of the card is darker than one lightness, and how much lighter than another, each from 0 to 1.
    func parts(of part: CGRect, darkerThan low: Double, lighterThan high: Double) -> (dark: Double, light: Double) {
        var dark = 0.0, light = 0.0, count = 0.0
        forEach(in: part) { place in
            let lightness = 1 - RenderInk.darkness(color(at: place))
            if lightness < low { dark += 1 }
            if lightness > high { light += 1 }
            count += 1
        }
        return count > 0 ? (dark / count, light / count) : (0, 0)
    }

    /// How far a pixel is from the same one of another picture as large, or from a color: from 0 to 1.
    func distance(at place: Int, from other: Tones) -> Double { other.pixels.indices.contains(place) ? distance(at: place, from: other.color(at: place)) : 0 }

    func distance(at place: Int, from color: RGBAColor) -> Double {
        let own = self.color(at: place)
        return (abs(own.red - color.red) + abs(own.green - color.green) + abs(own.blue - color.blue)) / 3
    }

    private func color(at place: Int) -> RGBAColor {
        let pixel = pixels[place]
        func value(_ shift: UInt32) -> Double { Double(pixel >> shift & 0xFF) / 255 }
        return RGBAColor(red: value(16), green: value(8), blue: value(0))
    }
}
