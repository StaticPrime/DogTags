import AppKit
import DogTagsKit

/// What the canvas keeps for its overlays, dropping and text editing.
final class CanvasChrome {
    /// The text layer being typed into on the card.
    var editingTextLayerID: LayerID?
    /// The editor over that layer while it's typed into.
    var textEditor: InlineTextEditor?
    /// Where the pictures dragged over the canvas would go, while a drag hovers.
    var dropTarget: CanvasDropTarget?
    /// A guide being dragged out of a ruler or across the card: drawn where the mouse has it, and put in the design
    /// only once it's let go.
    var draggedGuide: GuideDrag?
}

/// Where pictures dragged over the canvas would go.
enum CanvasDropTarget: Equatable {
    /// Onto the card, as new layers.
    case card
    /// Into an image layer, in place of its picture (Option held).
    case replacing(LayerID)
}

/// A guide on the move.
struct GuideDrag {
    var guide: Guide
    /// True for a guide being dragged out of a ruler, which isn't in the design yet.
    var isNew: Bool
    /// Whether letting go now takes the guide away: it's over a ruler, or off the card.
    var removes: Bool
}
