import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DogTagsKit

@Suite("Pictures coming into records")
struct PhotoImportTests {
    @Test("Large pictures are scaled to 1,200 pixels and small ones keep their size")
    func size() throws {
        let large = try RecordPhotoImport.photo(from: PhotoProbe.file(PhotoProbe.picture(width: 3000, height: 2000), as: .jpeg), name: "Large.jpg")
        #expect(large.pixelWidth == 1200 && large.pixelHeight == 800)
        #expect(large.fileExtension == "jpg" && large.name == "Large.jpg" && large.crop == .unit)
        let small = try RecordPhotoImport.photo(from: PhotoProbe.file(PhotoProbe.picture(width: 40, height: 90), as: .png))
        #expect(small.pixelWidth == 40 && small.pixelHeight == 90)
        let sliver = try RecordPhotoImport.photo(from: PhotoProbe.file(PhotoProbe.picture(width: 5000, height: 1), as: .png))
        #expect(sliver.pixelWidth == 1200 && sliver.pixelHeight == 1)
        // What's kept reads back as what it says it is.
        let kept = try #require(CGImageSourceCreateWithData(large.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(kept.width == 1200 && kept.height == 800)
        #expect(kept.colorSpace?.name == CGColorSpace.sRGB)
    }

    /// The picture is red at its top left. Each orientation is written as a camera would, and read back upright.
    @Test("Every way of holding the camera comes in upright", arguments: 1...8)
    func orientation(_ orientation: Int) throws {
        let upright = PhotoProbe.picture(width: 120, height: 80)
        let stored = try PhotoProbe.turned(upright, forOrientation: orientation)
        #expect((stored.width == 80) == (orientation >= 5))
        let data = PhotoProbe.file(stored, as: .jpeg, properties: [kCGImagePropertyOrientation: orientation])
        let photo = try RecordPhotoImport.photo(from: data)
        #expect(photo.pixelWidth == 120 && photo.pixelHeight == 80)
        let image = try RecordPhotoImport.decode(photo.data)
        let corners = [(10, 10), (110, 10), (10, 70), (110, 70)].map { PhotoProbe.pixel(image, x: $0.0, y: $0.1) }
        #expect(corners[0].red > 200 && corners[0].green < 60 && corners[0].blue < 60)
        #expect(corners[1].green > 150 && corners[1].red < 80)
        #expect(corners[2].blue > 200 && corners[2].red < 60)
        #expect(corners[3].red > 200 && corners[3].green > 200 && corners[3].blue > 200)
    }

    @Test("Transparent pictures stay transparent, and opaque ones become JPEGs even with an alpha channel")
    func transparency() throws {
        let clear = PhotoProbe.draw(width: 100, height: 100, alpha: true) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fillEllipse(in: CGRect(x: 20, y: 20, width: 60, height: 60))
        }
        let photo = try RecordPhotoImport.photo(from: PhotoProbe.file(clear, as: .png))
        #expect(photo.fileExtension == "png")
        let image = try RecordPhotoImport.decode(photo.data)
        #expect(PhotoProbe.pixel(image, x: 2, y: 2).alpha == 0 && PhotoProbe.pixel(image, x: 50, y: 50).alpha == 255)
        let opaque = PhotoProbe.draw(width: 100, height: 100, alpha: true) { context in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        #expect(try RecordPhotoImport.photo(from: PhotoProbe.file(opaque, as: .png)).fileExtension == "jpg")
    }

    @Test("Wide-gamut and gray pictures are converted to sRGB")
    func colors() throws {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let wide = try #require(CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        wide.setFillColor(CGColor(srgbRed: 0.8, green: 0.4, blue: 0.2, alpha: 1))
        wide.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        let photo = try RecordPhotoImport.photo(from: PhotoProbe.file(try #require(wide.makeImage()), as: .png))
        let pixel = PhotoProbe.pixel(try RecordPhotoImport.decode(photo.data), x: 25, y: 25)
        #expect(abs(Int(pixel.red) - 204) <= 4 && abs(Int(pixel.green) - 102) <= 4 && abs(Int(pixel.blue) - 51) <= 4)

        let gray = try #require(CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        gray.setFillColor(gray: 0.5, alpha: 1)
        gray.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        let made = try RecordPhotoImport.photo(from: PhotoProbe.file(try #require(gray.makeImage()), as: .tiff))
        #expect(try RecordPhotoImport.decode(made.data).colorSpace?.model == .rgb)
    }

    /// A badge goes to other people; where its photos were taken doesn't.
    @Test("Where and when a photo was taken isn't kept")
    func metadata() throws {
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 45.25, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:24 10:00:00",
                                             kCGImagePropertyExifUserComment: "Ana Silva"],
        ]
        let data = PhotoProbe.file(PhotoProbe.picture(width: 200, height: 100), as: .jpeg, properties: properties)
        func kept(_ data: Data) -> [CFString: Any] {
            CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        }
        #expect(kept(data)[kCGImagePropertyGPSDictionary] != nil)
        let photo = try RecordPhotoImport.photo(from: data)
        #expect(kept(photo.data)[kCGImagePropertyGPSDictionary] == nil)
        let exif = kept(photo.data)[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] == nil && exif[kCGImagePropertyExifUserComment] == nil)
    }

    // MARK: Hostile files

    /// A small file can hold a picture that would take gigabytes to draw.
    @Test("An enormous picture is refused before it's decoded")
    func enormous() throws {
        func white(width: Int, height: Int) throws -> CGImage {
            let rowBytes = (width + 7) / 8
            let provider = try #require(CGDataProvider(data: Data(repeating: 0xFF, count: rowBytes * height) as CFData))
            return try #require(CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: rowBytes,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                                        shouldInterpolate: false, intent: .defaultIntent))
        }
        let enormous = PhotoProbe.file(try white(width: 25_000, height: 11_000), as: .png)
        #expect(!enormous.isEmpty && enormous.count < 1_000_000)
        #expect(throws: RecordPhotoError.tooManyPixels) { try RecordPhotoImport.decode(enormous) }
        // One that only says it is, with no picture after the header.
        for (width, height) in [(60_000, 60_000), (Int(Int32.max), Int(Int32.max)), (1_000_000, 300)] {
            #expect(throws: RecordPhotoError.self) { try RecordPhotoImport.decode(PhotoProbe.pngHeader(width: width, height: height)) }
        }
        // A large one a camera could take is fine.
        #expect(try RecordPhotoImport.decode(PhotoProbe.file(try white(width: 12_000, height: 9_000), as: .png)).width == 1200)
    }

    @Test("Files that aren't pictures say so")
    func notPictures() throws {
        for data in [Data(), Data("Full Name,Photo\nAna Silva,ana.jpg".utf8), Data("%PDF-1.7\n".utf8), Data(repeating: 0, count: 5000),
                     Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)] {
            #expect(throws: RecordPhotoError.notAPicture) { try RecordPhotoImport.photo(from: data) }
        }
        let folder = FileManager.default.temporaryDirectory
        #expect(throws: RecordPhotoError.unreadableFile) { try RecordPhotoImport.photo(from: folder) }
        #expect(throws: RecordPhotoError.unreadableFile) { try RecordPhotoImport.photo(from: folder.appendingPathComponent("missing.jpg")) }
        // It never ends, so it isn't an ordinary file.
        #expect(throws: RecordPhotoError.unreadableFile) { try RecordPhotoImport.photo(from: URL(fileURLWithPath: "/dev/zero")) }
        for error in [RecordPhotoError.unreadableFile, .fileTooLarge, .notAPicture, .damaged, .tooManyPixels, .noInk, .noSubject,
                      .backgroundNotFound] {
            #expect(error.errorDescription?.isEmpty == false && error.recoverySuggestion?.isEmpty == false)
        }
    }

    /// Whatever the damage, a picture comes in at a sensible size or an error does.
    @Test("Damaged pictures never do worse than fail", arguments: [UTType.jpeg, .png, .tiff, .gif, .heic, .bmp])
    func fuzz(_ type: UTType) throws {
        let whole = PhotoProbe.file(PhotoProbe.picture(width: 160, height: 120), as: type)
        #expect(!whole.isEmpty)
        var random = PhotoRandom(seed: 24)
        for round in 0..<120 {
            var data = whole
            if round % 3 == 0 { data = data.prefix(Int.random(in: 0..<whole.count, using: &random)) }
            for _ in 0..<Int.random(in: 1...12, using: &random) where !data.isEmpty {
                // Mostly in the header, where the sizes are.
                let end = Bool.random(using: &random) ? min(200, data.count) : data.count
                data[data.startIndex + Int.random(in: 0..<end, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            if let photo = try? RecordPhotoImport.photo(from: Data(data)) {
                #expect(max(photo.pixelWidth, photo.pixelHeight) <= RecordPhotoImport.longEdge && !photo.data.isEmpty)
            }
        }
    }

    // MARK: Many files

    @Test("Many files come back once each, whichever finishes first, with the bad ones explained")
    func manyFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoImportTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var files: [URL] = []
        for index in 0..<60 {
            let url = folder.appendingPathComponent("\(index).jpg")
            let data = index % 10 == 3 ? Data("not a picture".utf8) : PhotoProbe.file(PhotoProbe.picture(width: 100 + index, height: 80), as: .jpeg)
            try data.write(to: url)
            files.append(url)
        }
        files.append(folder.appendingPathComponent("missing.jpg"))
        let busy = Counter()
        var results: [Int: Result<ImportedPhoto, RecordPhotoError>] = [:]
        let crop: @Sendable (CGImage) -> Rect = { image in
            busy.enter()
            Thread.sleep(forTimeInterval: 0.002)
            busy.leave()
            return Rect(x: 0, y: 0, width: 0.5, height: 1)
        }
        for await (index, result) in RecordPhotoImport.photos(from: files, crop: crop) {
            #expect(results[index] == nil)
            results[index] = result
        }
        #expect(results.count == files.count)
        #expect(busy.most <= PictureWork.parallelism)
        for index in 0..<60 {
            if index % 10 == 3 {
                #expect(results[index] == .failure(.notAPicture))
            } else {
                let photo = try #require(try results[index]?.get())
                #expect(photo.pixelWidth == 100 + index && photo.name == "\(index).jpg" && photo.crop.width == 0.5)
            }
        }
        #expect(results[60] == .failure(.unreadableFile))
        for await _ in RecordPhotoImport.photos(from: []) { Issue.record("There were no files") }
    }

    @Test("Once nobody's listening, the rest of the files aren't read")
    func canceling() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoImportTests-\(UUID().uuidString).png")
        try PhotoProbe.file(PhotoProbe.picture(width: 50, height: 50), as: .png).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // The first three finish; the ones after them wait for the gate, which opens once nobody's listening.
        let read = Counter(), gate = DispatchGroup()
        gate.enter()
        let crop: @Sendable (CGImage) -> Rect = { _ in
            if read.enter() > 3 { gate.wait() }
            return .unit
        }
        func hearThree() async {
            var heard = 0
            for await _ in RecordPhotoImport.photos(from: Array(repeating: file, count: 400), crop: crop) {
                heard += 1
                if heard == 3 { return }
            }
        }
        await hearThree()
        gate.leave()
        // Time for the rest to be read, if they were going to be.
        try await Task.sleep(for: .milliseconds(500))
        #expect(read.total <= 3 + PictureWork.parallelism)
    }

    @Test("A record's picture says what was kept")
    func recordPicture() {
        let photo = ImportedPhoto(data: Data([1]), fileExtension: "png", pixelWidth: 300, pixelHeight: 400, crop: Rect(x: 0.1, y: 0, width: 0.8, height: 0.8),
                                  name: "ana.png")
        let asset = AssetStore.id(for: photo.data, fileExtension: photo.fileExtension), first = AssetID(rawValue: "first.jpg")
        let picture = photo.picture(asset: asset, original: first)
        #expect(picture == RecordPicture(asset: asset, pixelWidth: 300, pixelHeight: 400, crop: photo.crop, original: first, originalName: "ana.png"))
    }
}

/// How many threads are in a piece of work at once, and how many have been in all.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var now = 0
    private var highest = 0
    private var entered = 0

    var most: Int { lock.withLock { highest } }
    var total: Int { lock.withLock { entered } }

    /// Returns how many have entered, with this one.
    @discardableResult
    func enter() -> Int {
        lock.withLock {
            now += 1
            entered += 1
            highest = max(highest, now)
            return entered
        }
    }

    func leave() { lock.withLock { now -= 1 } }
}

/// The same "random" numbers every time.
private struct PhotoRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Made-up pictures for these tests, and looks at their pixels.
enum PhotoProbe {
    /// Red, green, blue and white quarters: red at the top left, green beside it, blue under it.
    static func picture(width: Int, height: Int) -> CGImage {
        draw(width: width, height: height, alpha: false) { context in
            let w = CGFloat(width) / 2, h = CGFloat(height) / 2
            for (x, y, color) in [(0, h, (1, 0, 0)), (w, h, (0, 0.8, 0)), (0, 0, (0, 0, 1)), (w, 0, (1, 1, 1))] as [(CGFloat, CGFloat, (CGFloat, CGFloat, CGFloat))] {
                context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: w, height: h))
            }
        }
    }

    static func draw(width: Int, height: Int, alpha: Bool, _ draw: (CGContext) -> Void) -> CGImage {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                bitmapInfo: info.rawValue)!
        draw(context)
        return context.makeImage()!
    }

    /// The picture as a camera held some way stores it, so that turning it as the orientation says makes it upright.
    static func turned(_ image: CGImage, forOrientation orientation: Int) throws -> CGImage {
        // ImageIO turns a picture the way its orientation says; the way back is the inverse orientation.
        let inverse = [1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 6: 8, 7: 7, 8: 6][orientation]!
        let data = file(image, as: .png, properties: [kCGImagePropertyOrientation: inverse])
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 1000] as CFDictionary
        return try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, options))
    }

    static func file(_ image: CGImage, as type: UTType, properties: [CFString: Any] = [:]) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    static func pixel(_ image: CGImage, x: Int, y: Int) -> PhotoPixels.Pixel {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return PhotoPixels(context)![x, y]
    }

    /// The start of a PNG of this size, with no picture after it.
    static func pngHeader(width: Int, height: Int) -> Data {
        func bytes(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - 8 * $0)) } }
        func crc(_ data: [UInt8]) -> UInt32 {
            ~data.reduce(UInt32.max) { crc, byte in
                (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
            }
        }
        func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
            let body = Array(type.utf8) + data
            return bytes(UInt32(data.count)) + body + bytes(crc(body))
        }
        let header = bytes(UInt32(clamping: width)) + bytes(UInt32(clamping: height)) + [8, 2, 0, 0, 0]
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + chunk("IHDR", header) + chunk("IDAT", [0x78, 0x9C, 0x03, 0, 0, 0, 0, 1])
            + chunk("IEND", []))
    }
}
