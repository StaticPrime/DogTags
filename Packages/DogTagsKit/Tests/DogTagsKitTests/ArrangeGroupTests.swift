import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct ArrangeGroupTests {
    typealias F = ArrangeFixtures

    @Test func groupingGoesWhereTheFrontmostLayerWas() throws {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10), d = F.box("D", 0, 30, 5, 5)
        var side = CardSide(layers: [a, b, c, d])
        #expect(side.canGroupLayers([c.id, a.id]))
        let made = side.groupLayers([c.id, a.id])
        let id = try #require(made)
        #expect(F.names(side.layers) == ["B", "Group", "D"])
        let group = side.layers[1]
        #expect(group.id == id)
        #expect(F.names(group.children) == ["A", "C"])
        // The grouped layers keep their places; the group is the box around them.
        #expect(side.layer(id: c.id)?.placement == c.placement)
        #expect(group.placement.frame == CGRect(x: 0, y: 0, width: 50, height: 10))
    }

    @Test func groupingNeedsTwoLayers() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10)
        var side = CardSide(layers: [F.group("G", [a, b])])
        let groupID = side.layers[0].id
        #expect(!side.canGroupLayers([a.id]))
        // A group and a layer inside it count once.
        #expect(!side.canGroupLayers([groupID, a.id]))
        #expect(side.groupLayers([groupID, a.id]) == nil)
        #expect(side.layers.count == 1 && side.layers[0].children.count == 2)
    }

    @Test func lockedLayersArentGrouped() {
        var a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10)
        a.isLocked = true
        var locked = F.group("Locked", [b, F.box("D", 0, 30, 5, 5)])
        locked.isLocked = true
        var side = CardSide(layers: [a, locked, c])
        // A locked layer, or one inside a locked group, would be restacked by grouping.
        #expect(!side.canGroupLayers([a.id, c.id]))
        #expect(!side.canGroupLayers([b.id, c.id]))
        #expect(side.groupLayers([a.id, c.id]) == nil)
        #expect(F.names(side.layers) == ["A", "Locked", "C"])
        // A locked group can't be grouped either, but an unlocked group with a locked layer inside can.
        #expect(!side.canGroupLayers([locked.id, c.id]))
        var inner = F.box("E", 0, 0, 5, 5)
        inner.isLocked = true
        side = CardSide(layers: [F.group("Open", [inner, F.box("F", 10, 0, 5, 5)]), c])
        #expect(side.canGroupLayers([side.layers[0].id, c.id]))
    }

    @Test func groupingInsideAGroupNestsIt() throws {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10)
        var side = CardSide(layers: [F.group("Outer", [a, b, c])])
        let made = side.groupLayers([a.id, b.id], name: "Inner")
        let inner = try #require(made)
        #expect(F.names(side.layers) == ["Outer"])
        #expect(F.names(side.layers[0].children) == ["Inner", "C"])
        #expect(side.layer(id: inner)?.children.map(\.id) == [a.id, b.id])
        #expect(side.layers[0].placement.frame == CGRect(x: 0, y: 0, width: 50, height: 15))
    }

    @Test func groupingAcrossGroupsEmptiesWhatsLeftBehind() throws {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10)
        var side = CardSide(layers: [F.group("Old", [a]), b, c])
        let made = side.groupLayers([a.id, c.id])
        try #require(made != nil)
        // "Old" held only A, so it's gone; the new group is where C, the frontmost, was.
        #expect(F.names(side.layers) == ["B", "Group"])
        #expect(F.names(side.layers[1].children) == ["A", "C"])
    }

    @Test func ungroupingPutsTheLayersBackWithTheGroupsLook() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10)
        var faded = F.box("Faded", 30, 0, 5, 5)
        faded.opacity = 0.5
        var group = F.group("G", [a, b, faded], opacity: 0.8)
        group.isHidden = true
        group.blendMode = .multiply
        let first = F.box("First", 0, 40, 5, 5), last = F.box("Last", 0, 45, 5, 5)
        var side = CardSide(layers: [first, group, last])
        #expect(side.canUngroupLayers([group.id]))
        #expect(!side.canUngroupLayers([first.id]))
        let released = side.ungroupLayers([group.id, first.id])
        #expect(released == [a.id, b.id, faded.id])
        #expect(F.names(side.layers) == ["First", "A", "B", "Faded", "Last"])
        #expect(side.layer(id: a.id)?.opacity == 0.8)
        #expect(F.close(side.layer(id: faded.id)!.opacity, 0.4))
        #expect(side.layer(id: b.id)?.isHidden == true)
        #expect(side.layer(id: b.id)?.blendMode == .multiply)
        #expect(side.layer(id: b.id)?.placement == b.placement)
        #expect(side.layer(id: first.id)?.opacity == 1)
    }

    /// What's in a group that isn't printed isn't either, whatever it was given itself, and it goes on being so.
    @Test func ungroupingKeepsWhatPrintsEachLayer() {
        func freed(_ own: PrintChannel, _ ownFallback: ChannelFallback = .leaveOut, from channel: PrintChannel, _ fallback: ChannelFallback = .leaveOut) -> Layer? {
            var layer = F.box("A", 0, 0, 10, 10)
            (layer.channel, layer.fallback) = (own, ownFallback)
            var group = F.group("G", [layer, F.box("B", 20, 0, 5, 5)])
            (group.channel, group.fallback) = (channel, fallback)
            var side = CardSide(layers: [group])
            side.ungroupLayers([group.id])
            return side.layer(id: layer.id)
        }
        #expect(freed(.color, from: .previewOnly)?.channel == .previewOnly)
        #expect(freed(.resinBlack, from: .previewOnly)?.channel == .previewOnly)
        #expect(freed(.uv, from: .previewOnly)?.channel == .previewOnly)
        #expect(freed(.resinBlack, from: .uv)?.channel == .resinBlack)
        #expect(freed(.metallic, .printInColor, from: .color)?.fallback == .printInColor)
        // On a printer that can't, a group's layers do what was chosen for the group.
        let metallic = freed(.color, from: .metallic, .printInColor)
        #expect(metallic?.channel == .metallic && metallic?.fallback == .printInColor)
        let own = freed(.uv, from: .metallic, .printInColor)
        #expect(own?.channel == .uv && own?.fallback == .leaveOut)
    }

    /// A layer only some people's badges have stays on theirs only.
    @Test func ungroupingKeepsWhoALayerIsFor() {
        let type = DataField(name: "Type"), level = DataField(name: "Level")
        func rule(_ conditions: [(DataField, String)], _ match: VisibilityRule.Match = .all) -> VisibilityRule {
            VisibilityRule(match: match, conditions: conditions.map { RuleCondition(field: $0.0.id, test: .equals, value: $0.1) })
        }
        let data = BadgeData(fields: [type, level], records: ["Visitor", "Staff"].flatMap { kind in
            ["1", "2", "3"].map { BadgeRecord(values: [type.id: kind, level.id: $0]) }
        })
        /// Who a layer shows for, in a group and once it's taken apart.
        func shown(_ own: VisibilityRule?, _ around: VisibilityRule?) -> (before: [Bool], after: [Bool]) {
            var layer = F.box("A", 0, 0, 10, 10)
            layer.rule = own
            var group = F.group("G", [layer, F.box("B", 20, 0, 5, 5)])
            group.rule = around
            var design = BadgeDesign.blank()
            design.data = data
            design.front.layers = [group]
            func shows(_ design: BadgeDesign) -> [Bool] {
                data.records.map { record in
                    let side = design.merged(with: record).front
                    return side.layer(id: layer.id)?.isHidden == false && side.parent(of: layer.id)?.isHidden != true
                }
            }
            let before = shows(design)
            design.front.ungroupLayers([group.id])
            return (before, shows(design))
        }
        let visitors = rule([(type, "Visitor")])
        for (own, around) in [(nil, visitors), (visitors, nil), (rule([(level, "1")]), visitors), (rule([(level, "1")], .any), rule([(type, "Staff")], .any)), (visitors, visitors),
                              (rule([(level, "2")]), rule([(type, "Staff"), (level, "2")])), (VisibilityRule(), visitors), (nil, nil)] as [(VisibilityRule?, VisibilityRule?)] {
            let (before, after) = shown(own, around)
            #expect(before == after)
        }
        #expect(shown(nil, visitors).after == [true, true, true, false, false, false])
    }

    @Test func ungroupingAGroupAndOneInsideItTakesBothApart() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10)
        let inner = F.group("Inner", [a, b], opacity: 0.5)
        let outer = F.group("Outer", [inner, c], opacity: 0.5)
        var side = CardSide(layers: [outer])
        let released = side.ungroupLayers([outer.id, inner.id])
        #expect(F.names(side.layers) == ["A", "B", "C"])
        #expect(Set(released) == [a.id, b.id, c.id])
        #expect(side.layer(id: a.id)?.opacity == 0.25)
        #expect(side.layer(id: c.id)?.opacity == 0.5)
    }

    @Test func groupingThenUngroupingRestoresTheLayers() throws {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10, rotation: 20), c = F.box("C", 40, 0, 10, 10)
        let original = CardSide(layers: [a, b, c])
        var side = original
        let made = side.groupLayers([a.id, b.id, c.id])
        let id = try #require(made)
        side.ungroupLayers([id])
        #expect(side == original)
    }

    @Test func duplicatesGoJustInFrontOfTheirOriginals() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10), c = F.box("C", 40, 0, 10, 10)
        var side = CardSide(layers: [a, b, c])
        let copies = side.duplicateLayers([a.id, b.id], dx: 2, dy: 2)
        #expect(F.names(side.layers) == ["A", "B", "A", "B", "C"])
        #expect(copies == [side.layers[2].id, side.layers[3].id])
        #expect(!copies.contains(a.id) && !copies.contains(b.id))
        #expect(side.layers[2].placement.frame == CGRect(x: 2, y: 2, width: 10, height: 10))
    }

    @Test func duplicatesStayInTheirGroup() {
        let a = F.box("A", 0, 0, 10, 10), b = F.box("B", 20, 5, 10, 10)
        let group = F.group("G", [a, b])
        var side = CardSide(layers: [group, F.box("C", 40, 0, 10, 10)])
        let copies = side.duplicateLayers([a.id], dx: 2, dy: 2)
        #expect(copies.count == 1)
        #expect(F.names(side.layers) == ["G", "C"])
        #expect(F.names(side.layers[0].children) == ["A", "A", "B"])
        // A copied group copies what's in it, with new ids throughout.
        let groupCopies = side.duplicateLayers([side.layers[0].id, a.id], dx: 2, dy: 0)
        #expect(groupCopies.count == 1)
        #expect(F.names(side.layers) == ["G", "G", "C"])
        let ids = side.allLayers.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func everyLayerChangesGroupsIncluded() {
        var inner = F.box("x", 0, 0, 5, 5, locked: true)
        inner.isHidden = true
        var group = F.group("G", [inner])
        group.isLocked = true
        var side = CardSide(layers: [group, F.box("A", 0, 0, 5, 5, locked: true)])
        #expect(side.allLayers.filter(\.isLocked).count == 3)
        side.updateEveryLayer { $0.isLocked = false; $0.isHidden = false }
        #expect(!side.allLayers.contains { $0.isLocked || $0.isHidden })
    }
}
