import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// A pass's pictures, each in the three sizes screens have.
enum WalletPictures {
    /// The pictures everybody's pass has: the icon, and the logo if there's one. They're kept for the next person's.
    static func common(of pass: WalletPass, assets: AssetStore) -> [String: Data] {
        let logo = pass.logo.flatMap { RenderImageCache.shared.source($0, in: assets).isReadable ? $0 : nil }
        let letter = logo == nil ? Self.letter(for: pass) : ""
        let key = Key(logo: logo, letter: letter, background: pass.background, ink: pass.ink)
        if let known = kept[key] { return known }
        let background = pass.background.flattened(on: .white)
        var files = files("icon", size: WalletLayout.iconSize, isOpaque: true) { context, size in
            context.setFillColor(RenderPaint.color(background))
            context.fill(CGRect(origin: .zero, size: size))
            if let logo {
                let space = size.width * 0.1
                draw(ImageContent(asset: logo, pixelWidth: 1, pixelHeight: 1, scaling: .fit), in: CGRect(origin: .zero, size: size).insetBy(dx: space, dy: space),
                     assets: assets, context: context)
            } else {
                draw(letter, color: pass.ink.flattened(on: background), size: size, in: context)
            }
        }
        if let logo {
            let own = RenderImageCache.shared.source(logo, in: assets).size, most = WalletLayout.logoSize
            let scale = min(most.width / own.width, most.height / own.height)
            // Never thinner than a point, however long and narrow it is.
            let size = CGSize(width: min(max(own.width * scale, 1), most.width), height: min(max(own.height * scale, 1), most.height))
            files.merge(Self.files("logo", size: size, isOpaque: false) { context, size in
                draw(ImageContent(asset: logo, pixelWidth: 1, pixelHeight: 1, scaling: .fit), in: CGRect(origin: .zero, size: size), assets: assets, context: context)
            }) { $1 }
        }
        kept.keep(files, for: key, cost: files.values.reduce(0) { $0 + $1.count })
        return files
    }

    /// Somebody's photo, cropped as they have it and kept to the proportions Wallet shows; nothing for one that can't be read.
    static func thumbnail(of photo: RecordPicture, assets: AssetStore) -> [String: Data] {
        let source = RenderImageCache.shared.source(photo.asset, in: assets)
        guard source.isReadable else { return [:] }
        let crop = RenderImages.sanitizedCrop(photo.crop)
        return files("thumbnail", size: thumbnailSize(width: source.size.width * crop.width, height: source.size.height * crop.height), isOpaque: nil) { context, size in
            draw(ImageContent(asset: photo.asset, pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight, scaling: .fill, crop: photo.crop),
                 in: CGRect(origin: .zero, size: size), assets: assets, context: context)
        }
    }

    /// The size a photo with these proportions is shown at, in points.
    static func thumbnailSize(width: Double, height: Double) -> CGSize {
        let own = width / height, allowed = WalletLayout.photoAspects, most = WalletLayout.photoSize
        let aspect = own.isFinite ? min(max(own, allowed.lowerBound), allowed.upperBound) : 1
        return aspect >= most.width / most.height ? CGSize(width: most.width, height: most.width / aspect) : CGSize(width: most.height * aspect, height: most.height)
    }

    /// The letter an icon has when there's no logo: the title's first, or else the organization's.
    static func letter(for pass: WalletPass) -> String {
        for name in [pass.title, pass.organization] {
            // Any number of accents can be piled on one letter.
            if let first = name.prefix(200).first(where: { ($0.isLetter || $0.isNumber) && $0.unicodeScalars.count <= 10 }) { return String(first).uppercased() }
        }
        return ""
    }

    private struct Key: Hashable {
        var logo: AssetID?
        var letter: String
        var background: RGBAColor
        var ink: RGBAColor
    }

    private static let kept = RecentCache<Key, [String: Data]>(costLimit: 16 << 20, countLimit: 16)

    // MARK: Drawing

    /// A picture in the three sizes, drawn in points from the bottom left. When nobody knows whether it's opaque, it's looked at.
    private static func files(_ name: String, size: CGSize, isOpaque: Bool?, draw: (CGContext, CGSize) -> Void) -> [String: Data] {
        var files: [String: Data] = [:]
        for scale in 1...3 {
            let width = max(Int((size.width * Double(scale)).rounded()), 1), height = max(Int((size.height * Double(scale)).rounded()), 1)
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                          bitmapInfo: CardRenderer.bitmapInfo) else { continue }
            context.scaleBy(x: Double(width) / size.width, y: Double(height) / size.height)
            context.interpolationQuality = .high
            draw(context, size)
            guard let image = context.makeImage(), let file = png(isOpaque ?? Self.isOpaque(context) ? opaque(image) : image) else { continue }
            files[scale == 1 ? "\(name).png" : "\(name)@\(scale)x.png"] = file
        }
        return files
    }

    private static func draw(_ image: ImageContent, in frame: CGRect, assets: AssetStore, context: CGContext) {
        context.saveGState()
        // Pictures are drawn from the top down.
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        RenderImages.draw(image, size: frame.size, assets: assets, screenSized: true, in: context)
        context.restoreGState()
    }

    private static func draw(_ letter: String, color: RGBAColor, size: CGSize, in context: CGContext) {
        guard !letter.isEmpty else { return }
        FontRequests.shared.one {
            let font = FontRequests.shared.font(.bold, size: size.height * 0.62)
            let text = NSAttributedString(string: letter, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                      NSAttributedString.Key(kCTForegroundColorAttributeName as String): RenderPaint.color(color)])
            let line = CTLineCreateWithAttributedString(text), box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { return }
            context.saveGState()
            context.translateBy(x: size.width / 2, y: size.height / 2)
            // A wide one, or one of two letters, is made to fit.
            let scale = min(1, size.width * 0.8 / box.width, size.height * 0.8 / box.height)
            context.scaleBy(x: scale, y: scale)
            context.textPosition = CGPoint(x: -box.midX, y: -box.midY)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    /// Whether nothing shows through a bitmap.
    private static func isOpaque(_ context: CGContext) -> Bool {
        // The dots are the bitmap's own memory, so it has to last until they've been looked at.
        withExtendedLifetime(context) {
            guard let data = context.data else { return false }
            // The alpha is the last of a dot's four bytes.
            return (0..<context.height).allSatisfy { row in
                let line = data.advanced(by: row * context.bytesPerRow).assumingMemoryBound(to: UInt8.self)
                return (0..<context.width).allSatisfy { line[$0 * 4 + 3] == 255 }
            }
        }
    }

    /// The same picture without its alpha, which takes less room.
    private static func opaque(_ image: CGImage) -> CGImage {
        guard let provider = image.dataProvider else { return image }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.bytesPerRow, space: RenderPaint.sRGB,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) ?? image
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
