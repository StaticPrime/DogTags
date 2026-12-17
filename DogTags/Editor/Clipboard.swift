import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// Layers copied in DogTags, with the pictures they show, so they paste into any badge: this one or another.
struct LayerClipboard: Codable {
    /// Back to front, placed in card millimeters.
    var layers: [Layer]
    /// The bytes of each picture the layers use, by asset id.
    var assets: [String: Data]
}

extension NSPasteboard.PasteboardType {
    /// DogTags' own: copied layers, as JSON (a `LayerClipboard`).
    static let dogTagsLayers = NSPasteboard.PasteboardType("com.pugglesoft.dogtags.layers")
}

/// Copying and pasting: DogTags' own layers, and pictures and text from other apps.
enum Clipboard {
    /// How far a duplicate, or a repeated paste, sits from what it came from, in millimeters (right and down).
    static let offsetStep = 2.0

    /// What a paste brings in.
    enum Contents {
        /// Layers copied in DogTags.
        case layers(LayerClipboard)
        /// Files, copied in the Finder.
        case files([URL])
        /// Pictures from another app: their bytes, and the extension they're kept with.
        case pictures([(data: Data, fileExtension: String)])
        /// Plain text.
        case text(String)
    }

    // MARK: Copying

    /// Puts layers on the pasteboard three ways: as DogTags' own, with the pictures they use; as a PNG of just those
    /// layers, for other apps; and as plain text when there's text among them.
    static func copy(_ layers: [Layer], assets: AssetStore, to pasteboard: NSPasteboard = .general) {
        guard !layers.isEmpty else { return }
        let used = layers.reduce(into: Set<AssetID>()) { $0.formUnion($1.assetIDs) }
        var files: [String: Data] = [:]
        for id in used { files[id.rawValue] = assets[id] }
        let item = NSPasteboardItem()
        if let data = try? JSONEncoder().encode(LayerClipboard(layers: layers, assets: files)) {
            item.setData(data, forType: .dogTagsLayers)
        }
        if let png = picture(of: layers, assets: assets) { item.setData(png, forType: .png) }
        let text = CardSide(layers: layers).allLayers.compactMap { $0.text?.string }.filter { !$0.isEmpty }
        if !text.isEmpty { item.setString(text.joined(separator: "\n"), forType: .string) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// A PNG of the layers on their own, cropped to the box around them (and a millimeter more, for outlines), at 300
    /// dots per inch, or less when the box is over about 35 cm, so the picture stays within `pictureMaxPixels` a side.
    static func picture(of layers: [Layer], assets: AssetStore) -> Data? {
        let box = layers.map(\.footprint).reduce(CGRect.null) { $0.union($1) }
        guard !box.isNull, !box.isInfinite else { return nil }
        let margin = 1.0
        let width = max(box.width, 0.5) + margin * 2, height = max(box.height, 0.5) + margin * 2
        let moved = layers.map { $0.translated(dx: margin - box.minX, dy: margin - box.minY) }
        let sheet = BadgeDesign(stock: .custom(width: width, height: height), orientation: width >= height ? .landscape : .portrait,
                                front: CardSide(background: .none, layers: moved))
        let dpi = min(300, pictureMaxPixels * Units.millimetersPerInch / max(width, height))
        return CardRenderer.pngData(of: .front, in: sheet, assets: assets, dpi: dpi,
                                    options: RenderOptions(drawsBackground: false, clipsToCard: false))
    }

    /// The most pixels the copied picture has on its longer side. Layers can sit far off the card, and at 300 dpi a
    /// selection a meter or more across would need a gigabyte or so.
    static let pictureMaxPixels = 4096.0

    // MARK: Pasting

    /// Whether the pasteboard holds something a paste can use. Only the kinds of data are looked at, not the data, so
    /// checking a menu item doesn't read what another app copied.
    static func canPaste(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let types = pasteboard.types else { return false }
        return types.contains { $0 == .dogTagsLayers || $0 == .fileURL || pictureExtension(for: $0) != nil || isText($0) }
    }

    /// What's on the pasteboard for a paste: DogTags' own layers first; then files, ahead of the icon and name the Finder
    /// puts beside them; then pictures or text, whichever the app that copied them lists first (or the other, when that
    /// can't be read).
    static func contents(of pasteboard: NSPasteboard = .general) -> Contents? {
        if let data = pasteboard.data(forType: .dogTagsLayers),
           let clipboard = try? JSONDecoder().decode(LayerClipboard.self, from: data) {
            return .layers(clipboard)
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return .files(urls)
        }
        let items = pasteboard.pasteboardItems ?? []
        var triedPictures = false, triedText = false
        for type in items.first?.types ?? [] {
            if !triedPictures, pictureExtension(for: type) != nil {
                triedPictures = true
                let pictures = items.compactMap(picture(in:))
                if !pictures.isEmpty { return .pictures(pictures) }
            } else if !triedText, isText(type) {
                triedText = true
                let text = items.compactMap(text(in:)).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return .text(text) }
            }
        }
        return nil
    }

    /// The layers copied in DogTags, ready to go into the design `controller` edits: their pictures kept in it, new ids
    /// throughout, and moved `offset` millimeters right and down. Layers that would then miss the card altogether
    /// (copied from a larger card, say) go to its middle instead.
    static func layers(from clipboard: LayerClipboard, into controller: DesignController, offset: Double) -> [Layer] {
        var renamed: [AssetID: AssetID] = [:]
        for (key, data) in clipboard.assets {
            let old = AssetID(rawValue: key)
            let new = controller.addAsset(data, fileExtension: old.fileExtension)
            if new != old { renamed[old] = new }
        }
        let copies = clipboard.layers.map { layer in
            var copy = layer.withNewIDs()
            if !renamed.isEmpty { copy = copy.withAssets(renamed) }
            return copy
        }
        // Centered, a repeated paste still steps `offset` from the one before.
        var dx = offset, dy = offset
        let box = copies.map(\.footprint).reduce(CGRect.null) { $0.union($1) }
        let card = controller.design.bounds
        if !box.isNull, !box.isInfinite, !box.offsetBy(dx: offset, dy: offset).intersects(card) {
            dx += card.midX - box.midX
            dy += card.midY - box.midY
        }
        return copies.map { $0.translated(dx: dx, dy: dy) }
    }

    /// The extension a picture of this pasteboard type is kept with, if it's a kind DogTags can draw.
    private static func pictureExtension(for type: NSPasteboard.PasteboardType) -> String? {
        guard let kind = UTType(type.rawValue), ImageImport.readableTypes.contains(where: { kind.conforms(to: $0) }) else { return nil }
        return kind.preferredFilenameExtension
    }

    /// Whether this pasteboard type is text a paste can read: plain text, RTF or RTFD.
    private static func isText(_ type: NSPasteboard.PasteboardType) -> Bool {
        guard let kind = UTType(type.rawValue) else { return false }
        return kind.conforms(to: .plainText) || kind.conforms(to: .rtf) || kind.conforms(to: .flatRTFD)
    }

    /// The first picture an item holds that DogTags can draw. TIFF and BMP pictures are kept as PNG, many times smaller.
    private static func picture(in item: NSPasteboardItem) -> (data: Data, fileExtension: String)? {
        for type in item.types {
            guard let fileExtension = pictureExtension(for: type), let data = item.data(forType: type) else { continue }
            if fileExtension == "tiff" || fileExtension == "tif" || fileExtension == "bmp" {
                if let png = pngData(from: data) { return (png, "png") }
            } else if ImageImport.pixelSize(of: data, fileExtension: fileExtension) != nil {
                return (data, fileExtension)
            }
        }
        return nil
    }

    /// A picture's largest image as a PNG, keeping its color profile and orientation.
    private static func pngData(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        func pixels(_ index: Int) -> Double {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return (properties?[kCGImagePropertyPixelWidth] as? Double ?? 0) * (properties?[kCGImagePropertyPixelHeight] as? Double ?? 0)
        }
        // The Finder's icons, for one, come in several sizes.
        let index = (0..<CGImageSourceGetCount(source)).max { pixels($0) < pixels($1) } ?? 0
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(destination, source, index, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let png = output as Data
        return ImageImport.pixelSize(of: png, fileExtension: "png") != nil ? png : nil
    }

    private static func text(in item: NSPasteboardItem) -> String? {
        if let string = item.string(forType: .string) { return string }
        if let data = item.data(forType: .rtf) { return NSAttributedString(rtf: data, documentAttributes: nil)?.string }
        if let data = item.data(forType: .rtfd) { return NSAttributedString(rtfd: data, documentAttributes: nil)?.string }
        return nil
    }

    // MARK: Where pastes go

    /// How often what's on the pasteboard has been pasted on each side of each badge, keyed by the pasteboard's change
    /// count, so copying something new starts over.
    private static var pastes: (changeCount: Int, counts: [String: Int]) = (-1, [:])

    private static func key(_ side: SideKind, _ documentID: UUID) -> String { "\(documentID.uuidString)/\(side.rawValue)" }

    /// How far a paste on this side of this badge moves, in millimeters right and down: nothing the first time, so it
    /// lands in place, then one more step each time the same thing is pasted there again.
    static func pasteOffset(on side: SideKind, of documentID: UUID, from pasteboard: NSPasteboard = .general) -> Double {
        guard pastes.changeCount == pasteboard.changeCount else { return 0 }
        return Double(pastes.counts[key(side, documentID)] ?? 0) * offsetStep
    }

    /// Counts a paste, so the next one of the same thing moves on.
    static func notePaste(on side: SideKind, of documentID: UUID, from pasteboard: NSPasteboard = .general) {
        if pastes.changeCount != pasteboard.changeCount { pastes = (pasteboard.changeCount, [:]) }
        pastes.counts[key(side, documentID), default: 0] += 1
    }
}

extension Layer {
    /// The layer with the pictures it uses (in groups too) swapped as `renamed` says.
    fileprivate func withAssets(_ renamed: [AssetID: AssetID]) -> Layer {
        var layer = self
        if var image = layer.image, let new = renamed[image.asset] {
            image.asset = new
            layer.image = image
        }
        if var group = layer.group {
            group.layers = group.layers.map { $0.withAssets(renamed) }
            layer.group = group
        }
        return layer
    }
}
