import AppKit
import DogTagsKit

/// Selecting, moving, resizing and turning layers with the mouse, the marquee, snapping, the hover outline, cursors
/// and the context menu.
extension CardCanvasView {
    // MARK: Pressing

    override func mouseDown(with event: NSEvent) {
        if editingTextLayerID != nil { endTextEditing(commit: true, closingStep: true) }
        window?.makeFirstResponder(self)
        // A drag whose release never came (a sheet took it, say) ends here.
        if interaction.drag != nil { finishMouseDrag() }
        let location = convert(event.locationInWindow, from: nil)
        let point = cardPoint(fromView: location)
        setHoveredLayer(nil)
        interaction.clearDragDrawing()
        interaction.lastDragLocation = location

        if let handle = selectionHandle(at: location) {
            beginHandleDrag(handle, at: point)
            return
        }

        // A guide's line, within a few points, is picked up before the layers under it.
        if guideHit(at: location) != nil {
            dragGuide(with: event)
            updateCursor(at: convert(window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow, from: nil))
            return
        }

        // Shift adds to the selection. (Command doesn't: it's held to drag without snapping.)
        let extends = event.modifierFlags.contains(.shift)
        guard let target = clickedLayer(at: point) else {
            // Empty canvas: deselect, and a drag draws a marquee.
            if !extends { controller.select([]) }
            interaction.drag = .pending(CanvasPendingClick(location: location, isOnEmptyCanvas: true, extendsSelection: extends))
            return
        }

        if event.clickCount >= 2, !extends {
            // A double-click goes into a group, picking the layer under the pointer, or types into text.
            if target.kind == .group, let inner = Self.pickableLayer(at: point, in: controller.sideAsShown.layer(id: target.id)?.children ?? [],
                                                                    reach: Double(interactionPoints(3) / max(scale, 0.01))) {
                controller.select([inner.id])
                interaction.drag = .pending(CanvasPendingClick(location: location, isOnEmptyCanvas: false, extendsSelection: false))
                return
            }
            if target.kind == .text {
                controller.select([target.id])
                interaction.drag = nil
                beginTextEditing(target.id)
                return
            }
        }

        let selection = controller.selectedLayerIDs
        if extends {
            // Shift-click adds a layer, or takes a selected one out as the button comes up; a Shift-drag instead moves
            // the selection, kept straight.
            if selection.contains(target.id) {
                interaction.drag = .pending(CanvasPendingClick(location: location, isOnEmptyCanvas: false, extendsSelection: true,
                                                               deselectsOnRelease: target.id))
            } else {
                controller.select(selection + [target.id])
                interaction.drag = .pending(CanvasPendingClick(location: location, isOnEmptyCanvas: false, extendsSelection: true))
            }
            return
        }
        let wasSelected = selection.contains(target.id)
        if !wasSelected { controller.select([target.id]) }
        interaction.drag = .pending(CanvasPendingClick(location: location, isOnEmptyCanvas: false, extendsSelection: false,
                                                       selectsAloneOnRelease: wasSelected && selection.count > 1 ? target.id : nil))
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        onPointerMove?(cardPoint(fromView: location))
        guard let drag = interaction.drag else { return }
        if case .cancelled = drag { return }
        autoscroll(with: event)
        interaction.lastDragLocation = location
        updateMouseDrag(at: location, modifiers: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        finishMouseDrag()
        let location = convert(event.locationInWindow, from: nil)
        updateLayerHover(at: location)
        updateCursor(at: location)
    }

    /// Ends the drag as the button comes up: a change becomes one undo step named for what it did, and a click that
    /// never became a drag settles the selection.
    private func finishMouseDrag() {
        let drag = interaction.drag
        interaction.drag = nil
        interaction.clearDragDrawing()
        interaction.lastDragLocation = nil
        switch drag {
        case let .pending(click)?:
            if let id = click.selectsAloneOnRelease { controller.select([id]) }
            if let id = click.deselectsOnRelease { controller.select(controller.selectedLayerIDs.filter { $0 != id }) }
        case let .moving(move)?:
            controller.endInteractive(actionName: move.actionName)
        case .resizing?:
            controller.endInteractive(actionName: "Resize")
        case .rotating?:
            controller.endInteractive(actionName: "Rotate")
        case .marquee?:
            NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
        case .cancelled?, nil:
            break
        }
        needsDisplay = true
    }

    /// Redoes the drag at the last pointer position when Shift, Option or Command goes down or up mid-drag.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let drag = interaction.drag, drag.isEditing, let location = interaction.lastDragLocation else { return }
        updateMouseDrag(at: location, modifiers: event.modifierFlags)
    }

    // MARK: Dragging

    /// Carries the drag under way to the pointer at `location` (in view points).
    func updateMouseDrag(at location: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard let drag = interaction.drag else { return }
        let point = cardPoint(fromView: location)
        switch drag {
        case let .pending(click):
            guard hypot(location.x - click.location.x, location.y - click.location.y) > interactionPoints(SelectionMetrics.dragThreshold) else { return }
            let start = cardPoint(fromView: click.location)
            if click.isOnEmptyCanvas {
                interaction.drag = .marquee(CanvasMarqueeDrag(start: start, extendsSelection: click.extendsSelection,
                                                              selectionBefore: controller.selectedLayerIDs))
            } else if let move = beginMove(from: start, duplicating: modifiers.contains(.option)) {
                interaction.drag = .moving(move)
            } else {
                interaction.drag = .cancelled
                return
            }
            updateMouseDrag(at: location, modifiers: modifiers)
        case let .moving(move):
            applyMove(move, to: point, modifiers: modifiers)
        case let .resizing(resize):
            applyResize(resize, to: point, modifiers: modifiers)
        case let .rotating(rotate):
            applyRotation(rotate, to: point, modifiers: modifiers)
        case let .marquee(marquee):
            applyMarquee(marquee, to: point)
        case .cancelled:
            break
        }
    }

    /// Escape mid-drag: puts the layers and the selection back as they were, and ignores the rest of the drag.
    func cancelMouseDrag() {
        guard let drag = interaction.drag else { return }
        interaction.drag = .cancelled
        switch drag {
        case let .moving(move):
            controller.cancelInteractive()
            controller.select(move.selectionBefore)
        case .resizing, .rotating:
            controller.cancelInteractive()
        case let .marquee(marquee):
            controller.select(marquee.selectionBefore)
        case .pending, .cancelled:
            break
        }
        interaction.clearDragDrawing()
        needsDisplay = true
    }

    /// The snapping distance, about five points on screen, in millimeters.
    private var snapThreshold: Double { Double(interactionPoints(SelectionMetrics.snapDistance) / max(scale, 0.01)) }

    /// What a move or resize snaps to: the guides only while they show and View ▸ Snap to Guides is on.
    private func snapTargets(moving ids: [LayerID]) -> SnapTargets {
        let overlays = controller.state.overlays
        // As the card shows it: a layer the person on it doesn't have isn't there to line up with.
        return SnapTargets(design: design, side: controller.sideAsShown, moving: Set(ids), includesGuides: overlays.snapsToGuides && overlays.showsGuides)
    }

    // MARK: Moving

    /// Starts moving the selection, or with `duplicating` copies of it, left just above the originals.
    private func beginMove(from start: CGPoint, duplicating: Bool) -> CanvasMoveDrag? {
        let selectionBefore = controller.selectedLayerIDs
        var ids = changeableSelectionIDs()
        guard !ids.isEmpty else { return nil }
        controller.beginInteractive()
        if duplicating { ids = duplicateForDrag(ids) }
        let side = controller.side
        var originals: [LayerID: Layer] = [:]
        var box = CGRect.null
        for id in ids {
            guard let layer = side.layer(id: id) else { continue }
            originals[id] = layer
            box = box.union(layer.placement.boundingBox)
        }
        return CanvasMoveDrag(start: start, ids: ids, originals: originals, box: box, targets: snapTargets(moving: ids),
                              actionName: duplicating ? "Duplicate" : "Move", selectionBefore: selectionBefore)
    }

    /// Option-drag: copies of the layers go in just above them (in the same group) and are selected, to be moved.
    private func duplicateForDrag(_ ids: [LayerID]) -> [LayerID] {
        let side = controller.side, kind = controller.currentSide
        let copies = ids.compactMap { id in side.layer(id: id).map { (original: id, copy: $0.withNewIDs()) } }
        controller.updateInteractive { design in
            var card = design[kind]
            for (original, copy) in copies { _ = Self.insertCopy(copy, above: original, in: &card.layers) }
            design[kind] = card
        }
        let copyIDs = copies.map(\.copy.id)
        controller.select(copyIDs)
        return copyIDs
    }

    private static func insertCopy(_ copy: Layer, above id: LayerID, in layers: inout [Layer]) -> Bool {
        if let index = layers.firstIndex(where: { $0.id == id }) {
            layers.insert(copy, at: index + 1)
            return true
        }
        for index in layers.indices {
            guard var group = layers[index].group, insertCopy(copy, above: id, in: &group.layers) else { continue }
            layers[index].group = group
            return true
        }
        return false
    }

    private func applyMove(_ move: CanvasMoveDrag, to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        var dx: Double = point.x - move.start.x, dy: Double = point.y - move.start.y
        var alongX = true, alongY = true
        // Shift keeps the move across or up and down, whichever the pointer has gone further.
        if modifiers.contains(.shift) {
            if abs(dx) >= abs(dy) {
                dy = 0
                alongY = false
            } else {
                dx = 0
                alongX = false
            }
        }
        // Command turns snapping off.
        let snapping = !modifiers.contains(.command)
        if snapping {
            move.targets.snapMove(of: move.box, dx: &dx, dy: &dy, threshold: snapThreshold, alongX: alongX, alongY: alongY)
        }
        let change = CanvasDragChange.offset(dx: dx, dy: dy, snapping: snapping)
        guard change != interaction.lastChange else { return }
        var moved = true
        if case let .offset(lastX, lastY, _)? = interaction.lastChange { moved = lastX != dx || lastY != dy }
        interaction.lastChange = change
        interaction.snapLines.removeAll(keepingCapacity: true)
        if snapping { move.targets.appendLines(for: move.box.offsetBy(dx: dx, dy: dy), to: &interaction.snapLines) }
        guard moved else {
            needsDisplay = true
            return
        }
        controller.updateInteractiveLayers(move.ids) { layer in
            if let original = move.originals[layer.id] { layer = original.translated(dx: dx, dy: dy) }
        }
    }

    // MARK: Resizing and turning

    private func beginHandleDrag(_ handle: SelectionHandle, at point: CGPoint) {
        guard let handles = currentSelectionHandles else { return }
        let side = controller.side
        var originals: [LayerID: Layer] = [:]
        for id in handles.ids { originals[id] = side.layer(id: id) }
        controller.beginInteractive()
        let frame = handles.frame, isSingleLayer = handles.kind == .layer
        interaction.liveFrame = frame
        switch handle {
        case let .resize(u, v):
            let grab = frame.point(u: u, v: v)
            let keeps = originals.values.contains { $0.kind == .image || $0.kind == .group }
            interaction.drag = .resizing(CanvasResizeDrag(u: u, v: v, frame: frame, grabOffset: CGVector(dx: grab.x - point.x, dy: grab.y - point.y),
                                                          ids: handles.ids, originals: originals, isSingleLayer: isSingleLayer,
                                                          keepsProportionsByDefault: keeps,
                                                          targets: frame.isAxisAligned ? snapTargets(moving: handles.ids) : nil))
        case .rotate:
            let pivot = frame.center
            interaction.drag = .rotating(CanvasRotateDrag(pivot: pivot, startAngle: atan2(point.y - pivot.y, point.x - pivot.x) * 180 / .pi,
                                                          frame: frame, ids: handles.ids, originals: originals, isSingleLayer: isSingleLayer))
        }
    }

    private func applyResize(_ resize: CanvasResizeDrag, to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let pointer = CGPoint(x: point.x + resize.grabOffset.dx, y: point.y + resize.grabOffset.dy)
        // Shift keeps proportions, or for pictures and groups (which keep them anyway) frees them.
        let keeps = resize.keepsProportionsByDefault != modifiers.contains(.shift)
        let fromCenter = modifiers.contains(.option)
        let snapping = !modifiers.contains(.command) && resize.targets != nil
        let (rect, snappedX, snappedY) = resizedRect(resize, pointer: pointer, keepsProportions: keeps, fromCenter: fromCenter, snapping: snapping)
        let change = CanvasDragChange.frame(rect, snappedX: snappedX, snappedY: snappedY)
        guard change != interaction.lastChange else { return }
        interaction.lastChange = change
        interaction.liveFrame = SelectionFrame(rect: rect, rotation: resize.frame.rotation)
        interaction.snapLines.removeAll(keepingCapacity: true)
        if let targets = resize.targets {
            let box = SelectionFrame(rect: rect, rotation: resize.frame.rotation).boundingBox
            if let x = snappedX { targets.appendLine(x: x, across: box, to: &interaction.snapLines) }
            if let y = snappedY { targets.appendLine(y: y, across: box, to: &interaction.snapLines) }
        }
        if resize.isSingleLayer {
            controller.updateInteractiveLayers(resize.ids) { layer in
                guard let original = resize.originals[layer.id] else { return }
                layer = original
                layer.placement.frame = rect
            }
        } else {
            let box = resize.frame.rect
            controller.updateInteractiveLayers(resize.ids) { layer in
                if let original = resize.originals[layer.id] { layer = original.mapped(from: box, to: rect) }
            }
        }
    }

    /// The frame resized to the pointer, its dragged edges snapped to what's near (when the frame runs along the
    /// card's axes), with the x and y it snapped to.
    private func resizedRect(_ resize: CanvasResizeDrag, pointer: CGPoint, keepsProportions: Bool, fromCenter: Bool,
                             snapping: Bool) -> (CGRect, Double?, Double?) {
        let frame = resize.frame, u = resize.u, v = resize.v
        func resized(_ point: CGPoint) -> CGRect {
            frame.resized(u: u, v: v, to: point, keepsProportions: keepsProportions, fromCenter: fromCenter, minimum: SelectionMetrics.minimumSide)
        }
        let rect = resized(pointer)
        guard snapping, let targets = resize.targets else { return (rect, nil, nil) }
        // Which of the card's axes the handle pulls along: it sits on a side of the (upright) box, or in its middle.
        let handle = frame.point(u: u, v: v), box = frame.boundingBox
        let pullsX = abs(handle.x - box.minX) < 1e-6 || abs(handle.x - box.maxX) < 1e-6
        let pullsY = abs(handle.y - box.minY) < 1e-6 || abs(handle.y - box.maxY) < 1e-6
        // Where the dragged handle lands, and the targets near it.
        let landed = SelectionFrame(rect: rect, rotation: frame.rotation).point(u: u, v: v), threshold = snapThreshold
        let targetX = pullsX ? targets.target(nearX: landed.x, within: threshold) : nil
        let targetY = pullsY ? targets.target(nearY: landed.y, within: threshold) : nil
        guard targetX != nil || targetY != nil else { return (rect, nil, nil) }
        // Moves the pointer by how far the handle is from its targets, and keeps the snaps the handle then lands on.
        func attempt(_ x: Double?, _ y: Double?) -> (CGRect, Double?, Double?, Double)? {
            let moved = CGPoint(x: pointer.x + (x.map { $0 - landed.x } ?? 0), y: pointer.y + (y.map { $0 - landed.y } ?? 0))
            let result = resized(moved)
            let lands = SelectionFrame(rect: result, rotation: frame.rotation).point(u: u, v: v)
            let hitX = x.flatMap { abs(lands.x - $0) < 1e-6 ? $0 : nil }, hitY = y.flatMap { abs(lands.y - $0) < 1e-6 ? $0 : nil }
            guard hitX != nil || hitY != nil else { return nil }
            let distance = max(hitX.map { abs($0 - landed.x) } ?? 0, hitY.map { abs($0 - landed.y) } ?? 0)
            return (result, hitX, hitY, distance)
        }
        // Keeping proportions, one side decides the size, so only one of the two snaps can hold: the nearer.
        var candidates: [(CGRect, Double?, Double?, Double)] = []
        if !keepsProportions, targetX != nil, targetY != nil, let both = attempt(targetX, targetY) { candidates.append(both) }
        if candidates.isEmpty {
            if targetX != nil, let only = attempt(targetX, nil) { candidates.append(only) }
            if targetY != nil, let only = attempt(nil, targetY) { candidates.append(only) }
        }
        guard let best = candidates.min(by: { $0.3 < $1.3 }) else { return (rect, nil, nil) }
        return (best.0, best.1, best.2)
    }

    private func applyRotation(_ rotate: CanvasRotateDrag, to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let angle = atan2(point.y - rotate.pivot.y, point.x - rotate.pivot.x) * 180 / .pi
        var delta = angle - rotate.startAngle
        // Shift turns in steps of 15°: the layer's own angle for one layer, the turn itself for a group or several.
        if rotate.isSingleLayer, let id = rotate.ids.first, let original = rotate.originals[id] {
            var rotation = original.placement.rotation + delta
            if modifiers.contains(.shift) { rotation = (rotation / 15).rounded() * 15 }
            rotation = Layer.normalized(rotation)
            let change = CanvasDragChange.angle(rotation)
            guard change != interaction.lastChange else { return }
            interaction.lastChange = change
            interaction.liveFrame = SelectionFrame(rect: rotate.frame.rect, rotation: rotation)
            controller.updateInteractiveLayers(rotate.ids) { layer in
                layer = original
                layer.placement.rotation = rotation
            }
        } else {
            if modifiers.contains(.shift) { delta = (delta / 15).rounded() * 15 }
            delta = Layer.normalized(delta)
            let change = CanvasDragChange.angle(delta)
            guard change != interaction.lastChange else { return }
            interaction.lastChange = change
            interaction.liveFrame = SelectionFrame(rect: rotate.frame.rect, rotation: delta)
            let pivot = rotate.pivot
            controller.updateInteractiveLayers(rotate.ids) { layer in
                if let original = rotate.originals[layer.id] { layer = original.rotated(by: delta, about: pivot) }
            }
        }
    }

    // MARK: Marquee

    /// Selects the layers the marquee touches (adding them to what was selected, with Shift).
    private func applyMarquee(_ marquee: CanvasMarqueeDrag, to point: CGPoint) {
        let rect = CGRect(x: min(marquee.start.x, point.x), y: min(marquee.start.y, point.y),
                          width: abs(point.x - marquee.start.x), height: abs(point.y - marquee.start.y))
        if let old = interaction.marquee { setNeedsDisplay(viewRect(fromCard: old).insetBy(dx: -4, dy: -4)) }
        interaction.marquee = rect
        setNeedsDisplay(viewRect(fromCard: rect).insetBy(dx: -4, dy: -4))
        var ids = marquee.extendsSelection ? marquee.selectionBefore : []
        for layer in controller.sideAsShown.layers where !ids.contains(layer.id) && Self.layer(layer, touches: rect) {
            ids.append(layer.id)
        }
        controller.select(ids)
    }

    // MARK: Hover and cursors

    override func mouseMoved(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        onPointerMove?(cardPoint(fromView: location))
        light.pointerMoved(with: event)
        updateLayerHover(at: location)
        updateCursor(at: location)
    }

    override func mouseExited(with event: NSEvent) {
        onPointerMove?(nil)
        light.pointerMoved(to: nil)
        setHoveredLayer(nil)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    /// Outlines the layer a click at `location` would pick, unless the pointer is on a handle or over the text being
    /// typed, or a drag is under way. While the card tilts under it, the pointer goes everywhere, and outlines would only flicker.
    func updateLayerHover(at location: CGPoint) {
        guard interaction.drag == nil, !light.isTilting, !isOverSubview(location), selectionHandle(at: location) == nil else {
            setHoveredLayer(nil)
            return
        }
        setHoveredLayer(clickedLayer(at: cardPoint(fromView: location))?.id)
    }

    /// Whether the pointer is over a view on the canvas (the text editor), which looks after the cursor there.
    private func isOverSubview(_ location: CGPoint) -> Bool {
        subviews.contains { !$0.isHidden && $0.frame.contains(location) }
    }

    func setHoveredLayer(_ id: LayerID?) {
        guard id != interaction.hoveredLayerID else { return }
        invalidateOutline(of: interaction.hoveredLayerID)
        interaction.hoveredLayerID = id
        invalidateOutline(of: id)
    }

    private func updateCursor(at location: CGPoint) {
        guard interaction.drag == nil, !isOverSubview(location) else { return }
        if let handle = selectionHandle(at: location), let frame = displayedHandleFrame {
            handleCursor(for: handle, of: frame).set()
        } else if let cursor = guideCursor(at: location) {
            cursor.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    // MARK: Context menu

    /// A right-click picks the layer under the pointer (keeping the selection if it's already in it) and offers the
    /// usual commands, which go up the responder chain to the window.
    override func menu(for event: NSEvent) -> NSMenu? {
        if let drag = interaction.drag, drag.isEditing { return nil }
        if editingTextLayerID != nil { endTextEditing(commit: true, closingStep: true) }
        window?.makeFirstResponder(self)
        let point = cardPoint(fromView: convert(event.locationInWindow, from: nil))
        if let target = clickedLayer(at: point) {
            if !controller.selectedLayerIDs.contains(target.id) { controller.select([target.id]) }
        } else {
            controller.select([])
        }
        return Self.makeLayerContextMenu()
    }

    private static func makeLayerContextMenu() -> NSMenu {
        let menu = NSMenu(title: "Layer")
        menu.addItem(MenuBuilder.item("Cut", #selector(NSText.cut(_:))))
        menu.addItem(MenuBuilder.item("Copy", #selector(NSText.copy(_:))))
        menu.addItem(MenuBuilder.item("Paste", #selector(NSText.paste(_:))))
        menu.addItem(MenuBuilder.item("Duplicate", #selector(BadgeCommands.dtDuplicate(_:))))
        menu.addItem(MenuBuilder.item("Delete", #selector(NSText.delete(_:))))
        menu.addItem(.separator())
        menu.addItem(MenuBuilder.item("Bring to Front", #selector(BadgeCommands.dtBringToFront(_:))))
        menu.addItem(MenuBuilder.item("Send to Back", #selector(BadgeCommands.dtSendToBack(_:))))
        menu.addItem(.separator())
        menu.addItem(MenuBuilder.item("Group", #selector(BadgeCommands.dtGroup(_:))))
        menu.addItem(MenuBuilder.item("Ungroup", #selector(BadgeCommands.dtUngroup(_:))))
        menu.addItem(.separator())
        menu.addItem(MenuBuilder.item("Lock", #selector(BadgeCommands.dtLock(_:))))
        return menu
    }

    // MARK: Keeping up with changes

    /// After a change: forgets a hovered layer that's gone, locked or hidden (for the person on the card, too), and ends a drag
    /// the change has overtaken (an undo mid-drag, or another side shown).
    func reconcileInteraction(with update: DesignUpdate) {
        if let id = interaction.hoveredLayerID,
           update.contains(.side) || controller.side.layer(id: id)?.isLocked ?? true || isHiddenOnCard(id, in: controller.sideAsShown) {
            interaction.hoveredLayerID = nil
        }
        guard let drag = interaction.drag else { return }
        let overtaken: Bool
        switch drag {
        case .moving, .resizing, .rotating: overtaken = !controller.isInteractive || update.contains(.side)
        case .pending, .marquee: overtaken = update.contains(.side)
        case .cancelled: overtaken = false
        }
        guard overtaken else { return }
        interaction.drag = .cancelled
        interaction.clearDragDrawing()
        if drag.isEditing, controller.isInteractive { controller.cancelInteractive() }
    }
}
