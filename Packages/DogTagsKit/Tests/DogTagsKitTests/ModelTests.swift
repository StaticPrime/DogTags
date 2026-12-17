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

    @Test func colorsKeepEightBitsAndPureBlack() {
        #expect(RGBAColor(hex: "#000")?.isPureBlack == true)
        #expect(RGBAColor(red: 0.001, green: 0, blue: 0).isPureBlack)
        #expect(RGBAColor(red: 0.01, green: 0, blue: 0).isPureBlack == false)
        #expect(RGBAColor(hex: "12345680")?.hex == "#12345680")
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

        // A damaged file can hold an angle larger than any whole number.
        let json = """
        {"name": "Spun", "content": {"type": "shape", "shape": {"kind": "rectangle"}},
         "placement": {"x": 10, "y": 10, "width": 20, "height": 10, "rotation": 1e300}}
        """
        let spun = try JSONDecoder().decode(Layer.self, from: Data(json.utf8))
        #expect(spun.placement.rotation == 1e300)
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
