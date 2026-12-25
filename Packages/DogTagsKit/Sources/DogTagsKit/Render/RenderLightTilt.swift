import CoreGraphics
import Foundation

/// What a tilted card's clear coat and metallic ink do in the light. Hologram fills move by themselves (`RenderIridescence`).
///
/// Held still, the clear coat is hardly there. As light passes over the card it shows as a soft gloss, a little brighter than the card around it,
/// with a fine edge: this is how a word or a pattern on the coat is seen. Metallic ink is metal: its light and dark bands move.
enum RenderTilt {
    // MARK: Metal

    /// What metallic ink looks like, laid across the whole card so that all of it catches the light together.
    private static let metal = Iridescence(palette: .silver, texture: .brushed, angle: 24, bands: 2.8, strength: 0.22, seed: 7)

    /// Draws a layer that's for the metallic panel as metal, as much of it as the panel prints there.
    static func drawMetal(_ layer: Layer, pass: RenderPass, _ sheen: RenderMetal) {
        let context = pass.context
        guard let bounds = RenderLayers.paintBounds(of: layer), let region = RenderRegion(bounds, in: context) else { return }
        var options = pass.options
        options.light = .room
        func ink(_ draw: @escaping (RenderPass) -> Void) -> [UInt8]? {
            region.coverage { bitmap in
                draw(RenderPass(context: bitmap, assets: pass.assets, options: options, fields: pass.fields, panel: RenderPanel(use: .special(.metallic), hasSpecial: true)))
            }
        }
        guard var cover = ink({ own in
            var own = own
            own.channel = pass.channel
            RenderLayers.draw(layer, pass: own)
        }) else { return }
        if !sheen.cuts.layers.isEmpty, let all = ink({ own in for layer in sheen.cuts.layers { RenderLayers.draw(layer, pass: own) } }) {
            for index in cover.indices { cover[index] = min(cover[index], all[index]) }
        }
        context.saveGState()
        region.clip(context, to: cover)
        RenderIridescence.draw(metal, frame: sheen.card, light: pass.options.light, in: context)
        // Metal is darker than white card, even where it's brightest.
        context.setFillColor(RenderPaint.color(RGBAColor(white: 0, alpha: 0.17)))
        context.fill(bounds)
        context.restoreGState()
    }

    // MARK: Clear coat

    /// Draws the light on the clear coat, over everything else on the side.
    static func drawCoat(_ side: SideKind, of design: BadgeDesign, assets: AssetStore, in context: CGContext, options: RenderOptions, reach: CGRect) {
        guard let region = RenderRegion(options.clipsToCard ? reach : reach.union(context.boundingBoxOfClipPath), in: context),
              let cover = RenderCoverage.of(.overlayMask, side, of: design, assets: assets, options: options, region: region),
              let image = region.bitmap(isWhite: false) else { return }
        shine(cover, card: design.bounds, tilt: options.light.tilt, region: region, on: image)
        if let made = image.makeImage() { region.draw(made, in: context) }
    }

    /// How brightly the lamp is seen in the coat: hardly at all held still, and more and more as the card is tilted.
    static func strength(_ tilt: CGVector) -> Double {
        let square = tilt.dx * tilt.dx + tilt.dy * tilt.dy
        return 1.12 * square / (square + 0.12)
    }

    /// Works out the light on the coat: white on it, a faint shadow around it, and an edge that's bright on the side toward the light.
    private static func shine(_ cover: [UInt8], card: CGRect, tilt: CGVector, region: RenderRegion, on bitmap: CGContext) {
        guard let buffer = DotBuffer(bitmap) else { return }
        nonisolated(unsafe) let dots = buffer
        let width = region.width, height = region.height, soft = region.softened(cover, reach: 1.1)
        let strength = Float(strength(tilt))
        // The lamp's reflection is a long soft streak that goes the way the card is tilted. Both of these are 0 along its middle.
        let size = hypot(card.width, card.height), turn = -58 * Double.pi / 180, dx = cos(turn), dy = sin(turn)
        let middle = CGPoint(x: card.midX + tilt.dx * card.width * 0.42, y: card.midY + tilt.dy * card.height * 0.42)
        let toCard = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: Double(height)).concatenating(region.transform.inverted())
        func run(_ dx: Double, _ dy: Double, _ width: Double) -> IridescenceRun {
            IridescenceRun(x: dx / width, y: dy / width, start: -(middle.x * dx + middle.y * dy) / width).through(toCard)
        }
        let along = run(dx, dy, size * 0.62), across = run(-dy, dx, size * 0.15)
        // The edge is a hair wide, and at least a pixel.
        let edge = min(max(Int((region.scale * 0.07).rounded()), 1), 64)
        // Toward the light on the card, in the bitmap's rows and columns.
        let up = CGPoint(x: -0.6, y: -0.8).applying(CGAffineTransform(a: region.transform.a, b: region.transform.b, c: region.transform.c, d: region.transform.d, tx: 0, ty: 0))
        let length = max(hypot(up.x, up.y), 1e-9), stepX = Int((up.x / length * Double(edge)).rounded()), stepY = Int((-up.y / length * Double(edge)).rounded())
        region.eachRow { y in
            let row = dots.row(y)
            withUnsafeTemporaryAllocation(of: Float.self, capacity: width) { around in
                soft.read(y, into: around.baseAddress!, width: width)
                cover.withUnsafeBufferPointer { cover in
                    let start = CGPoint(x: 0.5, y: Double(y) + 0.5)
                    var a = Float(along(start)), b = Float(across(start))
                    let stepA = Float(along.x), stepB = Float(across.x)
                    let one = min(max(y + stepY, 0), height - 1) * width, other = min(max(y - stepY, 0), height - 1) * width
                    for x in 0..<width {
                        defer {
                            a += stepA
                            b += stepB
                        }
                        let near = around[x] / 255, own = Float(cover[y * width + x]) / 255
                        guard near > 0.002 || own > 0 else { continue }
                        let light = strength * exp(-(a * a + b * b) / 2)
                        let left = min(max(x + stepX, 0), width - 1), right = min(max(x - stepX, 0), width - 1)
                        // Bright where the coat begins, coming from the light, and dark where it ends.
                        let rim = Float(Int(cover[other + right]) - Int(cover[one + left])) / 255
                        let white = min(own * (0.05 + 0.42 * light) + max(rim, 0) * (0.07 + 0.55 * light), 0.9)
                        let black = min((1 - own) * near * (0.04 + 0.22 * light) + max(-rim, 0) * (0.05 + 0.25 * light), 0.5)
                        // White over black.
                        let alpha = white + black * (1 - white), byte = UInt32(white * 255 + 0.5)
                        row[x] = UInt32(alpha * 255 + 0.5) << 24 | byte << 16 | byte << 8 | byte
                    }
                }
            }
        }
    }
}

/// The metallic layers of a side, to find what they cut from one another.
struct RenderCuts {
    /// Empty when there's nothing to cut: just one layer, or none.
    let layers: [Layer]

    init(_ layers: [Layer]) {
        var count = 0
        func solid(_ layers: [Layer], in group: RenderChannel) -> [Layer] {
            layers.compactMap { layer in
                guard !layer.isHidden, layer.channel != .previewOnly, layer.opacity > 0 else { return nil }
                let own = group.inside(layer)
                var layer = layer
                // Fading is each layer's own business; here only what covers what counts.
                layer.opacity = 1
                if var content = layer.group {
                    content.layers = solid(content.layers, in: own)
                    layer.content = .group(content)
                    return content.layers.isEmpty ? nil : layer
                }
                guard own.channel == .metallic else { return nil }
                count += 1
                return layer
            }
        }
        let found = solid(layers, in: RenderChannel())
        self.layers = count > 1 ? found : []
    }
}
