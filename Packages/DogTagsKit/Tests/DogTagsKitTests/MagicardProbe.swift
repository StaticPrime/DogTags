import CoreGraphics
import Foundation
@testable import DogTagsKit

/// Magicard drivers from the catalog, and sides drawn dot by dot for them.
enum MagicardProbe {
    static let maker = PrinterCatalog.standard.makers.first { $0.id == "magicard" }!

    static func model(_ id: String) -> PrinterModel { maker.models.first { $0.id == id }! }
    static func profile(_ id: String) -> PrinterProfile { PrinterProfile.direct(model(id), of: maker)! }
    static func driver(_ id: String) -> MagicardDriver { profile(id).directDriver as! MagicardDriver }

    /// A side with these dyes and black, 0 for none and 255 for all, each a dot at a place counted from its top left corner.
    static func panels(_ width: Int, _ height: Int, black: ((Int, Int) -> Bool)? = nil, dyes: (Int, Int) -> (yellow: UInt8, magenta: UInt8, cyan: UInt8) = { _, _ in (0, 0, 0) }) -> CardPanels {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var color = [UInt8](repeating: 255, count: width * height * 4), ink = [UInt8](repeating: 255, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let dye = dyes(x, y), place = (y * width + x) * 4
                (color[place], color[place + 1], color[place + 2]) = (255 - dye.cyan, 255 - dye.magenta, 255 - dye.yellow)
                if black?(x, y) == true { ink[y * width + x] = 0 }
            }
        }
        func image(_ values: [UInt8], _ bits: Int, _ space: CGColorSpace, _ info: UInt32) -> CGImage {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: bits, bytesPerRow: width * bits / 8, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                    provider: CGDataProvider(data: Data(values) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let gray = black == nil ? nil : image(ink, 8, CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, CGImageAlphaInfo.none.rawValue)
        return CardPanels(color: image(color, 32, space, CGImageAlphaInfo.noneSkipLast.rawValue), others: gray.map { [.resinBlack: $0] } ?? [:])
    }

    /// A side with one dot of each kind of ink, in its top left corner.
    static func corner(_ width: Int, _ height: Int) -> CardPanels {
        panels(width, height, black: { $0 == 0 && $1 == 0 }) { x, y in x == 1 && y == 0 ? (255, 255, 255) : (0, 0, 0) }
    }

    /// A job's words: from after its guard bytes and comma to its panels, with the made-up time as "TDT*".
    static func words(_ job: Data, page: Int = 0) -> String {
        let starts = job.indices.dropLast(66).filter { job[$0] == 5 && ($0 == 0 || job[$0 - 1] != 5) && job[$0 + 64] == 1 && job[$0 + 65] == UInt8(ascii: ",") }
        guard page < starts.count, let end = job[starts[page]...].firstIndex(of: 0x1C) else { return "" }
        return String(decoding: job[(starts[page] + 66)..<end], as: UTF8.self).replacing(/TDT6[0-9A-F]{7},/, with: "TDT*,")
    }
}
