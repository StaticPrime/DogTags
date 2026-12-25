import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture ready to be kept in a record: upright, in sRGB, no larger than a badge needs, with nothing in it but the
/// picture (where and when a photo was taken aren't kept).
public struct ImportedPhoto: Hashable, Sendable {
    /// A JPEG, or a PNG for a picture with transparency.
    public var data: Data
    public var fileExtension: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The part to show, as fractions of its width and height.
    public var crop: Rect
    /// The name of the file it came from, if it came from one.
    public var name: String?

    public init(data: Data, fileExtension: String, pixelWidth: Int, pixelHeight: Int, crop: Rect = .unit, name: String? = nil) {
        self.data = data
        self.fileExtension = fileExtension
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.crop = crop
        self.name = name
    }

    public var size: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }

    /// The record's picture, once the bytes are kept as `asset`.
    public func picture(asset: AssetID, original: AssetID? = nil) -> RecordPicture {
        RecordPicture(asset: asset, pixelWidth: Double(pixelWidth), pixelHeight: Double(pixelHeight), crop: crop, original: original,
                      originalName: name)
    }
}

/// Why a picture couldn't be used, in words for the person.
public enum RecordPhotoError: LocalizedError, Hashable, Sendable {
    /// The file couldn't be opened or read.
    case unreadableFile
    /// The file is larger than any photo should be.
    case fileTooLarge
    /// It isn't a kind of picture DogTags reads.
    case notAPicture
    /// It says it's a picture, but can't be drawn.
    case damaged
    /// It has more pixels than any photo should.
    case tooManyPixels
    /// There's no writing to be found in a picture of a signature.
    case noInk
    /// Nothing stands out from the background.
    case noSubject
    /// This Mac couldn't tell the picture's background from the rest.
    case backgroundNotFound

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "The file couldn’t be read."
        case .fileTooLarge: "The file is too large to be a photo."
        case .notAPicture: "It isn’t a kind of picture DogTags can read."
        case .damaged: "The picture is damaged."
        case .tooManyPixels: "The picture has too many pixels."
        case .noInk: "No writing was found in the picture."
        case .noSubject: "Nothing stands out from the background."
        case .backgroundNotFound: "The background couldn’t be removed."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .unreadableFile: "Check that it’s still there and that you can open it, then try again."
        case .fileTooLarge, .tooManyPixels: "Save a smaller copy of the picture, and use that."
        case .notAPicture: "Choose a JPEG, PNG, HEIC, TIFF, GIF, BMP or WebP picture."
        case .damaged: "Try another copy of the picture."
        case .noInk: "Use a picture of dark writing on plain, light paper."
        case .noSubject: "Try a picture where the person is easier to tell from what’s behind them."
        case .backgroundNotFound: "Try again, or use another picture."
        }
    }
}

/// Pictures coming into records. Every photo and signature is made the same way: turned upright, converted to sRGB,
/// scaled down so its long edge is at most 1,200 pixels, and kept as a JPEG, or a PNG if any of it is transparent.
///
/// The pictures may be damaged or made to do harm, so nothing about them is taken on trust: sizes are checked before
/// anything is decoded, and ImageIO makes the small copy without ever holding the whole picture.
public enum RecordPhotoImport {
    /// The most pixels a record's picture has along its long edge: more than 300 dpi on the largest badge.
    public static let longEdge = 1200
    /// The most pixels a picture coming in can have: past the largest phones' and cameras' photos.
    public static let mostPixels = 250_000_000.0
    /// The largest file read, in bytes.
    public static let largestFile = 512 * 1024 * 1024
    static let jpegQuality = 0.9

    /// The kinds of file a record's picture can come from.
    public static let readableTypes: [UTType] = [.png, .jpeg, .heic, .heif, .tiff, .gif, .bmp, .webP]

    // MARK: One picture

    /// The picture in `data`, ready to keep. `crop` chooses the part to show, given the picture as it's kept. It's slow
    /// work: call it from `PictureWork.run`.
    public static func photo(from data: Data, name: String? = nil, crop: (CGImage) -> Rect = { _ in .unit }) throws -> ImportedPhoto {
        try photo(from: decode(data), name: name, crop: crop)
    }

    /// The picture in a file, ready to keep.
    public static func photo(from file: URL, crop: (CGImage) -> Rect = { _ in .unit }) throws -> ImportedPhoto {
        try photo(from: read(file), name: file.lastPathComponent, crop: crop)
    }

    /// A picture already decoded, ready to keep.
    public static func photo(from image: CGImage, name: String? = nil, crop: (CGImage) -> Rect = { _ in .unit }) throws -> ImportedPhoto {
        let picture = try normalized(image)
        guard let data = encode(picture.image, isTransparent: picture.isTransparent) else { throw RecordPhotoError.damaged }
        return ImportedPhoto(data: data, fileExtension: picture.isTransparent ? "png" : "jpg", pixelWidth: picture.image.width,
                             pixelHeight: picture.image.height, crop: crop(picture.image), name: name)
    }

    // MARK: Many pictures

    /// Reads many files, a few at a time, and gives back each as it's ready, with its place in `files`: they don't finish in
    /// order. Every file gives a photo or says why it couldn't. Stop listening, or cancel the task that is, and the rest
    /// aren't read.
    ///
    ///     for await (index, result) in RecordPhotoImport.photos(from: files) { … }
    public static func photos(from files: [URL], crop: @escaping @Sendable (CGImage) -> Rect = { _ in .unit })
        -> AsyncStream<(index: Int, result: Result<ImportedPhoto, RecordPhotoError>)> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    for (index, file) in files.enumerated() {
                        // As one finishes, the next starts.
                        if index >= PictureWork.parallelism { await group.next() }
                        guard !Task.isCancelled else { break }
                        group.addTask {
                            do {
                                let photo = try await PictureWork.run { try photo(from: file, crop: crop) }
                                continuation.yield((index, .success(photo)))
                            } catch is CancellationError {
                            } catch {
                                continuation.yield((index, .failure(error as? RecordPhotoError ?? .damaged)))
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Reading

    /// A file's bytes, if it's an ordinary file of a sensible size.
    public static func read(_ file: URL) throws -> Data {
        // Through any link to the file itself: a link has a size and kind of its own.
        let file = file.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else {
            throw RecordPhotoError.unreadableFile
        }
        let size = values.fileSize ?? 0
        guard size <= largestFile else { throw RecordPhotoError.fileTooLarge }
        // Photos are read into memory, so one that's changed meanwhile can't pull the bytes away; only a file far larger than a
        // photo is mapped instead.
        guard let data = try? Data(contentsOf: file, options: size > 64 * 1024 * 1024 ? .mappedIfSafe : []) else { throw RecordPhotoError.unreadableFile }
        return data
    }

    /// One very large picture is decoded at a time: a few kinds of file can't be scaled down as they're read.
    private static let largePictures = NSLock()

    /// The picture in some bytes, upright and at most `longEdge` pixels on its long edge.
    public static func decode(_ data: Data, longEdge: Int = longEdge) throws -> CGImage {
        guard data.count <= largestFile else { throw RecordPhotoError.fileTooLarge }
        // ImageIO opens PDFs too, but a page isn't a photo.
        guard !data.starts(with: Array("%PDF".utf8)),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) != nil, CGImageSourceGetCount(source) > 0 else { throw RecordPhotoError.notAPicture }
        let index = min(CGImageSourceGetPrimaryImageIndex(source), CGImageSourceGetCount(source) - 1)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width >= 1, height >= 1 else {
            throw RecordPhotoError.damaged
        }
        guard width * height <= mostPixels else { throw RecordPhotoError.tooManyPixels }
        let options: [CFString: Any] = [
            // From the picture itself: a preview kept inside a file can be of something else.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let isLarge = width * height > 50_000_000
        if isLarge { largePictures.lock() }
        defer { if isLarge { largePictures.unlock() } }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { throw RecordPhotoError.damaged }
        return image
    }

    // MARK: Making it ready

    /// The picture drawn in sRGB at 8 bits a color, at most `longEdge` pixels on its long edge, and whether any of it is
    /// transparent.
    static func normalized(_ image: CGImage) throws -> (image: CGImage, isTransparent: Bool) {
        let scale = min(1, Double(longEdge) / Double(max(image.width, image.height, 1)))
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        func draw(_ alpha: CGImageAlphaInfo) throws -> CGContext {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: RenderPaint.sRGB, bitmapInfo: alpha.rawValue) else { throw RecordPhotoError.damaged }
            let all = CGRect(x: 0, y: 0, width: width, height: height)
            if alpha == .noneSkipLast {
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(all)
            }
            context.interpolationQuality = .high
            context.draw(image, in: all)
            return context
        }
        if hasAlpha(image) {
            let context = try draw(.premultipliedLast)
            // Many opaque pictures (screenshots, for one) have an alpha channel with nothing in it.
            if PhotoPixels(context)?.contains(where: { $0.alpha < 250 }) == true {
                guard let result = context.makeImage() else { throw RecordPhotoError.damaged }
                return (result, true)
            }
        }
        guard let result = try draw(.noneSkipLast).makeImage() else { throw RecordPhotoError.damaged }
        return (result, false)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    /// A JPEG or PNG of a picture, with nothing about where it came from.
    static func encode(_ image: CGImage, isTransparent: Bool) -> Data? {
        let data = NSMutableData()
        let type = (isTransparent ? UTType.png : .jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// The pixels of an 8-bit RGBA bitmap, row by row from the top.
struct PhotoPixels {
    struct Pixel {
        var red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8
    }

    let width: Int
    let height: Int
    private let context: CGContext
    private let rowBytes: Int
    private let base: UnsafeMutablePointer<UInt8>

    init?(_ context: CGContext) {
        guard context.bitsPerPixel == 32, let data = context.data else { return nil }
        self.context = context
        width = context.width
        height = context.height
        rowBytes = context.bytesPerRow
        base = data.assumingMemoryBound(to: UInt8.self)
    }

    subscript(x: Int, y: Int) -> Pixel {
        get {
            let at = base + y * rowBytes + x * 4
            return Pixel(red: at[0], green: at[1], blue: at[2], alpha: at[3])
        }
        nonmutating set {
            let at = base + y * rowBytes + x * 4
            at[0] = newValue.red
            at[1] = newValue.green
            at[2] = newValue.blue
            at[3] = newValue.alpha
        }
    }

    func contains(where test: (Pixel) -> Bool) -> Bool {
        for y in 0..<height {
            for x in 0..<width where test(self[x, y]) { return true }
        }
        return false
    }
}
