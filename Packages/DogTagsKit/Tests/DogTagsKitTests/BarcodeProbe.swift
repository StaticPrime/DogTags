import CoreGraphics
import Foundation
import ImageIO
import Vision
@testable import DogTagsKit

/// Barcodes drawn on badges and read back, for the barcode tests.
enum BarcodeProbe {
    /// A CR80 card with one barcode on it.
    static func design(_ barcode: BarcodeContent, _ frame: CGRect, rotation: Double = 0) -> BadgeDesign {
        RenderProbe.design([Layer(name: "Barcode", content: .barcode(barcode), placement: Placement(frame: frame, rotation: rotation))])
    }

    /// The card as it's exported: a PNG at `dpi`, read back.
    static func image(_ design: BadgeDesign, dpi: Double = 300, options: RenderOptions = .print) -> CGImage? {
        guard let data = CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: dpi, options: options),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// What Vision reads in a picture, looking only for `kind`.
    static func scan(_ image: CGImage, for kind: VNBarcodeSymbology) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [kind]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    /// What Vision reads near `area` (millimeters) of a card drawn at `dpi`. It's pointed at one code at a time, as a scanner
    /// is, and like one it now and then misses a code in one look and reads it in the next, so it gets a few, each from a
    /// little farther off. The first thing it reads is the answer, right or wrong.
    static func scan(_ image: CGImage, near area: CGRect, dpi: Double, for kind: VNBarcodeSymbology) -> String? {
        let scale = dpi / Units.millimetersPerInch
        for margin in [1.5, 4, 0.5, 8] {
            let near = area.insetBy(dx: -margin, dy: -margin)
            let pixels = CGRect(x: near.minX * scale, y: near.minY * scale, width: near.width * scale, height: near.height * scale)
            if let crop = image.cropping(to: pixels.integral), let read = scan(crop, for: kind).first { return read }
        }
        return nil
    }

    /// A symbol drawn with `scale` pixels to a module, its quiet zone round it.
    static func image(of symbol: BarcodeSymbol, scale: Int, rowHeight: Int? = nil) -> CGImage? {
        let zone = symbol.quietZone, high = rowHeight ?? scale * Int(symbol.moduleHeight), space = max(scale * 4, 8)
        let width = (symbol.columns + zone.left + zone.right) * scale + space * 2
        let height = symbol.rows * high + (zone.top + zone.bottom) * scale + space * 2
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 0, alpha: 1)
        for row in 0..<symbol.rows {
            for column in 0..<symbol.columns where symbol[column, row] {
                context.fill(CGRect(x: (column + zone.left) * scale + space, y: height - space - zone.top * scale - (row + 1) * high,
                                    width: scale, height: high))
            }
        }
        return context.makeImage()
    }

    /// Part of a drawing in grays, turned back upright, a row of bytes at a time.
    struct Grays {
        let width: Int
        let height: Int
        let rows: [[UInt8]]

        /// - Parameters:
        ///   - area: In pixels.
        ///   - rotation: How far the drawing is turned clockwise, in quarters.
        init?(_ image: CGImage, _ area: CGRect, quarters: Int = 0) {
            guard let part = image.cropping(to: area) else { return nil }
            let isUpright = quarters.isMultiple(of: 2)
            let width = isUpright ? part.width : part.height, height = isUpright ? part.height : part.width
            var bytes = [UInt8](repeating: 0, count: width * height)
            bytes.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                context.interpolationQuality = .none
                context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
                // Counterclockwise, y running up. Whole quarters exactly, so every pixel lands on a pixel.
                let (cosine, sine) = [(1.0, 0.0), (0, 1), (-1, 0), (0, -1)][quarters % 4]
                context.concatenate(CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: 0, ty: 0))
                context.draw(part, in: CGRect(x: -Double(part.width) / 2, y: -Double(part.height) / 2, width: Double(part.width), height: Double(part.height)))
            }
            self.width = width
            self.height = height
            rows = (0..<height).map { Array(bytes[$0 * width..<($0 + 1) * width]) }
        }
    }

    /// The runs of dark and light along a line of a drawing, in pixels, after the first change to dark: dark, light, dark and so
    /// on to the last dark one. Nil when a pixel is neither quite dark nor quite light.
    static func runs(_ pixels: [RenderPixel]) -> (start: Int, lengths: [Int])? {
        guard pixels.allSatisfy({ $0 == .black || $0 == .white }), let start = pixels.firstIndex(of: .black),
              let end = pixels.lastIndex(of: .black) else { return nil }
        var lengths: [Int] = [], previous: RenderPixel?
        for pixel in pixels[start...end] {
            if pixel == previous { lengths[lengths.count - 1] += 1 } else { lengths.append(1) }
            previous = pixel
        }
        return (start, lengths)
    }

    /// The widths of a one-dimensional code's bars and spaces, in modules.
    static func widths(_ symbol: BarcodeSymbol) -> [Int] {
        var result: [Int] = [], previous: Bool?
        for module in symbol.modules {
            if module == previous { result[result.count - 1] += 1 } else { result.append(1) }
            previous = module
        }
        return result
    }

    /// A symbol's modules as a string of ones and zeros, all or `columns` of them.
    static func bits(_ symbol: BarcodeSymbol, _ columns: Range<Int>? = nil) -> String {
        String(symbol.modules[columns ?? 0..<symbol.columns].map { $0 ? "1" : "0" })
    }

    /// The error a value gives, or nil when it can be encoded.
    static func error(_ value: String, as symbology: Symbology) -> BarcodeError? {
        do {
            _ = try BarcodeEncoder.encode(value, as: symbology)
            return nil
        } catch {
            return error as? BarcodeError
        }
    }
}

extension Symbology {
    /// The kind as Vision names it. It reads a UPC-A code as the EAN-13 code it is, with a zero in front.
    var visionKind: VNBarcodeSymbology {
        switch self {
        case .qr: .qr
        case .dataMatrix: .dataMatrix
        case .aztec: .aztec
        case .pdf417: .pdf417
        case .code128: .code128
        case .code39: .code39
        case .code93: .code93
        case .codabar: .codabar
        case .interleaved2of5: .i2of5
        case .ean13, .upcA: .ean13
        case .ean8: .ean8
        case .upcE: .upce
        }
    }
}
