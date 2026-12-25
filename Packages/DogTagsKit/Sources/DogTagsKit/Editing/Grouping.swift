import CoreGraphics
import Foundation

extension CardSide {
    // MARK: Groups

    /// Whether `groupLayers` can group these: two or more layers, a group and what's in it counting once, and none
    /// locked or inside a locked group, since grouping restacks them.
    public func canGroupLayers(_ ids: some Sequence<LayerID>) -> Bool {
        let members = outermostLayerIDs(ids)
        return members.count >= 2 && movableLayerIDs(ids).count == members.count
    }

    /// Puts the layers with these ids in a new group, keeping their stacking order, where the frontmost of them was.
    /// They keep their places on the card. Returns the group's id, or nil when `canGroupLayers` says they can't be.
    @discardableResult
    public mutating func groupLayers(_ ids: some Sequence<LayerID>, name: String = "Group") -> LayerID? {
        let members = outermostLayerIDs(ids)
        guard canGroupLayers(ids), let frontmost = members.last else { return nil }
        var made = Layer(name: name, content: .group(GroupContent(layers: members.compactMap { layer(id: $0) })),
                         placement: Placement(x: 0, y: 0, width: 0, height: 0))
        made.refreshGroupBounds()
        let group = made
        updateLayer(id: frontmost) { $0 = group }
        Self.remove(Set(members.dropLast()), from: &layers, sparing: group.id)
        return group.id
    }

    /// Takes away the layers with these ids, as `removeLayers` does, but leaves alone what's in the layer `spared`.
    private static func remove(_ ids: Set<LayerID>, from layers: inout [Layer], sparing spared: LayerID) {
        layers.removeAll { ids.contains($0.id) }
        for index in layers.indices.reversed() where layers[index].id != spared {
            guard var group = layers[index].group else { continue }
            remove(ids, from: &group.layers, sparing: spared)
            if group.layers.isEmpty {
                layers.remove(at: index)
            } else {
                layers[index].group = group
                layers[index].refreshGroupBounds()
            }
        }
    }

    /// Whether any of the layers with these ids is a group.
    public func canUngroupLayers(_ ids: some Sequence<LayerID>) -> Bool {
        ids.contains { layer(id: $0)?.group != nil }
    }

    /// Takes apart the groups among the layers with these ids, putting what was in each where the group was. Each layer
    /// keeps the look the group gave it (see `Layer.leavingGroup`). Returns the ids of the layers set free.
    @discardableResult
    public mutating func ungroupLayers(_ ids: some Sequence<LayerID>) -> [LayerID] {
        var released: [LayerID] = []
        for id in ids {
            released += Self.ungroup(id, in: &layers) ?? []
        }
        return released.filter { layer(id: $0) != nil }
    }

    private static func ungroup(_ id: LayerID, in layers: inout [Layer]) -> [LayerID]? {
        for index in layers.indices {
            if layers[index].id == id {
                guard let group = layers[index].group else { return nil }
                let outer = layers[index]
                let children = group.layers.map { $0.leavingGroup(outer) }
                layers.replaceSubrange(index...index, with: children)
                return children.map(\.id)
            }
            if var group = layers[index].group, let released = ungroup(id, in: &group.layers) {
                layers[index].group = group
                layers[index].refreshGroupBounds()
                return released
            }
        }
        return nil
    }

    // MARK: Copies

    /// Makes copies of the layers with these ids, moved by `dx` and `dy` millimeters. Each copy goes in beside its
    /// original (on the side, or in the same group), just in front of the frontmost original there. Returns the copies'
    /// ids.
    @discardableResult
    public mutating func duplicateLayers(_ ids: some Sequence<LayerID>, dx: Double, dy: Double) -> [LayerID] {
        var copies: [LayerID] = []
        Self.duplicate(Set(outermostLayerIDs(ids)), in: &layers, dx: dx, dy: dy, copies: &copies)
        return copies
    }

    private static func duplicate(_ ids: Set<LayerID>, in layers: inout [Layer], dx: Double, dy: Double,
                                  copies: inout [LayerID]) {
        // Groups are looked into before any copies are added beside them.
        for index in layers.indices where !ids.contains(layers[index].id) {
            guard var group = layers[index].group else { continue }
            let count = copies.count
            duplicate(ids, in: &group.layers, dx: dx, dy: dy, copies: &copies)
            guard copies.count != count else { continue }
            layers[index].group = group
            layers[index].refreshGroupBounds()
        }
        guard let frontmost = layers.lastIndex(where: { ids.contains($0.id) }) else { return }
        let made = layers.filter { ids.contains($0.id) }.map { $0.withNewIDs().translated(dx: dx, dy: dy) }
        layers.insert(contentsOf: made, at: frontmost + 1)
        copies += made.map(\.id)
    }
}

extension Layer {
    /// The layer as it's left when `group`, the group it was in, is taken apart: looking as it did in the group, on the same people's
    /// badges, and printed with what it was. The group's opacity multiplies into its own; a hidden or locked group leaves it hidden or
    /// locked; it shows when the group's rule is met too; and where it had the defaults, it takes the group's blend mode and print channel.
    public func leavingGroup(_ group: Layer) -> Layer {
        var layer = self
        layer.opacity *= group.opacity
        if group.isHidden { layer.isHidden = true }
        if group.isLocked { layer.isLocked = true }
        if layer.blendMode == .normal { layer.blendMode = group.blendMode }
        // Nothing in a group that isn't printed was, whatever it was given itself.
        if group.channel == .previewOnly || (layer.channel == .color && group.channel != .color) {
            (layer.channel, layer.fallback) = (group.channel, group.fallback)
        }
        layer.rule = VisibilityRule.joining(layer.rule, group.rule)
        return layer
    }
}

extension VisibilityRule {
    /// The rule that's met when both of these are, for a layer that leaves a group. One rule can't say "this or that, and also this or
    /// that": the layer's `own` is left as it is then.
    static func joining(_ own: VisibilityRule?, _ group: VisibilityRule?) -> VisibilityRule? {
        guard let group, !group.isEmpty else { return own }
        guard let own, !own.isEmpty else { return group }
        guard [own, group].allSatisfy({ !$0.hasUnknownParts && ($0.match == .all || $0.conditions.count == 1) }) else { return own }
        let others = group.conditions.filter { condition in
            !own.conditions.contains { $0.field == condition.field && $0.test == condition.test && $0.value == condition.value }
        }
        return others.isEmpty ? own : VisibilityRule(conditions: own.conditions + others)
    }
}
