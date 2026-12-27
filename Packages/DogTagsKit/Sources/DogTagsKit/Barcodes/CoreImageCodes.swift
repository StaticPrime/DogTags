import CoreImage
import Foundation

/// The kinds Core Image makes: QR, Aztec and PDF417. It hands them over as pictures a pixel or so to a module, which are read
/// back into modules here.
///
/// It takes bytes, and doesn't tell readers which text encoding they're in. Readers take QR codes for UTF-8 by themselves, but
/// Aztec and PDF417 for Latin-1, so text beyond that is laid out here with the marker that says it's UTF-8 (extended channel
/// interpretation 26), and Core Image is given the finished codewords.
enum CoreImageCodes {
    static func qr(_ value: String, correction: ErrorCorrection) throws -> BarcodeSymbol {
        let data = Data(value.utf8)
        // The most digits the largest code holds. Core Image works out the rest.
        guard data.count <= 7089 else { throw BarcodeError.tooLong(.qr) }
        let level = switch correction {
        case .low: "L"
        case .medium: "M"
        case .high: "Q"
        case .highest: "H"
        }
        guard let image = image("CIQRCodeGenerator", ["inputMessage": data, "inputCorrectionLevel": level]),
              let grid = modules(of: image), grid.columns == grid.rows else { throw BarcodeError.tooLong(.qr) }
        return BarcodeSymbol(columns: grid.columns, rows: grid.rows, modules: grid.modules, quietZone: .init(all: 4))
    }

    static func aztec(_ value: String, correction: ErrorCorrection) throws -> BarcodeSymbol {
        guard value.utf8.count <= 3832 else { throw BarcodeError.tooLong(.aztec) }
        let percent = switch correction {
        case .low: 10
        case .medium: 23
        case .high: 36
        case .highest: 50
        }
        var image: CIImage?
        if let latin = BarcodeText.latin1(value) {
            let parameters: [String: Any] = ["inputMessage": Data(latin), "inputCorrectionLevel": percent]
            image = self.image("CIAztecCodeGenerator", parameters)
            // The smallest size, 15 modules a side in a border of two, is one that phones often can't read, so the next stands
            // in for it.
            if let small = image, small.extent.width <= 19 {
                image = self.image("CIAztecCodeGenerator", parameters.merging(["inputLayers": AztecText.fewestLayers, "inputCompactStyle": true]) { $1 })
            }
        } else {
            image = AztecText.descriptor(for: Array(value.utf8), correctionPercent: percent).flatMap(self.image(of:))
        }
        guard let image, let grid = modules(of: image), grid.columns == grid.rows else { throw BarcodeError.tooLong(.aztec) }
        // Its bull's-eye is in the middle, so it needs no clear space round it.
        return BarcodeSymbol(columns: grid.columns, rows: grid.rows, modules: grid.modules, quietZone: .init(all: 0))
    }

    // MARK: PDF417

    /// How much wider than tall a PDF417 code is made, or as near as its columns allow: a strip along a card.
    private static let shape = 3.0

    static func pdf417(_ value: String, correction: ErrorCorrection) throws -> BarcodeSymbol {
        guard value.utf8.count <= 2710 else { throw BarcodeError.tooLong(.pdf417) }
        let latin = BarcodeText.latin1(value)
        let level = PDF417Text.correctionLevel(for: latin ?? Array(value.utf8), correction: correction)
        let image: CIImage?
        if let latin {
            image = pdf417Image(Data(latin), level: level)
        } else {
            let data = PDF417Text.codewords(forUTF8: Array(value.utf8))
            let total = 1 + data.count + PDF417Text.correctionCount(level: level)
            image = pdf417Columns(for: total).flatMap { PDF417Text.descriptor(for: data, level: level, columns: $0) }.flatMap(self.image(of:))
        }
        // A row is three pixels tall.
        guard let image, let grid = modules(of: image), grid.rows.isMultiple(of: 3) else { throw BarcodeError.tooLong(.pdf417) }
        let rows = stride(from: 0, to: grid.rows, by: 3).flatMap { grid.modules[$0 * grid.columns..<($0 + 1) * grid.columns] }
        return BarcodeSymbol(columns: grid.columns, rows: grid.rows / 3, modules: rows, quietZone: .init(all: 2), moduleHeight: 3)
    }

    /// Core Image's PDF417 of the best shape. How many codewords the text takes is for it to say, so it's asked for the widest
    /// code first, whose rows tell to within one of them.
    private static func pdf417Image(_ data: Data, level: Int) -> CIImage? {
        func image(columns: Int) -> CIImage? {
            self.image("CIPDF417BarcodeGenerator", ["inputMessage": data, "inputCorrectionLevel": level, "inputDataColumns": columns])
        }
        let widest = PDF417Text.columns.upperBound
        // The most codewords of all fit 29 columns but not 30.
        guard let (columns, wide) = [widest, widest - 1].lazy.compactMap({ columns in image(columns: columns).map { (columns, $0) } }).first
        else { return nil }
        // Its picture has two pixels round it, and three to a row.
        let most = max(Int(wide.extent.height) - 4, 3) / 3 * columns
        // There can be fewer than the most, which makes a code wider for its height, so narrower ones are tried until they're no
        // better.
        var best = (image: wide, distance: distance(from: wide))
        for columns in (1...(pdf417Columns(for: most) ?? columns)).reversed() where most <= columns * PDF417Text.rows.upperBound {
            guard let candidate = image(columns: columns) else { continue }
            let distance = distance(from: candidate)
            guard distance < best.distance else { break }
            best = (candidate, distance)
        }
        return best.image
    }

    /// How far an image is from the best shape, as many times too wide as too tall.
    private static func distance(from image: CIImage) -> Double {
        abs(log(Double(max(image.extent.width - 4, 1)) / Double(max(image.extent.height - 4, 1)) / shape))
    }

    /// How many columns give `codewords` the best shape.
    private static func pdf417Columns(for codewords: Int) -> Int? {
        PDF417Text.columns.filter { PDF417Text.rowCount(for: codewords, columns: $0) != nil }.min { first, second in
            func distance(_ columns: Int) -> Double {
                let rows = PDF417Text.rowCount(for: codewords, columns: columns) ?? 1
                return abs(log(Double(columns * 17 + 69) / Double(rows * 3) / shape))
            }
            return distance(first) < distance(second)
        }
    }

    // MARK: Pictures

    private static func image(_ filter: String, _ parameters: [String: Any]) -> CIImage? {
        guard let output = CIFilter(name: filter, parameters: parameters)?.outputImage, !output.extent.isInfinite,
              !output.extent.isEmpty else { return nil }
        return output
    }

    private static func image(of descriptor: CIBarcodeDescriptor) -> CIImage? {
        image("CIBarcodeGenerator", ["inputBarcodeDescriptor": descriptor])
    }

    /// The pixels, red first, of a code that Core Image has made as a bitmap already, which it does with every kind so far; nil for one it has
    /// yet to draw. Drawing even the smallest takes it 160 MB the first time, which is more than Finder's extensions should use.
    private static func pixels(of image: CIImage, width: Int, height: Int) -> [UInt8]? {
        guard let bitmap = image.cgImage, bitmap.width == width, bitmap.height == height, image.extent.origin == .zero else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let isRead = pixels.withUnsafeMutableBytes { buffer -> Bool in
            // Its own colors, so nothing is matched.
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return isRead ? pixels : nil
    }

    private static func drawnPixels(of image: CIImage, extent: CGRect) -> [UInt8] {
        let width = Int(extent.width), height = Int(extent.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: width * 4, bounds: extent, format: .RGBA8, colorSpace: nil)
        }
        return pixels
    }

    /// No color matching, and no graphics processor for a few hundred pixels.
    private static let context = CIContext(options: [.useSoftwareRenderer: true, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// A picture's pixels as modules, true for dark, less the light border Core Image leaves round every code.
    private static func modules(of image: CIImage) -> (columns: Int, rows: Int, modules: [Bool])? {
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1, extent.width <= 2048, extent.height <= 2048 else { return nil }
        let width = Int(extent.width), height = Int(extent.height)
        let pixels = pixels(of: image, width: width, height: height) ?? drawnPixels(of: image, extent: extent)
        func isDark(_ column: Int, _ row: Int) -> Bool { pixels[(row * width + column) * 4] < 128 }
        // The border is as wide on every side, so it's the clear space on the side with the least: an Aztec code's own edge
        // rows can be light all along.
        var border = min(width, height)
        for row in 0..<height {
            for column in 0..<width where isDark(column, row) {
                border = min(border, column, row, width - 1 - column, height - 1 - row)
            }
        }
        let columns = width - border * 2, rows = height - border * 2
        guard columns > 0, rows > 0 else { return nil }
        var modules: [Bool] = []
        modules.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns { modules.append(isDark(column + border, row + border)) }
        }
        return (columns, rows, modules)
    }
}

/// Text as the bytes a code holds.
enum BarcodeText {
    /// The value in Latin-1, a byte a character; nil when it has characters outside that.
    static func latin1(_ value: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            guard let byte = UInt8(exactly: scalar.value) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }
}
