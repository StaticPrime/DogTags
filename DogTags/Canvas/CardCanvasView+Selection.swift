import AppKit
import DogTagsKit

/// The selection on the card: which layer a click picks, which layers a drag may change, and drawing them with their
/// handles, the marquee and the alignment lines.
extension CardCanvasView {
    // MARK: Picking layers

    /// The group holding everything selected, when it's all in one group: clicks then pick among that group's layers,
    /// after a double-click has gone into it.
    var selectionContextGroup: Layer? {
        let ids = controller.selectedLayerIDs
        guard let first = ids.first else { return nil }
        let side = controller.side
        guard let parent = side.parent(of: first) else { return nil }
        for id in ids.dropFirst() where side.parent(of: id)?.id != parent.id { return nil }
        return parent
    }

    /// The group clicks pick among: the selection's group, unless it's locked or hidden, by hand or for the person on the card
    /// (or in a group that is).
    private var pickingContextGroup: Layer? {
        guard let group = selectionContextGroup else { return nil }
        let side = controller.sideAsShown
        return isLockedOnCard(group.id, in: side) || isHiddenOnCard(group.id, in: side) ? nil : group
    }

    /// The layer a click at a point on the card picks: the topmost visible, unlocked layer there (a whole group,
    /// unless the selection is already inside that group, when it's the group's own layer there). Lines and other
    /// thin layers can be picked a little either side of them. Layers the person on the card doesn't see aren't there to
    /// pick. The layer found is the badge's own, not that person's.
    func clickedLayer(at point: CGPoint) -> Layer? {
        let reach = Double(interactionPoints(3) / max(scale, 0.01)), side = controller.sideAsShown
        var found = pickingContextGroup.flatMap { side.layer(id: $0.id) }.flatMap { Self.pickableLayer(at: point, in: $0.children, reach: reach) }
        found = found ?? side.layer(at: point) ?? Self.pickableLayer(at: point, in: side.layers, reach: reach)
        return found.flatMap { controller.side.layer(id: $0.id) }
    }

    /// The topmost of `layers` (a group counting as what it holds) that's visible, unlocked and under the point. A
    /// side thinner than twice `reach` millimeters is hit within `reach` of it.
    static func pickableLayer(at point: CGPoint, in layers: [Layer], reach: Double = 0) -> Layer? {
        layers.last { isPickable($0, at: point, reach: reach) }
    }

    private static func isPickable(_ layer: Layer, at point: CGPoint, reach: Double) -> Bool {
        guard !layer.isHidden, !layer.isLocked else { return false }
        if let group = layer.group { return group.layers.contains { isPickable($0, at: point, reach: reach) } }
        let placement = layer.placement, center = placement.center
        let radians = placement.radians, cosine = cos(radians), sine = sin(radians)
        let dx = point.x - center.x, dy = point.y - center.y
        let across = abs(dx * cosine + dy * sine), down = abs(-dx * sine + dy * cosine)
        let halfWidth = placement.width / 2 + (placement.width < reach * 2 ? reach : 0)
        let halfHeight = placement.height / 2 + (placement.height < reach * 2 ? reach : 0)
        return across <= halfWidth && down <= halfHeight
    }

    /// Whether a layer (a group by what it holds) is visible, unlocked and overlaps a rectangle on the card.
    static func layer(_ layer: Layer, touches rect: CGRect) -> Bool {
        guard !layer.isHidden, !layer.isLocked else { return false }
        if let group = layer.group { return group.layers.contains { self.layer($0, touches: rect) } }
        return SelectionFrame(layer.placement).touches(rect)
    }

    /// The selected layers a drag or the arrow keys may change: not locked or hidden (nor in a locked or hidden group),
    /// and not inside another selected layer, which carries them. Groups move with everything in them.
    func changeableSelectionIDs() -> [LayerID] {
        let side = controller.side, selected = controller.selectedLayerIDs
        return selected.filter { id in
            guard let layer = side.layer(id: id), !layer.isLocked, !layer.isHidden else { return false }
            var current = id
            while let parent = side.parent(of: current) {
                if parent.isLocked || parent.isHidden || selected.contains(parent.id) { return false }
                current = parent.id
            }
            return true
        }
    }

    /// Whether the layer, or a group it's in, is locked.
    func isLockedOnCard(_ id: LayerID, in side: CardSide) -> Bool {
        var current = id
        if side.layer(id: id)?.isLocked == true { return true }
        while let parent = side.parent(of: current) {
            if parent.isLocked { return true }
            current = parent.id
        }
        return false
    }

    /// Whether the layer, or a group it's in, is hidden.
    func isHiddenOnCard(_ id: LayerID, in side: CardSide) -> Bool {
        var current = id
        if side.layer(id: id)?.isHidden == true { return true }
        while let parent = side.parent(of: current) {
            if parent.isHidden { return true }
            current = parent.id
        }
        return false
    }

    // MARK: Drawing

    /// What's drawn over the card for editing: the selection, its handles, the marquee and smart guides.
    func drawInteraction(in context: CGContext) {
        let transform = cardTransform, side = controller.side, shown = controller.sideAsShown, selected = controller.selectedLayerIDs
        let accent = NSColor.controlAccentColor, line = interactionPoints(1)
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(line)
        context.setLineJoin(.miter)

        // The layer under the pointer, when it isn't selected and nothing is being dragged.
        let isDragging = interaction.drag.map { if case .pending = $0 { false } else { true } } ?? false
        if !isDragging, let id = interaction.hoveredLayerID, !selected.contains(id), let layer = side.layer(id: id) {
            context.setStrokeColor(accent.withAlphaComponent(0.6).cgColor)
            addOutline(of: SelectionFrame(layer.placement), to: context, transform: transform)
            context.strokePath()
        }

        // The group the selection is inside, dashed.
        if let group = selectionContextGroup {
            context.saveGState()
            context.setStrokeColor(accent.withAlphaComponent(0.5).cgColor)
            context.setLineDash(phase: 0, lengths: [interactionPoints(4), interactionPoints(3)])
            addOutline(of: SelectionFrame(rect: group.placement.frame), to: context, transform: transform)
            context.strokePath()
            context.restoreGState()
        }

        // Each selected layer's outline: a group's box with what it holds outlined faintly, a hidden layer dashed. A
        // group with handles has its box drawn with them (turning, it's the box as it turns).
        let handles = currentSelectionHandles, handleFrame = displayedHandleFrame
        let boxedGroupID = handles?.kind == .group && handleFrame != nil ? handles?.ids.first : nil
        for id in selected {
            guard let layer = side.layer(id: id) else { continue }
            if layer.group != nil {
                context.setStrokeColor(accent.withAlphaComponent(0.35).cgColor)
                for child in shown.layer(id: id)?.children ?? [] where !child.isHidden { addOutline(of: SelectionFrame(child.placement), to: context, transform: transform) }
                context.strokePath()
            }
            guard id != boxedGroupID else { continue }
            context.saveGState()
            if isHiddenOnCard(id, in: shown) { context.setLineDash(phase: 0, lengths: [interactionPoints(4), interactionPoints(3)]) }
            context.setStrokeColor(accent.cgColor)
            addOutline(of: layer.group != nil ? SelectionFrame(rect: layer.placement.frame) : SelectionFrame(layer.placement),
                       to: context, transform: transform)
            context.strokePath()
            context.restoreGState()
        }

        if let frame = handleFrame {
            // The box round a group or several layers.
            if let kind = handles?.kind, kind != .layer {
                context.setStrokeColor((kind == .several ? accent.withAlphaComponent(0.6) : accent).cgColor)
                addOutline(of: frame, to: context, transform: transform)
                context.strokePath()
            }
            drawHandles(of: frame, in: context, transform: transform, accent: accent)
        }

        // Locked layers: a padlock on the corner, and no handles.
        for id in selected where isLockedOnCard(id, in: side) {
            guard let layer = side.layer(id: id) else { continue }
            let box = viewRect(fromCard: layer.placement.boundingBox)
            drawLockBadge(at: CGPoint(x: box.maxX, y: box.minY), in: context)
        }

        // What the selection lines up with.
        if !interaction.snapLines.isEmpty {
            context.setStrokeColor(NSColor.systemPink.cgColor)
            context.setLineWidth(line)
            for snap in interaction.snapLines {
                context.move(to: snap.from.applying(transform))
                context.addLine(to: snap.to.applying(transform))
            }
            context.strokePath()
        }

        if let marquee = interaction.marquee {
            let rect = viewRect(fromCard: marquee)
            context.setFillColor(accent.withAlphaComponent(0.12).cgColor)
            context.fill(rect)
            context.setStrokeColor(accent.withAlphaComponent(0.8).cgColor)
            context.setLineWidth(line)
            context.stroke(rect)
        }
        interaction.drawnSelectionBounds = selectionDrawingBounds()
    }

    /// Adds a turned frame's outline, in the view, to the context's path.
    private func addOutline(of frame: SelectionFrame, to context: CGContext, transform: CGAffineTransform) {
        context.move(to: frame.point(u: 0, v: 0).applying(transform))
        context.addLine(to: frame.point(u: 2, v: 0).applying(transform))
        context.addLine(to: frame.point(u: 2, v: 2).applying(transform))
        context.addLine(to: frame.point(u: 0, v: 2).applying(transform))
        context.closePath()
    }

    /// The eight resize handles, white squares, and the knob above them on its stem.
    private func drawHandles(of frame: SelectionFrame, in context: CGContext, transform: CGAffineTransform, accent: NSColor) {
        let size = interactionPoints(SelectionMetrics.handleSize), knob = interactionPoints(SelectionMetrics.knobSize)
        let top = frame.point(u: 1, v: 0).applying(transform), knobCenter = knobLocation(of: frame, transform: transform)
        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(interactionPoints(1))
        context.move(to: top)
        context.addLine(to: knobCenter)
        context.strokePath()
        context.setFillColor(NSColor.white.cgColor)
        forEachHandle(of: frame, transform: transform) { handle, point in
            if handle == .rotate {
                let rect = CGRect(x: point.x - knob / 2, y: point.y - knob / 2, width: knob, height: knob)
                context.fillEllipse(in: rect)
                context.setLineWidth(interactionPoints(1.5))
                context.strokeEllipse(in: rect)
                context.setLineWidth(interactionPoints(1))
            } else {
                let rect = backingAlignedRect(CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size),
                                              options: .alignAllEdgesNearest)
                context.fill(rect)
                context.stroke(rect.insetBy(dx: interactionPoints(0.5), dy: interactionPoints(0.5)))
            }
        }
    }

    private func drawLockBadge(at center: CGPoint, in context: CGContext) {
        let diameter = interactionPoints(SelectionMetrics.lockBadgeSize)
        let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: interactionPoints(0.5)), blur: interactionPoints(2),
                          color: NSColor.black.withAlphaComponent(0.3).cgColor)
        context.setFillColor(NSColor.white.cgColor)
        context.fillEllipse(in: rect)
        context.restoreGState()
        guard let symbol = Self.lockSymbol else { return }
        let scale = interactionPoints(1), size = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        symbol.draw(in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// A small dark padlock for locked layers' badges.
    private static let lockSymbol: NSImage? = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked")?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(white: 0.3, alpha: 1)])))

    // MARK: Redrawing only what's needed

    /// The part of the view the selection, its handles, the hover outline, the marquee and alignment lines cover now.
    func selectionDrawingBounds() -> CGRect {
        let side = controller.side
        // Room for the handles, the knob on its stem and the lock badge around a selected layer.
        let room = interactionPoints(SelectionMetrics.knobDistance + SelectionMetrics.knobSize + SelectionMetrics.lockBadgeSize)
        var bounds = CGRect.null
        for id in controller.selectedLayerIDs {
            guard let layer = side.layer(id: id) else { continue }
            bounds = bounds.union(viewRect(fromCard: layer.placement.boundingBox).insetBy(dx: -room, dy: -room))
        }
        if let frame = interaction.liveFrame {
            bounds = bounds.union(viewRect(fromCard: frame.boundingBox).insetBy(dx: -room, dy: -room))
        }
        if let group = selectionContextGroup {
            bounds = bounds.union(viewRect(fromCard: group.placement.frame).insetBy(dx: -4, dy: -4))
        }
        if let id = interaction.hoveredLayerID, let layer = side.layer(id: id) {
            bounds = bounds.union(viewRect(fromCard: layer.placement.boundingBox).insetBy(dx: -4, dy: -4))
        }
        if let marquee = interaction.marquee {
            bounds = bounds.union(viewRect(fromCard: marquee).insetBy(dx: -4, dy: -4))
        }
        for line in interaction.snapLines {
            let a = viewPoint(fromCard: line.from), b = viewPoint(fromCard: line.to)
            bounds = bounds.union(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).insetBy(dx: -4, dy: -4))
        }
        return bounds
    }

    /// Redraws where the selection was drawn and where it is now, for changes that leave the card itself alone.
    func invalidateSelectionDrawing() {
        let before = interaction.drawnSelectionBounds, now = selectionDrawingBounds()
        if !before.isNull { setNeedsDisplay(before) }
        if !now.isNull { setNeedsDisplay(now) }
    }

    /// Redraws a layer's outline (for the hover outline coming or going).
    func invalidateOutline(of id: LayerID?) {
        guard let id, let layer = controller.side.layer(id: id) else { return }
        setNeedsDisplay(viewRect(fromCard: layer.placement.boundingBox).insetBy(dx: -4, dy: -4))
    }
}
