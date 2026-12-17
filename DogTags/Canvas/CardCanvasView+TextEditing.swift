import AppKit
import DogTagsKit

extension CardCanvasView {
    /// The text layer being typed into on the card, if any: the renderer leaves it out while its editor shows it.
    var editingTextLayerID: LayerID? { chrome.editingTextLayerID }

    /// Starts typing into a text layer on the side shown, with its text selected (see `InlineTextEditor`). The layer
    /// is selected. Typing ends on a click elsewhere, Escape or ⌘Return (keeping the text), a switch of side or a
    /// change of selection, and before the badge is saved.
    func beginTextEditing(_ id: LayerID) {
        if chrome.textEditor?.layerID == id { return }
        endTextEditing(commit: true)
        guard let layer = controller.side.layer(id: id), layer.text != nil, !layer.isLocked, !layer.isHidden else { return }
        if controller.selectedLayerIDs != [id] { controller.select([id]) }
        guard let editor = InlineTextEditor(layer: layer, side: controller.currentSide, canvas: self) else { return }
        chrome.textEditor = editor
        chrome.editingTextLayerID = id
        controller.state.isEditingText = true
        editor.begin()
        needsDisplay = true
    }

    /// Finishes typing, keeping the text (`commit`) or putting back what was there. Kept text that changed goes into
    /// the layer as one undo step, Typing.
    func endTextEditing(commit: Bool) {
        guard let editor = chrome.textEditor else { return }
        chrome.textEditor = nil
        chrome.editingTextLayerID = nil
        controller.state.isEditingText = false
        let text = editor.string
        let hadKeys = window?.firstResponder === editor.textView
        editor.remove()
        if hadKeys { window?.makeFirstResponder(self) }
        needsDisplay = true
        guard commit, text != editor.originalString else { return }
        writeTypedText(text, into: editor.layerID, on: editor.side)
    }

    /// Puts typed text into its layer, on the side it was typed on even if another side is shown now.
    private func writeTypedText(_ text: String, into id: LayerID, on side: SideKind) {
        guard design.sides.contains(side), let current = design[side].layer(id: id)?.text?.string, current != text else { return }
        if side == controller.currentSide {
            controller.editLayers([id], "Typing") { $0.text?.string = text }
        } else {
            controller.perform("Typing") { design in
                design[side].updateLayer(id: id) { $0.text?.string = text }
            }
        }
    }

    /// Keeps the editor over its layer as the canvas is zoomed or resized.
    func layoutTextEditor() {
        chrome.textEditor?.refresh()
    }

    /// Called by the canvas view controller after every change to the design. Typing ends when its layer goes, the
    /// side shown switches or the selection moves on; otherwise the editor follows its layer.
    func textEditingDidUpdate(_ update: DesignUpdate) {
        guard let editor = chrome.textEditor else { return }
        guard design.sides.contains(editor.side), let layer = design[editor.side].layer(id: editor.layerID), layer.text != nil else {
            endTextEditing(commit: false)
            return
        }
        if controller.currentSide != editor.side || controller.selectedLayerIDs != [editor.layerID] {
            if let undo = controller.undoManager, undo.isUndoing || undo.isRedoing {
                // Not inside the step being undone or redone: the text goes in once that's done.
                let text = editor.string, id = editor.layerID, side = editor.side
                let changed = text != editor.originalString
                endTextEditing(commit: false)
                if changed { DispatchQueue.main.async { [weak self] in self?.writeTypedText(text, into: id, on: side) } }
            } else {
                endTextEditing(commit: true)
            }
            return
        }
        if !update.isDisjoint(with: [.content, .card]) { editor.update(from: layer) }
    }
}
