import CoreGraphics
import Foundation

/// How a look (`PictureLook`) changes a picture as it's drawn: its colors, one at a time, and how it fades at its edges.
enum RenderLooks {
    /// What a look does to each color. Colors are judged in sRGB, by how light they look, as everywhere in the renderer.
    struct Toning: Hashable {
        private let tone: PictureTone
        /// What the darks become when it's one color, as it is on the card's white.
        private let tint: RGBAColor
        /// In hundredths, so a slider's smallest steps don't each make a picture of their own.
        private let contrast: Int

        /// Nil for a look that leaves colors as they are.
        init?(_ look: PictureLook) {
            tone = look.tone
            let alpha = look.tint.alpha
            func onWhite(_ value: Double) -> Double { 1 - (1 - value) * alpha }
            tint = tone == .tinted ? RGBAColor(red: onWhite(look.tint.red), green: onWhite(look.tint.green), blue: onWhite(look.tint.blue)) : .black
            let limits = PictureLook.contrastLimits
            contrast = look.contrast.isFinite ? Int((min(max(look.contrast, limits.lowerBound), limits.upperBound) * 100).rounded()) : 0
            if tone == .original, contrast == 0 { return nil }
        }

        /// Its own name in the picture cache.
        var name: String { "\(tone.rawValue) \(tint.hex) \(contrast)" }

        /// A shade from 0 to 1 with the contrast put in. More of it leaves black, white and the middle where they are and moves the rest
        /// away from the middle, so nothing is lost in the darks or the lights; less of it brings all to the middle.
        private func curve(_ value: Double) -> Double {
            let amount = Double(contrast) / 100
            guard amount > 0 else { return 0.5 + (value - 0.5) * (1 + amount) }
            let steepness = 1 + amount * 2
            return value < 0.5 ? pow(value * 2, steepness) / 2 : 1 - pow((1 - value) * 2, steepness) / 2
        }

        /// What each of 256 shades becomes.
        private var shades: [Double] { (0...255).map { curve(Double($0) / 255) } }

        func color(_ color: RGBAColor) -> RGBAColor {
            guard tone != .original else { return RGBAColor(red: curve(color.red), green: curve(color.green), blue: curve(color.blue), alpha: color.alpha) }
            let light = curve(1 - RenderInk.darkness(color))
            func toned(_ dark: Double) -> Double { dark + (1 - dark) * light }
            return RGBAColor(red: toned(tint.red), green: toned(tint.green), blue: toned(tint.blue), alpha: color.alpha)
        }

        /// A picture with every color changed. What's see-through stays just as see-through.
        func image(_ image: CGImage) -> CGImage? {
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                          bitmapInfo: CardRenderer.bitmapInfo), let dots = DotBuffer(context) else { return nil }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            func bytes(_ values: [Double]) -> [UInt32] { values.map { UInt32((min(max($0, 0), 1) * 255).rounded()) } }
            if tone == .original {
                change(dots, curve: bytes(shades))
            } else {
                let light = shades
                func ramp(_ dark: Double) -> [UInt32] { bytes(light.map { dark + (1 - dark) * $0 }) }
                let red = ramp(tint.red), green = ramp(tint.green), blue = ramp(tint.blue)
                change(dots, ramp: (0...255).map { red[$0] << 16 | green[$0] << 8 | blue[$0] })
            }
            return context.makeImage()
        }

        /// Gives each dot the color for how light it is.
        private func change(_ dots: DotBuffer, ramp: [UInt32]) {
            ramp.withUnsafeBufferPointer { ramp in
                for y in 0..<dots.height {
                    let row = dots.row(y)
                    for x in 0..<dots.width {
                        let dot = row[x], alpha = dot >> 24
                        if alpha == 255 {
                            row[x] = 0xFF00_0000 | ramp[PanelPixels.luma(dot)]
                        } else if alpha > 0 {
                            let color = ramp[min(PanelPixels.luma(dot) * 255 / Int(alpha), 255)]
                            row[x] = Self.faded(color, alpha)
                        }
                    }
                }
            }
        }

        /// Puts each dot's three colors through a curve.
        private func change(_ dots: DotBuffer, curve: [UInt32]) {
            curve.withUnsafeBufferPointer { curve in
                for y in 0..<dots.height {
                    let row = dots.row(y)
                    for x in 0..<dots.width {
                        let dot = row[x], alpha = dot >> 24
                        guard alpha > 0 else { continue }
                        @inline(__always) func changed(_ value: UInt32) -> UInt32 { curve[Int(alpha == 255 ? value : min(value * 255 / alpha, 255))] }
                        let color = changed(dot >> 16 & 0xFF) << 16 | changed(dot >> 8 & 0xFF) << 8 | changed(dot & 0xFF)
                        row[x] = alpha == 255 ? 0xFF00_0000 | color : Self.faded(color, alpha)
                    }
                }
            }
        }

        /// A color as see-through dots are kept: each part of it as much less as the dot is.
        @inline(__always) private static func faded(_ color: UInt32, _ alpha: UInt32) -> UInt32 {
            @inline(__always) func part(_ shift: UInt32) -> UInt32 { (((color >> shift & 0xFF) * alpha + 127) / 255) << shift }
            return alpha << 24 | part(16) | part(8) | part(0)
        }
    }

    // MARK: Fading at the edges

    /// Fades what's drawn from here on to nothing at the edges of `rect`, following the shape it's cut to. Whatever it is, artwork too:
    /// it only changes how see-through it is.
    static func fadeEdges(of rect: CGRect, by look: PictureLook, mask: MaskShape, cornerRadius: Double, in context: CGContext) {
        guard isFaded(look), rect.width > 0, rect.height > 0, let image = fade(FadeKey(rect, by: look, mask: mask, cornerRadius: cornerRadius)) else { return }
        // The same upside down, so it doesn't matter which way y runs.
        context.clip(to: rect, mask: image)
    }

    static func isFaded(_ look: PictureLook) -> Bool { look.edgeFade > 0 }

    /// Everything a fade's picture depends on, whatever its size on the card.
    private struct FadeKey: Hashable {
        var width: Int
        var height: Int
        var mask: MaskShape
        /// As fractions of the shorter side, in thousandths.
        var radius: Int
        var fade: Int

        init(_ rect: CGRect, by look: PictureLook, mask: MaskShape, cornerRadius: Double) {
            let shorter = min(rect.width, rect.height), longer = max(rect.width, rect.height)
            let fade = min(look.edgeFade, PictureLook.fadeLimits.upperBound)
            self.fade = max(Int((fade * 1000).rounded()), 1)
            self.mask = mask
            radius = mask == .roundedRectangle && cornerRadius.isFinite ? Int((min(max(cornerRadius / shorter, 0), 0.5) * 1000).rounded()) : 0
            // Enough dots across a narrow fade for it to be smooth. A wide one is smooth with few.
            let across = min(max(10 / fade, 96), 512), scale = min(across / shorter, 1024 / longer)
            width = max(Int((rect.width * scale).rounded()), 2)
            height = max(Int((rect.height * scale).rounded()), 2)
        }
    }

    /// Fades kept while they're drawn, a megabyte at the most for each: resizing a picture passes through many.
    private static let fades = RecentCache<FadeKey, CGImage>(costLimit: 8 * 1024 * 1024, countLimit: 64)

    static func forgetFades() { fades.removeAll() }

    /// White where the picture is whole and black where there's nothing of it.
    private static func fade(_ key: FadeKey) -> CGImage? {
        if let known = fades[key] { return known }
        let halfWidth = Double(key.width) / 2, halfHeight = Double(key.height) / 2, shorter = min(halfWidth, halfHeight) * 2
        let reach = max(shorter * Double(key.fade) / 1000, 1)
        // As far in as the fade goes, its corners are at least as round as that, or they'd show as creases.
        let round = min(max(shorter * Double(key.radius) / 1000, reach), min(halfWidth, halfHeight))
        /// How far inside the shape a place is, given how far it is from the middle.
        func depth(_ x: Double, _ y: Double) -> Double {
            if key.mask == .ellipse {
                let along = hypot(x / halfWidth, y / halfHeight)
                guard along > 0 else { return min(halfWidth, halfHeight) }
                return (1 - along) * along / hypot(x / (halfWidth * halfWidth), y / (halfHeight * halfHeight))
            }
            let right = x - halfWidth + round, down = y - halfHeight + round
            return round - hypot(max(right, 0), max(down, 0)) - min(max(right, down), 0)
        }
        var grays = [UInt8](repeating: 0, count: key.width * key.height)
        grays.withUnsafeMutableBufferPointer { grays in
            // The same in all four quarters.
            for y in 0..<(key.height + 1) / 2 {
                for x in 0..<(key.width + 1) / 2 {
                    // The outermost dots are clear.
                    let inside = depth(halfWidth - Double(x) - 0.5, halfHeight - Double(y) - 0.5) - 0.5
                    let part = min(max(inside / max(reach - 0.5, 0.5), 0), 1), gray = UInt8((part * part * (3 - 2 * part) * 255).rounded())
                    for row in [y, key.height - 1 - y] {
                        grays[row * key.width + x] = gray
                        grays[row * key.width + key.width - 1 - x] = gray
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(grays) as CFData),
              let image = CGImage(width: key.width, height: key.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: key.width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { return nil }
        fades.keep(image, for: key, cost: grays.count)
        return image
    }
}
