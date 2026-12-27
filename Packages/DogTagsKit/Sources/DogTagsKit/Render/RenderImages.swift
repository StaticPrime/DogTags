import CoreGraphics
import Foundation
import ImageIO

/// What an asset's bytes turned out to be, read once.
final class RenderPictureSource: @unchecked Sendable {
    enum Kind {
        /// A bitmap, and the image in the file that's shown (the primary one of a HEIC, the first frame of a GIF).
        case bitmap(CGImageSource, index: Int)
        /// A PDF's first page.
        case pdf(CGPDFDocument, CGPDFPage)
        case unreadable
    }

    let kind: Kind
    /// The picture's size upright: in pixels, or for a PDF in points, its crop box turned as the page says.
    let size: CGSize

    init(kind: Kind, size: CGSize) {
        self.kind = kind
        self.size = size
    }

    static let unreadable = RenderPictureSource(kind: .unreadable, size: .zero)

    var isReadable: Bool {
        if case .unreadable = kind { false } else { true }
    }

    var isPDF: Bool {
        if case .pdf = kind { true } else { false }
    }

    /// Reads an asset's bytes: a PDF by its extension or its header, anything else through ImageIO.
    static func read(_ data: Data, fileExtension: String) -> RenderPictureSource {
        if fileExtension == "pdf" || data.starts(with: Array("%PDF".utf8)) {
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                  document.numberOfPages > 0, let page = document.page(at: 1) else { return .unreadable }
            let box = page.getBoxRect(.cropBox)
            let turned = RenderImages.quarterTurns(of: page) % 2 != 0
            let size = turned ? CGSize(width: box.height, height: box.width) : box.size
            guard size.width > 0, size.height > 0 else { return .unreadable }
            return RenderPictureSource(kind: .pdf(document, page), size: size)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return .unreadable }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width > 0, height > 0 else {
            return .unreadable
        }
        // Photos taken on their side say so; their width and height swap when drawn upright.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let size = orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        return RenderPictureSource(kind: .bitmap(source, index: index), size: size)
    }
}

/// Pictures decoded for drawing, by asset: what each asset is, and bitmaps of it at the sizes they're drawn at. Asset
/// ids are the files' content hashes, so nothing kept here ever goes stale. Safe to use from any thread.
final class RenderImageCache: @unchecked Sendable {
    static let shared = RenderImageCache()

    private final class ImageBox {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let sources = NSCache<NSString, RenderPictureSource>()
    private let images = NSCache<NSString, ImageBox>()
    /// For each picture at each size, the toned copies of it that are in `images`, the last one drawn at the end.
    private var tonedCopies: [NSString: [NSString]] = [:]
    private let tonedLock = NSLock()

    /// The most toned copies kept of a picture at one size: a card's few ghost images have one each, and what a slider passes on its
    /// way goes at once.
    static let tonedCopyLimit = 4
    /// The most pictures whose toned copies are counted.
    private static let tonedPictureLimit = 512
    /// The largest bitmap made of a picture, on its long edge: far more than any card printer needs.
    static let largestBitmap = 8192
    /// The most bytes of picture files kept read: plenty for the pictures of every badge that's open, without keeping
    /// large ones in memory long after their badges close.
    static let sourceByteLimit = 256 * 1024 * 1024

    init(sourceByteLimit: Int = RenderImageCache.sourceByteLimit) {
        sources.countLimit = 128
        // A source that could be read holds on to its file's bytes, so they're what it costs.
        sources.totalCostLimit = sourceByteLimit
        images.totalCostLimit = 384 * 1024 * 1024
    }

    func removeAll() {
        sources.removeAllObjects()
        images.removeAllObjects()
        tonedLock.withLock { tonedCopies.removeAll() }
    }

    /// What `asset` is; unreadable when it's missing from `assets` or isn't a picture.
    func source(_ asset: AssetID, in assets: AssetStore) -> RenderPictureSource {
        let key = asset.rawValue as NSString
        if let known = sources.object(forKey: key) { return known }
        guard let data = assets[asset] else { return .unreadable }
        let source = RenderPictureSource.read(data, fileExtension: asset.fileExtension)
        sources.setObject(source, forKey: key, cost: source.isReadable ? data.count : 0)
        return source
    }

    /// A bitmap of the picture, upright, `longEdge` pixels on its long edge (or its own size, if that's smaller).
    func bitmap(_ asset: AssetID, source: RenderPictureSource, longEdge: Int) -> CGImage? {
        let key = "\(asset.rawValue)@\(longEdge)" as NSString
        if let known = images.object(forKey: key) { return known.image }
        let image: CGImage?
        switch source.kind {
        case let .bitmap(imageSource, index):
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longEdge,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(imageSource, index, options as CFDictionary)
        case let .pdf(_, page):
            image = rasterize(page, size: source.size, longEdge: longEdge)
        case .unreadable:
            image = nil
        }
        guard let image else { return nil }
        images.setObject(ImageBox(image), forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// The same bitmap with a look's toning.
    func bitmap(_ asset: AssetID, source: RenderPictureSource, longEdge: Int, toning: RenderLooks.Toning) -> CGImage? {
        let picture = "\(asset.rawValue)@\(longEdge)" as NSString, key = "\(picture) \(toning.name)" as NSString
        let known = images.object(forKey: key)?.image
        guard let image = known ?? bitmap(asset, source: source, longEdge: longEdge).flatMap(toning.image) else { return nil }
        if known == nil { images.setObject(ImageBox(image), forKey: key, cost: image.bytesPerRow * image.height) }
        for old in noteToned(key, of: picture) { images.removeObject(forKey: old) }
        return image
    }

    /// Notes that a toned copy was drawn, and says which ones are too many now.
    private func noteToned(_ key: NSString, of picture: NSString) -> [NSString] {
        tonedLock.withLock {
            var copies = tonedCopies[picture] ?? []
            guard copies.last != key else { return [] }
            copies.removeAll { $0 == key }
            copies.append(key)
            var old: [NSString] = []
            if tonedCopies[picture] == nil, tonedCopies.count >= Self.tonedPictureLimit {
                old = tonedCopies.values.flatMap(\.self)
                tonedCopies.removeAll()
            }
            if copies.count > Self.tonedCopyLimit { old.append(copies.removeFirst()) }
            tonedCopies[picture] = copies
            return old
        }
    }

    /// How many toned copies there are of a picture at one size.
    func tonedCopyCount(of asset: AssetID, longEdge: Int) -> Int {
        tonedLock.withLock { tonedCopies["\(asset.rawValue)@\(longEdge)" as NSString]?.count ?? 0 }
    }

    private func rasterize(_ page: CGPDFPage, size: CGSize, longEdge: Int) -> CGImage? {
        let scale = Double(longEdge) / max(size.width, size.height)
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CardRenderer.bitmapInfo) else { return nil }
        context.interpolationQuality = .high
        RenderImages.drawPage(page, displayedSize: size, in: CGRect(x: 0, y: 0, width: width, height: height), context: context)
        return context.makeImage()
    }
}

/// Drawing picture layers.
enum RenderImages {
    /// The resolution pictures are kept at for printing and PDFs: well past what card printers print.
    static let printResolution = 1200.0

    /// Draws a picture layer's content in its own space (millimeters, y down, the frame's top-left at the origin):
    /// the part of the picture its crop keeps, filling, fitting or stretched to the frame, cut to its mask. A picture
    /// that's missing or can't be read draws a placeholder instead. Bitmaps are drawn from copies sized for the
    /// destination: its pixels when `screenSized`, otherwise a print resolution, and PDFs stay vectors unless
    /// `screenSized` or toned by the picture's look. No bitmap is larger than `largest` pixels on its long edge.
    static func draw(_ image: ImageContent, size: CGSize, assets: AssetStore, screenSized: Bool, largest: Int = RenderImageCache.largestBitmap,
                     in context: CGContext) {
        let frame = CGRect(origin: .zero, size: size)
        guard size.width > 0, size.height > 0 else { return }
        let source = RenderImageCache.shared.source(image.asset, in: assets)
        guard source.isReadable else {
            drawPlaceholder(in: frame, mask: maskPath(image, in: frame), context: context)
            return
        }
        let placed = placement(of: image, pictureSize: source.size, frame: frame)
        guard !placed.visible.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(maskPath(image, in: placed.visible) ?? CGPath(rect: placed.visible, transform: nil))
        context.clip()
        fadeEdges(of: image, shownIn: placed.visible, in: context)
        let toning = RenderLooks.Toning(image.look)
        if case let .pdf(_, page) = source.kind, !screenSized, toning == nil {
            drawPage(page, displayedSize: source.size, in: placed.full, context: context, flipped: true)
            return
        }
        let longEdge = bitmapSize(for: placed.full, source: source, screenSized: screenSized, limit: largest, context: context)
        let bitmap = if let toning {
            RenderImageCache.shared.bitmap(image.asset, source: source, longEdge: longEdge, toning: toning)
        } else {
            RenderImageCache.shared.bitmap(image.asset, source: source, longEdge: longEdge)
        }
        guard let bitmap else {
            drawPlaceholder(in: frame, mask: maskPath(image, in: frame), context: context)
            return
        }
        context.interpolationQuality = .high
        context.translateBy(x: placed.full.minX, y: placed.full.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(bitmap, in: CGRect(origin: .zero, size: placed.full.size))
    }

    /// Fades what's drawn from here on as the picture's look does at its edges.
    static func fadeEdges(of image: ImageContent, size: CGSize, assets: AssetStore, in context: CGContext) {
        guard RenderLooks.isFaded(image.look), size.width > 0, size.height > 0 else { return }
        let source = RenderImageCache.shared.source(image.asset, in: assets)
        guard source.isReadable else { return }
        fadeEdges(of: image, shownIn: placement(of: image, pictureSize: source.size, frame: CGRect(origin: .zero, size: size)).visible, in: context)
    }

    private static func fadeEdges(of image: ImageContent, shownIn rect: CGRect, in context: CGContext) {
        RenderLooks.fadeEdges(of: rect, by: image.look, mask: image.mask, cornerRadius: image.maskCornerRadius, in: context)
    }

    /// Whether the layer draws with a single paint (one bitmap), so opacity and blending can go on the paint itself.
    static func paintsOnce(_ image: ImageContent, assets: AssetStore, screenSized: Bool) -> Bool {
        let source = RenderImageCache.shared.source(image.asset, in: assets)
        return source.isReadable && (screenSized || !source.isPDF || RenderLooks.Toning(image.look) != nil)
    }

    /// Where the whole picture goes (`full`, much of it cut away by a crop) and the part of the frame it shows in.
    static func placement(of image: ImageContent, pictureSize: CGSize, frame: CGRect) -> (full: CGRect, visible: CGRect) {
        let crop = sanitizedCrop(image.crop)
        let pictureWidth = pictureSize.width > 0 ? pictureSize.width : max(image.pixelWidth, 1)
        let pictureHeight = pictureSize.height > 0 ? pictureSize.height : max(image.pixelHeight, 1)
        let shownWidth = pictureWidth * crop.width, shownHeight = pictureHeight * crop.height
        let shown: CGRect
        switch image.scaling {
        case .stretch:
            shown = frame
        case .fill, .fit:
            let scaleX = frame.width / shownWidth, scaleY = frame.height / shownHeight
            let scale = image.scaling == .fill ? max(scaleX, scaleY) : min(scaleX, scaleY)
            let width = shownWidth * scale, height = shownHeight * scale
            shown = CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
        }
        let fullWidth = shown.width / crop.width, fullHeight = shown.height / crop.height
        let full = CGRect(x: shown.minX - crop.minX * fullWidth, y: shown.minY - crop.minY * fullHeight, width: fullWidth, height: fullHeight)
        return (full, shown.intersection(frame))
    }

    /// The crop kept inside the picture, at least a thousandth of it each way.
    static func sanitizedCrop(_ crop: Rect) -> CGRect {
        let minimum = 0.001
        let x = crop.x.isFinite ? min(max(crop.x, 0), 1 - minimum) : 0
        let y = crop.y.isFinite ? min(max(crop.y, 0), 1 - minimum) : 0
        let width = crop.width.isFinite ? min(max(crop.width, minimum), 1 - x) : 1 - x
        let height = crop.height.isFinite ? min(max(crop.height, minimum), 1 - y) : 1 - y
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The shape a picture is cut to, over `rect`; nil for no mask.
    static func maskPath(_ image: ImageContent, in rect: CGRect) -> CGPath? {
        switch image.mask {
        case .none: nil
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        case .roundedRectangle: RenderShapes.roundedRect(rect, radius: image.maskCornerRadius)
        }
    }

    /// The long edge, in pixels, of the bitmap to draw a picture from when it covers `full` (in the context's units):
    /// enough for the destination's pixels, or the print resolution, in steps so nearby sizes share a bitmap.
    private static func bitmapSize(for full: CGRect, source: RenderPictureSource, screenSized: Bool, limit: Int, context: CGContext) -> Int {
        let longEdge = max(full.width, full.height)
        let needed: Double
        if screenSized {
            let device = context.userSpaceToDeviceSpaceTransform
            needed = longEdge * max(hypot(device.a, device.b), hypot(device.c, device.d))
        } else {
            needed = longEdge / Units.millimetersPerInch * printResolution
        }
        let own = source.isPDF ? limit : Int(max(source.size.width, source.size.height).rounded())
        let largest = min(max(own, 1), limit)
        guard needed.isFinite, needed > 0 else { return min(largest, 64) }
        // Steps of a half power of two from 32 pixels: at most 41% more than needed. Kept to the largest before it's made
        // a whole number: a picture far larger than any card (from a damaged file) needs more than a whole number holds.
        let steps = max(0, (2 * log2(needed / 32)).rounded(.up))
        let size = 32 * pow(2, steps / 2)
        return Int(min(size.rounded(.up), Double(largest)))
    }

    /// A light gray box with a thin cross, for a picture that's missing or can't be read.
    static func drawPlaceholder(in rect: CGRect, mask: CGPath?, context: CGContext) {
        context.saveGState()
        context.addPath(mask ?? CGPath(rect: rect, transform: nil))
        context.clip()
        context.setFillColor(RenderPaint.color(RGBAColor(white: 0.9)))
        context.fill(rect)
        context.setStrokeColor(RenderPaint.color(RGBAColor(white: 0.62)))
        context.setLineWidth(Units.millimeters(fromPoints: 0.75))
        context.move(to: CGPoint(x: rect.minX, y: rect.minY))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        context.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        context.strokePath()
        context.restoreGState()
    }

    // MARK: PDF pages

    /// How many quarter turns clockwise a page is shown at.
    static func quarterTurns(of page: CGPDFPage) -> Int {
        ((Int(page.rotationAngle) / 90) % 4 + 4) % 4
    }

    /// Draws a PDF page's crop box, turned as the page says, to fill `rect`. `flipped` says the context's y runs down.
    /// Pages are drawn one at a time, through `FontRequests`: drawing one page from two threads at once isn't safe, and
    /// a page's text can ask the font service for fonts it doesn't carry.
    static func drawPage(_ page: CGPDFPage, displayedSize: CGSize, in rect: CGRect, context: CGContext, flipped: Bool = false) {
        guard displayedSize.width > 0, displayedSize.height > 0, rect.width > 0, rect.height > 0 else { return }
        let box = page.getBoxRect(.cropBox)
        FontRequests.shared.one { drawPage(page, box: box, displayedSize: displayedSize, in: rect, context: context, flipped: flipped) }
    }

    private static func drawPage(_ page: CGPDFPage, box: CGRect, displayedSize: CGSize, in rect: CGRect, context: CGContext, flipped: Bool) {
        context.saveGState()
        if flipped {
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
        } else {
            context.translateBy(x: rect.minX, y: rect.minY)
        }
        // From here y runs up, in the page's points as it's shown.
        context.scaleBy(x: rect.width / displayedSize.width, y: rect.height / displayedSize.height)
        switch quarterTurns(of: page) {
        case 1:
            context.translateBy(x: 0, y: displayedSize.height)
            context.rotate(by: -.pi / 2)
        case 2:
            context.translateBy(x: displayedSize.width, y: displayedSize.height)
            context.rotate(by: .pi)
        case 3:
            context.translateBy(x: displayedSize.width, y: 0)
            context.rotate(by: .pi / 2)
        default:
            break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}
