#if DEBUG
import AppKit
import DogTagsKit

/// A check of the canvas's mouse and keyboard handling that drives it with made-up events and prints what they did,
/// for development: `-DTCanvasCheck YES` with `-DTSample YES` runs it on the sample badge a moment after the window
/// opens (add `-DTSnapshot` so the app quits afterwards). Every line starts `DTCanvasCheck:`; failures say FAIL. It
/// undoes what it did, leaving a selection to look at.
///
/// `-DTCanvasPose several` (several selected, one of them locked, and a hover outline), `drag` (a move snapped to the
/// guide, mid-drag) or `inside` (a layer selected inside a group) sets the sample badge up to be pictured instead.
extension CardCanvasView {
    func scheduleInteractionCheckIfRequested() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "DTCanvasCheck") || defaults.string(forKey: "DTCanvasPose") != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self else { return }
            if defaults.bool(forKey: "DTCanvasCheck") { runInteractionCheck() }
            if let pose = defaults.string(forKey: "DTCanvasPose") { CanvasInteractionCheck(canvas: self).pose(pose) }
        }
    }

    func runInteractionCheck() {
        CanvasInteractionCheck(canvas: self).run()
    }
}

/// The steps of `-DTCanvasCheck`.
private final class CanvasInteractionCheck {
    let canvas: CardCanvasView
    var failures = 0

    init(canvas: CardCanvasView) {
        self.canvas = canvas
    }

    var controller: DesignController { canvas.controller }
    var side: CardSide { controller.side }

    func layer(named name: String) -> Layer? { side.allLayers.first { $0.name == name } }

    func expect(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if condition {
            print("DTCanvasCheck: ok \(name)")
        } else {
            failures += 1
            print("DTCanvasCheck: FAIL \(name) \(detail())")
        }
    }

    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }

    static func near(_ a: CGRect, _ b: CGRect, _ tolerance: Double = 1e-6) -> Bool {
        near(a.minX, b.minX, tolerance) && near(a.minY, b.minY, tolerance) && near(a.width, b.width, tolerance) && near(a.height, b.height, tolerance)
    }

    // MARK: Events

    func mouse(_ type: NSEvent.EventType, at point: CGPoint, modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        let location = canvas.convert(canvas.viewPoint(fromCard: point), to: nil)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func key(_ character: Int, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        let text = String(Character(UnicodeScalar(UInt32(character))!))
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: canvas.window?.windowNumber ?? 0, context: nil, characters: text,
                                charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode)!
    }

    /// One undo step's worth: the check runs within one pass of the run loop, so it groups undo steps itself, around
    /// just what records one (an empty group would still be an undo step). Anything else recording one stops the check.
    func step(_ body: () -> Void) {
        controller.undoManager?.beginUndoGrouping()
        body()
        controller.undoManager?.endUndoGrouping()
    }

    /// A click, which changes only the selection.
    func click(_ point: CGPoint, modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        canvas.mouseDown(with: mouse(.leftMouseDown, at: point, modifiers: modifiers, clicks: clicks))
        canvas.mouseUp(with: mouse(.leftMouseUp, at: point, modifiers: modifiers, clicks: clicks))
    }

    /// Presses at `from`, drags to `to` in a few steps holding `modifiers`, and releases, returning the alignment lines
    /// showing at the end of the drag. `records` says whether the drag makes an undo step.
    @discardableResult
    func drag(from: CGPoint, to: CGPoint, pressModifiers: NSEvent.ModifierFlags = [], modifiers: NSEvent.ModifierFlags = [],
              records: Bool = true, extra: (() -> Void)? = nil) -> [SnapLine] {
        var lines: [SnapLine] = []
        let body = { [self] in
            canvas.mouseDown(with: mouse(.leftMouseDown, at: from, modifiers: pressModifiers))
            for index in 1...6 {
                let t = Double(index) / 6
                canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t),
                                                modifiers: modifiers))
            }
            lines = canvas.interaction.snapLines
            extra?()
            canvas.mouseUp(with: mouse(.leftMouseUp, at: to, modifiers: modifiers))
        }
        if records { step(body) } else { body() }
        return lines
    }

    /// A key press; nudges record an undo step (group a burst of them with `step`), other keys here don't.
    func press(_ character: Int, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        canvas.keyDown(with: key(character, keyCode: keyCode, modifiers: modifiers))
    }

    func undo() {
        controller.undoManager?.undo()
    }

    /// A handle's spot on the card.
    func handlePoint(_ handle: SelectionHandle) -> CGPoint? {
        guard let frame = canvas.displayedHandleFrame else { return nil }
        switch handle {
        case let .resize(u, v): return frame.point(u: u, v: v)
        case .rotate: return canvas.cardPoint(fromView: canvas.knobLocation(of: frame, transform: canvas.cardTransform))
        }
    }

    // MARK: Poses for pictures

    func pose(_ name: String) {
        guard let photo = layer(named: "Photo Frame"), let nameLayer = layer(named: "Name"), let title = layer(named: "Title"),
              let seal = layer(named: "Seal"), let number = layer(named: "ID Number") else { return }
        let photoCenter = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)
        switch name {
        case "several":
            controller.editLayers([seal.id], "Lock") { $0.isLocked = true }
            controller.select([photo.id, nameLayer.id, seal.id])
            canvas.mouseMoved(with: mouse(.mouseMoved, at: CGPoint(x: number.placement.frame.midX, y: number.placement.frame.midY)))
        case "drag":
            click(photoCenter)
            canvas.mouseDown(with: mouse(.leftMouseDown, at: photoCenter))
            for index in 1...6 {
                let t = Double(index) / 6
                canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + 27.8 * t, y: photoCenter.y - 11.6 * t)))
            }
        case "inside":
            controller.editCurrentSide("Group") { side in
                guard let index = side.layers.firstIndex(where: { $0.id == nameLayer.id }) else { return }
                side.removeLayers([nameLayer.id, title.id])
                var group = Layer(name: "Name and Title", content: .group(GroupContent(layers: [nameLayer, title])),
                                  placement: Placement(x: 0, y: 0, width: 1, height: 1))
                group.refreshGroupBounds()
                side.layers.insert(group, at: index)
            }
            controller.select([title.id])
        default:
            print("DTCanvasCheck: no pose named \(name)")
        }
    }

    // MARK: The steps

    func run() {
        guard let undoManager = controller.undoManager, let photo = layer(named: "Photo Frame"), let name = layer(named: "Name"),
              let title = layer(named: "Title"), layer(named: "Seal") != nil else {
            print("DTCanvasCheck: FAIL needs the sample badge (-DTSample YES)")
            return
        }
        undoManager.groupsByEvent = false
        defer { undoManager.groupsByEvent = true }
        print("DTCanvasCheck: scale \(canvas.scale) points per mm, snapping within \(5 / canvas.scale) mm")
        let photoCenter = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)

        // Selecting.
        click(photoCenter)
        expect(controller.selectedLayerIDs == [photo.id], "click selects the layer under the pointer")
        click(CGPoint(x: -4, y: 20))
        expect(controller.selectedLayerIDs.isEmpty, "click on empty canvas deselects")
        click(photoCenter)
        click(CGPoint(x: 57, y: 24), modifiers: .shift)
        expect(controller.selectedLayerIDs == [photo.id, name.id], "Shift-click adds")
        click(photoCenter)
        expect(controller.selectedLayerIDs == [photo.id], "click on one of several selected selects it alone")
        click(CGPoint(x: 57, y: 24), modifiers: .shift)
        click(photoCenter, modifiers: .shift)
        expect(controller.selectedLayerIDs == [name.id], "Shift-click takes a selected layer out")
        canvas.mouseMoved(with: mouse(.mouseMoved, at: photoCenter))
        expect(canvas.interaction.hoveredLayerID == photo.id, "hovering outlines an unselected layer")

        // Moving.
        click(photoCenter)
        drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 10, y: photoCenter.y + 5), modifiers: .command)
        var frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(frame, CGRect(x: 15, y: 23, width: 24, height: 30)), "drag moves (Command: no snapping)", "\(frame)")
        expect(undoManager.undoActionName == "Move", "a move is one undo step named Move", undoManager.undoActionName)
        undo()
        expect(layer(named: "Photo Frame")?.placement == photo.placement, "undo puts it back")

        // Snapping to the guide at 33 mm while moving across, kept straight by Shift.
        let lines = drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 27.8, y: photoCenter.y + 0.4), modifiers: .shift)
        frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(frame.minX, 33) && Self.near(frame.minY, 18), "Shift-drag stays level and snaps its edge to the guide", "\(frame)")
        expect(lines.contains { Self.near($0.from.x, 33) && Self.near($0.to.x, 33) }, "an alignment line shows at the guide", "\(lines)")
        undo()

        // Escape mid-drag.
        let canUndoBefore = undoManager.undoActionName, escape = key(27, keyCode: 53)
        drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 8, y: photoCenter.y), modifiers: .command, records: false, extra: { [canvas] in
            canvas.keyDown(with: escape)
        })
        expect(layer(named: "Photo Frame")?.placement == photo.placement, "Escape cancels a drag")
        expect(undoManager.undoActionName == canUndoBefore, "a cancelled drag leaves no undo step", undoManager.undoActionName)

        // Option-drag duplicates.
        let count = side.layers.count
        drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 10, y: photoCenter.y), pressModifiers: .option, modifiers: [.option, .command])
        let copy = controller.selectedLayers.first
        let above = (side.layers.firstIndex { $0.id == photo.id }).map { $0 + 1 }
        expect(side.layers.count == count + 1 && copy?.id != photo.id && above.map { side.layers[$0].id } == copy?.id,
               "Option-drag moves a copy, just above the original")
        expect(Self.near(copy?.placement.x ?? 0, 15) && layer(named: "Photo Frame")?.placement == photo.placement, "the original stays put")
        expect(undoManager.undoActionName == "Duplicate", "named Duplicate", undoManager.undoActionName)
        undo()
        expect(side.layers.count == count, "undo takes the copy away")

        // Resizing by a handle.
        click(photoCenter)
        if let corner = handlePoint(.resize(u: 2, v: 2)) {
            drag(from: corner, to: CGPoint(x: corner.x + 6, y: corner.y + 6), modifiers: .command)
            frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 5, y: 18, width: 30, height: 36)), "corner handle resizes freely", "\(frame)")
            expect(undoManager.undoActionName == "Resize", "named Resize", undoManager.undoActionName)
            undo()
            drag(from: corner, to: CGPoint(x: corner.x + 6, y: corner.y + 1), modifiers: [.command, .shift])
            frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 5, y: 18, width: 30, height: 37.5)), "Shift keeps proportions", "\(frame)")
            undo()
        } else {
            expect(false, "the selection has handles")
        }
        if let edge = handlePoint(.resize(u: 2, v: 1)) {
            drag(from: edge, to: CGPoint(x: edge.x + 2, y: edge.y + 3), modifiers: [.command, .option])
            frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 3, y: 18, width: 28, height: 30)), "Option resizes from the center", "\(frame)")
            undo()
        }

        // Snapping a dragged edge: the right side to the guide at 33 mm.
        if let edge = handlePoint(.resize(u: 2, v: 1)) {
            let lines = drag(from: edge, to: CGPoint(x: 32.8, y: edge.y + 2))
            frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 5, y: 18, width: 28, height: 30)), "a dragged edge snaps to the guide", "\(frame)")
            expect(lines.contains { Self.near($0.from.x, 33) && Self.near($0.to.x, 33) }, "with its alignment line", "\(lines)")
            undo()
        }

        // Shift pressed mid-drag keeps the move level at once.
        let shiftDown = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [.command, .shift],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: canvas.window?.windowNumber ?? 0,
                                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)
        var levelled = CGRect.zero
        drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 10, y: photoCenter.y + 3), modifiers: .command, extra: { [canvas] in
            if let shiftDown { canvas.flagsChanged(with: shiftDown) }
            levelled = canvas.controller.side.layer(id: photo.id)?.placement.frame ?? .zero
        })
        expect(Self.near(levelled, CGRect(x: 15, y: 18, width: 24, height: 30)), "Shift pressed mid-drag levels the move", "\(levelled)")
        undo()

        // A hidden layer picked in the layers list: outlined, but no handles, and clicks pass through it.
        step { controller.editLayers([photo.id], "Hide") { $0.isHidden = true } }
        controller.select([photo.id])
        expect(canvas.displayedHandleFrame == nil, "a hidden layer has no handles")
        click(photoCenter)
        expect(controller.selectedLayerIDs.isEmpty, "a hidden layer can't be clicked")
        undo()

        // Turning by the knob.
        if let knob = handlePoint(.rotate) {
            drag(from: knob, to: CGPoint(x: photoCenter.x + 20, y: photoCenter.y))
            let rotation = layer(named: "Photo Frame")?.placement.rotation ?? 0
            expect(Self.near(rotation, 90, 1e-3), "the knob turns the layer", "\(rotation)")
            expect(undoManager.undoActionName == "Rotate", "named Rotate", undoManager.undoActionName)
            undo()
            let angle = -43 * Double.pi / 180
            drag(from: knob, to: CGPoint(x: photoCenter.x + 20 * cos(angle), y: photoCenter.y + 20 * sin(angle)), modifiers: .shift)
            let snapped = layer(named: "Photo Frame")?.placement.rotation ?? 0
            expect(Self.near(snapped, 45), "Shift turns in steps of 15°", "\(snapped)")
            undo()
        } else {
            expect(false, "the selection has a knob")
        }

        // Resizing a turned layer by its own axes: the opposite corner stays put.
        step { controller.editLayers([photo.id], "Rotate") { $0.placement.rotation = 30 } }
        if let corner = handlePoint(.resize(u: 2, v: 2)), let anchor = handlePoint(.resize(u: 0, v: 0)) {
            drag(from: corner, to: CGPoint(x: corner.x + 4, y: corner.y + 7), modifiers: .command)
            let turned = SelectionFrame(layer(named: "Photo Frame")!.placement)
            let kept = turned.point(u: 0, v: 0)
            expect(Self.near(kept.x, anchor.x, 1e-6) && Self.near(kept.y, anchor.y, 1e-6), "a turned layer resizes about its opposite corner",
                   "\(kept) vs \(anchor)")
            undo()
        }
        undo()

        // Nudging: one undo step for a burst.
        click(photoCenter)
        step {
            for _ in 0..<3 { press(NSRightArrowFunctionKey, keyCode: 124, modifiers: [.function, .numericPad]) }
            press(NSDownArrowFunctionKey, keyCode: 125, modifiers: [.function, .numericPad, .shift])
        }
        frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(frame.minX, 6.5) && Self.near(frame.minY, 23), "arrows nudge 0.5 mm, Shift-arrows 5 mm", "\(frame)")
        controller.stopContinuousEdit()
        undo()
        expect(layer(named: "Photo Frame")?.placement == photo.placement, "a burst of nudges undoes as one step")

        // Locked layers don't move.
        step { controller.editLayers([photo.id], "Lock") { $0.isLocked = true } }
        click(photoCenter)
        expect(controller.selectedLayerIDs.isEmpty, "a locked layer can't be clicked")
        controller.select([photo.id])
        expect(canvas.displayedHandleFrame == nil, "a locked layer has no handles")
        expect(canvas.changeableSelectionIDs().isEmpty, "nor can a drag or nudge move it")
        undo()

        // Tab through the layers.
        controller.select([])
        press(9, keyCode: 48)
        expect(controller.selectedLayerIDs == [side.layers[0].id], "Tab selects the backmost layer first")
        press(9, keyCode: 48)
        expect(controller.selectedLayerIDs == [side.layers[1].id], "Tab moves up")
        press(25, keyCode: 48, modifiers: .shift)
        expect(controller.selectedLayerIDs == [side.layers[0].id], "Shift-Tab moves down")
        press(27, keyCode: 53)
        expect(controller.selectedLayerIDs.isEmpty, "Escape deselects")

        // The marquee.
        drag(from: CGPoint(x: -5, y: 15), to: CGPoint(x: 31, y: 50), records: false)
        expect(controller.selectedLayerIDs == [photo.id], "the marquee selects what it touches", "\(controller.selectedLayers.map(\.name))")
        drag(from: CGPoint(x: -5, y: 15), to: CGPoint(x: 40, y: 50), records: false)
        expect(Set(controller.selectedLayers.map(\.name)) == ["Photo Frame", "Name", "Title", "ID Number"], "a bigger marquee selects more",
               "\(controller.selectedLayers.map(\.name))")

        // Several layers: one box, resized and turned as one.
        click(photoCenter)
        click(CGPoint(x: 57, y: 24), modifiers: .shift)
        let box = photo.placement.frame.union(name.placement.frame)
        expect(canvas.displayedHandleFrame.map { Self.near($0.rect, box) } ?? false, "several selected share one box")
        if let edge = handlePoint(.resize(u: 2, v: 1)) {
            drag(from: edge, to: CGPoint(x: edge.x - 7.6, y: edge.y), modifiers: .command)
            let resizedName = layer(named: "Name")?.placement.frame ?? .zero
            let factor = (box.width - 7.6) / box.width
            expect(Self.near(resizedName.width, 48 * factor, 1e-6) && Self.near(resizedName.minX, 5 + 28 * factor, 1e-6),
                   "resizing the box maps every layer in it", "\(resizedName)")
            undo()
        }

        // Groups: a click picks the group, a double-click goes in, Escape comes back out.
        let groupID = UUID()
        step {
            controller.editCurrentSide("Group") { side in
                guard let index = side.layers.firstIndex(where: { $0.id == name.id }) else { return }
                side.removeLayers([name.id, title.id])
                var group = Layer(id: groupID, name: "Name and Title", content: .group(GroupContent(layers: [name, title])),
                                  placement: Placement(x: 0, y: 0, width: 1, height: 1))
                group.refreshGroupBounds()
                side.layers.insert(group, at: index)
            }
        }
        click(CGPoint(x: 57, y: 24))
        expect(controller.selectedLayerIDs == [groupID], "a click picks the whole group")
        expect(canvas.currentSelectionHandles?.kind == .group, "a group shows its box")
        click(CGPoint(x: 57, y: 24), clicks: 2)
        expect(controller.selectedLayerIDs == [name.id], "a double-click picks the layer inside")
        click(CGPoint(x: 57, y: 32))
        expect(controller.selectedLayerIDs == [title.id], "then clicks pick among the group's layers")
        press(27, keyCode: 53)
        expect(controller.selectedLayerIDs == [groupID], "Escape goes back to the group")
        if let corner = handlePoint(.resize(u: 2, v: 2)) {
            drag(from: corner, to: CGPoint(x: corner.x + 12, y: corner.y), modifiers: .command)
            let resizedName = layer(named: "Name")?.placement.frame ?? .zero
            let resizedTitle = layer(named: "Title")?.placement.frame ?? .zero
            expect(Self.near(resizedName, CGRect(x: 33, y: 20, width: 60, height: 11.25)) && Self.near(resizedTitle, CGRect(x: 33, y: 31.25, width: 60, height: 7.5)),
                   "a group keeps its proportions as it's resized", "\(resizedName) \(resizedTitle)")
            undo()
        }
        if let knob = handlePoint(.rotate), let group = side.layer(id: groupID) {
            let center = CGPoint(x: group.placement.frame.midX, y: group.placement.frame.midY)
            let angle = (-90 + 31) * Double.pi / 180
            drag(from: knob, to: CGPoint(x: center.x + 30 * cos(angle), y: center.y + 30 * sin(angle)), modifiers: .shift)
            let turnedName = layer(named: "Name")
            expect(Self.near(turnedName?.placement.rotation ?? 0, 30), "a group turns its layers, in 15° steps with Shift",
                   "\(turnedName?.placement.rotation ?? 0)")
            undo()
        }
        undo()
        expect(side.layer(id: groupID) == nil, "the check's group is gone again")

        // The context menu and VoiceOver.
        click(CGPoint(x: 57, y: 24))
        click(photoCenter, modifiers: .shift)
        _ = canvas.menu(for: mouse(.rightMouseDown, at: photoCenter))
        expect(controller.selectedLayerIDs == [name.id, photo.id], "a right-click in the selection keeps it")
        click(CGPoint(x: -4, y: 20))
        let menu = canvas.menu(for: mouse(.rightMouseDown, at: photoCenter))
        expect(controller.selectedLayerIDs == [photo.id] && menu?.items.contains { $0.title == "Bring to Front" } == true,
               "a right-click selects the layer under it and offers the commands")
        let children = canvas.accessibilityChildren() ?? []
        let first = children.first as? CanvasLayerAccessibility
        expect(children.count == side.layers.filter { !$0.isHidden }.count && first?.accessibilityLabel() == "Header"
               && (first?.accessibilityFrame().width ?? 0) > 0, "VoiceOver finds the layers", "\(children.count) \(first?.accessibilityLabel() ?? "-")")

        // Leave a turned layer and a locked one selected, to look at.
        if let seal = layer(named: "Seal") { controller.select([seal.id]) }
        print("DTCanvasCheck: done, \(failures == 0 ? "all passed" : "\(failures) failed")")
    }
}
#endif
