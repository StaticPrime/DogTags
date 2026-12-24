import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// Pictures coming into a design, from a dropped file, Insert ▸ Image…, a paste or a replacement.
enum ImageImport {
    /// The kinds of file that can be placed as pictures.
    static let readableTypes: [UTType] = [.png, .jpeg, .heic, .heif, .tiff, .gif, .bmp, .webP, .pdf]

    /// The picture's own size: in pixels, or for a PDF its first page in points. Nil if it isn't a picture DogTags can
    /// draw.
    static func pixelSize(of data: Data, fileExtension: String) -> CGSize? {
        if fileExtension.lowercased() == "pdf" {
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                  let page = document.page(at: 1) else { return nil }
            let box = page.getBoxRect(.cropBox)
            // A page with no area has nothing to draw, and no proportions to place it by.
            guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
            let turned = page.rotationAngle % 180 != 0
            return turned ? CGSize(width: box.height, height: box.width) : box.size
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        // Photos taken on their side say so; their width and height swap when drawn upright.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// An image layer for a picture, its bytes kept in the design, sized to sit well on the card (at most about two
    /// thirds of it, keeping its proportions) and centered on `center` (the card's middle by default). Nil if the bytes
    /// aren't a picture DogTags can draw. The layer isn't added: pass it to `DesignController.insert`.
    static func makeLayer(from data: Data, fileExtension: String, name: String, in controller: DesignController,
                          center: CGPoint? = nil) -> Layer? {
        guard let size = pixelSize(of: data, fileExtension: fileExtension) else { return nil }
        let asset = controller.addAsset(PictureLocation.removed(from: data), fileExtension: fileExtension)
        let card = controller.design.size
        let scale = min(card.width * 0.66 / size.width, card.height * 0.66 / size.height)
        let width = size.width * scale, height = size.height * scale
        let middle = center ?? CGPoint(x: card.width / 2, y: card.height / 2)
        let content = ImageContent(asset: asset, pixelWidth: size.width, pixelHeight: size.height, originalName: name)
        return Layer(name: name, content: .image(content),
                     placement: Placement(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height))
    }

    /// The bytes and extension of a picture file, if it's one DogTags can draw. Where a photo was taken is left out.
    static func read(_ url: URL) -> (data: Data, fileExtension: String)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let ext = fileExtension(for: data, named: url.pathExtension)
        guard pixelSize(of: data, fileExtension: ext) != nil else { return nil }
        return (PictureLocation.removed(from: data), ext)
    }

    /// The extension a picture's bytes are kept under: the file's own when it names a kind of picture DogTags reads,
    /// and otherwise what the bytes turn out to be (a file promised by another app may have no extension, or a
    /// misleading one).
    private static func fileExtension(for data: Data, named name: String) -> String {
        let named = name.lowercased()
        if let type = UTType(filenameExtension: named), readableTypes.contains(where: { type.conforms(to: $0) }) { return named }
        if data.starts(with: Array("%PDF".utf8)) { return "pdf" }
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let identifier = CGImageSourceGetType(source),
           let found = UTType(identifier as String)?.preferredFilenameExtension {
            return found
        }
        return named.isEmpty ? "png" : named
    }
}
