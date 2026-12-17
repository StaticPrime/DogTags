import AppKit
import DogTagsKit

// Guides on the canvas: picking one up, moving it, taking it away, and dragging new ones out of the rulers.
//
// The canvas's mouse handling (`+Mouse`) starts a guide drag. In `mouseDown`, after the selection's handles and before
// layers are hit-tested:
//
//     if guideHit(at: point) != nil { dragGuide(with: event); return }
//
// and while the pointer moves, `guideCursor(at:)` is the cursor over a guide. Only points within about 3 view points
// of a guide's line count, so layers under a guide stay easy to pick.

extension CardCanvasView {
    /// How near a guide the pointer has to be, in view points, to pick it up.
    static let guideReach: CGFloat = 3

    /// Where a guide's line runs in this view: an x for a vertical guide, a y for a horizontal one.
    func guideViewPosition(_ guide: Guide) -> CGFloat {
        let point = viewPoint(fromCard: CGPoint(x: guide.position, y: guide.position))
        return guide.axis == .vertical ? point.x : point.y
    }

    /// The guide whose line is within about 3 view points of `viewPoint` (the nearest, if several are); nil when none
    /// is, or guides are hidden.
    func guideHit(at viewPoint: CGPoint) -> Guide.ID? {
        guard controller.state.overlays.showsGuides else { return nil }
        var nearest: (id: Guide.ID, distance: CGFloat)?
        for guide in design.guides {
            let distance = abs(guideViewPosition(guide) - (guide.axis == .vertical ? viewPoint.x : viewPoint.y))
            if distance <= Self.guideReach, distance < nearest?.distance ?? .infinity { nearest = (guide.id, distance) }
        }
        return nearest?.id
    }

    /// The cursor over a guide: left-right for a vertical guide, up-down for a horizontal one. Nil away from guides.
    func guideCursor(at viewPoint: CGPoint) -> NSCursor? {
        guard let id = guideHit(at: viewPoint), let guide = design.guides.first(where: { $0.id == id }) else { return nil }
        return guide.axis == .vertical ? .resizeLeftRight : .resizeUpDown
    }

    /// Moves the guide under a mouse-down with the mouse until it's let go, as one undo step: Move Guide, or Remove
    /// Guide when it's let go over a ruler, off the card or off the canvas. Does nothing if no guide is there.
    func dragGuide(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let id = guideHit(at: point), let guide = design.guides.first(where: { $0.id == id }) else { return }
        // The guide keeps its distance from the pointer, rather than jumping onto it.
        let offset = guide.position - guidePointerPosition(event, axis: guide.axis)
        trackGuide(GuideDrag(guide: guide, isNew: false, removes: false), offset: offset, from: event)
    }

    /// Drags a new guide out of a ruler: a horizontal one from the top ruler, a vertical one from the left. Let go over
    /// the card, it's added as one undo step, Add Guide.
    func dragNewGuide(_ axis: Guide.Axis, with event: NSEvent) {
        endTextEditing(commit: true, closingStep: true)
        let guide = Guide(axis: axis, position: guidePointerPosition(event, axis: axis))
        trackGuide(GuideDrag(guide: guide, isNew: true, removes: true), offset: 0, from: event)
    }

    // MARK: Following the mouse

    private func trackGuide(_ start: GuideDrag, offset: Double, from event: NSEvent) {
        guard let window else { return }
        var drag = start
        var moved = false
        func show() {
            chrome.draggedGuide = drag
            needsDisplay = true
            let cursor: NSCursor = drag.removes ? .disappearingItem : drag.guide.axis == .vertical ? .resizeLeftRight : .resizeUpDown
            cursor.set()
        }
        show()
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking,
                                          dequeue: true) {
            if next.type == .leftMouseUp { break }
            moved = true
            onPointerMove?(cardPoint(fromView: convert(next.locationInWindow, from: nil)))
            drag.guide.position = guideSnapped(guidePointerPosition(next, axis: drag.guide.axis) + offset, axis: drag.guide.axis)
            drag.removes = guideIsDropped(drag.guide, at: next)
            show()
        }
        chrome.draggedGuide = nil
        needsDisplay = true
        NSCursor.arrow.set()
        finishGuideDrag(drag, moved: moved)
    }

    /// The pointer's distance from the card's left edge (for a vertical guide) or top edge (horizontal), in
    /// millimeters.
    private func guidePointerPosition(_ event: NSEvent, axis: Guide.Axis) -> Double {
        let point = cardPoint(fromView: convert(event.locationInWindow, from: nil))
        return axis == .vertical ? point.x : point.y
    }

    /// A guide's place pulled onto the card's edges or middle when it's within a few points of them, and otherwise
    /// rounded to what the rulers and the label show: a tenth of a millimeter, or a hundredth of an inch.
    private func guideSnapped(_ position: Double, axis: Guide.Axis) -> Double {
        let extent = axis == .vertical ? design.size.width : design.size.height
        let reach = 4 / max(scale, 0.01)
        for edge in [0, extent / 2, extent] where abs(position - edge) <= reach { return edge }
        let units = controller.state.units
        let step = units == .millimeters ? 0.1 : 0.01
        return units.millimeters(from: (units.value(fromMillimeters: position) / step).rounded() * step)
    }

    /// Whether letting go of a guide here takes it away: it's off the card, or the pointer has left the canvas for a
    /// ruler, a side panel or the world outside the window.
    private func guideIsDropped(_ guide: Guide, at event: NSEvent) -> Bool {
        let extent = guide.axis == .vertical ? design.size.width : design.size.height
        if guide.position < 0 || guide.position > extent { return true }
        guard let scrollView = enclosingScrollView else { return false }
        // The rulers float over the clip view's edges, where its insets keep the canvas clear of them.
        for ruler in [scrollView.horizontalRulerView, scrollView.verticalRulerView] {
            guard let ruler, scrollView.rulersVisible, !ruler.isHiddenOrHasHiddenAncestor else { continue }
            if ruler.bounds.contains(ruler.convert(event.locationInWindow, from: nil)) { return true }
        }
        let clip = scrollView.contentView, insets = clip.contentInsets
        let visible = NSRect(x: clip.bounds.minX + insets.left, y: clip.bounds.minY + insets.top,
                             width: clip.bounds.width - insets.left - insets.right, height: clip.bounds.height - insets.top - insets.bottom)
        return !visible.contains(clip.convert(event.locationInWindow, from: nil))
    }

    private func finishGuideDrag(_ drag: GuideDrag, moved: Bool) {
        guard moved else { return }
        let guide = drag.guide
        if drag.isNew {
            guard !drag.removes else { return }
            if !controller.state.overlays.showsGuides { controller.state.overlays.showsGuides = true }
            controller.perform("Add Guide", update: .guides) { $0.guides.append(guide) }
        } else if drag.removes {
            controller.perform("Remove Guide", update: .guides) { $0.guides.removeAll { $0.id == guide.id } }
        } else if design.guides.first(where: { $0.id == guide.id })?.position != guide.position {
            controller.perform("Move Guide", update: .guides) { design in
                guard let index = design.guides.firstIndex(where: { $0.id == guide.id }) else { return }
                design.guides[index].position = guide.position
            }
        }
    }
}
