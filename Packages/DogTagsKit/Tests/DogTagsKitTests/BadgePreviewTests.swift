import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DogTagsKit

/// The pictures of a badge file that Finder shows. Everyone in them is invented.
struct BadgePreviewTests {
    typealias Bitmap = RenderProbe.Bitmap

    /// A blue card with a red patch in its top-left quarter.
    static func card(_ background: String = "#2050C0", orientation: Orientation = .landscape, back: CardSide? = nil) -> BadgeDesign {
        let patch = RenderProbe.rectangle(RGBAColor(hex: "#E02020")!, CGRect(x: 8, y: 8, width: 20, height: 14))
        return BadgeDesign(orientation: orientation, front: CardSide(background: .solid(RGBAColor(hex: background)!), layers: [patch]), back: back)
    }

    static func icon(_ file: Data, _ width: Double, _ height: Double? = nil) throws -> Bitmap {
        let image = try #require(BadgePreview.icon(of: file, fitting: CGSize(width: width, height: height ?? width)))
        return try #require(Bitmap(image, dpi: Double(image.width) / 85.6 * Units.millimetersPerInch))
    }

    /// A badge file with another picture of its front, or none.
    static func file(_ design: BadgeDesign, assets: AssetStore = AssetStore(), preview: Data?, more: [(String, Data)] = []) throws -> Data {
        try FormatTestFile.archive(FormatTestFile.entries(of: design, assets: assets) + more + (preview.map { [("preview.png", $0)] } ?? []))
    }

    // MARK: Icons

    @Test(arguments: [16.0, 32, 64, 128, 256, 512, 1024, 2048], [Orientation.landscape, .portrait])
    func iconsHaveTheCardsShapeAtEverySize(size: Double, orientation: Orientation) throws {
        let icon = try Self.icon(BadgeFile.write(Self.card(orientation: orientation), assets: AssetStore()), size)
        let long = max(icon.width, icon.height), short = min(icon.width, icon.height)
        #expect(long == Int(size))
        #expect(abs(Double(short) - size * 53.98 / 85.6) <= 0.5)
        #expect((icon.width > icon.height) == (orientation == .landscape))
        // Its corners are cut, its middle is the card's color, and the patch is where it goes.
        if size >= 64 { #expect(icon.pixel(0, 0).alpha < 60) }
        #expect(icon.pixel(icon.width * 3 / 4, icon.height * 3 / 4).isClose(to: RenderPixel(0x20, 0x50, 0xC0), tolerance: 6))
        #expect(icon.pixel(icon.width / 5, icon.height / 5).isClose(to: RenderPixel(0xE0, 0x20, 0x20), tolerance: 24))
    }

    @Test func iconsFitTheBox() throws {
        let file = try BadgeFile.write(Self.card(), assets: AssetStore())
        for (width, height) in [(512.0, 200.0), (200, 512), (100.5, 99.5), (3, 3)] {
            let icon = try Self.icon(file, width, height)
            #expect(Double(icon.width) <= width && Double(icon.height) <= height)
            #expect(Double(icon.width) >= width.rounded(.down) || Double(icon.height) >= height.rounded(.down))
        }
        for box in [CGSize.zero, CGSize(width: 0.5, height: 100), CGSize(width: Double.nan, height: 10), CGSize(width: Double.infinity, height: 10), CGSize(width: -5, height: 10)] {
            #expect(BadgePreview.icon(of: file, fitting: box) == nil)
        }
        // Asked for more than Finder ever shows, it's no larger than that.
        #expect(BadgePreview.icon(of: file, maxPixelSize: 1e9)?.width == 2048)
    }

    @Test func aWhiteCardHasAnEdge() throws {
        let icon = try Self.icon(BadgeFile.write(.blank(), assets: AssetStore()), 256)
        let middle = icon.height / 2
        for pixel in [icon.pixel(0, middle), icon.pixel(255, middle), icon.pixel(128, 0), icon.pixel(128, icon.height - 1)] {
            #expect(pixel.red < 225 && pixel.alpha == 255, "\(pixel)")
        }
        #expect(icon.pixel(2, middle) == .white)
        // On a black card too, it isn't lost on a dark window.
        let dark = try Self.icon(BadgeFile.write(Self.card("#000000"), assets: AssetStore()), 256)
        #expect(dark.pixel(0, middle).red > 40 && dark.pixel(3, middle).red < 5)
    }

    /// The picture in the file is shown when it's large enough, and nothing else in the file is needed for it.
    @Test func theFilesOwnPictureIsUsed() throws {
        let green = FormatTestFile.picture(width: 512, height: 323, red: 0, green: 0.8, blue: 0)
        let file = try Self.file(Self.card(), preview: green)
        func isOwn(_ size: Double) throws -> Bool { try Self.icon(file, size).pixel(Int(size) / 8, Int(size) / 8).isClose(to: RenderPixel(0, 204, 0), tolerance: 6) }
        #expect(try isOwn(64))
        #expect(try isOwn(512))
        // Past its size, the card is drawn: a small picture made larger is soft.
        #expect(try !isOwn(600))
    }

    @Test func aPictureThatIsntTheCardsShapeIsntUsed() throws {
        for (width, height) in [(512, 512), (323, 512), (512, 300)] {
            let green = FormatTestFile.picture(width: width, height: height, red: 0, green: 0.8, blue: 0)
            #expect(try Self.icon(Self.file(Self.card(), preview: green), 64).pixel(48, 30).isClose(to: RenderPixel(0x20, 0x50, 0xC0), tolerance: 6))
        }
        #expect(try Self.icon(Self.file(Self.card(), preview: Data("not a picture".utf8)), 64).pixel(48, 30).isClose(to: RenderPixel(0x20, 0x50, 0xC0), tolerance: 6))
        #expect(try Self.icon(Self.file(Self.card(), preview: nil), 64).pixel(48, 30).isClose(to: RenderPixel(0x20, 0x50, 0xC0), tolerance: 6))
    }

    @Test func theProportionsAreCheckedToThePixel() {
        let card = BadgeDesign.blank().size
        #expect(PreviewFile.isShaped(512, 323, as: card))
        #expect(PreviewFile.isShaped(16, 10, as: card))
        #expect(!PreviewFile.isShaped(323, 512, as: card))
        #expect(!PreviewFile.isShaped(512, 330, as: card))
        #expect(!PreviewFile.isShaped(0, 0, as: card))
        for template in BadgeTemplates.all {
            let image = CardRenderer.thumbnail(of: .front, in: template.design, assets: template.assets, maxPixelSize: BadgeFile.previewPixelSize)
            #expect(image.map { PreviewFile.isShaped(Double($0.width), Double($0.height), as: template.design.size) } == true, "\(template.name)")
        }
    }

    @Test func picturesInTheDesignAreDrawn() throws {
        var assets = AssetStore()
        let photo = assets.add(RenderProbe.pictureData(width: 60, height: 40, left: RGBAColor(hex: "#FF8000")!, right: RGBAColor(hex: "#008040")!), fileExtension: "png")
        let design = BadgeDesign(front: CardSide(layers: [FormatTestFile.imageLayer("Photo", photo, x: 0, y: 0, width: 85.6, height: 53.98)]))
        // Named by something else than what it is, as a damaged file can have it, it's still the picture that's drawn.
        for name in [photo.rawValue, "picture.png"] {
            var named = design
            named.front.layers[0].image?.asset = AssetID(rawValue: name)
            let file = try FormatTestFile.archive([("badge.json", JSONEncoder().encode(named)), ("assets/\(name)", assets[photo]!)])
            let icon = try Self.icon(file, 200)
            #expect(icon.at(20, 27).isClose(to: RenderPixel(0xFF, 0x80, 0), tolerance: 6))
            #expect(icon.at(65, 27).isClose(to: RenderPixel(0, 0x80, 0x40), tolerance: 6))
        }
    }

    // MARK: People

    /// A design with people in it looks the same as one without: fields show their names, and nobody's values or photo.
    @Test func nobodysDetailsAreShown() throws {
        var assets = AssetStore()
        let name = DataField(name: "Full Name"), photo = DataField(name: "Photo", kind: .picture)
        let picture = assets.add(RenderProbe.pictureData(width: 60, height: 80, left: .black, right: .black), fileExtension: "png")
        var record = BadgeRecord(values: [name.id: "Ana Silva"])
        record.pictures[photo.id] = RecordPicture(asset: picture, pixelWidth: 60, pixelHeight: 80)
        let layers = [Layer(name: "Name", content: .text(TextContent(string: "{Full Name}")), placement: Placement(x: 30, y: 10, width: 50, height: 12)),
                      Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo, field: photo.id)), placement: Placement(x: 5, y: 10, width: 20, height: 26))]
        let empty = BadgeDesign(front: CardSide(layers: layers), data: BadgeData(fields: [name, photo]))
        var full = empty
        full.data.records = [record]
        #expect(full.merged(with: record).front != full.front)
        for size in [100.0, 512, 700] {
            let one = try Self.icon(BadgeFile.write(empty, assets: AssetStore()), size), other = try Self.icon(BadgeFile.write(full, assets: assets), size)
            for y in stride(from: 0, to: one.height, by: 3) { for x in stride(from: 0, to: one.width, by: 3) where one.pixel(x, y) != other.pixel(x, y) {
                Issue.record("another color at \(x), \(y) of \(Int(size))")
                return
            } }
        }
        let read = try #require(PreviewFile(BadgeFile.write(full, assets: assets)))
        let shown = try #require(read.design(showing: [.front, .back]))
        #expect(shown.design.data.records.isEmpty && shown.design.data.source == nil && shown.assets.isEmpty)
        #expect(read.peopleCount == 1)
    }

    @Test func damagedRecordsDontMatter() throws {
        let file = try Self.file(Self.card(), preview: nil, more: [("records/records.json", Data("[[[".utf8)), ("records/history.json", Data([0, 1, 2]))])
        #expect(BadgePreview.icon(of: file, maxPixelSize: 128) != nil)
    }

    /// Finder hasn't got the keys, so a signed code is a sample as fine as the real one, that says what it is.
    @Test func signedCodesAreSamples() throws {
        let keyring = SigningKeyring(), key = keyring.makeKey(named: "Front Desk")
        var barcode = BarcodeContent(symbology: .qr, value: "000123", signing: CodeSigning(key: key.id, keyName: key.name))
        let place = Placement(x: 5, y: 5, width: 40, height: 40)
        var design = BadgeDesign(front: CardSide(layers: [RenderProbe.group([Layer(name: "Code", content: .barcode(barcode), placement: place)])]))
        let real = try barcode.encodedValue(with: keyring)
        design.useStandInCodes()
        let shown = try #require(design.front.allLayers.compactMap(\.barcode).first)
        #expect(shown.signing == nil && shown.value.hasPrefix("SAMPLE "))
        #expect(shown.value.utf8.count == real.utf8.count)
        #expect(try shown.symbol(with: SigningKeyring()).columns == barcode.symbol(with: keyring).columns)
        // One that can't be made at all still shows that it can't.
        barcode.value = ""
        design.front.layers = [Layer(name: "Code", content: .barcode(barcode), placement: place)]
        design.useStandInCodes()
        #expect(design.front.layers[0].barcode == barcode)
    }

    // MARK: The space bar

    @Test func bothSidesAreShown() throws {
        let back = CardSide(background: .solid(RGBAColor(hex: "#20A040")!))
        for orientation in Orientation.allCases {
            let design = Self.card(orientation: orientation, back: back)
            let layout = try #require(SidesLayout(card: design.size, sides: design.sides, peopleCount: 0, pixelsPerPoint: 2))
            let image = try #require(BadgePreview.sides(of: BadgeFile.write(design, assets: AssetStore())))
            let picture = try #require(Bitmap(image, dpi: 254))
            #expect(picture.width == layout.width && picture.height == layout.height)
            func middle(_ frame: CGRect) -> RenderPixel { picture.pixel(Int(frame.midX), picture.height - Int(frame.midY)) }
            #expect(middle(layout.cards[0].frame).isClose(to: RenderPixel(0x20, 0x50, 0xC0)))
            #expect(middle(layout.cards[1].frame).isClose(to: RenderPixel(0x20, 0xA0, 0x40)))
            // One above the other when they're wide, next to each other when they're tall, and never touching.
            let (front, behind) = (layout.cards[0].frame, layout.cards[1].frame)
            #expect(orientation == .landscape ? front.minY > behind.maxY && front.minX == behind.minX : front.maxX < behind.minX && front.minY == behind.minY)
            // Nothing is behind the cards, so the window's own color shows.
            #expect(picture.pixel(2, 2) == .clear)
            #expect(max(picture.width, picture.height) <= 2400)
        }
    }

    @Test func aCardWithNoBackIsAlone() throws {
        let image = try #require(BadgePreview.sides(of: BadgeFile.write(Self.card(), assets: AssetStore())))
        #expect(image.width == 1600 + 128 && image.height == 1009 + 128)
        #expect(BadgePreview.sides(of: Data("PK".utf8)) == nil)
        #expect(try BadgePreview.sides(of: BadgeFile.write(Self.card(), assets: AssetStore()), pixelsPerPoint: 0) == nil)
    }

    @Test(arguments: [CGSize(width: 85.6, height: 53.98), CGSize(width: 53.98, height: 85.6), CGSize(width: 60, height: 60), CGSize(width: 1000, height: 5), CGSize(width: 5, height: 1000)],
          [0, 1, 12_000])
    func everythingInThePictureHasItsRoom(card: CGSize, people: Int) throws {
        for sides in [[SideKind.front], [.front, .back]] {
            let layout = try #require(SidesLayout(card: card, sides: sides, peopleCount: people, pixelsPerPoint: 2))
            let whole = CGRect(x: 0, y: 0, width: layout.width, height: layout.height)
            #expect(max(layout.width, layout.height) <= 2402)
            #expect(layout.cards.map(\.side) == sides)
            #expect(layout.words.count == (sides.count == 2 ? 2 : 0) + (people > 0 ? 1 : 0))
            for (_, frame) in layout.cards { #expect(whole.insetBy(dx: 60, dy: 60).contains(frame) && frame == frame.integral) }
            for (index, words) in layout.words.enumerated() {
                let room = CGRect(x: words.1.x - 1, y: words.1.y - 13, width: 2, height: 26)
                #expect(whole.contains(room))
                for (_, frame) in layout.cards { #expect(!frame.intersects(room), "\(words.0)") }
                for other in layout.words.dropFirst(index + 1) { #expect(abs(other.1.y - words.1.y) >= 26 || abs(other.1.x - words.1.x) >= card.width) }
            }
        }
        #expect(SidesLayout(card: card, sides: [.front], peopleCount: 1, pixelsPerPoint: 2)?.words[0].0 == "1 person")
    }

    @Test func howManyPeopleIsWhatTheFileSays() throws {
        for (says, count) in [("{\"records\":125}", 125), ("{\"records\":-4}", 0), ("{\"records\":1e300}", 0), ("{\"records\":999999999}", 1_000_000), ("7", 0), ("{}", 0)] {
            let file = try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\":6,\"contents\":\(says)}".utf8))])
            #expect(PreviewFile(file)?.peopleCount == count, "\(says)")
        }
    }
}
