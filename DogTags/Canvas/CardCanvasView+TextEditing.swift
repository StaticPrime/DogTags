import AppKit
import DogTagsKit

// PLACEHOLDER (canvas chrome worker): typing a text layer's text right on the card.

extension CardCanvasView {
    /// The text layer being typed into on the card, if any: the renderer leaves it out while its editor shows it.
    var editingTextLayerID: LayerID? { chrome.editingTextLayerID }

    /// Starts typing into a text layer on the card.
    func beginTextEditing(_ id: LayerID) {
    }

    /// Finishes typing, keeping the text (`commit`) or putting back what was there.
    func endTextEditing(commit: Bool) {
    }
}
