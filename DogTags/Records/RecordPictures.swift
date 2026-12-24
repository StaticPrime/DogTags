import DogTagsKit
import Foundation
import ImageIO

/// Which part of a record's photo a small picture shows, and how large it is.
nonisolated struct RecordPictureKey: Hashable, Sendable {
    var asset: AssetID
    var crop: Rect
    /// The long edge, in pixels.
    var pixels: Int

    init(_ picture: RecordPicture, pixels: Int) {
        asset = picture.asset
        crop = picture.crop
        self.pixels = pixels
    }
}

/// Small pictures of records' photos and signatures: made off the main thread, a few at a time, and kept while there's room.
enum RecordPictures {
    private final class Key: NSObject {
        let key: RecordPictureKey
        init(_ key: RecordPictureKey) { self.key = key }
        nonisolated override var hash: Int { key.hashValue }
        nonisolated override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.key == key }
    }

    private static let cache: NSCache<Key, CGImage> = {
        let cache = NSCache<Key, CGImage>()
        // Room for the list's pictures of about 8,000 people.
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    static func cached(_ key: RecordPictureKey) -> CGImage? { cache.object(forKey: Key(key)) }

    /// The picture, made if it isn't there yet. Nil when it can't be, or when the task is canceled before its turn comes.
    static func picture(_ key: RecordPictureKey, from data: Data) async -> CGImage? {
        if let image = cached(key) { return image }
        guard let image = try? await PictureWork.run({ try make(key, from: data) }) else { return nil }
        cache.setObject(image, forKey: Key(key), cost: image.bytesPerRow * image.height)
        return image
    }

    /// The part of a picture a key names, at its size.
    nonisolated static func make(_ key: RecordPictureKey, from data: Data) throws -> CGImage {
        // Enough of the whole that the part shown fills its place.
        let shown = max(min(key.crop.width, key.crop.height), 0.05)
        let whole = try RecordPhotoImport.decode(data, longEdge: min(Int((Double(key.pixels) / shown).rounded(.up)), RecordPhotoImport.longEdge))
        guard key.crop != .unit else { return whole }
        let width = Double(whole.width), height = Double(whole.height)
        let part = CGRect(x: key.crop.x * width, y: key.crop.y * height, width: key.crop.width * width, height: key.crop.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !part.isEmpty, let cropped = whole.cropping(to: part), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return whole }
        // Drawn on its own, so the rest of the picture isn't kept behind it.
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return context.makeImage() ?? cropped
    }
}
