import CoreGraphics
import Foundation
import ImageIO
@testable import DogTagsKit

/// A pixel read back from a drawing, 0–255 a channel.
struct RenderPixel: Equatable, CustomStringConvertible {
    var red: Int
    var green: Int
    var blue: Int
    var alpha: Int

    init(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Whether every channel is within `tolerance` of `other`'s.
    func isClose(to other: RenderPixel, tolerance: Int = 2) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance && abs(blue - other.blue) <= tolerance
            && abs(alpha - other.alpha) <= tolerance
    }

    var description: String { "(\(red), \(green), \(blue), \(alpha))" }

    static let white = RenderPixel(255, 255, 255)
    static let black = RenderPixel(0, 0, 0)
    static let clear = RenderPixel(0, 0, 0, 0)
}

/// Badges for the renderer's tests, and the pixels they're drawn as.
enum RenderProbe {
    /// 254 dots per inch: ten pixels a millimeter.
    static let dpi = 254.0

    /// A CR80 card with `layers` on its front, over `background`.
    static func design(_ layers: [Layer], background: Fill = .solid(.white), stock: CardStock = .cr80) -> BadgeDesign {
        BadgeDesign(stock: stock, front: CardSide(background: background, layers: layers))
    }

    static func rectangle(_ color: RGBAColor, _ frame: CGRect, opacity: Double = 1, blendMode: BlendMode = .normal,
                          stroke: Stroke? = nil) -> Layer {
        Layer(name: "Rectangle", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(color), stroke: stroke)),
              placement: Placement(frame: frame), opacity: opacity, blendMode: blendMode)
    }

    static func group(_ layers: [Layer], opacity: Double = 1, blendMode: BlendMode = .normal) -> Layer {
        var group = Layer(name: "Group", content: .group(GroupContent(layers: layers)), placement: Placement(x: 0, y: 0, width: 1, height: 1),
                          opacity: opacity, blendMode: blendMode)
        group.refreshGroupBounds()
        return group
    }

    /// The front of `design` drawn at `dpi` and read back.
    static func render(_ design: BadgeDesign, side: SideKind = .front, assets: AssetStore = AssetStore(), dpi: Double = dpi,
                       options: RenderOptions = .print) -> Bitmap? {
        guard let image = CardRenderer.image(of: side, in: design, assets: assets, dpi: dpi, options: options) else { return nil }
        return Bitmap(image, dpi: dpi, bleed: options.bleed)
    }

    /// A drawing's pixels as straight RGBA bytes, rows from the top.
    struct Bitmap {
        let width: Int
        let height: Int
        let dpi: Double
        let bleed: Double
        private let bytes: [UInt8]

        init?(_ image: CGImage, dpi: Double, bleed: Double = 0) {
            let width = image.width, height = image.height
            self.width = width
            self.height = height
            self.dpi = dpi
            self.bleed = bleed
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.setBlendMode(.copy)
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            self.bytes = bytes
        }

        /// The pixel `x` across and `y` down.
        func pixel(_ x: Int, _ y: Int) -> RenderPixel {
            let index = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
            let alpha = Int(bytes[index + 3])
            func straight(_ value: UInt8) -> Int { alpha == 0 ? 0 : min(255, (Int(value) * 255 + alpha / 2) / alpha) }
            return RenderPixel(straight(bytes[index]), straight(bytes[index + 1]), straight(bytes[index + 2]), alpha)
        }

        /// The pixel at a point on the card, in millimeters from its top-left corner.
        func at(_ x: Double, _ y: Double) -> RenderPixel {
            let scale = dpi / Units.millimetersPerInch
            return pixel(Int(((x + bleed) * scale).rounded(.down)), Int(((y + bleed) * scale).rounded(.down)))
        }

        /// How many pixels in a card rectangle (millimeters) are darker than `level` on average.
        func darkPixels(in rect: CGRect, below level: Int = 128) -> Int {
            let scale = dpi / Units.millimetersPerInch
            var count = 0
            for y in Int((rect.minY + bleed) * scale)..<Int((rect.maxY + bleed) * scale) {
                for x in Int((rect.minX + bleed) * scale)..<Int((rect.maxX + bleed) * scale) {
                    let pixel = pixel(x, y)
                    if pixel.alpha > 128, (pixel.red + pixel.green + pixel.blue) / 3 < level { count += 1 }
                }
            }
            return count
        }
    }

    /// A PNG (or, with `orientation`, a JPEG saying how it's turned) of `width` × `height` pixels: its left half
    /// `left`, its right half `right`.
    static func pictureData(width: Int, height: Int, left: RGBAColor, right: RGBAColor, orientation: Int? = nil) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(left.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(right.cgColor)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let image = context.makeImage()!
        let data = NSMutableData()
        let type = orientation == nil ? "public.png" : "public.jpeg"
        let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
        var properties: [CFString: Any] = [:]
        if let orientation {
            properties[kCGImagePropertyOrientation] = orientation
            properties[kCGImageDestinationLossyCompressionQuality] = 1.0
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// A one-page PDF `width` × `height` points: its left half `left`, its right half `right`.
    static func pdfData(width: Double, height: Double, left: RGBAColor, right: RGBAColor) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let context = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(left.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(right.cgColor)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
