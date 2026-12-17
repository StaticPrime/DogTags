import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct ModelTests {
    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    private func sampleDesign() -> BadgeDesign {
        let name = Layer(name: "Name", content: .text(TextContent(string: "Avery Quinn", font: .bold.withSize(14))),
                         placement: Placement(x: 5, y: 30, width: 75, height: 8))
        let bar = Layer(name: "Bar", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: .black, to: .white)))),
                        placement: Placement(x: 0, y: 0, width: 85.6, height: 12), opacity: 0.5, blendMode: .multiply)
        let photo = Layer(name: "Photo", content: .image(ImageContent(asset: AssetID(rawValue: "abc.png"), pixelWidth: 600, pixelHeight: 800)),
                          placement: Placement(x: 5, y: 5, width: 20, height: 26, rotation: 15))
        var group = Layer(name: "Group", content: .group(GroupContent(layers: [bar, photo])), placement: Placement(x: 0, y: 0, width: 1, height: 1))
        group.refreshGroupBounds()
        return BadgeDesign(front: CardSide(layers: [group, name], zones: [Zone(kind: .contactChip)]),
                           back: CardSide(background: .solid(RGBAColor(hex: "#1F6FEB")!)),
                           guides: [Guide(axis: .vertical, position: 42.8)])
    }

    @Test func designRoundTrips() throws {
        let design = sampleDesign()
        #expect(try roundTrip(design) == design)
    }

    @Test func unreadableLayersAreSkipped() throws {
        let json = """
        {"formatVersion": 99, "front": {"layers": [
            {"name": "Future", "content": {"type": "hologram3D"}, "placement": {"x": 0, "y": 0, "width": 1, "height": 1}},
            {"name": "Kept", "content": {"type": "shape", "shape": {"kind": "ellipse"}}, "placement": {"x": 1, "y": 2, "width": 3, "height": 4}}
        ]}, "orientation": "sideways"}
        """
        let design = try JSONDecoder().decode(BadgeDesign.self, from: Data(json.utf8))
        #expect(design.front.layers.map(\.name) == ["Kept"])
        #expect(design.orientation == .landscape)
        #expect(design.stock == .cr80)
    }

    @Test func layersSharingAnIDGetTheirOwn() throws {
        // A damaged file can give layers on either side, and in groups, the same id.
        let id = UUID()
        func layer(_ name: String, x: Int) -> String {
            #"{"id": "\#(id.uuidString)", "name": "\#(name)", "content": {"type": "shape", "shape": {"kind": "rectangle"}}, "#
                + #""placement": {"x": \#(x), "y": 0, "width": 10, "height": 10}}"#
        }
        let json = """
        {"formatVersion": 1, "front": {"layers": [\(layer("First", x: 0)), \(layer("Second", x: 40)),
            {"name": "Group", "content": {"type": "group", "group": {"layers": [\(layer("Third", x: 20))]}},
             "placement": {"x": 20, "y": 0, "width": 10, "height": 10}}]},
         "back": {"layers": [\(layer("Fourth", x: 60))]}}
        """
        var design = try JSONDecoder().decode(BadgeDesign.self, from: Data(json.utf8))
        let all = design.front.allLayers + design.back!.allLayers
        #expect(all.map(\.name) == ["First", "Second", "Group", "Third", "Fourth"])
        #expect(Set(all.map(\.id)).count == 5)
        #expect(design.front.layers[0].id == id)

        // So grouping two of them keeps both.
        let group = design.front.groupLayers([design.front.layers[0].id, design.front.layers[1].id])
        #expect(design.front.layer(id: try #require(group))?.children.map(\.name) == ["First", "Second"])
        #expect(design.front.allLayers.count == 5)
    }

    @Test func numbersFromFilesStayInRangesNoBadgeGoesNear() throws {
        // A damaged file can hold numbers as large as 1e308 anywhere.
        let json = """
        {"formatVersion": 1,
         "stock": {"id": "custom", "width": 1e300, "height": 1e300, "cornerRadius": 1e300},
         "margins": {"bleed": 1e300, "safe": -1e300},
         "guides": [{"axis": "vertical", "position": -1e300}],
         "front": {
          "zones": [{"kind": "signaturePanel", "frame": {"x": -1e300, "y": 1e300, "width": 1e300, "height": -1e300}}],
          "layers": [
           {"name": "Shape", "placement": {"x": 1e300, "y": -1e300, "width": 1e300, "height": -1e300, "rotation": 1e300},
            "shadow": {"offsetX": 1e300, "offsetY": -1e300, "blur": 1e300},
            "content": {"type": "shape", "shape": {"kind": "roundedRectangle", "cornerRadius": 1e300, "stroke": {"width": 1e300},
             "fill": {"type": "radial", "gradient": {"angle": -1e300, "centerX": 1e300, "centerY": -1e300,
              "stops": [{"color": "#FF0000", "location": -1e300}, {"color": "#0000FF", "location": 1e300}]}}}}},
           {"name": "Text", "placement": {"x": 0, "y": 0, "width": 10, "height": 10, "rotation": -450},
            "content": {"type": "text", "text": {"string": "Hi", "font": {"size": 1e300}, "minimumFontSize": -1e300,
             "lineSpacing": 1e300, "letterSpacing": -1e300, "outline": {"width": -1e300}}}},
           {"name": "Picture", "placement": {"x": 0, "y": 0, "width": 10, "height": 10, "rotation": 720.5},
            "content": {"type": "image", "image": {"asset": "0.png", "pixelWidth": 1e300, "pixelHeight": -1e300,
             "maskCornerRadius": 1e300, "crop": {"x": -1e300, "y": 1e300, "width": 1e300, "height": -1e300}}}}]}}
        """
        let design = try JSONDecoder().decode(BadgeDesign.self, from: Data(json.utf8))
        #expect(design.stock.width == 100_000 && design.stock.height == 100_000 && design.stock.cornerRadius == 100_000)
        #expect(design.margins == CardMargins(bleed: 100_000, safe: 0))
        #expect(design.guides.map(\.position) == [-100_000])
        #expect(design.front.zones.first?.frame == Rect(x: -100_000, y: 100_000, width: 100_000, height: 0))

        let layers = design.front.layers
        #expect(layers.map(\.name) == ["Shape", "Text", "Picture"])
        let placement = layers[0].placement
        #expect(placement.x == 100_000 && placement.y == -100_000 && placement.width == 100_000 && placement.height == 0)
        // Angles keep where they point, within a turn: what the app counts in eighths of a turn stays small.
        #expect(abs(placement.rotation) < 360)
        #expect(layers[1].placement.rotation == -90 && layers[2].placement.rotation == 0.5)
        let shadow = try #require(layers[0].shadow)
        #expect(shadow.offsetX == 10_000 && shadow.offsetY == -10_000 && shadow.blur == 10_000)
        let shape = try #require(layers[0].shape)
        #expect(shape.cornerRadius == 100_000 && shape.stroke?.width == 10_000)
        let gradient = try #require(shape.fill.gradient)
        #expect(abs(gradient.angle) < 360 && gradient.centerX == 1 && gradient.centerY == 0)
        #expect(gradient.stops.map(\.location) == [0, 1])

        let text = try #require(layers[1].text)
        #expect(text.font.size == 10_000 && text.minimumFontSize == 1)
        #expect(text.lineSpacing == 100 && text.letterSpacing == -10_000 && text.outline?.width == 0)
        let picture = try #require(layers[2].image)
        #expect(picture.pixelWidth == 1_000_000_000 && picture.pixelHeight == 0 && picture.maskCornerRadius == 100_000)
        #expect(picture.crop == Rect(x: 0, y: 1, width: 1, height: 0))
    }

    @Test func numbersInRangeReadBackExactly() throws {
        // Everything at the ends of its range (or past anything the app lets a person make) reads back as it was.
        let stops = [GradientStop(color: .white, location: 0), GradientStop(color: .black, location: 0.37), GradientStop(color: .white, location: 1)]
        let shape = ShapeContent(kind: .star, fill: .radialGradient(Gradient(stops: stops, angle: -359.5, centerX: 0, centerY: 1)),
                                 stroke: Stroke(color: .black, width: 0), cornerRadius: 100_000)
        let text = TextContent(string: "Edge", font: .default.withSize(10_000), minimumFontSize: 1, lineSpacing: 100,
                               letterSpacing: -10_000, outline: Stroke(color: .black, width: 10_000))
        let picture = ImageContent(asset: AssetID(rawValue: "0.png"), pixelWidth: 1_000_000_000, pixelHeight: 0.5,
                                   crop: Rect(x: 0.25, y: 0, width: 0.5, height: 1), maskCornerRadius: 0)
        var design = BadgeDesign(stock: .custom(width: 100_000, height: 1, cornerRadius: 100_000),
                                 guides: [Guide(axis: .horizontal, position: -100_000)], margins: CardMargins(bleed: 100_000, safe: 0))
        design.front.zones = [Zone(kind: .holoPatch, frame: Rect(x: 100_000, y: -100_000, width: 0, height: 100_000))]
        design.front.layers = [
            Layer(name: "Shape", content: .shape(shape), placement: Placement(x: -100_000, y: 100_000, width: 100_000, height: 0),
                  shadow: Shadow(offsetX: 10_000, offsetY: -10_000, blur: 0)),
            Layer(name: "Text", content: .text(text), placement: Placement(x: 0.001, y: -0.001, width: 0.5, height: 7, rotation: -359.999)),
            Layer(name: "Picture", content: .image(picture), placement: Placement(x: 1, y: 2, width: 3, height: 4, rotation: 359.999)),
        ]
        #expect(try roundTrip(design) == design)
    }

    @Test func standardStocksGoByTheirCurrentNames() throws {
        // A badge saved when the ID-3 size had another name shows the one it has now.
        let saved = #"{"id": "id3", "name": "ID-3 (Passport Page)", "width": 125, "height": 88, "cornerRadius": 3.18}"#
        let stock = try JSONDecoder().decode(CardStock.self, from: Data(saved.utf8))
        #expect(stock == .id3 && stock.name == "ID-3 (125 × 88 mm)")
        // A size someone typed in keeps the name it was saved with.
        let typed = #"{"id": "custom", "name": "Raffle Ticket", "width": 60, "height": 30, "cornerRadius": 0}"#
        #expect(try JSONDecoder().decode(CardStock.self, from: Data(typed.utf8)).name == "Raffle Ticket")
        // No stock is named for an official document.
        for stock in CardStock.standard {
            #expect(!["passport", "driver", "licen", "visa", "government"].contains { stock.name.lowercased().contains($0) }, "\(stock.name)")
        }
    }

    @Test func colorsKeepEightBitsAndPureBlack() {
        #expect(RGBAColor(hex: "#000")?.isPureBlack == true)
        #expect(RGBAColor(red: 0.001, green: 0, blue: 0).isPureBlack)
        #expect(RGBAColor(red: 0.01, green: 0, blue: 0).isPureBlack == false)
        #expect(RGBAColor(hex: "12345680")?.hex == "#12345680")
        // Kept to 8 bits a channel as it's made or changed, so it reads back from a file unchanged.
        for white in stride(from: 0.0, through: 1.0, by: 0.01) {
            let color = RGBAColor(white: white, alpha: 1 - white)
            #expect(RGBAColor(hex: color.hex) == color, "\(white)")
        }
        #expect(RGBAColor(white: 0.85).red == 217.0 / 255)
        var changed = RGBAColor.white
        changed.green = 1.0 / 3
        changed.alpha = 0.333
        #expect(changed.green == 85.0 / 255 && changed.alpha == 85.0 / 255)
        #expect(RGBAColor(hex: changed.hex) == changed)
        // Past either end it's held there; a NaN reads as 0 rather than stopping the app when it's saved.
        let wild = RGBAColor(red: 2, green: -1, blue: .nan, alpha: .infinity)
        #expect(wild == RGBAColor(red: 1, green: 0, blue: 0) && wild.hex == "#FF0000")
    }

    @Test func rotatedPlacementHitTesting() {
        let placement = Placement(x: 0, y: 0, width: 20, height: 2, rotation: 90)
        #expect(placement.contains(CGPoint(x: 10, y: 9)))
        #expect(!placement.contains(CGPoint(x: 2, y: 1)))
        #expect(abs(placement.boundingBox.width - 2) < 1e-9)
    }

    @Test func resizingKeepsQuarterTurnsAndAnglesTooLargeToCount() throws {
        let box = CGRect(x: 0, y: 0, width: 50, height: 50), wider = CGRect(x: 0, y: 0, width: 100, height: 50)
        let turned = Layer(name: "Turned", content: .shape(ShapeContent(kind: .rectangle)),
                           placement: Placement(x: 10, y: 10, width: 20, height: 10, rotation: 90))
        // Turned a quarter, the layer's height runs across the box, so it's the height that grows.
        let quarter = turned.mapped(from: box, to: wider).placement
        #expect(quarter.width == 20 && quarter.height == 20)

        // An angle larger than any whole number (reading a file brings angles within a turn, but code can make any).
        let spun = Layer(name: "Spun", content: .shape(ShapeContent(kind: .rectangle)),
                         placement: Placement(x: 10, y: 10, width: 20, height: 10, rotation: 1e300))
        let resized = spun.mapped(from: box, to: wider).placement
        #expect(resized.width == 40 && resized.height == 10)
    }

    @Test func groupsFollowTheirLayers() {
        var side = sampleDesign().front
        let group = side.layers[0]
        let photo = group.children[1]
        side.updateLayer(id: photo.id) { $0 = $0.translated(dx: 100, dy: 0) }
        #expect(side.layers[0].placement.frame.maxX > 100)
        side.removeLayers([group.children[0].id, photo.id])
        #expect(side.layers.count == 1)
    }

    @Test func assetsAreKeptOnceByContent() {
        var store = AssetStore()
        let a = store.add(Data([1, 2, 3]), fileExtension: "PNG")
        let b = store.add(Data([1, 2, 3]), fileExtension: "png")
        #expect(a == b)
        #expect(a.fileExtension == "png")
        #expect(store.files.count == 1)
        #expect(store.keeping([]).isEmpty)
    }

    @Test func lengthsFormatInEitherUnit() {
        #expect(LengthUnit.millimeters.format(85.6) == "85.6 mm")
        #expect(LengthUnit.inches.format(25.4) == "1 in")
        #expect(LengthUnit.inches.format(85.6) == "3.37 in")
    }
}
