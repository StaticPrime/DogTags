import CoreGraphics
import Foundation
import ImageIO

/// What a badge file may cost to be pictured in Finder, where it's looked at without anyone opening it. Each is far more than a card has.
/// A file that's past one of them is shown by the picture DogTags kept in it, or by a plain icon.
enum PreviewLimits {
    /// The most `badge.json` may expand to, in bytes, and the most values it may hold: a layer has about 40.
    static let designSize = 4 << 20, designValues = 100_000
    /// How deep its lists and objects may go. A group of layers takes four levels.
    static let designDepth = 128
    /// How many groups may be in one another. Each that's faded takes as much memory as the card.
    static let groupDepth = 12
    /// The most letters in one layer, in bytes: a side full of small print. A layer that's begun isn't cut short, so it can't be left to the clock.
    static let letters = 5_000
    /// The most one picture may take up in the file, or expand to if it's compressed there, in bytes.
    static let storedPicture = 512 << 20, packedPicture = 32 << 20
    /// The most one picture may take to unpack, in bytes, however little it takes up in the file: a photo of 120 million pixels.
    static let unpackedPicture = 480_000_000.0
    /// The longest edge of the bitmaps pictures are drawn from.
    static let drawnPicture = 3000
    /// The same three for the picture of the card that's kept in the file, which DogTags makes 512 pixels long.
    static let ownPreviewSize = 32 << 20, ownPreviewEdge = 4096.0

    /// For opening the archive. Everything read from it counts, so many entries for the same data can't multiply it.
    static let zip = ZipLimits(entryCount: ZipLimits.standard.entryCount, entrySize: storedPicture, totalSize: 1 << 30,
                               compressionRatio: ZipLimits.standard.compressionRatio, ratioFloor: ZipLimits.standard.ratioFloor, directorySize: 8 << 20)
}

/// A badge file opened just far enough to picture its card. The people in it and what's been printed aren't unpacked at all, and a picture
/// only when a side that shows it is drawn.
struct PreviewFile {
    private let archive: ZipReader
    private let json: Data
    /// The card's size as it's designed, in millimeters, and how round its corners are.
    let size: CGSize
    let cornerRadius: Double
    /// How many people the badge says it has.
    let peopleCount: Int

    /// Nil when it isn't a badge, or its design is past the limits.
    init?(_ file: Data) {
        guard let archive = try? ZipReader(data: file, limits: PreviewLimits.zip), let entry = archive.entry(BadgeFile.designEntry),
              entry.uncompressedSize <= PreviewLimits.designSize, let json = try? archive.read(entry), Self.isModest(json),
              let card = try? JSONDecoder().decode(Card.self, from: json) else { return nil }
        self.archive = archive
        self.json = json
        size = card.stock.size(in: card.orientation)
        cornerRadius = card.stock.cornerRadius
        peopleCount = card.peopleCount
    }

    /// The part of `badge.json` that says what shape the card is.
    private struct Card: Decodable {
        let stock: CardStock
        let orientation: Orientation
        let peopleCount: Int

        private enum CodingKeys: String, CodingKey { case formatVersion, stock, orientation, contents }
        private struct Contents: Decodable { var records: Int? }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // What makes it a badge's (see `BadgeFile`).
            _ = try container.decode(Double.self, forKey: .formatVersion)
            stock = container.decode(.stock, or: .cr80)
            orientation = container.decode(.orientation, or: .landscape)
            let contents: Contents? = container.decode(.contents, or: nil)
            peopleCount = min(max(contents?.records ?? 0, 0), BadgeFile.recordCountLimit)
        }
    }

    /// Whether some JSON has no more values, and goes no deeper, than a design needs. Each value takes far longer to make sense of than to
    /// pass over here, so a file full of them could keep Finder waiting. Only what's written a byte to a letter can be gone through like this,
    /// as DogTags writes it. In JSON of two or four bytes to a letter there's always a zero, and in no other.
    static func isModest(_ json: Data) -> Bool {
        json.withUnsafeBytes { bytes in
            var values = 0, depth = 0, isInString = false, isEscaped = false
            for byte in bytes {
                if byte == 0 { return false }
                if isInString {
                    if isEscaped {
                        isEscaped = false
                    } else if byte == UInt8(ascii: "\\") {
                        isEscaped = true
                    } else if byte == UInt8(ascii: "\"") {
                        isInString = false
                    }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""):
                    isInString = true
                case UInt8(ascii: ","):
                    values += 1
                case UInt8(ascii: "["), UInt8(ascii: "{"):
                    values += 1
                    depth += 1
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1
                default:
                    break
                }
                if values > PreviewLimits.designValues || depth > PreviewLimits.designDepth { return false }
            }
            return true
        }
    }

    // MARK: The design

    /// The design, with the pictures its sides show; nil when it can't be read, or would take too much to draw. It has no people in it: they
    /// aren't read. Signed codes are stand-ins (see `BadgeDesign.useStandInCodes`).
    func design(showing sides: [SideKind]) -> (design: BadgeDesign, assets: AssetStore)? {
        guard var design = try? JSONDecoder.badge.decode(BadgeDesign.self, from: json) else { return nil }
        design.data.source = nil
        let layers = sides.filter { $0 == .front || design.isDoubleSided }.flatMap { design[$0].allLayers }
        guard layers.allSatisfy({ ($0.content.words?.utf8.count ?? 0) + ($0.microtext?.separator.utf8.count ?? 0) <= PreviewLimits.letters }),
              sides.allSatisfy({ Self.depth(of: design[$0].layers) <= PreviewLimits.groupDepth }) else { return nil }

        var files: [AssetID: Data] = [:], renamed: [AssetID: AssetID] = [:]
        for id in Set(layers.compactMap(\.image?.asset)) {
            // A picture that's gone is drawn as one that is. One that's too much isn't tried.
            guard let entry = archive.entry(BadgeFile.assetFolder + id.rawValue) ?? archive.entry(BadgeFile.photoFolder + id.rawValue), !entry.isDirectory else { continue }
            guard entry.uncompressedSize <= (entry.method == 0 ? PreviewLimits.storedPicture : PreviewLimits.packedPicture) else { return nil }
            guard let bytes = try? archive.readInPlace(entry) else { continue }
            guard Self.unpackedSize(of: RenderPictureSource.read(bytes, fileExtension: id.fileExtension)) <= PreviewLimits.unpackedPicture else { return nil }
            // By what they are, as `BadgeFile` reads them: drawing keeps pictures by their names, and two files can give two the same one.
            let named = AssetStore.id(for: bytes, fileExtension: id.fileExtension)
            if named != id { renamed[id] = named }
            files[named] = bytes
        }
        if !renamed.isEmpty { design.renameAssets(renamed) }
        design.useStandInCodes()
        return (design, AssetStore(files: files))
    }

    /// About the most macOS takes to unpack a picture, in bytes; 0 for a PDF, which has no pixels of its own. Photos are unpacked a part at a
    /// time. Other kinds can be unpacked whole, in all the bits they have to a color, and some take that twice.
    static func unpackedSize(of picture: RenderPictureSource) -> Double {
        guard case let .bitmap(source, index) = picture.kind else { return 0 }
        let pixels = Double(picture.size.width) * Double(picture.size.height), kind = CGImageSourceGetType(source) as String? ?? ""
        if ["public.jpeg", "public.heic", "public.heif", "public.avif"].contains(kind) { return pixels * 4 }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let depth = max((properties?[kCGImagePropertyDepth] as? NSNumber)?.doubleValue ?? 0, 8)
        return pixels * depth / 8 * (kind == "public.png" ? 4 : 8)
    }

    /// How many groups are in one another at the most.
    private static func depth(of layers: [Layer]) -> Int {
        layers.map { $0.group.map { 1 + depth(of: $0.layers) } ?? 0 }.max() ?? 0
    }

    // MARK: The picture kept in the file

    /// The picture of the front that DogTags keeps in the file, no longer than `longEdge` pixels; nil when there's none the shape of the
    /// card, or with `isEnough`, when it's smaller than that. DogTags keeps a PNG with 8 bits to a color, so nothing else is tried.
    func ownPreview(longEdge: Int, isEnough: Bool) -> CGImage? {
        guard let entry = archive.entry(BadgeFile.previewEntry), entry.uncompressedSize <= PreviewLimits.ownPreviewSize,
              entry.method == 0 || entry.uncompressedSize <= PreviewLimits.packedPicture, let bytes = try? archive.readInPlace(entry),
              let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetType(source) as String? == "public.png",
              CGImageSourceGetCount(source) > 0, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8 <= 8, let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              Self.isShaped(width, height, as: size), max(width, height) <= PreviewLimits.ownPreviewEdge, !isEnough || max(width, height) >= Double(longEdge) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longEdge,
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Whether a picture has a card's proportions, give or take the pixel each edge is rounded to.
    static func isShaped(_ width: Double, _ height: Double, as card: CGSize) -> Bool {
        guard width >= 1, height >= 1, card.width > 0, card.height > 0 else { return false }
        let scale = max(width, height) / max(card.width, card.height)
        return abs(card.width * scale - width) <= 1.5 && abs(card.height * scale - height) <= 1.5
    }
}

extension BadgeDesign {
    /// Puts a sample in place of each code that's to be signed, about as fine as the real one. The keys are DogTags' own and Finder never has
    /// them, and without one the card would show a mark for a code that can't be made. It isn't signed, and says it's a sample.
    mutating func useStandInCodes() {
        func standIn(_ layer: Layer) -> Layer {
            var layer = layer
            if var barcode = layer.barcode, barcode.signing != nil, barcode.symbology.canBeSigned, !barcode.value.isEmpty {
                let bytes = SignedCode.headerLength + SignedCode.signatureLength + (FieldTokens.tokens(in: barcode.value).isEmpty ? min(barcode.value.utf8.count, SignedCode.longestValue) : 6)
                // Three characters for two bytes, after "DT1:".
                barcode.value = String(String(repeating: "SAMPLE ", count: bytes * 3 / 14 + 2).prefix(4 + (bytes * 3 + 1) / 2))
                barcode.signing = nil
                layer.barcode = barcode
            } else if var group = layer.group {
                group.layers = group.layers.map(standIn)
                layer.group = group
            }
            return layer
        }
        for side in sides { self[side].layers = self[side].layers.map(standIn) }
    }
}
