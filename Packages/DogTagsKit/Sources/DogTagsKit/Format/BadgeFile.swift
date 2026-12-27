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
    /// What's been printed from the badge.
    public var history: PrintHistory
    /// Whether the file has records, or a note of what's been printed, that couldn't be read or not all of them, or whether
    /// it's been cut short before them. The design opens without them, and saving it over the file would lose them for good,
    /// so the app opens such a badge as an untitled copy.
    public var isMissingRecords: Bool
    /// Whether a newer version of DogTags wrote the file (see `BadgeDesign.formatVersion`). The design opens with what this one
    /// knows, but saving it over the file would lose the rest for good, so the app opens it as an untitled copy too.
    public var isFromNewerVersion: Bool

    /// Makes the contents of a badge file.
    public init(design: BadgeDesign, assets: AssetStore, missingAssets: Set<AssetID> = [], history: PrintHistory = PrintHistory(),
                isMissingRecords: Bool = false, isFromNewerVersion: Bool = false) {
        self.design = design
        self.assets = assets
        self.missingAssets = missingAssets
        self.history = history
        self.isMissingRecords = isMissingRecords
        self.isFromNewerVersion = isFromNewerVersion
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
///   badge, so there's no `mimetype` entry. For a badge with records or a print history it also says how many there are, under
///   `contents`, so a file that has lost them is noticed.
/// - `assets/<asset id>`: each file in the design's `AssetStore`, named by its id (the SHA-256 of its bytes, then its
///   extension). Pictures that are compressed already (PNG, JPEG, HEIC…) are stored as they are; others are deflated
///   when that saves space. A picture whose name isn't the hash of its bytes is read under the name it should have,
///   and the layers showing it are changed to match.
/// - `records/records.json`: the badge's `BadgeRecord`s, in order, as a JSON object with `records`; the fields they have
///   values for are in `badge.json`, under `data`. Left out when there are none.
/// - `records/photos/<asset id>`: the records' photos and signatures, kept as `assets/` are. A picture a layer uses too is
///   in `assets/` only.
/// - `records/history.json`: what's been printed (`PrintHistory`). Left out when nothing has been.
/// - `preview.png`: the front, about 512 pixels on its long edge, a picture of the badge for anything that looks
///   inside the file. Optional.
///
/// Entries DogTags doesn't know are ignored, so later versions can add their own.
///
/// Reading is careful with damaged and hostile files. A file that isn't a ZIP archive, has no `badge.json`, or whose
/// `badge.json` isn't a JSON object with a `formatVersion`, is `notABadge`; a `badge.json` that can't be read (a wrong
/// checksum, broken compressed data, past the limits) is `damaged`. A picture that can't be read is left out and listed
/// in `missingAssets`, and the design still opens; so does one whose records or print history can't be read, with
/// `isMissingRecords` set. One from a newer version opens with what this one knows, and `isFromNewerVersion` set. The design's
/// numbers are kept to ranges far past anything a badge needs (`DecodingLimits`). An archive whose central directory is
/// missing or broken (a file cut short, say) is read from its local headers. `ZipLimits` caps the entry count, each entry's
/// size, the total size and the compression ratio, against zip bombs; writing keeps to the
/// same limits, so whatever DogTags saves it can open.
public enum BadgeFile {
    /// The file name extension, without the dot.
    public static let fileExtension = "dogtags"
    /// The badge's uniform type identifier, as the app's Info.plist declares it.
    public static let typeIdentifier = "com.pugglesoft.dogtags.badge"

    /// The entries' names.
    static let designEntry = "badge.json"
    static let assetFolder = "assets/"
    static let previewEntry = "preview.png"
    static let recordsEntry = "records/records.json"
    static let photoFolder = "records/photos/"
    static let historyEntry = "records/history.json"

    /// How long the preview's long edge is, in pixels.
    static let previewPixelSize: Double = 512
    /// The most `badge.json` may expand to: far more than any design needs, little enough to decode safely.
    static let designSizeLimit = 32 << 20
    /// The most the records, or the history, may expand to: hundreds of thousands of people.
    static let recordsSizeLimit = 128 << 20
    /// The most records, or prints, read from a file: more than have room in the size when there's anything in them.
    static let recordCountLimit = 1_000_000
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
        guard let version = try? JSONDecoder().decode(DesignVersionProbe.self, from: json) else { throw BadgeFileError.notABadge }
        var design: BadgeDesign
        do {
            design = try JSONDecoder.badge.decode(BadgeDesign.self, from: json)
        } catch {
            throw BadgeFileError.damaged("Its design can’t be read.")
        }

        var isMissingRecords = false, recordCount = 0
        if let entry = archive.entry(recordsEntry) {
            if entry.uncompressedSize <= recordsSizeLimit, let json = try? archive.read(entry),
               let file = try? JSONDecoder.badge.decode(RecordsFile.self, from: json) {
                var seen = Set<RecordID>()
                design.data.records = file.records.map { record in
                    // Records are found by their ids, so ones that share one (in a damaged file) each get their own.
                    var record = record
                    if !seen.insert(record.id).inserted {
                        record.id = UUID()
                        seen.insert(record.id)
                    }
                    return record
                }
                isMissingRecords = !file.isWhole
                recordCount = file.records.count
            } else {
                isMissingRecords = true
            }
        }
        var history = PrintHistory()
        if let entry = archive.entry(historyEntry) {
            if entry.uncompressedSize <= recordsSizeLimit, let json = try? archive.read(entry),
               let file = try? JSONDecoder.badge.decode(HistoryFile.self, from: json) {
                history.jobs = file.jobs
                if !file.isWhole { isMissingRecords = true }
            } else {
                isMissingRecords = true
            }
        }
        // An entry that's gone altogether, from a file cut short or with its list of entries damaged.
        if let contents = (try? JSONDecoder().decode(ContentsProbe.self, from: json))?.contents,
           recordCount < contents.records ?? 0 || history.jobs.count < contents.prints ?? 0 { isMissingRecords = true }

        // Only the pictures the design uses: anything else would be dropped at the next save anyway. Each is kept under
        // the hash of its bytes, whatever the file names it: pictures are told apart by their ids, so two files naming
        // different pictures alike would otherwise show one in place of the other.
        var files: [AssetID: Data] = [:]
        var renamed: [AssetID: AssetID] = [:]
        for id in design.assetIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let entry = archive.entry(assetFolder + id.rawValue) ?? archive.entry(photoFolder + id.rawValue), !entry.isDirectory,
                  let bytes = try? archive.read(entry) else { continue }
            let named = AssetStore.id(for: bytes, fileExtension: id.fileExtension)
            if named != id { renamed[id] = named }
            files[named] = bytes
        }
        if !renamed.isEmpty { design.renameAssets(renamed) }
        return BadgeFileContents(design: design, assets: AssetStore(files: files),
                                 missingAssets: design.assetIDs.subtracting(files.keys), history: history,
                                 isMissingRecords: isMissingRecords,
                                 isFromNewerVersion: version.formatVersion > Double(BadgeDesign.formatVersion))
    }

    /// What `records.json` holds. A record that can't be read is passed over, and noticed.
    private struct RecordsFile: Decodable {
        var records: [BadgeRecord] = []
        var isWhole = true

        private enum CodingKeys: String, CodingKey { case records }

        init(from decoder: Decoder) throws {
            isWhole = try decoder.container(keyedBy: CodingKeys.self).decodeAll(.records, into: &records)
        }
    }

    /// What `history.json` holds, read as the records are.
    private struct HistoryFile: Decodable {
        var jobs: [PrintJob] = []
        var isWhole = true

        private enum CodingKeys: String, CodingKey { case jobs }

        init(from decoder: Decoder) throws {
            isWhole = try decoder.container(keyedBy: CodingKeys.self).decodeAll(.jobs, into: &jobs)
        }
    }

    /// How many records and prints a file was written with.
    private struct Contents: Codable {
        var records: Int?
        var prints: Int?
    }

    private struct ContentsProbe: Decodable {
        var contents: Contents?
    }

    /// `badge.json`: the design's own JSON, and what's in the file besides.
    private struct DesignToWrite: Encodable {
        var design: BadgeDesign
        var contents: Contents?

        private enum CodingKeys: String, CodingKey { case contents }

        func encode(to encoder: Encoder) throws {
            try design.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(contents, forKey: .contents)
        }
    }

    private struct RecordsToWrite: Encodable {
        var records: [BadgeRecord]
    }

    /// What makes `badge.json` a badge's: a JSON object with a numeric `formatVersion`.
    private struct DesignVersionProbe: Decodable {
        var formatVersion: Double
    }

    // MARK: Writing

    /// The file for a design and the pictures it keeps. Throws `BadgeFileError.tooLarge` when it's past what DogTags
    /// would open again.
    public static func write(_ design: BadgeDesign, assets: AssetStore, history: PrintHistory = PrintHistory(),
                             includesPreview: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // A number that isn't one (a bug elsewhere) is written as a string rather than stopping the save; reading passes
        // over it for the value's default.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity",
                                                                      nan: "NaN")
        let recordCount = design.data.records.count, printCount = history.jobs.count
        guard recordCount <= recordCountLimit, printCount <= recordCountLimit else { throw BadgeFileError.tooLarge }
        let contents = recordCount + printCount == 0 ? nil
            : Contents(records: recordCount == 0 ? nil : recordCount, prints: printCount == 0 ? nil : printCount)
        let json = try encoder.encode(DesignToWrite(design: design, contents: contents))
        guard json.count <= designSizeLimit else { throw BadgeFileError.tooLarge }
        // Records are many and alike: without the line breaks, a large list is written and read much faster.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let records = design.data.records.isEmpty ? nil : try encoder.encode(RecordsToWrite(records: design.data.records))
        let printed = history.isEmpty ? nil : try encoder.encode(history)
        guard (records?.count ?? 0) <= recordsSizeLimit, (printed?.count ?? 0) <= recordsSizeLimit else { throw BadgeFileError.tooLarge }
        let layerAssets = design.layerAssetIDs, recordAssets = design.data.assetIDs
        do {
            var writer = ZipWriter()
            try writer.add(designEntry, json)
            for (id, bytes) in assets.files.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let folder = recordAssets.contains(id) && !layerAssets.contains(id) ? photoFolder : assetFolder
                try writer.add(folder + id.rawValue, bytes, compress: !compressedExtensions.contains(id.fileExtension))
            }
            if let records { try writer.add(recordsEntry, records) }
            if let printed { try writer.add(historyEntry, printed) }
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

private extension KeyedDecodingContainer {
    /// Reads an array's elements, passing over the ones that can't be read. Returns whether they all could. It stops at the most
    /// a file may have, and once a thousand can't be read: a damaged file can say there are millions, each slow to refuse.
    func decodeAll<Element: Decodable>(_ key: Key, into elements: inout [Element]) throws -> Bool {
        var list = try nestedUnkeyedContainer(forKey: key), unreadable = 0
        while !list.isAtEnd {
            guard elements.count < BadgeFile.recordCountLimit, unreadable < 1_000 else { return false }
            if let element = try list.decode(Lossy<Element>.self).value { elements.append(element) } else { unreadable += 1 }
        }
        return unreadable == 0
    }
}

private extension JSONDecoder {
    /// Reads dates as badge files write them.
    static var badge: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

private extension BadgeDesign {
    /// Points the picture layers, and the pass, using the ids in `renamed` at their new ids.
    mutating func renameAssets(_ renamed: [AssetID: AssetID]) {
        for side in sides {
            self[side].layers = self[side].layers.map { $0.renamingAssets(renamed) }
        }
        if let logo = pass?.logo { pass?.logo = renamed[logo] ?? logo }
        for index in data.records.indices {
            for (field, picture) in data.records[index].pictures {
                var picture = picture
                picture.asset = renamed[picture.asset] ?? picture.asset
                picture.original = picture.original.map { renamed[$0] ?? $0 }
                data.records[index].pictures[field] = picture
            }
        }
    }
}

private extension Layer {
    /// The layer, or each layer in the group, showing the new id of a picture in `renamed`.
    func renamingAssets(_ renamed: [AssetID: AssetID]) -> Layer {
        var layer = self
        if var image = layer.image, let id = renamed[image.asset] {
            image.asset = id
            layer.image = image
        } else if var group = layer.group {
            group.layers = group.layers.map { $0.renamingAssets(renamed) }
            layer.group = group
        }
        return layer
    }
}
