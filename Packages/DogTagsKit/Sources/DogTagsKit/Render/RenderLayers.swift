import CoreGraphics
import Foundation

/// One drawing of a side: where it goes and what it draws with.
struct RenderPass {
    let context: CGContext
    let assets: AssetStore
    let options: RenderOptions
    /// The badge's fields: only a name in braces that's one of theirs stands for a value.
    var fields: FieldIndex?
    /// The one panel of a card printer's ribbon being drawn; nil draws everything as it looks.
    var panel: RenderPanel?
    /// The panel that the group being drawn is for, which its layers follow when they name none of their own.
    var channel = RenderChannel()
    /// Whether an opaque layer here hides what's under it: false in a group that's faded or blended.
    var covers = true
    /// Panels whose layers can't be seen in the light the card is in.
    var unseen: Set<PrintChannel> = []
    /// How metallic layers are drawn as metal, on a card that's being tilted; nil for any other way of looking at it.
    var metal: RenderMetal?
}

/// What drawing metallic ink as metal takes.
struct RenderMetal {
    /// The card, which the light on it runs across.
    let card: CGRect
    let cuts: RenderCuts
}

/// Which panel prints a layer, and what becomes of it without one.
struct RenderChannel: Equatable {
    var channel = PrintChannel.color
    var fallback = ChannelFallback.leaveOut

    /// A layer's own, or in a group, the group's when its own is color.
    func inside(_ layer: Layer) -> RenderChannel {
        layer.channel == .color ? self : RenderChannel(channel: layer.channel, fallback: layer.fallback)
    }
}

/// Drawing layers: each placed, faded, blended and shadowed as a whole, groups included.
enum RenderLayers {
    /// Whether a layer is drawn at all: not hidden, not left out, and not preview only when those are left out. A group is, even
    /// one for a panel that isn't drawn: layers in it can be for others.
    static func isDrawn(_ layer: Layer, pass: RenderPass) -> Bool {
        let options = pass.options
        guard !layer.isHidden, !options.omittedLayers.contains(layer.id), options.includesPreviewOnly || layer.channel != .previewOnly else {
            return false
        }
        let own = pass.channel.inside(layer)
        if layer.group == nil, pass.unseen.contains(own.channel) { return false }
        return layer.group != nil || options.includesLeftOut || !own.channel.isSpecial || own.fallback == .printInColor || pass.panel != nil
    }

    /// Draws a layer in a context set up in card millimeters (y down): as it looks, or what of it the pass's panel prints.
    static func draw(_ layer: Layer, pass: RenderPass) {
        guard isDrawn(layer, pass: pass), pass.options.care?.isOver != true else { return }
        var layer = layer, pass = pass
        let own = pass.channel.inside(layer)
        if layer.group != nil {
            pass.covers = pass.covers && RenderInk.isOpaque(layer.opacity) && layer.blendMode == .normal
            pass.channel = own
            // Nothing in a group that isn't printed is metal.
            if layer.channel == .previewOnly { pass.metal = nil }
            if let panel = pass.panel, !panel.isColor { layer.simplifyForInk() }
            draw(layer, as: .asItLooks, pass: pass)
            return
        }
        if let metal = pass.metal, own.channel == .metallic {
            RenderTilt.drawMetal(layer, pass: pass, metal)
            return
        }
        let part: RenderPart
        if let panel = pass.panel {
            guard let named = panel.part(of: own) else { return }
            part = named
            if panel.isResinAlone, own.channel != .resinBlack { layer.leaveHologramBare() }
        } else {
            part = pass.options.drawsResinAsBlack && own.channel == .resinBlack ? .ink(isHard: false) : .asItLooks
        }
        switch part {
        case .asItLooks:
            break
        case .cover:
            guard pass.covers, layer.blendMode == .normal, RenderInk.isOpaque(layer.opacity) else { return }
            layer.shadow = nil
        case .ink, .under:
            layer.simplifyForInk()
            // Fading makes a pattern of dots, which letters, bars and fine lines are too fine for.
            if RenderInk.isFine(layer), layer.opacity >= RenderInk.half { layer.opacity = 1 }
        }
        draw(layer, as: part, pass: pass)
    }

    /// Draws part of a layer with its opacity, blending and shadow.
    ///
    /// A layer that's faded, blended or shadowed is drawn whole into a transparency layer first, so a shape's fill and
    /// stroke, a text's letters or a group's layers combine before they fade or blend with what's under them, and cast
    /// one shadow. A layer that paints just once (a filled shape, a picture) fades and blends its single paint instead,
    /// which looks the same and costs far less.
    private static func draw(_ layer: Layer, as part: RenderPart, pass: RenderPass) {
        let opacity = RenderPaint.unitValue(layer.opacity, or: 1)
        guard opacity > 0 else { return }
        let shadow = layer.shadow.flatMap { $0.color.alpha > 0 ? $0 : nil }
        let context = pass.context
        guard opacity < 1 || layer.blendMode != .normal || shadow != nil else {
            drawContent(layer, as: part, pass: pass)
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(opacity)
        context.setBlendMode(layer.blendMode.cgBlendMode)
        if shadow == nil, part == .asItLooks, paintsOnce(layer, pass: pass) {
            drawContent(layer, as: part, pass: pass)
            return
        }
        guard let bounds = paintBounds(of: layer, pass: pass), !bounds.isEmpty else { return }
        if let shadow { setShadow(shadow, in: context) }
        context.beginTransparencyLayer(in: bounds, auxiliaryInfo: RenderPaint.layerInfo)
        context.saveGState()
        context.setBlendMode(.normal)
        drawContent(layer, as: part, pass: pass)
        context.restoreGState()
        context.endTransparencyLayer()
    }

    /// Draws what a layer holds, without its opacity, blending or shadow: a group's layers each drawn as above, or
    /// another layer's content placed by its transform.
    private static func drawContent(_ layer: Layer, as part: RenderPart, pass: RenderPass) {
        if case let .group(group) = layer.content {
            for child in group.layers { draw(child, pass: pass) }
            return
        }
        guard let size = drawnSize(of: layer.placement) else { return }
        let context = pass.context
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(layer.placement.transform)
        guard part == .asItLooks else {
            RenderInk.draw(layer.content, as: part, size: size, pass: pass)
            return
        }
        switch layer.content {
        case let .shape(shape):
            RenderShapes.draw(shape, size: size, light: pass.options.light, isScreen: pass.options.screenSizedPictures, in: context)
        case let .text(text):
            RenderText.draw(text, size: size, in: context)
        case let .image(image):
            RenderImages.draw(image, size: size, assets: pass.assets, screenSized: pass.options.screenSizedPictures, largest: pass.options.largestPicture, in: context)
        case let .barcode(barcode):
            RenderBarcodes.draw(barcode, size: size, pass: pass, in: context)
        case let .placeholder(placeholder):
            if pass.options.showsPlaceholders { RenderPlaceholders.draw(placeholder, size: size, in: context) }
        case let .pattern(pattern):
            RenderPatterns.draw(pattern, size: size, pass: pass, in: context)
        case let .microtext(microtext):
            RenderMicrotext.draw(microtext, size: size, pass: pass, in: context)
        case .group:
            break
        }
    }

    /// The size a placement's content is drawn at; nil when its numbers can't be drawn.
    private static func drawnSize(of placement: Placement) -> CGSize? {
        let values = [placement.x, placement.y, placement.width, placement.height, placement.rotation]
        guard values.allSatisfy(\.isFinite) else { return nil }
        return CGSize(width: max(placement.width, 0), height: max(placement.height, 0))
    }

    /// Whether drawing the layer's content paints just once.
    private static func paintsOnce(_ layer: Layer, pass: RenderPass) -> Bool {
        switch layer.content {
        case let .shape(shape): RenderShapes.paintsOnce(shape)
        case let .image(image): RenderImages.paintsOnce(image, assets: pass.assets, screenSized: pass.options.screenSizedPictures)
        case .pattern: RenderPatterns.isShared(pass)
        case .text, .barcode, .placeholder, .microtext, .group: false
        }
    }

    /// Where a layer's paint can reach on the card, as an upright rectangle; nil when it paints nothing.
    static func paintBounds(of layer: Layer, pass: RenderPass) -> CGRect? {
        if pass.options.care?.isOver == true { return nil }
        if case let .group(group) = layer.content {
            let bounds = group.layers.filter { isDrawn($0, pass: pass) }.compactMap { paintBounds(of: $0, pass: pass) }
            return bounds.isEmpty ? nil : bounds.reduce(CGRect.null) { $0.union($1) }
        }
        return paintBounds(of: layer)
    }

    /// The same for a layer that isn't a group, whatever is being drawn.
    static func paintBounds(of layer: Layer) -> CGRect? {
        guard let size = drawnSize(of: layer.placement) else { return nil }
        // A little room for antialiased edges.
        return localBounds(of: layer.content, size: size).applying(layer.placement.transform).insetBy(dx: -0.25, dy: -0.25)
    }

    /// Where a layer's content can paint, in its own space.
    static func localBounds(of content: LayerContent, size: CGSize) -> CGRect {
        switch content {
        case let .shape(shape):
            CGRect(origin: .zero, size: size).insetBy(dx: -RenderShapes.reach(of: shape), dy: -RenderShapes.reach(of: shape))
        case let .text(text):
            RenderText.paintBounds(text, size: size)
        case .image, .barcode, .placeholder, .pattern, .microtext, .group:
            CGRect(origin: .zero, size: size)
        }
    }

    /// Sets a layer's shadow, its offsets and blur given in points with y running down. Core Graphics measures shadows
    /// in the context's base space, which the current transform doesn't reach, so they're carried there through it:
    /// the shadow then falls the same on the card at any zoom, on any screen, in a bitmap or a PDF.
    static func setShadow(_ shadow: Shadow, in context: CGContext) {
        func millimeters(_ points: Double) -> Double { points.isFinite ? Units.millimeters(fromPoints: points) : 0 }
        let dx = millimeters(shadow.offsetX), dy = millimeters(shadow.offsetY)
        let ctm = context.ctm
        let offset = CGSize(width: ctm.a * dx + ctm.c * dy, height: ctm.b * dx + ctm.d * dy)
        let scale = sqrt(abs(ctm.a * ctm.d - ctm.b * ctm.c))
        let blur = max(millimeters(shadow.blur), 0) * scale
        context.setShadow(offset: offset, blur: blur, color: RenderPaint.color(shadow.color))
    }
}

private extension Layer {
    /// Without a hologram's colors where nothing but resin prints them: it's light, so it's the bare card, as white is. A line is ink all the same.
    mutating func leaveHologramBare() {
        guard case var .shape(shape) = content, case .iridescent = shape.fill, shape.kind != .line else { return }
        shape.fill = .solid(.white)
        content = .shape(shape)
    }

    /// Without what one shade of ink can't do: a shadow, or a blend other than darkening what's under it.
    mutating func simplifyForInk() {
        shadow = nil
        blendMode = [.multiply, .darken, .colorBurn].contains(blendMode) ? .multiply : .normal
    }
}
