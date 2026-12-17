import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a `.dogtags` file holds.
public struct BadgeFileContents: Sendable {
    /// The badge's design.
    public var design: BadgeDesign
    /// The pictures the design uses that the file holds intact.
    public var assets: AssetStore
    /// Pictures the design uses that the file doesn't hold intact: missing from it, damaged, or past the size limits.
    /// The design opens without them (their layers have nothing to draw), so the app can say which are gone.
    public var missingAssets: Set<AssetID>

    /// Makes the contents of a badge file.
    public init(design: BadgeDesign, assets: AssetStore, missingAssets: Set<AssetID> = []) {
        self.design = design
        self.assets = assets
        self.missingAssets = missingAssets
    }
}

/// Why a badge couldn't be read or saved.
public enum BadgeFileError: Error, LocalizedError, Equatable {
    /// Not a DogTags badge at all.
    case notABadge
    /// A badge, but damaged past reading.
    case damaged(String)
    /// A badge too large to save: a picture, or all of them together, past what DogTags would open again.
    case tooLarge

    /// A sentence to show the person, fit for an alert.
    public var errorDescription: String? {
        switch self {
        case .notABadge: "The file isn’t a DogTags badge."
        case let .damaged(detail): "The badge is damaged and can’t be opened. \(detail)"
        case .tooLarge: "The badge is too large to save. Try using smaller pictures."
        }
    }
}

/// The `.dogtags` file format.
///
/// A badge is a ZIP archive (UTI `com.pugglesoft.dogtags.badge`, which conforms to `public.zip-archive`) holding, in
/// this order:
///
/// - `badge.json`: the `BadgeDesign` as JSON with sorted keys, deflated. Its `formatVersion` is what marks the file as a
///   badge, so there's no `mimetype` entry.
/// - `assets/<asset id>`: each file in the design's `AssetStore`, named by its id (the SHA-256 of its bytes, then its
///   extension). Pictures that are compressed already (PNG, JPEG, HEIC…) are stored as they are; others are deflated
///   when that saves space.
/// - `preview.png`: the front, about 512 pixels on its long edge, for Finder and Quick Look. Optional.
///
/// Entries DogTags doesn't know are ignored, so later versions can add their own (cardholder records will go under
/// `records/`).
///
/// Reading is careful with damaged and hostile files. A file that isn't a ZIP archive, has no `badge.json`, or whose
/// `badge.json` isn't a JSON object with a `formatVersion`, is `notABadge`; a `badge.json` that can't be read (a wrong
/// checksum, broken compressed data, past the limits) is `damaged`. A picture that can't be read is left out and listed
/// in `missingAssets`, and the design still opens. An archive whose central directory is missing or broken (a file cut
/// short, say) is read from its local headers. `ZipLimits` caps the entry count, each entry's size, the total size and
/// the compression ratio, against zip bombs; writing keeps to the same limits, so whatever DogTags saves it can open.
public enum BadgeFile {
    /// The file name extension, without the dot.
    public static let fileExtension = "dogtags"
    /// The badge's uniform type identifier, as the app's Info.plist declares it.
    public static let typeIdentifier = "com.pugglesoft.dogtags.badge"

    /// The entries' names.
    static let designEntry = "badge.json"
    static let assetFolder = "assets/"
    static let previewEntry = "preview.png"

    /// How long the preview's long edge is, in pixels.
    static let previewPixelSize: Double = 512
    /// The most `badge.json` may expand to: far more than any design needs, little enough to decode safely.
    static let designSizeLimit = 32 << 20
    /// Picture formats that are compressed already, so deflating them again would only cost time.
    static let compressedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "avif"]

    // MARK: Reading

    /// Reads a badge file. Throws `BadgeFileError.notABadge` or `.damaged`; pictures that can't be read are listed in
    /// `missingAssets` instead.
    public static func read(_ data: Data) throws -> BadgeFileContents {
        guard let archive = try? ZipReader(data: data), let entry = archive.entry(designEntry) else {
            throw BadgeFileError.notABadge
        }
        guard entry.uncompressedSize <= designSizeLimit else {
            throw BadgeFileError.damaged("Its design is larger than DogTags can open.")
        }
        let json: Data
        do {
            json = try archive.read(entry)
        } catch ZipError.unsupported {
            throw BadgeFileError.damaged("Its design is encrypted or compressed in a way DogTags can’t read.")
        } catch ZipError.tooLarge {
            throw BadgeFileError.damaged("Its design is larger than DogTags can open.")
        } catch {
            throw BadgeFileError.damaged("Its design data is corrupt.")
        }
        guard (try? JSONDecoder().decode(DesignVersionProbe.self, from: json)) != nil else { throw BadgeFileError.notABadge }
        let design: BadgeDesign
        do {
            design = try JSONDecoder().decode(BadgeDesign.self, from: json)
        } catch {
            throw BadgeFileError.damaged("Its design can’t be read.")
        }

        // Only the pictures the design uses: anything else would be dropped at the next save anyway.
        var files: [AssetID: Data] = [:]
        for id in design.assetIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let entry = archive.entry(assetFolder + id.rawValue), !entry.isDirectory,
                  let bytes = try? archive.read(entry) else { continue }
            files[id] = bytes
        }
        return BadgeFileContents(design: design, assets: AssetStore(files: files),
                                 missingAssets: design.assetIDs.subtracting(files.keys))
    }

    /// What makes `badge.json` a badge's: a JSON object with a numeric `formatVersion`.
    private struct DesignVersionProbe: Decodable {
        var formatVersion: Double
    }

    // MARK: Writing

    /// The file for a design and the pictures it keeps. Throws `BadgeFileError.tooLarge` when it's past what DogTags
    /// would open again.
    public static func write(_ design: BadgeDesign, assets: AssetStore, includesPreview: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // A number that isn't one (a bug elsewhere) is written as a string rather than stopping the save; reading passes
        // over it for the value's default.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity",
                                                                      nan: "NaN")
        let json = try encoder.encode(design)
        guard json.count <= designSizeLimit else { throw BadgeFileError.tooLarge }
        do {
            var writer = ZipWriter()
            try writer.add(designEntry, json)
            for (id, bytes) in assets.files.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                try writer.add(assetFolder + id.rawValue, bytes, compress: !compressedExtensions.contains(id.fileExtension))
            }
            if includesPreview, let preview = previewPNG(of: design, assets: assets) {
                try writer.add(previewEntry, preview, compress: false)
            }
            return try writer.finish()
        } catch is ZipError {
            throw BadgeFileError.tooLarge
        }
    }

    /// The front as a PNG, about `previewPixelSize` on its long edge; nil if it can't be drawn.
    static func previewPNG(of design: BadgeDesign, assets: AssetStore) -> Data? {
        guard let image = CardRenderer.thumbnail(of: .front, in: design, assets: assets, maxPixelSize: previewPixelSize) else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
