import AppKit
import DogTagsKit

/// What changed, so views know what to refresh.
struct DesignUpdate: OptionSet {
    let rawValue: Int
    /// Layers, text, fills, backgrounds, zones: what's drawn on the card.
    static let content = DesignUpdate(rawValue: 1)
    static let selection = DesignUpdate(rawValue: 2)
    /// The side shown switched, or the card gained or lost its back.
    static let side = DesignUpdate(rawValue: 4)
    /// The card's stock, orientation or margins: its size on the canvas.
    static let card = DesignUpdate(rawValue: 8)
    static let guides = DesignUpdate(rawValue: 16)
    /// The fields, the records or the linked file.
    static let data = DesignUpdate(rawValue: 32)
    /// Which record the card shows, or which are selected in the list.
    static let record = DesignUpdate(rawValue: 64)
    static let all: DesignUpdate = [.content, .selection, .side, .card, .guides, .data, .record]
}

/// Owns a window's editing: the side shown, the selection, and every change to the design, each one undoable.
///
/// Every change goes through `perform` (or the interactive calls for a drag), which records one undo step that puts
/// back the design, the side shown and the selection together.
final class DesignController {
    /// Weak: a window's views can outlive its document by a moment while the window closes.
    private(set) weak var document: BadgeDocument?
    /// The design as last stored, shown if the document has already gone away.
    private var lastDesign: BadgeDesign
    private var lastAssets: AssetStore
    let state: EditorState
    /// Tells this window's clipboard contents apart from other windows'.
    let documentID = UUID()
    /// Called after every change with what needs refreshing.
    var onUpdate: ((DesignUpdate) -> Void)?

    /// The side shown and edited.
    private(set) var currentSide: SideKind = .front
    /// Layers selected on the current side, in the order they were picked. They may be inside groups.
    private(set) var selectedLayerIDs: [LayerID] = []

    private struct Snapshot {
        var design: BadgeDesign
        var side: SideKind
        var selection: [LayerID]
    }

    /// The state an undo step leads to, kept by reference so a continuous edit can move it on.
    private final class SnapshotRef {
        var value: Snapshot
        init(_ value: Snapshot) { self.value = value }
    }

    /// The design merged with the record shown, until either changes.
    private var mergedDesign: BadgeDesign?

    private var interactiveStart: Snapshot?
    /// A continuous edit in progress (see `editContinuously`): its control, and where its undo step's redo leads.
    private var continuous: (key: String, after: SnapshotRef, saves: Int)?
    private var continuousTimer: Timer?
    /// Whether a control is being dragged (see `beginContinuousGesture`), so its changes go on as one step.
    private var isInContinuousGesture = false

    init(document: BadgeDocument, state: EditorState) {
        self.document = document
        self.state = state
        lastDesign = document.design
        lastAssets = document.assets
    }

    var design: BadgeDesign { document?.design ?? lastDesign }
    var assets: AssetStore { document?.assets ?? lastAssets }

    /// What the card shows: the design merged with the record shown, or the design itself when none is. Layers have the same
    /// ids and places in both.
    var shownDesign: BadgeDesign {
        guard let record = shownRecord else { return design }
        if let mergedDesign { return mergedDesign }
        let merged = design.merged(with: record)
        mergedDesign = merged
        return merged
    }
    var undoManager: UndoManager? { document?.undoManager }

    /// The side shown.
    var side: CardSide { design[currentSide] }
    var selectedLayers: [Layer] { selectedLayerIDs.compactMap(side.layer(id:)) }
    /// The selected layer when exactly one is selected.
    var singleSelectedLayer: Layer? { selectedLayerIDs.count == 1 ? side.layer(id: selectedLayerIDs[0]) : nil }
    var hasSelection: Bool { !selectedLayerIDs.isEmpty }

    func notify(_ update: DesignUpdate) {
        mergedDesign = nil
        repairRecords()
        state.revision += 1
        onUpdate?(update)
    }

    private func store(_ design: BadgeDesign) {
        lastDesign = design
        document?.design = design
        mergedDesign = nil
    }

    /// Keeps the record shown and the ones selected pointing at records that exist.
    private func repairRecords() {
        if let id = state.shownRecordID, data.record(id: id) == nil { state.shownRecordID = nil }
        guard !state.selectedRecordIDs.isEmpty else { return }
        let selected = state.selectedRecordIDs.intersection(data.records.map(\.id))
        if selected != state.selectedRecordIDs { state.selectedRecordIDs = selected }
    }

    /// Called when the document's contents were replaced (Revert, or a file read after the window opened).
    func reloadFromDocument() {
        // Its undo step went with the rest: the next change makes a step of its own.
        stopContinuousEdit()
        lastDesign = design
        lastAssets = assets
        if !design.sides.contains(currentSide) { currentSide = .front }
        selectedLayerIDs = []
        state.reloads += 1
        notify(.all)
    }

    // MARK: Selection

    func select(_ ids: [LayerID]) {
        var seen = Set<LayerID>()
        let valid = ids.filter { side.layer(id: $0) != nil && seen.insert($0).inserted }
        guard valid != selectedLayerIDs else { return }
        // A continuous change (nudges, a slider) to the layers selected before is finished: a change to these is a
        // step of its own.
        stopContinuousEdit()
        selectedLayerIDs = valid
        notify(.selection)
    }

    /// Shows a side of the card; the selection is cleared. A card with no back stays on its front.
    func showSide(_ kind: SideKind) {
        guard design.sides.contains(kind), kind != currentSide else { return }
        stopContinuousEdit()
        currentSide = kind
        selectedLayerIDs = []
        notify([.side, .selection])
    }

    // MARK: Files kept in the design

    /// Keeps a picture's bytes in the document, returning its id. Not an undo step of its own: a file no layer uses
    /// is dropped when the badge is saved.
    @discardableResult
    func addAsset(_ data: Data, fileExtension: String) -> AssetID {
        let id = AssetStore.id(for: data, fileExtension: fileExtension)
        if document != nil {
            document?.assets.add(data, fileExtension: fileExtension)
        } else {
            lastAssets.add(data, fileExtension: fileExtension)
        }
        lastAssets = assets
        return id
    }

    // MARK: Edits with undo

    private var snapshot: Snapshot { Snapshot(design: design, side: currentSide, selection: selectedLayerIDs) }

    /// Applies `edit` as one undoable step named `actionName`. Afterwards `side` is shown and `selecting` is selected
    /// (by default, the side and selection stay as they were, less anything that's gone); undo brings back the side
    /// and selection from before.
    func perform(_ actionName: String, update: DesignUpdate = .content, showing side: SideKind? = nil, selecting ids: [LayerID]? = nil,
                 _ edit: (inout BadgeDesign) -> Void) {
        stopContinuousEdit()
        let before = snapshot
        var design = self.design
        edit(&design)
        guard design != before.design else {
            if let side { showSide(side) }
            if let ids { select(ids) }
            return
        }
        store(design)
        if let side, design.sides.contains(side) { currentSide = side }
        if let ids { selectedLayerIDs = ids }
        repairSelection()
        record(before: before, after: SnapshotRef(snapshot), actionName: actionName, update: update)
        notify(update.union(.selection))
    }

    /// Edits the side shown, as one undo step.
    func editCurrentSide(_ actionName: String, update: DesignUpdate = .content, selecting ids: [LayerID]? = nil,
                         _ edit: (inout CardSide) -> Void) {
        let kind = currentSide
        perform(actionName, update: update, selecting: ids) { design in
            var side = design[kind]
            edit(&side)
            design[kind] = side
        }
    }

    /// Edits the layers with these ids on the side shown (in groups too), as one undo step.
    func editLayers(_ ids: [LayerID], _ actionName: String, update: DesignUpdate = .content, _ edit: (inout Layer) -> Void) {
        guard !ids.isEmpty else { return }
        editCurrentSide(actionName, update: update) { side in
            for id in ids { side.updateLayer(id: id, edit) }
        }
    }

    func editSelectedLayers(_ actionName: String, _ edit: (inout Layer) -> Void) {
        editLayers(selectedLayerIDs, actionName, edit)
    }

    /// `outlivesSaves` is for a step that can be from before a save and after it (see `editInOneStep`).
    private func record(before: Snapshot, after: SnapshotRef, actionName: String, update: DesignUpdate, outlivesSaves: Bool = false) {
        undoManager?.registerUndo(withTarget: self) { controller in
            controller.restore(before, other: after, actionName: actionName, update: update, outlivesSaves: outlivesSaves)
        }
        undoManager?.setActionName(actionName)
    }

    private func restore(_ target: Snapshot, other: SnapshotRef, actionName: String, update: DesignUpdate, outlivesSaves: Bool = false) {
        stopContinuousEdit()
        interactiveStart = nil
        store(target.design)
        currentSide = target.side
        selectedLayerIDs = target.selection
        repairSelection()
        let reverse = SnapshotRef(target)
        undoManager?.registerUndo(withTarget: self) { controller in
            controller.restore(other.value, other: reverse, actionName: actionName, update: update, outlivesSaves: outlivesSaves)
        }
        undoManager?.setActionName(actionName)
        notify(update.union([.selection, .side]))
        guard outlivesSaves else { return }
        // The badge counts steps to know whether there's anything to save, and part of this one can be saved already.
        DispatchQueue.main.async { [weak document] in
            if document?.hasUnautosavedChanges == false { document?.updateChangeCount(.changeDone) }
        }
    }

    /// Keeps the side shown and the selection pointing at things that exist.
    private func repairSelection() {
        if !design.sides.contains(currentSide) { currentSide = .front }
        let side = self.side
        selectedLayerIDs = selectedLayerIDs.filter { side.layer(id: $0) != nil }
    }

    // MARK: Interactive edits (dragging, sliders)

    /// Starts an edit that updates live (a drag); `endInteractive` records it as one undo step.
    func beginInteractive() {
        stopContinuousEdit()
        interactiveStart = snapshot
    }

    var isInteractive: Bool { interactiveStart != nil }

    func updateInteractive(_ update: DesignUpdate = .content, _ edit: (inout BadgeDesign) -> Void) {
        guard interactiveStart != nil else { return }
        var design = self.design
        edit(&design)
        store(design)
        notify(update)
    }

    /// Changes layers on the side shown during an interactive edit.
    func updateInteractiveLayers(_ ids: [LayerID], _ edit: (inout Layer) -> Void) {
        let kind = currentSide
        updateInteractive { design in
            var side = design[kind]
            for id in ids { side.updateLayer(id: id, edit) }
            design[kind] = side
        }
    }

    func endInteractive(actionName: String, update: DesignUpdate = .content) {
        guard let start = interactiveStart else { return }
        interactiveStart = nil
        guard start.design != design else { return }
        record(before: start, after: SnapshotRef(snapshot), actionName: actionName, update: update)
        notify(update)
    }

    func cancelInteractive() {
        guard let start = interactiveStart else { return }
        interactiveStart = nil
        store(start.design)
        notify(.content)
    }

    // MARK: Continuous edits (sliders, color wells, steppers held down)

    /// For a control that changes a value many times in a row. The first change is recorded as an undo step at once;
    /// later changes with the same `key`, until the changes stop for a moment (or, for a control being dragged, until
    /// the drag ends: see `beginContinuousGesture`) or anything else is edited, move that step on instead of adding
    /// steps of their own. So undo takes the whole change back, whenever it's chosen.
    ///
    /// When the badge is saved in the middle, what's changed from the moment the save begins is a step of its own. A step is what tells the
    /// badge there's more to save, both as it's made and as it's undone.
    func editContinuously(_ actionName: String, key: String, update: DesignUpdate = .content, _ edit: (inout BadgeDesign) -> Void) {
        let saves = document?.savesBegun ?? 0
        if let pending = continuous, pending.key == key, pending.saves == saves, document?.hasUnautosavedChanges != false {
            var design = self.design
            edit(&design)
            store(design)
            repairSelection()
            pending.after.value = snapshot
            notify(update)
        } else {
            finishContinuousEdit()
            let before = snapshot
            var design = self.design
            edit(&design)
            guard design != before.design else { return }
            store(design)
            repairSelection()
            let after = SnapshotRef(snapshot)
            record(before: before, after: after, actionName: actionName, update: update)
            continuous = (key, after, saves)
            notify(update.union(.selection))
        }
        continuousTimer?.invalidate()
        continuousTimer = nil
        // A drag's changes end when it does, however long the pointer rests on the way.
        guard !isInContinuousGesture else { return }
        continuousTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopContinuousEdit() }
        }
    }

    /// For changes that come by themselves over minutes or hours, as a printer reads one card's chip after another. The ones with the same `key`
    /// are one undo step, until `stopContinuousEdit` or anything else is edited or undone, however often the badge is saved on the way.
    func editInOneStep(_ actionName: String, key: String, update: DesignUpdate = .content, _ edit: (inout BadgeDesign) -> Void) {
        let isGoingOn = continuous?.key == key
        if !isGoingOn { stopContinuousEdit() }
        let before = snapshot
        var design = self.design
        edit(&design)
        guard design != before.design else { return }
        store(design)
        repairSelection()
        if isGoingOn {
            continuous?.after.value = snapshot
            // There's no step to tell the badge that there's more to save.
            document?.updateChangeCount(.changeDone)
        } else {
            let after = SnapshotRef(snapshot)
            record(before: before, after: after, actionName: actionName, update: update, outlivesSaves: true)
            continuous = (key, after, document?.savesBegun ?? 0)
        }
        notify(update)
    }

    /// Changes the selected layers continuously (see `editContinuously`).
    func editSelectedLayersContinuously(_ actionName: String, key: String, _ edit: (inout Layer) -> Void) {
        let ids = selectedLayerIDs, kind = currentSide
        guard !ids.isEmpty else { return }
        editContinuously(actionName, key: key) { design in
            var side = design[kind]
            for id in ids { side.updateLayer(id: id, edit) }
            design[kind] = side
        }
    }

    /// For a control dragged by the pointer (a slider, a dial, a gradient's stops), as the drag begins: the changes it
    /// makes are one continuous edit (see `editContinuously`) until the drag ends, which `stopContinuousEdit` marks,
    /// however long the pointer rests on the way. Whatever was being changed before is finished.
    func beginContinuousGesture() {
        stopContinuousEdit()
        isInContinuousGesture = true
    }

    /// Ends a continuous edit, and a drag begun with `beginContinuousGesture`: the next change makes an undo step of its
    /// own. Anything else edited ends them too.
    func stopContinuousEdit() {
        finishContinuousEdit()
        isInContinuousGesture = false
    }

    /// Ends the continuous edit going on, if any, but not a drag going on.
    private func finishContinuousEdit() {
        continuousTimer?.invalidate()
        continuousTimer = nil
        continuous = nil
    }

    // MARK: Edits every part of the window uses

    /// Puts layers on top of the side shown and selects them.
    func insert(_ layers: [Layer], actionName: String) {
        guard !layers.isEmpty else { return }
        editCurrentSide(actionName, selecting: layers.map(\.id)) { side in
            side.layers.append(contentsOf: layers)
        }
    }

    /// Takes the selected layers away.
    func deleteSelection(actionName: String = "Delete") {
        let ids = Set(selectedLayerIDs)
        guard !ids.isEmpty else { return }
        editCurrentSide(actionName, selecting: []) { side in
            side.removeLayers(ids)
        }
    }
}
