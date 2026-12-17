import AppKit
import DogTagsKit

/// What the canvas keeps for its overlays, dropping and text editing.
///
/// PLACEHOLDER (canvas chrome worker).
final class CanvasChrome {
    /// The text layer being typed into on the card.
    var editingTextLayerID: LayerID?
}
