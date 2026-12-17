import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Layers for arranging: plain rectangles, named for checking where they end up.
enum ArrangeFixtures {
    static func box(_ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, rotation: Double = 0,
                    locked: Bool = false) -> Layer {
        Layer(name: name, content: .shape(ShapeContent(kind: .rectangle)),
              placement: Placement(x: x, y: y, width: width, height: height, rotation: rotation), isLocked: locked)
    }

    static func group(_ name: String, _ layers: [Layer], opacity: Double = 1) -> Layer {
        var group = Layer(name: name, content: .group(GroupContent(layers: layers)), placement: Placement(x: 0, y: 0, width: 1, height: 1),
                          opacity: opacity)
        group.refreshGroupBounds()
        return group
    }

    static func names(_ layers: [Layer]) -> [String] { layers.map(\.name) }

    static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        close(a.minX, b.minX) && close(a.minY, b.minY) && close(a.width, b.width) && close(a.height, b.height)
    }
}

@Suite struct ArrangeOrderTests {
    typealias F = ArrangeFixtures

    private func side() -> CardSide {
        CardSide(layers: ["A", "B", "C", "D", "E"].enumerated().map { F.box($1, Double($0), 0, 10, 10) })
    }

    private func ids(_ side: CardSide, _ names: String...) -> [LayerID] {
        names.compactMap { name in side.allLayers.first { $0.name == name }?.id }
    }

    @Test func bringToFrontAndSendToBackKeepTheirOrder() {
        var side = side()
        side.restackLayers(ids(side, "D", "B"), .bringToFront)
        #expect(F.names(side.layers) == ["A", "C", "E", "B", "D"])
        side.restackLayers(ids(side, "E", "D"), .sendToBack)
        #expect(F.names(side.layers) == ["E", "D", "A", "C", "B"])
    }

    @Test func forwardAndBackwardStepOnePlace() {
        var side = side()
        side.restackLayers(ids(side, "A", "C"), .bringForward)
        #expect(F.names(side.layers) == ["B", "A", "D", "C", "E"])
        side.restackLayers(ids(side, "A", "B"), .bringForward)
        #expect(F.names(side.layers) == ["D", "B", "A", "C", "E"])
        side.restackLayers(ids(side, "C", "E"), .sendBackward)
        #expect(F.names(side.layers) == ["D", "B", "C", "E", "A"])
    }

    @Test func layersAlreadyInPlaceDontMove() {
        let side = side()
        #expect(!side.canRestackLayers(ids(side, "E"), .bringForward))
        #expect(!side.canRestackLayers(ids(side, "D", "E"), .bringToFront))
        #expect(!side.canRestackLayers(ids(side, "A", "B"), .sendBackward))
        #expect(side.canRestackLayers(ids(side, "A", "C"), .sendToBack))
        #expect(!side.canRestackLayers([], .bringToFront))
    }

    @Test func layersInAGroupMoveWithinIt() {
        let inner = F.group("G", [F.box("x", 0, 0, 5, 5), F.box("y", 10, 0, 5, 5), F.box("z", 20, 0, 5, 5)])
        var side = CardSide(layers: [F.box("A", 0, 20, 5, 5), inner, F.box("B", 0, 30, 5, 5)])
        side.restackLayers(ids(side, "x"), .bringToFront)
        #expect(F.names(side.layers) == ["A", "G", "B"])
        #expect(F.names(side.layers[1].children) == ["y", "z", "x"])
        // A group and a layer beside it move among the side's layers; a layer in the group, within the group.
        side.restackLayers(ids(side, "G", "z"), .sendToBack)
        #expect(F.names(side.layers) == ["G", "A", "B"])
        #expect(F.names(side.layers[0].children) == ["z", "y", "x"])
    }
}

@Suite struct ArrangeAlignTests {
    typealias F = ArrangeFixtures
    private let card = CGRect(x: 0, y: 0, width: 85.6, height: 53.98)

    @Test func severalLayersLineUpOnTheirBox() {
        let a = F.box("A", 10, 5, 10, 10), b = F.box("B", 30, 20, 20, 6)
        var side = CardSide(layers: [a, b])
        side.alignLayers([a.id, b.id], .left, card: card)
        #expect(side.layer(id: b.id)?.placement.x == 10)
        side.alignLayers([a.id, b.id], .right, card: card)
        #expect(side.layer(id: a.id)?.placement.frame.maxX == 30)
        side.alignLayers([a.id, b.id], .bottom, card: card)
        #expect(side.layer(id: a.id)?.placement.frame.maxY == 26)
        #expect(side.layer(id: b.id)?.placement.frame.maxY == 26)
        side.alignLayers([a.id, b.id], .middle, card: card)
        #expect(F.close(side.layer(id: a.id)!.placement.center.y, side.layer(id: b.id)!.placement.center.y))
    }

    @Test func oneLayerLinesUpOnTheCard() {
        let a = F.box("A", 10, 5, 10, 10)
        var side = CardSide(layers: [a])
        side.alignLayers([a.id], .center, card: card)
        #expect(F.close(side.layers[0].placement.center.x, card.midX))
        side.alignLayers([a.id], .bottom, card: card)
        #expect(F.close(side.layers[0].placement.frame.maxY, card.maxY))
        side.alignLayers([a.id], .top, card: card)
        #expect(side.layers[0].placement.y == 0)
    }

    @Test func turnedLayersLineUpByTheBoxTheyCover() {
        // A 20 × 4 frame turned a quarter covers 4 × 20.
        let a = F.box("A", 30, 20, 20, 4, rotation: 90), b = F.box("B", 5, 0, 5, 5)
        var side = CardSide(layers: [a, b])
        side.alignLayers([a.id, b.id], .left, card: card)
        #expect(F.close(side.layer(id: a.id)!.footprint.minX, 5))
        side.alignLayers([a.id, b.id], .top, card: card)
        #expect(F.close(side.layer(id: a.id)!.footprint.minY, 0))
    }

    @Test func lockedLayersStayPutButCount() {
        let anchor = F.box("Anchor", 40, 10, 20, 20, locked: true), a = F.box("A", 42, 12, 6, 6)
        var side = CardSide(layers: [anchor, a])
        side.alignLayers([anchor.id, a.id], .center, card: card)
        #expect(side.layer(id: anchor.id)?.placement == anchor.placement)
        #expect(F.close(side.layer(id: a.id)!.placement.center.x, 50))
        side.alignLayers([anchor.id, a.id], .bottom, card: card)
        #expect(side.layer(id: a.id)?.placement.frame.maxY == 30)
        // Alone, a locked layer doesn't move at all.
        side.alignLayers([anchor.id], .left, card: card)
        #expect(side.layer(id: anchor.id)?.placement == anchor.placement)
    }

    @Test func aGroupMovesAsAWholeAndCountsOnce() {
        let x = F.box("x", 20, 20, 10, 10), y = F.box("y", 40, 30, 10, 10)
        let group = F.group("G", [x, y])
        var side = CardSide(layers: [group])
        // The group and one of its layers are picked: the group moves, once.
        side.alignLayers([group.id, x.id], .left, card: card)
        #expect(side.layer(id: x.id)?.placement.x == 0)
        #expect(side.layer(id: y.id)?.placement.x == 20)
        #expect(side.layers[0].placement.frame == CGRect(x: 0, y: 20, width: 30, height: 20))
    }

    @Test func layersInAGroupResizeIt() {
        let x = F.box("x", 20, 20, 10, 10), y = F.box("y", 40, 30, 10, 10)
        var side = CardSide(layers: [F.group("G", [x, y])])
        side.alignLayers([y.id], .left, card: card)
        #expect(side.layer(id: y.id)?.placement.x == 0)
        #expect(side.layers[0].placement.frame == CGRect(x: 0, y: 20, width: 30, height: 20))
    }

    @Test func distributingLeavesEqualGaps() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 12, 30, 20, 10), c = F.box("C", 60, 5, 10, 10)
        var side = CardSide(layers: [c, a, b])
        side.distributeLayers([a.id, b.id, c.id], .horizontal)
        // 70 mm across, 40 mm of layers: 15 mm gaps.
        #expect(side.layer(id: a.id)?.placement.x == 0)
        #expect(side.layer(id: b.id)?.placement.x == 25)
        #expect(side.layer(id: c.id)?.placement.x == 60)
        side.distributeLayers([a.id, b.id, c.id], .vertical)
        // Down, A (0–10), C (5–15) and B (30–40) leave 10 mm between them: gaps of 5 mm.
        let boxes = [a, c, b].map { side.layer(id: $0.id)!.footprint }
        #expect(boxes[1].minY == 15)
        #expect(F.close(boxes[1].minY - boxes[0].maxY, boxes[2].minY - boxes[1].maxY))
        #expect(boxes[0].minY == 0 && boxes[2].maxY == 40)
    }

    @Test func distributingNeedsThreeMovableLayers() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 12, 0, 10, 10), c = F.box("C", 60, 0, 10, 10, locked: true)
        var side = CardSide(layers: [a, b, c])
        #expect(!side.canDistributeLayers([a.id, b.id, c.id]))
        let before = side
        side.distributeLayers([a.id, b.id, c.id], .horizontal)
        #expect(side == before)
        side.updateEveryLayer { $0.isLocked = false }
        #expect(side.canDistributeLayers([a.id, b.id, c.id]))
    }
}

@Suite struct ArrangeTurnTests {
    typealias F = ArrangeFixtures

    @Test func flippingMirrorsInPlace() {
        let a = F.box("A", 10, 10, 20, 10, rotation: 30)
        var side = CardSide(layers: [a])
        side.flipLayers([a.id], horizontally: true)
        let flipped = side.layers[0].placement
        #expect(flipped.flipsHorizontally && !flipped.flipsVertically)
        #expect(flipped.rotation == -30)
        #expect(flipped.center == a.placement.center)
        side.flipLayers([a.id], horizontally: true)
        #expect(side.layers[0].placement == a.placement)
        side.flipLayers([a.id], horizontally: false)
        #expect(side.layers[0].placement.flipsVertically && side.layers[0].placement.rotation == -30)
    }

    @Test func flippingAGroupMirrorsWhatsInIt() {
        // The group covers 0–40 across, so it mirrors across x = 20.
        let x = F.box("x", 0, 0, 10, 10), y = F.box("y", 30, 20, 10, 10, rotation: 90)
        var side = CardSide(layers: [F.group("G", [x, y])])
        let before = side.layers[0].footprint
        side.flipLayers([side.layers[0].id], horizontally: true)
        #expect(F.close(side.layers[0].footprint, before))
        let movedX = side.layer(id: x.id)!.placement, movedY = side.layer(id: y.id)!.placement
        #expect(F.close(movedX.x, 30) && movedX.y == 0 && movedX.flipsHorizontally)
        #expect(F.close(movedY.x, 0) && movedY.y == 20 && movedY.rotation == -90 && movedY.flipsHorizontally)
        side.flipLayers([side.layers[0].id], horizontally: false)
        #expect(side.layer(id: x.id)!.placement.flipsVertically && F.close(side.layer(id: x.id)!.placement.y, 20))
    }

    @Test func turningQuarterTurnsAboutTheCenter() {
        let a = F.box("A", 10, 10, 20, 10)
        var side = CardSide(layers: [a])
        side.rotateLayers([a.id], by: 90)
        #expect(side.layers[0].placement.rotation == 90)
        #expect(side.layers[0].placement.frame == a.placement.frame)
        side.rotateLayers([a.id], by: -90)
        side.rotateLayers([a.id], by: -90)
        #expect(side.layers[0].placement.rotation == -90)
        side.rotateLayers([a.id], by: -90)
        side.rotateLayers([a.id], by: -90)
        #expect(side.layers[0].placement.rotation == 90)
    }

    @Test func turningAGroupTurnsItsLayersAboutItsCenter() {
        let x = F.box("x", 0, 0, 10, 10), y = F.box("y", 30, 0, 10, 10)
        var side = CardSide(layers: [F.group("G", [x, y])])
        side.rotateLayers([side.layers[0].id], by: 90)
        // The group was 40 × 10 about (20, 5); turned, it's 10 × 40 about the same point.
        #expect(F.close(side.layers[0].footprint, CGRect(x: 15, y: -15, width: 10, height: 40)))
        #expect(F.close(side.layer(id: x.id)!.placement.center.y, -10))
        #expect(side.layer(id: y.id)!.placement.rotation == 90)
    }

    @Test func lockedLayersDontTurnOrFlip() {
        let a = F.box("A", 10, 10, 20, 10, locked: true)
        let inLockedGroup = F.box("x", 0, 0, 5, 5)
        var group = F.group("G", [inLockedGroup, F.box("y", 10, 0, 5, 5)])
        group.isLocked = true
        var side = CardSide(layers: [a, group])
        let before = side
        side.rotateLayers([a.id, inLockedGroup.id], by: 90)
        side.flipLayers([a.id, inLockedGroup.id], horizontally: false)
        #expect(side == before)
        #expect(side.movableLayerIDs([a.id, inLockedGroup.id]).isEmpty)
        #expect(side.outermostLayerIDs([inLockedGroup.id, a.id]) == [a.id, inLockedGroup.id])
    }
}
