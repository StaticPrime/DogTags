import CoreGraphics
import Foundation
@testable import DogTagsKit

/// Evolis printers, cards and jobs for the tests. What a job should be is put together here by hand, with nothing from the driver.
enum EvolisProbe {
    static let maker = PrinterCatalog.standard.makers.first { $0.id == "evolis" }!
    static let models = maker.models.filter { $0.direct != nil }

    static func profile(_ model: String) -> PrinterProfile { PrinterProfile.direct(maker.models.first { $0.id == model }!, of: maker)! }
    static func driver(_ model: String) -> EvolisDriver { profile(model).directDriver as! EvolisDriver }

    // MARK: Cards

    /// How big a side is in dots, turned the way it's designed.
    static func size(_ orientation: Orientation) -> (width: Int, height: Int) { orientation == .landscape ? (1016, 648) : (648, 1016) }

    /// A panel with ink on some dots and none on the rest.
    static func dots(_ orientation: Orientation, _ ink: [(x: Int, y: Int, ink: UInt8)]) -> PanelDots {
        let (width, height) = size(orientation)
        var values = [UInt8](repeating: 0, count: width * height)
        for dot in ink { values[dot.y * width + dot.x] = dot.ink }
        return PanelDots(width: width, height: height, values: values)!
    }

    /// Blocks of ink of every strength with fine ones among them, different for each number. No two ways of turning it are alike.
    static func pattern(_ orientation: Orientation, _ number: Int, isResin: Bool = false) -> PanelDots {
        let (width, height) = size(orientation)
        let values = [UInt8](unsafeUninitializedCapacity: width * height) { values, count in
            for y in 0..<height {
                for x in 0..<width {
                    let shade = (x / 8 &* 37 &+ y / 8 &* 91 &+ number &* 53 &+ (x & y & 7) &* 5) & 255
                    values[y * width + x] = isResin ? (shade > 190 ? 255 : 0) : UInt8(shade)
                }
            }
            count = width * height
        }
        return PanelDots(width: width, height: height, values: values)!
    }

    /// A side's pictures, from the ink its panels should print.
    static func panels(yellow: PanelDots, magenta: PanelDots, cyan: PanelDots, others: [Panel: PanelDots] = [:]) -> CardPanels {
        let width = yellow.width, height = yellow.height
        let bytes = [UInt8](unsafeUninitializedCapacity: width * height * 4) { bytes, count in
            for index in 0..<width * height {
                bytes[index * 4] = 255 - yellow.values[index]
                bytes[index * 4 + 1] = 255 - magenta.values[index]
                bytes[index * 4 + 2] = 255 - cyan.values[index]
                bytes[index * 4 + 3] = 255
            }
            count = width * height * 4
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        let color = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
                            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return CardPanels(color: color, others: others.mapValues(picture))
    }

    /// A side with nothing in color.
    static func panels(_ orientation: Orientation, _ others: [Panel: PanelDots] = [:]) -> CardPanels {
        let bare = dots(orientation, [])
        return panels(yellow: bare, magenta: bare, cyan: bare, others: others)
    }

    private static func picture(_ dots: PanelDots) -> CGImage {
        CGImage(width: dots.width, height: dots.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: dots.width,
                space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: CGDataProvider(data: Data(dots.values.map { 255 - $0 }) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    // MARK: Jobs by hand

    /// Commands as the guide has them: ESC, the command, CR.
    static func say(_ commands: String...) -> Data { commands.reduce(into: Data()) { $0 += [27] + Data($1.utf8) + [13] } }

    /// A bitmap that's all one byte but for some.
    static func bitmap(_ start: String, count: Int, filled: UInt8 = 0, _ others: [Int: UInt8] = [:]) -> Data {
        var bytes = Data(repeating: filled, count: count)
        for (place, byte) in others { bytes[place] = byte }
        return [27] + Data("\(start);".utf8) + bytes + [13]
    }

    /// Black's bitmap, or the clear coat's: 1016 lines of 81 bytes.
    static func twoLevels(_ panel: String, filled: UInt8 = 0, _ others: [Int: UInt8] = [:]) -> Data {
        bitmap("Db;\(panel);2", count: 82_296, filled: filled, others)
    }
    /// A color's: 1016 lines of 567 bytes.
    static func color(_ panel: String, filled: UInt8 = 0, _ others: [Int: UInt8] = [:]) -> Data {
        bitmap("Db;\(panel);128", count: 576_072, filled: filled, others)
    }

    static let end = Data(count: 64)

    /// Where two jobs start to differ, with what's around it: a million bytes say nothing in a failed test.
    static func difference(_ job: Data, _ expected: Data) -> String? {
        guard job != expected else { return nil }
        let job = [UInt8](job), expected = [UInt8](expected)
        let place = zip(job, expected).enumerated().first { $1.0 != $1.1 }?.offset ?? min(job.count, expected.count)
        func near(_ bytes: [UInt8]) -> String {
            String(decoding: bytes[max(place - 20, 0)..<min(place + 20, bytes.count)].map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
        }
        return "at \(place) of \(job.count): \(near(job)) — should be, of \(expected.count): \(near(expected))"
    }
}

extension JobReading {
    /// The words of its bitmaps, front and back: "y;128 m;128 c;128 k;2 o;2".
    var bitmaps: String { commands.filter { $0.hasPrefix("Db") }.map { $0.split(separator: ";").dropFirst().joined(separator: ";") }.joined(separator: " ") }
}
