import AppKit
import DogTagsKit
import Observation
import SwiftUI

/// The layers list's own state: which groups are open and which row is being renamed. Every change it makes to the
/// badge goes through the window's `DesignController`.
@Observable
final class SidebarModel {
    @ObservationIgnored let controller: DesignController
    /// Groups shown open.
    var expandedGroups: Set<LayerID> = []
    /// The row whose name is being typed, if any.
    var renamingID: LayerID?
    /// Bumped when a rename ends with Return or Escape, so the list takes the keyboard back.
    var listFocusRequest = 0
    /// The selection the list itself last made, so a selection made elsewhere (on the card) can be scrolled into view.
    @ObservationIgnored private var listSelection: [LayerID]?

    init(controller: DesignController) {
        self.controller = controller
    }

    // MARK: Selection

    /// Selects what the list shows selected. Layers that stay selected keep their place in the selection's order;
    /// newly picked ones follow, top to bottom.
    func select(_ ids: Set<LayerID>) {
        let current = controller.selectedLayerIDs
        guard ids != Set(current) else { return }
        let kept = current.filter(ids.contains)
        let keptSet = Set(kept)
        let added = Self.listOrder(of: controller.side.layers).filter { ids.contains($0) && !keptSet.contains($0) }
        listSelection = kept + added
        controller.select(kept + added)
    }

    /// Opens the groups around selected layers and, for a selection made elsewhere, the id to scroll to.
    func reveal(_ ids: [LayerID]) -> LayerID? {
        let side = controller.side
        var opened = expandedGroups
        for id in ids {
            var parent = side.parent(of: id)
            while let group = parent {
                opened.insert(group.id)
                parent = side.parent(of: group.id)
            }
        }
        if opened != expandedGroups { expandedGroups = opened }
        defer { listSelection = nil }
        return ids == listSelection ? nil : ids.last
    }

    /// Every layer's id as the list shows them: topmost first, a group's layers right after the group.
    static func listOrder(of layers: [Layer]) -> [LayerID] {
        layers.reversed().flatMap { [$0.id] + listOrder(of: $0.children) }
    }

    func setExpanded(_ id: LayerID, _ isOpen: Bool) {
        if isOpen { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
    }

    // MARK: Restacking

    /// Moves rows within one group (or the side, for a nil `parentID`), as the list reports it: offsets in the
    /// list's order, topmost first. One undo step.
    func move(in parentID: LayerID?, from source: IndexSet, to destination: Int) {
        controller.editCurrentSide("Reorder Layers") { side in
            if let parentID {
                side.updateLayer(id: parentID) { layer in
                    guard var group = layer.group else { return }
                    group.layers = Self.reordered(group.layers, moving: source, to: destination)
                    layer.group = group
                }
            } else {
                side.layers = Self.reordered(side.layers, moving: source, to: destination)
            }
        }
    }

    /// Layers listed back to front, restacked as rows listed topmost first were moved. Offsets out of range leave the
    /// order as it was.
    static func reordered(_ layers: [Layer], moving source: IndexSet, to destination: Int) -> [Layer] {
        guard !source.isEmpty, source.allSatisfy({ $0 < layers.count }), destination >= 0, destination <= layers.count else {
            return layers
        }
        var shown = Array(layers.reversed())
        shown.move(fromOffsets: source, toOffset: destination)
        return Array(shown.reversed())
    }

    // MARK: Hiding and locking

    func setHidden(_ hidden: Bool, _ ids: [LayerID]) {
        let noun = ids.count == 1 ? "Layer" : "Layers"
        controller.editLayers(ids, hidden ? "Hide \(noun)" : "Show \(noun)") { $0.isHidden = hidden }
    }

    func setLocked(_ locked: Bool, _ ids: [LayerID]) {
        let noun = ids.count == 1 ? "Layer" : "Layers"
        controller.editLayers(ids, locked ? "Lock \(noun)" : "Unlock \(noun)") { $0.isLocked = locked }
    }

    /// Whether every one of these layers is hidden (or locked, with `\.isLocked`).
    func all(_ ids: Set<LayerID>, are flag: KeyPath<Layer, Bool>) -> Bool {
        let side = controller.side
        return ids.allSatisfy { side.layer(id: $0)?[keyPath: flag] ?? false }
    }

    // MARK: Renaming

    func beginRename(_ id: LayerID) {
        guard controller.side.layer(id: id) != nil else { return }
        if controller.selectedLayerIDs != [id] { controller.select([id]) }
        renamingID = id
    }

    /// Ends renaming the layer: a nil name puts back the old one; an empty one is ignored. One undo step. Ended from
    /// the keyboard (rather than by clicking elsewhere), the list takes the keyboard back.
    func endRename(_ id: LayerID, name: String?, fromKeyboard: Bool = true) {
        guard renamingID == id else { return }
        renamingID = nil
        if fromKeyboard { listFocusRequest += 1 }
        guard let name else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let layer = controller.side.layer(id: id), layer.name != trimmed else { return }
        controller.editLayers([id], "Rename Layer") { $0.name = trimmed }
    }

    // MARK: Commands on rows

    /// Makes `ids` the selection, for commands that work on the selection.
    private func selectForCommand(_ ids: Set<LayerID>) {
        guard Set(controller.selectedLayerIDs) != ids else { return }
        controller.select(Self.listOrder(of: controller.side.layers).filter(ids.contains))
    }

    func duplicate(_ ids: Set<LayerID>) {
        selectForCommand(ids)
        NSApp.sendAction(#selector(BadgeCommands.dtDuplicate(_:)), to: nil, from: nil)
    }

    func delete(_ ids: Set<LayerID>) {
        selectForCommand(ids)
        controller.deleteSelection()
    }
}
