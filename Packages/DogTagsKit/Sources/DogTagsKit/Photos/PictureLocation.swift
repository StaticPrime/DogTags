import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Where a photo was taken, which cameras and phones write into its file. A badge gets passed around, so pictures are kept
/// without it.
public enum PictureLocation {
    /// The picture file without its location. Everything else in it stays as it was, the picture included: it isn't
    /// compressed again. A file with no location comes back as it is, and so does one of a kind macOS can't write (WebP).
    public static func removed(from file: Data) -> Data {
        guard isKept(in: file) else { return file }
        // macOS leaves some of the tags it's told to drop in PNG and TIFF files. Those lose nothing by being written again.
        for clean in [copy, rewritten] {
            if let made = clean(file), !isKept(in: made) { return made }
        }
        return file
    }

    /// A copy of a picture file with the location's tags left out. Nil when macOS can't make one.
    private static func copy(_ file: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil), let type = CGImageSourceGetType(source),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil), let kept = CGImageMetadataCreateMutableCopy(metadata) else { return nil }
        for tag in locationTags(in: metadata) {
            guard let prefix = CGImageMetadataTagCopyPrefix(tag), let name = CGImageMetadataTagCopyName(tag) else { continue }
            CGImageMetadataRemoveTagWithPath(kept, nil, "\(prefix):\(name)" as CFString)
        }
        let copy = NSMutableData()
        // Asking just for the location to be left out loses which way up a JPEG goes, so all that's kept is given.
        guard let destination = CGImageDestinationCreateWithData(copy, type, CGImageSourceGetCount(source), nil),
              CGImageDestinationCopyImageSource(destination, source, [kCGImageDestinationMetadata: kept] as CFDictionary, nil) else { return nil }
        return copy as Data
    }

    /// A PNG or TIFF file written again without its location, dot for dot the same. Nil for other kinds.
    private static func rewritten(_ file: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil), let type = CGImageSourceGetType(source),
              [UTType.png, .tiff].contains(where: { $0.identifier == type as String }) else { return nil }
        let written = NSMutableData(), count = CGImageSourceGetCount(source)
        guard let destination = CGImageDestinationCreateWithData(written, type, count, nil) else { return nil }
        for index in 0..<count {
            CGImageDestinationAddImageFromSource(destination, source, index, [kCGImagePropertyGPSDictionary: kCFNull as Any] as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? written as Data : nil
    }

    /// Whether a picture file says where it was taken, in its Exif data or its XMP.
    public static func isKept(in file: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil), CGImageSourceGetCount(source) > 0 else { return false }
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let location = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !location.isEmpty { return true }
        return CGImageSourceCopyMetadataAtIndex(source, 0, nil).map { !locationTags(in: $0).isEmpty } ?? false
    }

    private static func locationTags(in metadata: CGImageMetadata) -> [CGImageMetadataTag] {
        (CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []).filter { (CGImageMetadataTagCopyName($0) as String?)?.hasPrefix("GPS") == true }
    }
}
