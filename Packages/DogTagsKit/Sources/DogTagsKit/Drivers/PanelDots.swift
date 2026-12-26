import CoreGraphics
import Foundation

/// How much ink a panel puts on each dot: 0 for none, 255 for all it has. Rows run left to right from the top.
public struct PanelDots: Hashable, Sendable {
    public private(set) var width: Int
    public private(set) var height: Int
    public private(set) var values: [UInt8]

    /// Nil when there aren't as many values as dots.
    public init?(width: Int, height: Int, values: [UInt8]) {
        guard width > 0, height > 0, width <= CardRenderer.largestImage, height <= CardRenderer.largestImage, values.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.values = values
    }

    /// Dots with the same ink everywhere.
    public init?(width: Int, height: Int, ink: UInt8 = 0) {
        guard width > 0, height > 0, width <= CardRenderer.largestImage, height <= CardRenderer.largestImage else { return nil }
        self.init(width: width, height: height, values: [UInt8](repeating: ink, count: width * height))
    }

    /// One of `CardPanels.others`, where black is ink.
    public init?(_ panel: CGImage) {
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2), panel.width <= CardRenderer.largestImage, panel.height <= CardRenderer.largestImage else { return nil }
        // A gray picture's own shades, whatever its color space says of them.
        let picture = panel.colorSpace?.model == .monochrome ? panel.copy(colorSpace: space) ?? panel : panel
        var values = [UInt8](repeating: 255, count: panel.width * panel.height)
        let isDrawn = values.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: panel.width, height: panel.height, bitsPerComponent: 8, bytesPerRow: panel.width,
                                          space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(picture, in: CGRect(x: 0, y: 0, width: panel.width, height: panel.height))
            return true
        }
        guard isDrawn else { return nil }
        for index in values.indices { values[index] = 255 - values[index] }
        self.init(width: panel.width, height: panel.height, values: values)
    }

    /// `CardPanels.color` as dyes: each takes one of the light's colors away, so it's what the picture lacks of it.
    public static func dyes(of color: CGImage) -> (yellow: PanelDots, magenta: PanelDots, cyan: PanelDots)? {
        guard color.width > 0, color.height > 0, color.width <= CardRenderer.largestImage, color.height <= CardRenderer.largestImage,
              let context = CGContext(data: nil, width: color.width, height: color.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(RenderPaint.color(.white))
        context.fill(CGRect(x: 0, y: 0, width: color.width, height: color.height))
        context.interpolationQuality = .none
        context.draw(color, in: CGRect(x: 0, y: 0, width: color.width, height: color.height))
        guard let dots = DotBuffer(context) else { return nil }
        func dye(_ shift: UInt32) -> PanelDots? {
            var values: [UInt8] = []
            values.reserveCapacity(dots.count)
            for y in 0..<dots.height {
                let row = dots.row(y)
                for x in 0..<dots.width { values.append(255 - UInt8(truncatingIfNeeded: row[x] >> shift)) }
            }
            return PanelDots(width: dots.width, height: dots.height, values: values)
        }
        guard let yellow = dye(0), let magenta = dye(8), let cyan = dye(16) else { return nil }
        return (yellow, magenta, cyan)
    }

    /// A dot's ink; 0 past the edges.
    public subscript(x: Int, y: Int) -> UInt8 {
        x >= 0 && y >= 0 && x < width && y < height ? values[y * width + x] : 0
    }

    public var isEmpty: Bool { !values.contains { $0 != 0 } }

    /// The same picture turned clockwise by quarter turns.
    public func turned(quarters: Int) -> PanelDots {
        let quarters = ((quarters % 4) + 4) % 4
        guard quarters != 0 else { return self }
        var turned = self
        if quarters == 2 {
            turned.values.reverse()
            return turned
        }
        (turned.width, turned.height) = (height, width)
        for y in 0..<height {
            for x in 0..<width {
                let place = quarters == 1 ? x * height + (height - 1 - y) : (width - 1 - x) * height + y
                turned.values[place] = values[y * width + x]
            }
        }
        return turned
    }

    /// The part of the picture whose top-left corner is at `x`, `y`, which can be past its edges: there's no ink there. Nil for a size no
    /// picture has.
    public func part(x: Int, y: Int, width: Int, height: Int) -> PanelDots? {
        guard var part = PanelDots(width: width, height: height) else { return nil }
        for row in 0..<height {
            for column in 0..<width { part.values[row * width + column] = self[x + column, y + row] }
        }
        return part
    }

    /// Each value changed to another.
    public func mapped(_ change: (UInt8) -> UInt8) -> PanelDots {
        let table = (0...255).map { change(UInt8($0)) }
        var mapped = self
        for index in values.indices { mapped.values[index] = table[Int(values[index])] }
        return mapped
    }

    /// One bit a dot, set where there's at least half the ink, each row in whole bytes with the first dot in the highest bit.
    public var bits: Data {
        let rowBytes = (width + 7) / 8
        var bits = Data(count: rowBytes * height)
        for y in 0..<height {
            for x in 0..<width where values[y * width + x] >= 128 { bits[y * rowBytes + x / 8] |= 0x80 >> UInt8(x % 8) }
        }
        return bits
    }

    /// The other way round from `bits`. Nil when there isn't as much of it as the dots need.
    public init?(bits: Data, width: Int, height: Int) {
        let rowBytes = (width + 7) / 8, bits = Data(bits)
        guard var dots = PanelDots(width: width, height: height), bits.count >= rowBytes * height else { return nil }
        for y in 0..<height {
            for x in 0..<width where bits[y * rowBytes + x / 8] & (0x80 >> UInt8(x % 8)) != 0 { dots.values[y * width + x] = 255 }
        }
        self = dots
    }
}
