import CoreGraphics
import Foundation
import ImageIO
@testable import DogTagsKit

/// Plans, printers and layers for the card printing tests, and the exact dots of what's made of them.
enum CardProbe {
    static let rule = ResinRule(threshold: 55)
    /// What a printer with a common ribbon does: color, resin black over it and a clear coat.
    static let color = CardPlan(resin: rule)
    static let resinAlone = plan([.resinBlack, .overlay])
    static let dyeBlack = plan([.dyeBlack, .overlay])
    static let colorAlone = plan([.color, .overlay])

    static func plan(_ panels: Set<Panel>, black: BlackUse = .resinOverColor, resin: ResinRule? = rule, margin: Double = 0) -> CardPlan {
        CardPlan(front: panels, back: panels, resin: resin, black: black, margin: margin)
    }

    /// The dots of a CR80 card alone at 300 to the inch.
    static let raster = CardRaster(card: BadgeDesign.blank().size, dotsPerInch: 300)

    static func layer(_ content: LayerContent, _ frame: CGRect, _ channel: PrintChannel = .resinBlack, fallback: ChannelFallback = .leaveOut) -> Layer {
        var layer = Layer(name: content.kind.rawValue, content: content, placement: Placement(frame: frame), channel: channel)
        layer.fallback = fallback
        return layer
    }

    static func box(_ color: RGBAColor, _ frame: CGRect, _ channel: PrintChannel = .resinBlack, fallback: ChannelFallback = .leaveOut) -> Layer {
        layer(.shape(ShapeContent(kind: .rectangle, fill: .solid(color), stroke: nil)), frame, channel, fallback: fallback)
    }

    static func text(_ string: String, size: Double = 10, color: RGBAColor = .black, _ frame: CGRect, _ channel: PrintChannel = .resinBlack) -> Layer {
        let font = FontSpec(name: "HelveticaNeue-Bold", family: "Helvetica Neue", size: size)
        return layer(.text(TextContent(string: string, font: font, color: color, alignment: .left)), frame, channel)
    }

    static func gradient(from start: RGBAColor, to end: RGBAColor, _ frame: CGRect, _ channel: PrintChannel = .resinBlack) -> Layer {
        let stops = [GradientStop(color: start, location: 0), GradientStop(color: end, location: 1)]
        return layer(.shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(stops: stops, angle: 0)), stroke: nil)), frame, channel)
    }

    static func page(_ design: BadgeDesign, _ plan: CardPlan = color, assets: AssetStore = AssetStore(), raster: CardRaster = raster, bleed: Double = 0) -> Dots? {
        CardComposer.page(.front, of: design, assets: assets, plan: plan, raster: raster, bleed: bleed).flatMap { Dots($0, raster) }
    }

    static func panels(_ design: BadgeDesign, _ plan: CardPlan = color, assets: AssetStore = AssetStore()) -> CardPanels? {
        CardComposer.panels(.front, of: design, assets: assets, plan: plan, raster: raster)
    }

    static func panel(_ panel: Panel, of design: BadgeDesign, _ plan: CardPlan = color, assets: AssetStore = AssetStore()) -> Dots? {
        guard let panels = panels(design, plan, assets: assets) else { return nil }
        return (panel == .color ? panels.color : panels.others[panel]).flatMap { Dots($0, raster) }
    }

    /// A picture's own bytes, with no color conversion on the way.
    struct Dots {
        let width: Int
        let height: Int
        private let raster: CardRaster
        private let values: [UInt32]

        init?(_ image: CGImage, _ raster: CardRaster) {
            guard let data = image.dataProvider?.data as Data?, [8, 32].contains(image.bitsPerPixel) else { return nil }
            (width, height) = (image.width, image.height)
            self.raster = raster
            let bytes = [UInt8](data), rowBytes = image.bytesPerRow, isGray = image.bitsPerPixel == 8, width = width
            values = (0..<image.height).flatMap { y in
                (0..<width).map { x in
                    if isGray { return UInt32(bytes[y * rowBytes + x]) * 0x01_0101 }
                    let start = y * rowBytes + x * 4
                    return UInt32(bytes[start + 2]) << 16 | UInt32(bytes[start + 1]) << 8 | UInt32(bytes[start])
                }
            }
        }

        /// A dot as 0xRRGGBB.
        func dot(_ x: Int, _ y: Int) -> UInt32 { values[y * width + x] }
        /// The dot at a place on the card, in millimeters.
        func at(_ x: Double, _ y: Double) -> UInt32 {
            let scale = raster.dotsPerInch / Units.millimetersPerInch
            return dot(Int((x + raster.origin.x) * scale), Int((y + raster.origin.y) * scale))
        }

        var all: [UInt32] { values }
        var shades: Set<UInt32> { Set(values) }

        /// The dots in a rectangle on the card, those along its edges left out.
        func inside(_ frame: CGRect) -> [UInt32] {
            let scale = raster.dotsPerInch / Units.millimetersPerInch, frame = frame.offsetBy(dx: raster.origin.x, dy: raster.origin.y)
            let across = Int((frame.minX * scale).rounded()) + 1..<Int((frame.maxX * scale).rounded()) - 1
            return (Int((frame.minY * scale).rounded()) + 1..<Int((frame.maxY * scale).rounded()) - 1).flatMap { y in across.map { dot($0, y) } }
        }

        /// How much of a rectangle on the card is pure black, from 0 to 1.
        func black(in frame: CGRect) -> Double {
            let dots = inside(frame)
            return Double(dots.count { $0 == 0 }) / Double(max(dots.count, 1))
        }
    }

    static func brightest(_ dot: UInt32) -> UInt32 { max(dot >> 16 & 0xFF, dot >> 8 & 0xFF, dot & 0xFF) }

    /// A photo with nothing in it but dark shades and a few light ones: 200 × 200, a different color each dot.
    static func darkPhoto() -> Data {
        let size = 200
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<size {
            for x in 0..<size {
                let start = (y * size + x) * 4
                bytes[start] = UInt8(x * 90 / size)
                bytes[start + 1] = UInt8(y * 90 / size)
                bytes[start + 2] = UInt8((x + y) % 60)
                bytes[start + 3] = 255
            }
        }
        return png(context.makeImage()!)
    }

    static func png(_ image: CGImage) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func picture(_ data: Data, pixels: Double = 200, _ frame: CGRect, _ channel: PrintChannel, in assets: inout AssetStore) -> Layer {
        layer(.image(ImageContent(asset: assets.add(data, fileExtension: "png"), pixelWidth: pixels, pixelHeight: pixels)), frame, channel)
    }

    /// A dye-sublimation printer for CR80 cards that can leave its clear coat off the stripe and the chip.
    static func printer(sides: Int = 1, cards: [String] = ["cr80"], canLeaveBare: Bool = true, writesStripe: Bool = false) -> PrinterProfile {
        let model = PrinterModel(id: "probe-1", name: "Probe 1", matches: [], sides: sides, cards: cards)
        let coats = canLeaveBare ? [DriverChoice(id: "All", title: "Whole Card", bare: []), DriverChoice(id: "Stripe", title: "Not the Stripe", bare: [.magneticStripe]),
                                    DriverChoice(id: "Chip", title: "Not the Chip", bare: [.chip])]
            : [DriverChoice(id: "All", title: "Whole Card", bare: [])]
        var settings: [PrinterProfile.Setting] = [
            .init(role: .ribbon, keyword: "Ribbon", choices: [DriverChoice(id: "YMCKO", title: "Color, black and clear coat (YMCKO)")], defaultChoice: "YMCKO"),
            .init(role: .frontCoat, keyword: "Front", choices: coats, defaultChoice: "All"),
            .init(role: .backCoat, keyword: "Back", choices: coats, defaultChoice: "All"),
        ]
        if writesStripe { settings += [.track1, .track2, .track3].map { PrinterProfile.Setting(role: $0, keyword: $0.rawValue, choices: []) } }
        return PrinterProfile(name: "Front Desk", match: CatalogMatch(maker: PrinterMaker(id: "probe", name: "Probe", matches: []), model: model), settings: settings)
    }
}
