import AppKit
import DogTagsKit

/// What the canvas keeps while the card is pointed at, clicked and dragged: the layer under the pointer, the drag
/// under way, the marquee and the lines the selection lines up with.
final class CanvasInteraction {
    /// The layer under the pointer, outlined while it isn't selected.
    var hoveredLayerID: LayerID?
    /// The mouse drag under way, from the press to the release.
    var drag: CanvasMouseDrag?
    /// The marquee being dragged out, in card millimeters.
    var marquee: CGRect?
    /// The lines the selection lines up with during a drag, in card millimeters.
    var snapLines: [SnapLine] = []
    /// While a resize or turn is under way, the frame its handles show, so they follow the pointer.
    var liveFrame: SelectionFrame?
    /// What the last drag event did, so events that change nothing are skipped.
    var lastChange: CanvasDragChange?
    /// Where the pointer was at the last drag event, in view points, to redo the drag when a modifier key changes.
    var lastDragLocation: CGPoint?
    var trackingArea: NSTrackingArea?
    /// The part of the view the selection, its handles, the hover outline and the marquee covered when last drawn.
    var drawnSelectionBounds = CGRect.null
    /// The handles worked out for a revision of the design (and the text being typed then), so moving the pointer
    /// doesn't work them out again.
    var cachedHandles: (revision: Int, editing: LayerID?, handles: SelectionHandles?)?
    /// VoiceOver's elements for the side's layers, kept so each layer stays the same element.
    var accessibilityElements: [LayerID: CanvasLayerAccessibility] = [:]

    /// Forgets the drag's marquee, alignment lines and live frame.
    func clearDragDrawing() {
        marquee = nil
        snapLines.removeAll(keepingCapacity: true)
        liveFrame = nil
        lastChange = nil
    }
}

/// What a mouse drag on the canvas is doing.
enum CanvasMouseDrag {
    /// The button is down but the pointer hasn't moved far enough to start a drag.
    case pending(CanvasPendingClick)
    case moving(CanvasMoveDrag)
    case resizing(CanvasResizeDrag)
    case rotating(CanvasRotateDrag)
    case marquee(CanvasMarqueeDrag)
    /// Cancelled by Escape or by a change elsewhere: the rest of the drag is ignored.
    case cancelled

    /// Whether the drag is changing layers, with an interactive edit open on the controller.
    var isEditing: Bool {
        switch self {
        case .moving, .resizing, .rotating: true
        case .pending, .marquee, .cancelled: false
        }
    }

    var isMoving: Bool {
        if case .moving = self { true } else { false }
    }
}

/// A press that may still become a drag.
struct CanvasPendingClick {
    /// Where the press was, in view points.
    var location: CGPoint
    /// Pressed on empty canvas: a drag draws a marquee rather than moving layers.
    var isOnEmptyCanvas: Bool
    /// Shift was held: the marquee adds to the selection.
    var extendsSelection: Bool
    /// Pressed on one of several selected layers: releasing without dragging selects that layer alone.
    var selectsAloneOnRelease: LayerID?
    /// Shift-pressed on a selected layer: releasing without dragging takes it out of the selection.
    var deselectsOnRelease: LayerID?
}

/// Moving the selection (or, with Option, copies of it).
struct CanvasMoveDrag {
    /// Where the drag started, in card millimeters.
    var start: CGPoint
    var ids: [LayerID]
    /// The layers as they were when the drag started; each event places them from these.
    var originals: [LayerID: Layer]
    /// The box around the layers as they were, in card millimeters.
    var box: CGRect
    var targets: SnapTargets
    /// "Move", or "Duplicate" when Option made copies to move.
    var actionName: String
    /// The selection before the drag, put back if it's cancelled.
    var selectionBefore: [LayerID]
}

/// Resizing by a handle: one layer's own (turned) frame, or the box around a group or several layers.
struct CanvasResizeDrag {
    var u: Int
    var v: Int
    /// The frame as it was when the drag started.
    var frame: SelectionFrame
    /// From the pointer to the handle's center as it was pressed, in millimeters, so the handle doesn't jump.
    var grabOffset: CGVector
    var ids: [LayerID]
    var originals: [LayerID: Layer]
    /// True for one layer resized in its own frame; otherwise every layer is mapped from the old box to the new one.
    var isSingleLayer: Bool
    /// Pictures and groups keep their proportions unless Shift is held; other layers keep them only while it is.
    var keepsProportionsByDefault: Bool
    /// Nil when the frame is turned off the card's axes, where its edges can't line up with anything.
    var targets: SnapTargets?
}

/// Turning by the knob: one layer about its center, or a group or several layers about their box's center.
struct CanvasRotateDrag {
    var pivot: CGPoint
    /// The pointer's direction from the pivot when the drag started, in degrees clockwise from the right.
    var startAngle: Double
    /// The frame as it was when the drag started.
    var frame: SelectionFrame
    var ids: [LayerID]
    var originals: [LayerID: Layer]
    var isSingleLayer: Bool
}

/// Dragging out a marquee on empty canvas.
struct CanvasMarqueeDrag {
    /// Where the drag started, in card millimeters.
    var start: CGPoint
    var extendsSelection: Bool
    var selectionBefore: [LayerID]
}

/// What a drag event did to the layers, compared with the last one to skip events that change nothing.
enum CanvasDragChange: Equatable {
    case offset(dx: Double, dy: Double, snapping: Bool)
    case frame(CGRect, snappedX: Double?, snappedY: Double?)
    case angle(Double)
}
