import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DogTagsKit

/// Designs, pictures and hand-built archives for the file-format tests.
enum FormatTestFile {
    /// A small picture of one color, drawn without fonts.
    static func picture(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat, type: UTType = .png) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1 - red, green: 1 - green, blue: 1 - blue, alpha: 1)
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func imageLayer(_ name: String, _ asset: AssetID, x: Double, y: Double, width: Double, height: Double) -> Layer {
        Layer(name: name, content: .image(ImageContent(asset: asset, pixelWidth: 64, pixelHeight: 48)),
              placement: Placement(x: x, y: y, width: width, height: height))
    }

    /// A two-sided design using three pictures (one inside a group), with text only on the back, so drawing the preview
    /// (the front) asks nothing of the font server.
    static func sample() -> (design: BadgeDesign, assets: AssetStore) {
        var assets = AssetStore()
        let photo = assets.add(picture(width: 64, height: 48, red: 0.2, green: 0.4, blue: 0.8), fileExtension: "png")
        let logo = assets.add(picture(width: 40, height: 40, red: 0.9, green: 0.5, blue: 0.1, type: .jpeg), fileExtension: "jpg")
        let art = assets.add(Data(String(repeating: "<svg xmlns=\"http://www.w3.org/2000/svg\"><rect/></svg>\n", count: 40).utf8),
                             fileExtension: "svg")
        let band = Layer(name: "Band", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(RGBAColor(hex: "#1F5FAD")!))),
                         placement: Placement(x: 0, y: 0, width: 85.6, height: 12))
        var group = Layer(name: "Pictures", content: .group(GroupContent(layers: [
            imageLayer("Logo", logo, x: 60, y: 2, width: 8, height: 8),
            imageLayer("Art", art, x: 70, y: 2, width: 8, height: 8),
        ])), placement: Placement(x: 0, y: 0, width: 1, height: 1))
        group.refreshGroupBounds()
        let front = CardSide(layers: [band, imageLayer("Photo", photo, x: 5, y: 16, width: 24, height: 30), group],
                             zones: [Zone(kind: .slotPunch)])
        let note = Layer(name: "Note", content: .text(TextContent(string: "If found, please return.")),
                         placement: Placement(x: 5, y: 30, width: 75, height: 8))
        let back = CardSide(background: .solid(RGBAColor(hex: "#F3F6FA")!), layers: [note], zones: [Zone(kind: .magneticStripe)])
        let stripe = MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}={Issued|yyyyMMdd}", track3: "007", coercivity: .low)
        return (BadgeDesign(front: front, back: back, guides: [Guide(axis: .vertical, position: 33)], stripe: stripe), assets)
    }

    /// An archive of exactly these entries.
    static func archive(_ entries: [(String, Data)], dataDescriptors: Bool = false, compressAll: Bool = false) throws -> Data {
        var writer = ZipWriter(limits: .testUnlimited)
        for (path, contents) in entries {
            try writer.add(path, contents, compress: compressAll || path.hasSuffix(".json"), dataDescriptor: dataDescriptors)
        }
        return try writer.finish()
    }

    /// The entries of a badge file, as `BadgeFile.write` lays them out.
    static func entries(of design: BadgeDesign, assets: AssetStore) throws -> [(String, Data)] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return [("badge.json", try encoder.encode(design))]
            + assets.files.sorted { $0.key.rawValue < $1.key.rawValue }.map { ("assets/\($0.key.rawValue)", $0.value) }
    }
}

struct FormatTests {
    @Test func designAndPicturesRoundTrip() throws {
        let (design, assets) = FormatTestFile.sample()
        let file = try BadgeFile.write(design, assets: assets)
        let contents = try BadgeFile.read(file)
        #expect(contents.design == design)
        #expect(contents.assets == assets)
        #expect(contents.missingAssets.isEmpty)
        #expect(contents.assets.files.count == 3)

        // The layout: the design first, then the pictures by id, then the preview.
        let archive = try ZipReader(data: file)
        let paths = archive.entries.map(\.path)
        #expect(paths.first == "badge.json")
        #expect(paths.last == "preview.png")
        #expect(Array(paths.dropFirst().dropLast()) == assets.files.keys.map { "assets/\($0.rawValue)" }.sorted())
        #expect(archive.entry("badge.json")?.method == 8)
        // Pictures compressed already are stored; the rest are deflated.
        for entry in archive.entries where entry.path.hasPrefix("assets/") {
            #expect(entry.method == (entry.path.hasSuffix(".svg") ? 8 : 0))
        }
        // The design is plain JSON with its format version.
        let json = try #require(try archive.read("badge.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["formatVersion"] as? Int == BadgeDesign.formatVersion)
    }

    @Test func colorsReadBackAsTheyWereMade() throws {
        // A new shape's gray, a gradient of colors between the 8-bit steps, a stop mixed from them, and a shadow.
        let gradient = Gradient(from: RGBAColor(red: 0.78, green: 0.86, blue: 0.95), to: .white, angle: 90)
        var shape = Layer(name: "Rectangle", content: .shape(ShapeContent(kind: .rectangle)),
                          placement: Placement(x: 5, y: 5, width: 20, height: 10))
        shape.shadow = Shadow(color: RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.45))
        let background = Layer(name: "Background", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(gradient))),
                               placement: Placement(x: 0, y: 0, width: 85.6, height: 53.98))
        let text = Layer(name: "Text", content: .text(TextContent(string: "Jane Doe", color: RGBAColor(red: 0.123, green: 0.456, blue: 0.789))),
                         placement: Placement(x: 5, y: 30, width: 60, height: 9))
        let design = BadgeDesign(front: CardSide(background: .solid(RGBAColor(white: 0.97)), layers: [background, shape, text]))
        let contents = try BadgeFile.read(try BadgeFile.write(design, assets: AssetStore(), includesPreview: false))
        #expect(contents.design == design)
    }

    @Test func previewIsTheFrontAt512Pixels() throws {
        let (design, assets) = FormatTestFile.sample()
        let archive = try ZipReader(data: try BadgeFile.write(design, assets: assets))
        let png = try #require(try archive.read("preview.png"))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(abs(image.width - 512) <= 1)
        #expect(abs(Double(image.height) - 512 * 53.98 / 85.6) <= 1)

        let portrait = BadgeDesign(stock: .eventBadge, orientation: .portrait)
        let tall = try #require(try ZipReader(data: try BadgeFile.write(portrait, assets: AssetStore())).read("preview.png"))
        let tallImage = try #require(CGImageSourceCreateWithData(tall as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(abs(tallImage.height - 512) <= 1)
        #expect(tallImage.width < tallImage.height)

        // Without a preview, there's no entry for it.
        let bare = try ZipReader(data: try BadgeFile.write(design, assets: assets, includesPreview: false))
        #expect(!bare.contains("preview.png"))
    }

    /// Damaged files either open or throw `notABadge` or `damaged`; they never crash. Whatever opens has its design
    /// intact (it's checksummed), and its pictures are each intact or listed as missing.
    @Test func damagedFilesNeverCrash() throws {
        let (design, assets) = FormatTestFile.sample()
        let original = try BadgeFile.write(design, assets: assets)
        var random = ZipTestRandom(seed: 2027)
        var opened = 0
        for iteration in 0..<500 {
            var damaged = original
            for _ in 0..<(1 + random.below(8)) {
                damaged[random.below(damaged.count)] = UInt8(truncatingIfNeeded: random.next())
            }
            if iteration % 4 == 0 { damaged = Data(damaged.prefix(random.below(damaged.count))) }
            do {
                let contents = try BadgeFile.read(damaged)
                opened += 1
                #expect(contents.design == design)
                for (id, bytes) in contents.assets.files { #expect(assets[id] == bytes) }
                #expect(contents.missingAssets.union(contents.assets.files.keys) == design.assetIDs)
                // What opens saves and opens again.
                let again = try BadgeFile.read(try BadgeFile.write(contents.design, assets: contents.assets, includesPreview: false))
                #expect(again.design == design)
            } catch let error as BadgeFileError {
                #expect(error != .tooLarge)
                #expect(!(error.errorDescription ?? "").isEmpty)
            }
        }
        // Most damage hits pictures or the preview, so most files still open.
        #expect(opened > 150)
    }

    @Test func filesCutShortOpenWithWhatSurvives() throws {
        let (design, assets) = FormatTestFile.sample()
        let file = try BadgeFile.write(design, assets: assets)
        let archive = try ZipReader(data: file)
        let json = try #require(archive.entry("badge.json"))
        let pictures = archive.entries.filter { $0.path.hasPrefix("assets/") }
        func dataStart(_ entry: ZipEntry) -> Int { entry.localHeaderOffset + 30 + entry.path.utf8.count }

        // Inside the first header: not recognizably anything.
        #expect(throws: BadgeFileError.notABadge) { try BadgeFile.read(Data(file.prefix(20))) }
        // Inside the design: damaged.
        let halfDesign = Data(file.prefix(dataStart(json) + json.compressedSize / 2))
        #expect(throws: BadgeFileError.damaged("Its design data is corrupt.")) { try BadgeFile.read(halfDesign) }
        // Just after the design: it opens with every picture missing.
        let designOnly = try BadgeFile.read(Data(file.prefix(dataStart(json) + json.compressedSize)))
        #expect(designOnly.design == design)
        #expect(designOnly.missingAssets == design.assetIDs)
        // Halfway through the second picture: the first is kept.
        let cut = Data(file.prefix(dataStart(pictures[1]) + pictures[1].compressedSize / 2))
        let partial = try BadgeFile.read(cut)
        let first = AssetID(rawValue: String(pictures[0].path.dropFirst("assets/".count)))
        #expect(partial.assets.files.keys.sorted { $0.rawValue < $1.rawValue } == [first])
        #expect(partial.missingAssets == design.assetIDs.subtracting([first]))
    }

    @Test func whatIsNotAZipArchiveIsNotABadge() throws {
        var random = ZipTestRandom(seed: 4)
        let bareJSON = try JSONEncoder().encode(BadgeDesign.blank())
        let samples: [Data] = [
            Data(), Data("PK".utf8), Data("A plain text file, long enough to look like something.".utf8), random.bytes(5000),
            FormatTestFile.picture(width: 8, height: 8, red: 1, green: 0, blue: 0), bareJSON,
        ]
        for sample in samples {
            #expect(throws: BadgeFileError.notABadge) { try BadgeFile.read(sample) }
        }
    }

    @Test func archivesWithoutABadgeDesignAreNotBadges() throws {
        var random = ZipTestRandom(seed: 8)
        // No badge.json at all.
        let other = try FormatTestFile.archive([("content.xml", Data("<document/>".utf8)), ("mimetype", Data("text/plain".utf8))])
        #expect(throws: BadgeFileError.notABadge) { try BadgeFile.read(other) }
        // A badge.json that isn't a JSON object with a numeric formatVersion.
        var designs = ["", "not json", "[]", "\"text\"", "42", "null", "{}", "{\"formatVersion\": \"1\"}",
                       "{\"formatVersion\": true}", "{\"formatVersion\": null}", "[{\"formatVersion\": 1}]",
                       "{\"front\": {\"layers\": []}, \"stock\": {\"id\": \"cr80\"}}", "{\"formatVersion\": 1"]
        for _ in 0..<60 { designs.append(Self.randomJSON(&random, depth: 0)) }
        for json in designs {
            let file = try FormatTestFile.archive([("badge.json", Data(json.utf8))])
            #expect(throws: BadgeFileError.notABadge, "\(json)") { try BadgeFile.read(file) }
        }
        // Random bytes in place of the design.
        for _ in 0..<20 {
            let file = try FormatTestFile.archive([("badge.json", random.bytes(1 + random.below(500)))])
            #expect(throws: BadgeFileError.notABadge) { try BadgeFile.read(file) }
        }
    }

    @Test func anyObjectWithAFormatVersionOpens() throws {
        // A newer version's design opens with what this one knows; one with nothing else is a blank card.
        let newer = try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\": 99, \"orientation\": \"portrait\", \"hologram\": 1}".utf8))])
        #expect(try BadgeFile.read(newer).design == .blank(orientation: .portrait))
        let bare = try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\": 1}".utf8))])
        #expect(try BadgeFile.read(bare).design == .blank())
    }

    /// A stripe that can't be read is none, and a track that can't is empty: the badge itself still opens.
    @Test func magneticStripesAreReadLeniently() throws {
        func stripe(_ json: String) throws -> MagneticStripe? {
            try BadgeFile.read(try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\": 3\(json)}".utf8))])).design.stripe
        }
        // Badges made before there were stripes have none, and saving one doesn't give it any.
        for none in ["", ", \"stripe\": null", ", \"stripe\": 7", ", \"stripe\": \"123\"", ", \"stripe\": [\"1\", \"2\"]"] {
            #expect(try stripe(none) == nil, "\(none)")
        }
        #expect(!String(decoding: try JSONEncoder().encode(BadgeDesign.blank()), as: UTF8.self).contains("stripe"))
        #expect(try stripe(", \"stripe\": {}") == MagneticStripe())
        #expect(try stripe(", \"stripe\": {\"track1\": 5, \"track2\": \"12\", \"track3\": null, \"track4\": \"9\", \"coercivity\": \"medium\"}") == MagneticStripe(track2: "12"))
        // Text no track can hold is kept as it is, to be put right.
        #expect(try stripe(", \"stripe\": {\"track2\": \"é\\u0000?\", \"coercivity\": \"low\"}") == MagneticStripe(track2: "é\u{0}?", coercivity: .low))
    }

    /// Duplicating and reverting a badge write it and read it back, as saving does.
    @Test func magneticStripesSurviveBeingSavedAgain() throws {
        var (design, assets) = FormatTestFile.sample()
        for _ in 0..<3 { design = try BadgeFile.read(try BadgeFile.write(design, assets: assets, includesPreview: false)).design }
        #expect(design.stripe == FormatTestFile.sample().design.stripe && design.stripe?.coercivity == .low)
        design.stripe = nil
        #expect(try BadgeFile.read(try BadgeFile.write(design, assets: assets, includesPreview: false)).design.stripe == nil)
    }

    @Test func anUnreadableDesignIsDamaged() throws {
        let (design, assets) = FormatTestFile.sample()
        let file = try BadgeFile.write(design, assets: assets, includesPreview: false)
        let archive = try ZipReader(data: file)
        let json = try #require(archive.entry("badge.json"))
        let directory = try #require(ZipTestArchive.centralDirectoryOffset(in: file))

        // A wrong checksum.
        var corrupted = file
        corrupted[json.localHeaderOffset + 30 + json.path.utf8.count + json.compressedSize / 2] ^= 0x55
        #expect(throws: BadgeFileError.damaged("Its design data is corrupt.")) { try BadgeFile.read(corrupted) }
        // Encrypted.
        var encrypted = file
        encrypted[directory + 8] |= 1
        #expect(throws: BadgeFileError.damaged("Its design is encrypted or compressed in a way DogTags can’t read.")) {
            try BadgeFile.read(encrypted)
        }
        // A size that's a lie.
        var lying = file
        lying.replaceSubrange((directory + 24)..<(directory + 28), with: [0x10, 0x00, 0x00, 0x00])
        #expect(throws: BadgeFileError.damaged("Its design data is corrupt.")) { try BadgeFile.read(lying) }
        // Bigger than a design can be.
        var huge = file
        huge.replaceSubrange((directory + 24)..<(directory + 28), with: [0x00, 0x00, 0x00, 0x7F])
        #expect(throws: BadgeFileError.damaged("Its design is larger than DogTags can open.")) { try BadgeFile.read(huge) }
    }

    @Test func missingAndDamagedPicturesAreListed() throws {
        let (design, assets) = FormatTestFile.sample()
        let ids = assets.files.keys.sorted { $0.rawValue < $1.rawValue }
        var entries = try FormatTestFile.entries(of: design, assets: assets)

        // A picture the file doesn't hold.
        let withoutFirst = entries.filter { $0.0 != "assets/\(ids[0].rawValue)" }
        let missing = try BadgeFile.read(try FormatTestFile.archive(withoutFirst))
        #expect(missing.design == design)
        #expect(missing.missingAssets == [ids[0]])
        #expect(missing.assets.files.count == 2)

        // A picture that fails its checksum (stored, so the damage reaches the bytes as they are).
        let file = try FormatTestFile.archive(entries)
        let damagedEntry = try #require(try ZipReader(data: file).entry("assets/\(ids[1].rawValue)"))
        var damaged = file
        damaged[damagedEntry.localHeaderOffset + 30 + damagedEntry.path.utf8.count + damagedEntry.compressedSize / 2] ^= 0xFF
        let checked = try BadgeFile.read(damaged)
        #expect(checked.missingAssets == [ids[1]])
        #expect(checked.assets[ids[0]] == assets[ids[0]])

        // A picture past the compression-ratio limit: three megabytes that deflate to almost nothing.
        let bomb = AssetID(rawValue: String(repeating: "0", count: 64) + ".bmp")
        var bombDesign = design
        bombDesign.front.layers.append(FormatTestFile.imageLayer("Bomb", bomb, x: 1, y: 1, width: 5, height: 5))
        entries = try FormatTestFile.entries(of: bombDesign, assets: assets) + [("assets/\(bomb.rawValue)", Data(count: 3_000_000))]
        let refused = try BadgeFile.read(try FormatTestFile.archive(entries, compressAll: true))
        #expect(refused.missingAssets == [bomb])
        #expect(refused.assets.files.count == 3)
    }

    @Test func extraEntriesAreIgnored() throws {
        let (design, assets) = FormatTestFile.sample()
        let stray = AssetID(rawValue: "f00d.png")
        let entries = [("mimetype", Data("application/octet-stream".utf8)), ("notes.txt", Data("Hello".utf8)),
                       ("records/records.json", Data("[]".utf8)), ("__MACOSX/._badge.json", Data(count: 82)), ("assets/", Data()),
                       ("assets/\(stray.rawValue)", Data([1, 2, 3]))]
            + (try FormatTestFile.entries(of: design, assets: assets)).reversed()
        let contents = try BadgeFile.read(try FormatTestFile.archive(entries))
        #expect(contents.design == design)
        #expect(contents.assets == assets)
        #expect(contents.missingAssets.isEmpty)
    }

    @Test func picturesAreKeptUnderTheHashOfTheirBytes() throws {
        let red = RenderProbe.pictureData(width: 8, height: 8, left: RGBAColor(red: 1, green: 0, blue: 0), right: RGBAColor(red: 1, green: 0, blue: 0))
        let blue = RenderProbe.pictureData(width: 8, height: 8, left: RGBAColor(red: 0, green: 0, blue: 1), right: RGBAColor(red: 0, green: 0, blue: 1))
        let redID = AssetStore.id(for: red, fileExtension: "png"), blueID = AssetStore.id(for: blue, fileExtension: "png")
        func file(naming name: String, _ bytes: Data, grouped: Bool = false) throws -> Data {
            let logo = FormatTestFile.imageLayer("Logo", AssetID(rawValue: name), x: 10, y: 10, width: 20, height: 20)
            let design = RenderProbe.design([grouped ? RenderProbe.group([logo]) : logo])
            return try FormatTestFile.archive(try FormatTestFile.entries(of: design, assets: AssetStore()) + [("assets/\(name)", bytes)])
        }
        // Two files from another program, each calling its own picture logo.png, and one naming its picture (in a group)
        // by another picture's hash.
        let first = try BadgeFile.read(try file(naming: "logo.png", red))
        let second = try BadgeFile.read(try file(naming: "logo.png", blue))
        let third = try BadgeFile.read(try file(naming: redID.rawValue, blue, grouped: true))
        #expect(Array(first.assets.files.keys) == [redID] && first.design.assetIDs == [redID])
        #expect(Array(second.assets.files.keys) == [blueID] && second.design.assetIDs == [blueID])
        #expect(Array(third.assets.files.keys) == [blueID] && third.design.assetIDs == [blueID])
        #expect(first.missingAssets.isEmpty && second.missingAssets.isEmpty && third.missingAssets.isEmpty)

        // Each draws its own picture, whichever was drawn before it.
        for (contents, color) in [(first, RenderPixel(255, 0, 0)), (second, RenderPixel(0, 0, 255)), (third, RenderPixel(0, 0, 255))] {
            let bitmap = try #require(RenderProbe.render(contents.design, assets: contents.assets))
            #expect(bitmap.at(20, 20).isClose(to: color))
        }
        // Saved, they're named by their hashes, so they open just the same.
        let again = try BadgeFile.read(try BadgeFile.write(third.design, assets: third.assets, includesPreview: false))
        #expect(again.design == third.design && again.assets == third.assets)
    }

    @Test func filesRezippedByOtherToolsOpen() throws {
        // Everything deflated, with sizes after the data, as streaming tools write.
        let (design, assets) = FormatTestFile.sample()
        let file = try FormatTestFile.archive(try FormatTestFile.entries(of: design, assets: assets), dataDescriptors: true,
                                              compressAll: true)
        let contents = try BadgeFile.read(file)
        #expect(contents.design == design)
        #expect(contents.assets == assets)
    }

    @Test func numbersThatArentNumbersDontStopASave() throws {
        var design = BadgeDesign.blank()
        design.front.layers = [Layer(name: "Odd", content: .shape(ShapeContent(kind: .ellipse)),
                                     placement: Placement(x: .nan, y: 4, width: .infinity, height: 6, rotation: -.infinity))]
        let contents = try BadgeFile.read(try BadgeFile.write(design, assets: AssetStore(), includesPreview: false))
        let placement = try #require(contents.design.front.layers.first?.placement)
        #expect(placement == Placement(x: 0, y: 4, width: 10, height: 6))
    }

    @Test func designsTooLargeToOpenAreNotSaved() throws {
        var design = BadgeDesign.blank()
        design.front.layers = [Layer(name: "Long", content: .text(TextContent(string: String(repeating: "x", count: 33 << 20))),
                                     placement: Placement(x: 0, y: 0, width: 10, height: 10))]
        #expect(throws: BadgeFileError.tooLarge) { try BadgeFile.write(design, assets: AssetStore(), includesPreview: false) }
    }

    /// A random JSON value with no top-level `formatVersion`.
    static func randomJSON(_ random: inout ZipTestRandom, depth: Int) -> String {
        let keys = ["front", "back", "stock", "layers", "version", "format", "formatversion", "x", "id"]
        switch random.below(depth > 2 ? 4 : 6) {
        case 0: return String(random.below(100_000) - 50_000)
        case 1: return "\"\(keys[random.below(keys.count)])\""
        case 2: return ["true", "false", "null"][random.below(3)]
        case 3: return String(Double(random.below(1000)) / 7)
        case 4: return "[" + (0..<random.below(4)).map { _ in randomJSON(&random, depth: depth + 1) }.joined(separator: ",") + "]"
        default:
            return "{" + (0..<random.below(4)).map { _ in "\"\(keys[random.below(keys.count)])\": \(randomJSON(&random, depth: depth + 1))" }
                .joined(separator: ",") + "}"
        }
    }
}
