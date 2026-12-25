import DogTagsKit
import ImageIO
import SwiftUI

/// What a layer's small picture in the list is made from. Only what changes the picture is kept, rounded, so dragging
/// a layer around the card (or resizing it a little) doesn't make new pictures.
nonisolated enum SidebarThumbnailKey: Hashable, Sendable {
    case image(AssetID, crop: Rect, mask: MaskShape)
    /// A shape at its size (to the half millimeter) and turn (to the degree).
    case shape(ShapeContent, width: Double, height: Double, rotation: Double, flipsHorizontally: Bool, flipsVertically: Bool)
    /// A barcode's kind and colors. What it holds makes no difference at this size.
    case barcode(Symbology, color: RGBAColor, background: RGBAColor?)
    /// The place for a photo, in its shape. A signature's shows its symbol, which says more at this size.
    case photo(mask: MaskShape)

    init?(_ layer: Layer) {
        switch layer.content {
        case let .image(image):
            self = .image(image.asset, crop: image.crop, mask: image.mask)
        case let .shape(shape):
            let placement = layer.placement
            func rounded(_ length: Double) -> Double { max((length * 2).rounded() / 2, 0.5) }
            self = .shape(shape, width: rounded(placement.width), height: rounded(placement.height), rotation: placement.rotation.rounded(),
                          flipsHorizontally: placement.flipsHorizontally, flipsVertically: placement.flipsVertically)
        case let .barcode(barcode):
            self = .barcode(barcode.symbology, color: barcode.color, background: barcode.background)
        case let .placeholder(placeholder):
            guard placeholder.kind == .photo else { return nil }
            self = .photo(mask: placeholder.mask)
        // PLACEHOLDER (security screens worker): a pattern's own picture.
        case .text, .pattern, .microtext, .group:
            return nil
        }
    }

    /// The layer to draw for it, the part of the card its picture shows, and the picture's long edge in pixels; nil for images,
    /// whose files are read.
    fileprivate var drawing: (layer: Layer, box: CGRect, pixels: Double)? {
        switch self {
        case .image:
            return nil
        case let .shape(shape, width, height, rotation, flipsHorizontally, flipsVertically):
            let layer = Layer(name: "", content: .shape(shape),
                              placement: Placement(x: 0, y: 0, width: width, height: height, rotation: rotation,
                                                   flipsHorizontally: flipsHorizontally, flipsVertically: flipsVertically))
            // Room for the outline, and at least a sliver of height for a line.
            let outline = Units.millimeters(fromPoints: shape.stroke?.width ?? 0)
            var box = layer.placement.boundingBox.insetBy(dx: -outline / 2 - 0.2, dy: -outline / 2 - 0.2)
            if box.height < box.width / 4 { box = box.insetBy(dx: 0, dy: -(box.width / 4 - box.height) / 2) }
            if box.width < box.height / 4 { box = box.insetBy(dx: -(box.height / 4 - box.width) / 2, dy: 0) }
            return (layer, box, SidebarThumbnails.pixelSize)
        case let .barcode(symbology, color, background):
            // The shortest value makes the plainest pattern. Of a row of bars, only the first ones: all of them would be a blur.
            let value = symbology.isTwoDimensional ? "1" : BarcodeEncoder.sample(for: symbology)
            let barcode = BarcodeContent(symbology: symbology, value: value, color: color, background: background, showsText: false, includesQuietZone: false)
            let size = symbology == .pdf417 ? CGSize(width: 40, height: 14) : symbology.isTwoDimensional ? CGSize(width: 20, height: 20) : CGSize(width: 60, height: 20)
            var box = CGRect(origin: .zero, size: size), pixels = SidebarThumbnails.pixelSize
            if let module = try? barcode.moduleWidth(for: value, in: size) {
                if !symbology.isTwoDimensional || symbology == .pdf417 {
                    box.size.width = min(module * 20, size.width)
                    box.size.height = min(box.width * 0.8, size.height)
                }
                // Bars are drawn whole pixels wide, so the picture is made as large as fits them exactly.
                let across = max((box.width / module).rounded(), 1)
                pixels = across * (pixels / across).rounded(.up) + 0.1
            }
            return (Layer(name: "", content: .barcode(barcode), placement: Placement(x: 0, y: 0, width: size.width, height: size.height)), box, pixels)
        case let .photo(mask):
            let box = CGRect(x: 0, y: 0, width: mask == .ellipse ? 20 : 16, height: 20)
            return (Layer(name: "", content: .placeholder(PlaceholderContent(mask: mask, maskCornerRadius: 3)),
                          placement: Placement(x: 0, y: 0, width: box.width, height: box.height)), box, SidebarThumbnails.pixelSize)
        }
    }
}

/// Small pictures of layers for the layers list, made once and kept.
enum SidebarThumbnails {
    /// The long edge of a picture, in pixels: a 20-point icon on a Retina screen.
    nonisolated static let pixelSize = 40.0
    private static var cache: [SidebarThumbnailKey: CGImage] = [:]
    /// Shapes that draw nothing at all (no fill and no outline), which show their symbol instead.
    private static var blank: Set<SidebarThumbnailKey> = []
    private static let cacheLimit = 600

    static func cached(_ key: SidebarThumbnailKey) -> CGImage? { cache[key] }

    static func store(_ image: CGImage, for key: SidebarThumbnailKey) {
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
    }

    /// A shape's, a barcode's or a photo placeholder's picture, drawn by the card renderer like everything else on the card; made
    /// at once, since they're quick to draw. Nil for a shape that draws nothing.
    static func drawnPicture(for key: SidebarThumbnailKey) -> CGImage? {
        if let image = cache[key] { return image }
        guard !blank.contains(key), let drawing = key.drawing else { return nil }
        var layer = drawing.layer
        let box = drawing.box
        layer.placement.x -= box.minX
        layer.placement.y -= box.minY
        let card = CardStock.custom(width: box.width, height: box.height)
        let design = BadgeDesign(stock: card, orientation: box.width >= box.height ? .landscape : .portrait,
                                 front: CardSide(background: .none, layers: [layer]))
        let dpi = drawing.pixels / (max(box.width, box.height) / Units.millimetersPerInch)
        guard let image = CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: dpi,
                                             options: RenderOptions(drawsBackground: false, clipsToCard: false)) else { return nil }
        if isBlank(image) {
            if blank.count >= cacheLimit { blank.removeAll(keepingCapacity: true) }
            blank.insert(key)
            return nil
        }
        store(image, for: key)
        return image
    }

    /// Whether nothing at all shows in a picture.
    private static func isBlank(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in stride(from: 3, to: width * height * 4, by: 4) where bytes[index] > 10 { return false }
        return true
    }

    /// A picture's thumbnail, cropped as the layer shows it. Made off the main thread: large photos take a moment.
    nonisolated static func makeImagePicture(from data: Data, crop: Rect) -> SidebarPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        // Enough pixels that the part the layer shows still fills the icon.
        let shown = max(min(crop.width, crop.height), 0.05)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(pixelSize / shown, 800),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if crop != .unit {
            let width = Double(image.width), height = Double(image.height)
            let rect = CGRect(x: crop.x * width, y: crop.y * height, width: crop.width * width, height: crop.height * height)
                .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            if !rect.isEmpty, let cropped = image.cropping(to: rect) { image = cropped }
        }
        return SidebarPicture(image: image)
    }
}

/// A picture made off the main thread, handed back to it.
nonisolated final class SidebarPicture: @unchecked Sendable {
    let image: CGImage
    init(image: CGImage) { self.image = image }
}

/// A layer's icon in the list: a small picture of it, or its kind's symbol for text, groups and signatures.
struct SidebarLayerIcon: View {
    let info: SidebarRowInfo
    let controller: DesignController
    /// Set when a picture made off the main thread arrives, to show it.
    @State private var loaded: SidebarThumbnailKey?

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(maskShape)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: info.symbolName)
            }
        }
        .task(id: info.thumbnail) { await loadImagePicture() }
    }

    private var picture: CGImage? {
        guard let key = info.thumbnail else { return nil }
        guard case .image = key else { return SidebarThumbnails.drawnPicture(for: key) }
        _ = loaded
        return SidebarThumbnails.cached(key)
    }

    private var maskShape: AnyShape {
        guard case let .image(_, _, mask) = info.thumbnail else { return AnyShape(Rectangle()) }
        switch mask {
        case .ellipse: return AnyShape(Ellipse())
        case .roundedRectangle: return AnyShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        case .none: return AnyShape(Rectangle())
        }
    }

    private func loadImagePicture() async {
        guard let key = info.thumbnail, case let .image(asset, crop, _) = key, SidebarThumbnails.cached(key) == nil,
              let data = controller.assets[asset] else { return }
        let made = await Task.detached(priority: .utility) {
            SidebarThumbnails.makeImagePicture(from: data, crop: crop)
        }.value
        guard let made, !Task.isCancelled else { return }
        SidebarThumbnails.store(made.image, for: key)
        loaded = key
    }
}
