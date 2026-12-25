#if DEBUG
import AppKit
import DogTagsKit

/// A check of the canvas's mouse and keyboard handling that drives it with made-up events and prints what they did,
/// for development: `-DTCanvasCheck YES` with `-DTSample YES` runs it on the sample badge a moment after the window
/// opens, and quits the app when it's done. Every line starts `DTCanvasCheck:`; failures say FAIL. It undoes what it
/// did. With `-DTSnapshot`, which quits the app at a set time, only the steps that run in one go are taken: the ones
/// that need events to go round between them (undo steps grouped by event, saving, closing a window) are left out.
///
/// `-DTCanvasPose several` (several selected, one of them locked, and a hover outline), `drag` (a move snapped to the
/// guide, mid-drag) or `inside` (a layer selected inside a group) sets the sample badge up to be pictured instead.
/// `-DTCanvasPerf YES` times dragging a layer over a side with 150 more on it. `-DTLightCheck YES` runs only the steps for the
/// previews under a black light and tilting, which `-DTCanvasCheck` ends with.
extension CardCanvasView {
    /// Set once the first window's canvas has scheduled the check, so windows the check opens don't run it again.
    private static var interactionCheckScheduled = false

    func scheduleInteractionCheckIfRequested() {
        let defaults = UserDefaults.standard
        let checks = defaults.bool(forKey: "DTCanvasCheck"), pose = defaults.string(forKey: "DTCanvasPose")
        let performance = defaults.bool(forKey: "DTCanvasPerf"), light = defaults.bool(forKey: "DTLightCheck")
        guard checks || pose != nil || performance || light, !Self.interactionCheckScheduled else { return }
        Self.interactionCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self else { return }
            if checks { runInteractionCheck() }
            if let pose { CanvasInteractionCheck(canvas: self).pose(pose) }
            if light {
                Task {
                    let check = CanvasInteractionCheck(canvas: self)
                    check.failures = await CanvasInteractionCheck.runLightChecks()
                    check.finish()
                    CanvasInteractionCheck.quitUnlessSnapshotting(failures: check.failures)
                }
            }
            if performance {
                let check = CanvasInteractionCheck(canvas: self)
                Task {
                    await check.measureDragging()
                    CanvasInteractionCheck.quitUnlessSnapshotting(failures: 0)
                }
            }
        }
    }

    func runInteractionCheck() {
        let check = CanvasInteractionCheck(canvas: self)
        check.run()
        guard !CanvasInteractionCheck.isSnapshotting else {
            print("DTCanvasCheck: note the steps that need events to go round (undo by event, saving, closing) run only without -DTSnapshot")
            check.finish()
            return
        }
        Task {
            await check.runEventChecks()
            check.failures += await CanvasInteractionCheck.runPreviewChecks()
            check.finish()
            // The sample's own copy too: the check quits without closing it.
            if let copy = check.controller.document?.autosavedContentsFileURL { try? FileManager.default.removeItem(at: copy) }
            CanvasInteractionCheck.quitUnlessSnapshotting(failures: check.failures)
        }
    }
}

/// The steps of `-DTCanvasCheck`.
final class CanvasInteractionCheck {
    let canvas: CardCanvasView
    var failures = 0

    static var isSnapshotting: Bool { UserDefaults.standard.string(forKey: "DTSnapshot") != nil }

    /// Quits once a check is done, as `-DTSnapshot` does: directly, since quitting normally would wait on the unsaved
    /// badges. A snapshot run is left to quit at its own time.
    static func quitUnlessSnapshotting(failures: Int) {
        guard !isSnapshotting else { return }
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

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

    /// A press of the mouse as the window delivers it: the typing editor's click monitor sees it first, then the
    /// canvas.
    func press(at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        let event = mouse(.leftMouseDown, at: point, modifiers: modifiers)
        canvas.chrome.textEditor?.clicked(event)
        canvas.mouseDown(with: event)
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
        let rulers = [canvas.enclosingScrollView?.horizontalRulerView, canvas.enclosingScrollView?.verticalRulerView]
            .compactMap { $0 as? CanvasRulerView }
        expect(rulers.count == 2 && rulers.allSatisfy { $0.pointer.map { hypot($0.x - photoCenter.x, $0.y - photoCenter.y) < 0.01 } ?? false },
               "both rulers mark where the pointer is", "\(rulers.map(\.pointer))")
        if let left = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, trackingNumber: 0,
                                             userData: nil) {
            canvas.mouseExited(with: left)
        }
        expect(rulers.allSatisfy { $0.pointer == nil }, "the marks go as the pointer leaves the canvas")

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
        // A guide snaps only while it shows: one at 15.5 mm, where nothing else lines up with the photo's edges or middle.
        let lone = Guide(axis: .vertical, position: 15.5)
        step { controller.perform("Add Guide", update: .guides) { $0.guides.append(lone) } }
        let overlaysBefore = controller.state.overlays
        let shown = drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 10.3, y: photoCenter.y), modifiers: .shift)
        frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(frame.minX, 15.5) && shown.contains { Self.near($0.from.x, 15.5) }, "a guide that shows snaps", "\(frame) \(shown)")
        undo()
        controller.state.overlays.showsGuides = false
        let hidden = drag(from: photoCenter, to: CGPoint(x: photoCenter.x + 10.3, y: photoCenter.y), modifiers: .shift)
        frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(frame.minX, 15.3) && !hidden.contains { Self.near($0.from.x, 15.5) }, "a hidden guide doesn't", "\(frame) \(hidden)")
        undo()
        controller.state.overlays = overlaysBefore
        undo()
        expect(controller.design.guides.count == 1, "the check's guide is gone again")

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

        runReviewChecks(photo: photo, name: name)
    }

    /// Prints how the check went, once every part of it has run, and leaves a turned layer selected to look at.
    func finish() {
        if let seal = layer(named: "Seal") { controller.select([seal.id]) }
        print("DTCanvasCheck: done, \(failures == 0 ? "all passed" : "\(failures) failed")")
    }

    // MARK: Review cases

    func runReviewChecks(photo: Layer, name: Layer) {
        guard let undoManager = controller.undoManager else { return }
        let photoCenter = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)
        let minimum = CardCanvasView.SelectionMetrics.minimumSide

        // A side dragged past the opposite one stops at the smallest size: nothing goes negative or stops being a number.
        click(photoCenter)
        if let edge = handlePoint(.resize(u: 2, v: 1)) {
            drag(from: edge, to: CGPoint(x: -5, y: edge.y), modifiers: .command)
            var frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 5, y: 18, width: minimum, height: 30)), "a side dragged past the opposite one stops at the smallest size",
                   "\(frame)")
            undo()
            drag(from: edge, to: CGPoint(x: -5, y: edge.y), modifiers: [.command, .option])
            frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            expect(Self.near(frame, CGRect(x: 17 - minimum / 2, y: 18, width: minimum, height: 30)), "and from the center, about the center", "\(frame)")
            undo()
        }
        if let corner = handlePoint(.resize(u: 2, v: 2)) {
            drag(from: corner, to: CGPoint(x: -5, y: 10), modifiers: [.command, .shift])
            let frame = layer(named: "Photo Frame")?.placement.frame ?? .zero
            let finite = [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite)
            expect(finite && frame.width > 0 && frame.height > 0 && Self.near(frame.minX, 5) && Self.near(frame.minY, 18),
                   "a corner dragged past the opposite one, keeping proportions, stays positive", "\(frame)")
            undo()
        }

        // Values from a damaged file: a layer turned by an angle too big to count in turns, a ruler or zone reaching
        // out of all bounds. The pointer over a handle, the rulers and the zones' hatching take them without stopping.
        let hugeTurn = 1e300
        step { controller.editLayers([photo.id], "Rotate") { $0.placement.rotation = hugeTurn } }
        controller.select([photo.id])
        if let corner = handlePoint(.resize(u: 2, v: 2)) {
            canvas.mouseMoved(with: mouse(.mouseMoved, at: corner))
            canvas.cursorUpdate(with: mouse(.mouseMoved, at: corner))
        }
        let cursors = [hugeTurn, -hugeTurn, .infinity, .nan].map {
            canvas.handleCursor(for: .resize(u: 2, v: 0), of: SelectionFrame(rect: photo.placement.frame, rotation: $0))
        }
        expect(cursors.count == 4, "the pointer over a handle of a layer turned by any angle gets a cursor")
        undo()
        let marks = CanvasRulerView.markIndexes(from: 0, to: 10, tick: 1)
        expect(marks == -1...11 && CanvasRulerView.markIndexes(from: 1e300, to: 2e300, tick: 1) == nil
               && CanvasRulerView.markIndexes(from: .nan, to: 5, tick: 1) == nil && CanvasRulerView.markIndexes(from: -.infinity, to: 0, tick: 1) == nil,
               "the rulers count marks only where there's a sensible number of them", "\(String(describing: marks))")
        let savedOverlays = UserDefaults.standard.object(forKey: CanvasOverlayOptions.defaultsKey)
        let showsZones = controller.state.overlays.showsZones
        controller.state.overlays.showsZones = true
        step {
            controller.editCurrentSide("Add Zone") { side in
                side.zones.append(Zone(kind: .signaturePanel, frame: Rect(CGRect(x: -1e300, y: 10, width: 2e300, height: 8))))
            }
        }
        canvas.display()
        expect(true, "a zone reaching out of all bounds draws")
        undo()
        controller.state.overlays.showsZones = showsZones
        UserDefaults.standard.set(savedOverlays, forKey: CanvasOverlayOptions.defaultsKey)

        // Undo pressed mid-drag drops the drag and undoes the step before it, leaving that step to redo.
        step { controller.editLayers([photo.id], "Rename") { $0.name = "Renamed Photo" } }
        click(photoCenter)
        canvas.mouseDown(with: mouse(.leftMouseDown, at: photoCenter))
        for index in 1...3 {
            canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + Double(index) * 2, y: photoCenter.y), modifiers: .command))
        }
        undo()
        canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + 9, y: photoCenter.y), modifiers: .command))
        canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: photoCenter.x + 9, y: photoCenter.y), modifiers: .command))
        let afterUndo = side.layer(id: photo.id)
        expect(afterUndo?.placement == photo.placement && afterUndo?.name == photo.name && !controller.isInteractive
               && canvas.interaction.drag == nil, "undo mid-drag drops the drag and undoes the step before", "\(String(describing: afterUndo?.placement))")
        expect(undoManager.canRedo && undoManager.redoActionName == "Rename", "leaving that step to redo", undoManager.redoActionName)

        // Nudges of one layer, then of another picked straight after, are two undo steps.
        click(photoCenter)
        step { press(NSRightArrowFunctionKey, keyCode: 124, modifiers: [.function, .numericPad]) }
        controller.select([name.id])
        step { press(NSRightArrowFunctionKey, keyCode: 124, modifiers: [.function, .numericPad]) }
        controller.stopContinuousEdit()
        undo()
        let nudgedPhoto = layer(named: "Photo Frame")?.placement.x ?? 0, nudgedName = layer(named: "Name")?.placement.x ?? 0
        expect(Self.near(nudgedPhoto, photo.placement.x + CardCanvasView.nudgeStep) && Self.near(nudgedName, name.placement.x),
               "nudging another layer straight after is an undo step of its own", "photo \(nudgedPhoto), name \(nudgedName)")
        if layer(named: "Photo Frame")?.placement != photo.placement { undo() }

        // A background changed on the front and then, straight after, on the back: two undo steps.
        let frontFill = controller.design.front.background, backFill = controller.design.back?.background
        let gray = Fill.solid(RGBAColor(white: 0.5)), darker = Fill.solid(RGBAColor(white: 0.4))
        controller.showSide(.front)
        step { controller.setBackground(gray, continuously: true) }
        controller.showSide(.back)
        step { controller.setBackground(darker, continuously: true) }
        controller.stopContinuousEdit()
        undo()
        expect(controller.design.front.background == gray && controller.design.back?.background == backFill,
               "a continuous change on another side is an undo step of its own")
        if controller.design.front.background != frontFill { undo() }
        controller.showSide(.front)

        // A picture whose page has no size isn't placed (its layer would have no size either).
        let empty = Self.pdf(mediaBox: "[0 0 0 0]"), letter = Self.pdf(mediaBox: "[0 0 72 36]")
        let sizes = "\(String(describing: ImageImport.pixelSize(of: empty, fileExtension: "pdf"))) \(String(describing: ImageImport.pixelSize(of: letter, fileExtension: "pdf")))"
        let emptyLayer = ImageImport.makeLayer(from: empty, fileExtension: "pdf", name: "Empty", in: controller)
        let letterLayer = ImageImport.makeLayer(from: letter, fileExtension: "pdf", name: "Letter", in: controller)
        expect(emptyLayer == nil, "a PDF whose page has no size isn't placed", "\(sizes) \(String(describing: emptyLayer?.placement))")
        expect(letterLayer.map { Self.near($0.placement.width / $0.placement.height, 2) } ?? false, "a PDF page with a size is", sizes)

        // Overlay choices carry over to new windows (and launches), as the units do. The saved choices are put back
        // exactly as they were afterwards.
        let overlays = controller.state.overlays
        controller.state.overlays.showsBleed.toggle()
        controller.state.overlays.showsZones.toggle()
        let fresh = EditorState().overlays
        controller.state.overlays = overlays
        let back = EditorState().overlays
        UserDefaults.standard.set(savedOverlays, forKey: CanvasOverlayOptions.defaultsKey)
        expect(fresh.showsBleed != overlays.showsBleed && fresh.showsZones != overlays.showsZones && back == overlays,
               "overlay choices carry over to new windows")

        // Diagonal handles have diagonal cursors on macOS 14 too, one for each diagonal.
        let diagonal = [1, 3, 5, 7].map { CardCanvasView.legacyResizeCursor(octant: $0) }
        expect(!diagonal.contains { $0 === NSCursor.crosshair } && diagonal[0] === diagonal[2] && diagonal[1] === diagonal[3]
               && diagonal[0] !== diagonal[1], "diagonal handles get diagonal cursors without macOS 15")

        runVisualChecks()

        // The text being typed, as VoiceOver and the Edit menu see it.
        canvas.beginTextEditing(name.id)
        if let textView = canvas.chrome.textEditor?.textView {
            textView.insertText("Typed", replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
            let children = canvas.accessibilityChildren() ?? []
            expect(children.contains { ($0 as AnyObject) === textView }, "VoiceOver finds the text being typed",
                   "\(children.count) children, parent \(String(describing: textView.accessibilityParent()))")
            let item = NSMenuItem(title: "Undo Move", action: #selector(UndoCommands.undo(_:)), keyEquivalent: "z")
            let respondsToMenus = textView.responds(to: #selector(NSMenuItemValidation.validateMenuItem(_:)))
            let enabled = respondsToMenus ? textView.validateMenuItem(item) : textView.validateUserInterfaceItem(item)
            expect(enabled && item.title == "Undo Typing", "the Edit menu offers to undo the typing", "\(item.title), menus \(respondsToMenus)")
            print("DTCanvasCheck: note the text view uses \(textView.textLayoutManager == nil ? "TextKit 1" : "TextKit 2")")
        } else {
            expect(false, "typing starts")
        }
        canvas.endTextEditing(commit: false)

        // The preview as printed draws text in a printer's dots, which aren't quite where the screen's are.
        if !canvas.preview.isOn { measureTextEditor(name: name) }
    }

    /// What a look at the window found: ruler labels cut off by the corner, zone tags hard to read or over the artwork,
    /// soft overlay lines, zones placed over each other, and the zoom control lost on a pale canvas.
    func runVisualChecks() {
        // A ruler label the corner would cut into ("−10" read "10") is left out, as is one the ruler's end would.
        let span: ClosedRange<CGFloat> = CanvasRulerView.thickness...600
        expect(!CanvasRulerView.labelFits(from: CanvasRulerView.thickness - 0.5, length: 14, in: span)
               && CanvasRulerView.labelFits(from: CanvasRulerView.thickness, length: 14, in: span)
               && !CanvasRulerView.labelFits(from: 590, length: 14, in: span), "ruler labels the corner or the end would cut into are left out")

        // A zone's tag: dark words on the zone's color, at least 4.5:1 in light and dark mode; and only inside a zone
        // that holds it.
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            var ratio = 0.0
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                ratio = Self.contrast(of: OverlayColor.tagText, on: OverlayColor.zone)
            }
            expect(ratio >= 4.5, "a zone's tag reads in \(name == .aqua ? "light" : "dark") mode", String(format: "%.1f:1", ratio))
        }
        let words = CGSize(width: 50, height: 11), roomy = CGRect(x: 10, y: 10, width: 80, height: 30)
        let tag = CardCanvasView.zoneTagRect(textSize: words, in: roomy)
        expect(tag.map { roomy.contains($0) } == true && CardCanvasView.zoneTagRect(textSize: words, in: CGRect(x: 10, y: 10, width: 40, height: 30)) == nil
               && CardCanvasView.zoneTagRect(textSize: words, in: CGRect(x: 10, y: 10, width: 80, height: 12)) == nil,
               "a zone's tag goes inside the zone, or nowhere when it doesn't fit", "\(String(describing: tag))")

        // The bleed and safe-area lines lie on whole device pixels at any zoom, so they're sharp.
        if let window = canvas.window?.windowController as? BadgeWindowController {
            var soft: [String] = []
            for zoom in [0, 1, 4] as [CGFloat] {
                if zoom == 0 { window.canvasController.zoomToFit() } else { window.canvasController.setZoom(zoom) }
                for (label, outset) in [("bleed", controller.design.margins.bleed * canvas.scale), ("safe area", -controller.design.margins.safe * canvas.scale)] {
                    let band = canvas.convertToBacking(canvas.overlayCardLine(outset: outset).insetBy(dx: -0.5, dy: -0.5))
                    let edges = [band.minX, band.minY, band.maxX, band.maxY]
                    if !edges.allSatisfy({ abs($0 - $0.rounded()) < 0.001 }) { soft.append(String(format: "%@ at %.2f: %@", label, canvas.scale, "\(band)")) }
                }
            }
            window.canvasController.zoomToFit()
            expect(soft.isEmpty, "the bleed and safe-area lines fall on whole device pixels", soft.joined(separator: "; "))
        }

        // A signature panel and a hologram patch added by hand start clear of each other, on every card.
        let sizes = CardStock.standard.flatMap { [CGSize(width: $0.width, height: $0.height), CGSize(width: $0.height, height: $0.width)] }
            + [CGSize(width: 90, height: 60), CGSize(width: 60, height: 90)]
        let crowded = sizes.filter { size in
            let panel = DesignController.defaultFrame(for: .signaturePanel, on: size), patch = DesignController.defaultFrame(for: .holoPatch, on: size)
            let card = CGRect(origin: .zero, size: size)
            return panel.intersects(patch) || !card.contains(panel) || !card.contains(patch)
        }
        expect(crowded.isEmpty, "a signature panel and a hologram patch start clear of each other", crowded.map { "\($0)" }.joined(separator: ", "))

        // Frosted glass's zoom control has an edge and a shadow, to show on a pale canvas.
        if !GlassLook.isLiquid, let window = canvas.window?.windowController as? BadgeWindowController,
           let zoom = window.canvasController.zoomControl {
            zoom.layoutSubtreeIfNeeded()
            zoom.updateLayer()
            let layer = zoom.layer
            expect((layer?.borderWidth ?? 0) > 0 && (layer?.shadowOpacity ?? 0) > 0 && layer?.shadowPath != nil,
                   "frosted glass's zoom control has an edge and a shadow")
        } else {
            print("DTCanvasCheck: note the zoom control is on Liquid Glass (-DTFrostedGlass YES checks its frosted edge)")
        }
    }

    /// The contrast ratio (as WCAG counts it) of `text` drawn on `fill`, both as the current appearance has them.
    static func contrast(of text: NSColor, on fill: NSColor) -> Double {
        guard let words = text.usingColorSpace(.sRGB), let ground = fill.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func luminance(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> Double {
            0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        // See-through words show the fill through them.
        let alpha = words.alphaComponent
        let shown = luminance(words.redComponent * alpha + ground.redComponent * (1 - alpha), words.greenComponent * alpha + ground.greenComponent * (1 - alpha),
                              words.blueComponent * alpha + ground.blueComponent * (1 - alpha))
        let under = luminance(ground.redComponent, ground.greenComponent, ground.blueComponent)
        return (max(shown, under) + 0.05) / (min(shown, under) + 0.05)
    }

    /// Where typed text sits compared with where the card draws it, for each alignment, spacing and fit, at a few zooms.
    func measureTextEditor(name: Layer) {
        guard let window = canvas.window?.windowController as? BadgeWindowController else { return }
        let configurations: [(String, (inout TextContent) -> Void)] = [
            ("left top", { $0.alignment = .left; $0.verticalAlignment = .top }),
            ("center middle", { $0.alignment = .center; $0.verticalAlignment = .middle }),
            ("right bottom", { $0.alignment = .right; $0.verticalAlignment = .bottom }),
            ("justified wrapped", { $0.alignment = .justified; $0.verticalAlignment = .top; $0.fit = .none
                $0.string = "Alexandra Montgomery Smithson of the Northern Office" }),
            ("letter spacing centered", { $0.alignment = .center; $0.letterSpacing = 2 }),
            ("letter spacing right", { $0.alignment = .right; $0.letterSpacing = -0.5 }),
            ("line spacing", { $0.alignment = .left; $0.verticalAlignment = .top; $0.fit = .none; $0.lineSpacing = 1.5
                $0.string = "First Line\nSecond Line" }),
            ("line spacing middle", { $0.alignment = .center; $0.verticalAlignment = .middle; $0.fit = .none; $0.lineSpacing = 0.8
                $0.string = "First Line\nSecond Line" }),
            ("shrink to fit", { $0.alignment = .left; $0.fit = .shrinkToFit; $0.string = "A Much Longer Name Than Fits The Box" }),
            ("uppercase", { $0.alignment = .left; $0.textCase = .uppercase }),
            ("lowercase", { $0.alignment = .center; $0.textCase = .lowercase; $0.string = "FULL Name" }),
            ("two lines bottom right", { $0.alignment = .right; $0.verticalAlignment = .bottom; $0.fit = .none
                $0.string = "First Line\nSecond" }),
            ("right to left", { $0.alignment = .right; $0.string = "שלום עולם" }),
            ("emoji", { $0.alignment = .center; $0.string = "Full 😀 Name" }),
            ("other font", { $0.font = FontSpec(name: "Georgia-Italic", family: "Georgia", size: 13) }),
            ("missing face", { $0.font = FontSpec(name: "Georgia-NoSuchFace", family: "Georgia", size: 13) }),
        ]
        // Emoji are known to move (their pictures' widths don't scale with the type size): noted rather than checked. The
        // words of a justified line can sit a little differently (Core Text spreads letters too, TextKit only spaces);
        // its ends are checked.
        let noted: Set<String> = ["emoji"]
        let closeUp: Set<String> = ["left top", "center middle", "two lines bottom right"]
        for zoom in [0, 1, 4, 16] as [CGFloat] {
            if zoom == 0 { window.canvasController.zoomToFit() } else { window.canvasController.setZoom(zoom) }
            let percent = canvas.scale / Units.pointsPerMillimeter * 100
            var worst = 0.0
            for (label, configure) in configurations where zoom < 16 || closeUp.contains(label) {
                step { controller.editLayers([name.id], "Style") { layer in if var text = layer.text { configure(&text); layer.text = text } } }
                if let shift = textJump(name.id) {
                    let jump = shift.most
                    if noted.contains(label) {
                        print(String(format: "DTCanvasCheck: note zoom %.0f%% %@: the text moves %.0f px as typing starts (%@)", percent, label,
                                     jump, shift.description))
                    } else {
                        worst = max(worst, jump)
                        expect(jump <= 1, String(format: "zoom %.0f%% %@: the text stays put as typing starts", percent, label), shift.description)
                    }
                } else {
                    expect(false, "the text can be pictured, typed and not", label)
                }
                undo()
            }
            print(String(format: "DTCanvasCheck: note at %.0f%% the text moves at most %.0f px as typing starts", percent, worst))
        }
        window.canvasController.zoomToFit()
    }

    /// How far each side of the box around some ink moves, in device pixels.
    struct InkShift {
        var left, right, top, bottom: Double
        var most: Double { max(left, right, top, bottom) }
        var description: String { String(format: "left %.0f, right %.0f, top %.0f, bottom %.0f px", left, right, top, bottom) }
    }

    /// How far a text layer's ink moves, in device pixels, between the card drawing it and typing starting on it. Each
    /// picture is compared with one of the same place without the text, in the same state (typing draws a frame of its
    /// own).
    func textJump(_ id: LayerID) -> InkShift? {
        guard let layer = side.layer(id: id) else { return nil }
        controller.select([])
        canvas.setHoveredLayer(nil)
        let rect = canvas.viewRect(fromCard: layer.placement.frame).insetBy(dx: -10, dy: -10).integral
        let drawn = capture(rect)
        step { controller.editLayers([id], "Hide") { $0.isHidden = true } }
        let drawnBare = capture(rect)
        undo()
        canvas.beginTextEditing(id)
        defer { canvas.endTextEditing(commit: false) }
        guard let textView = canvas.chrome.textEditor?.textView else { return nil }
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        textView.insertionPointColor = .clear
        let typed = capture(rect)
        textView.isHidden = true
        let typedBare = capture(rect)
        textView.isHidden = false
        guard let drawn, let drawnBare, let typed, let typedBare, let drawnInk = Self.inkBox(drawn, against: drawnBare),
              let typedInk = Self.inkBox(typed, against: typedBare) else { return nil }
        // Bitmap rows count down from the top.
        return InkShift(left: abs(drawnInk.minX - typedInk.minX), right: abs(drawnInk.maxX - typedInk.maxX),
                        top: abs(drawnInk.minY - typedInk.minY), bottom: abs(drawnInk.maxY - typedInk.maxY))
    }

    /// Part of the canvas as it draws now, in device pixels.
    func capture(_ rect: NSRect) -> NSBitmapImageRep? {
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        canvas.cacheDisplay(in: rect, to: rep)
        return rep
    }

    /// The box around the pixels where `picture` differs from `background` (a picture of the same place), in device
    /// pixels.
    static func inkBox(_ picture: NSBitmapImageRep, against background: NSBitmapImageRep) -> CGRect? {
        guard let a = picture.bitmapData, let b = background.bitmapData, picture.pixelsWide == background.pixelsWide,
              picture.pixelsHigh == background.pixelsHigh, picture.bytesPerRow == background.bytesPerRow,
              picture.bitsPerPixel == background.bitsPerPixel else { return nil }
        let bytes = picture.bitsPerPixel / 8, rowBytes = picture.bytesPerRow
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for y in 0..<picture.pixelsHigh {
            for x in 0..<picture.pixelsWide {
                let start = y * rowBytes + x * bytes
                var difference = 0
                for k in 0..<bytes { difference += abs(Int(a[start + k]) - Int(b[start + k])) }
                guard difference > 60 else { continue }
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        return minX <= maxX ? CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1) : nil
    }

    /// A one-page PDF with the given media box.
    static func pdf(mediaBox: String) -> Data {
        let objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
                       "<< /Type /Page /Parent 2 0 R /MediaBox \(mediaBox) >>"]
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { text += String(format: "%010d 00000 n \n", offset) }
        text += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(text.utf8)
    }

    /// A small PNG.
    static func png() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        return rep?.representation(using: .png, properties: [:]) ?? Data()
    }

    // MARK: Event checks

    /// Waits, letting the run loop go round as it does between events: undo steps made in one pass close at its end.
    func pause(_ seconds: Double = 0.03) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Ends what's been done as an event's handling does: AppKit closes the undo group opened since, which it leaves
    /// open for changes made outside any event, as these are. An empty event does it.
    func endEvent() async {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(event, atStart: false)
        }
        await pause()
    }

    /// Starts typing into a layer on `canvas` and replaces its text, as typing does.
    @discardableResult
    func type(_ string: String, into id: LayerID, on canvas: CardCanvasView? = nil) -> NSTextView? {
        let canvas = canvas ?? self.canvas
        canvas.beginTextEditing(id)
        guard let textView = canvas.chrome.textEditor?.textView else { return nil }
        textView.insertText(string, replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
        return textView
    }

    /// Steps that need the run loop to go round between events, as it does for real: undo steps grouped by event,
    /// saving and closing.
    func runEventChecks() async {
        guard let undoManager = controller.undoManager, let name = layer(named: "Name"), let photo = layer(named: "Photo Frame"),
              let window = canvas.window?.windowController as? BadgeWindowController else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let original = name.text?.string ?? ""
        let photoCenter = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)
        func nameText() -> String? { side.layer(id: name.id)?.text?.string }
        func undoTyping() { if nameText() != original { undoManager.undo() } }
        await pause()

        // Typing ended by something that goes on to change the badge in the same event: two undo steps, so undoing
        // the change keeps the typing.
        type("Typed Then Guide", into: name.id)
        await pause()
        let guideStart = CGPoint(x: 33, y: 50), guideEnd = CGPoint(x: 40, y: 50)
        NSApp.postEvent(mouse(.leftMouseDragged, at: guideEnd), atStart: false)
        NSApp.postEvent(mouse(.leftMouseUp, at: guideEnd), atStart: false)
        let guidePress = mouse(.leftMouseDown, at: guideStart)
        canvas.chrome.textEditor?.clicked(guidePress)
        let levelAfterTyping = undoManager.groupingLevel
        canvas.mouseDown(with: guidePress)
        await pause()
        expect(levelAfterTyping == 0 && undoManager.groupsByEvent, "typing ended by a click is an undo step closed at once",
               "grouping level \(levelAfterTyping)")
        expect(undoManager.undoActionName == "Move Guide", "a guide dragged while typing moves", undoManager.undoActionName)
        undoManager.undo()
        expect(controller.design.guides.first?.position == 33 && nameText() == "Typed Then Guide",
               "undoing a guide moved straight after typing keeps the typing", "\(nameText() ?? "-")")
        undoTyping()

        type("Typed Then Dropped", into: name.id)
        await pause()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("DTCanvasCheck.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setData(Self.png(), forType: .png)
        let dropPoint = canvas.convert(canvas.viewPoint(fromCard: CGPoint(x: 60, y: 45)), to: nil)
        let count = side.layers.count
        _ = canvas.performDragOperation(CheckDraggingInfo(pasteboard: pasteboard, location: dropPoint, window: canvas.window))
        await pause()
        expect(side.layers.count == count + 1 && undoManager.undoActionName == "Add Image", "a picture dropped while typing is placed",
               undoManager.undoActionName)
        undoManager.undo()
        expect(side.layers.count == count && nameText() == "Typed Then Dropped", "undoing a picture dropped straight after typing keeps the typing",
               "\(nameText() ?? "-")")
        undoTyping()

        type("Typed Then Moved", into: name.id)
        await pause()
        press(at: photoCenter)
        await pause()
        for index in 1...3 {
            canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + Double(index) * 3, y: photoCenter.y), modifiers: .command))
            await pause(0.01)
        }
        canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: photoCenter.x + 9, y: photoCenter.y), modifiers: .command))
        await pause()
        expect(undoManager.undoActionName == "Move", "a layer pressed and dragged while typing moves", undoManager.undoActionName)
        undoManager.undo()
        expect(side.layer(id: photo.id)?.placement == photo.placement && nameText() == "Typed Then Moved",
               "undoing a layer moved straight after typing keeps the typing", "\(nameText() ?? "-")")
        undoTyping()

        // A picture dropped on the zoom control lands on the card under it.
        let zoomControl = window.canvasController.zoomControl
        let layersBefore = side.layers.count
        let controlPoint = zoomControl.map { $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) } ?? .zero
        let accepted = zoomControl?.performDragOperation(CheckDraggingInfo(pasteboard: pasteboard, location: controlPoint, window: canvas.window))
        await pause()
        expect(zoomControl?.registeredDraggedTypes.contains(.png) == true && accepted == true && side.layers.count == layersBefore + 1,
               "a picture dropped on the zoom control is placed", "\(String(describing: accepted)) \(side.layers.count - layersBefore)")
        if side.layers.count > layersBefore { undoManager.undo() }

        // A command chosen while typing finishes the typing as a step of its own.
        type("Typed Then Arranged", into: name.id)
        await pause()
        window.dtBringToFront(nil)
        await pause()
        let arranged = undoManager.undoActionName
        undoManager.undo()
        expect(nameText() == "Typed Then Arranged", "a command chosen while typing is undone on its own, leaving the typing", arranged)
        undoTyping()
        expect(nameText() == original && side.layers.map(\.id) == controller.design.front.layers.map(\.id), "the typing checks leave the badge as it was")

        // A control dragged (a slider, a dial) and held still on the way, for longer than the pause that ends other
        // continuous changes, makes one undo step, ended by the drag's end.
        let beforeTurn = controller.design
        controller.select([photo.id])
        func turn(_ degrees: Double) async {
            controller.editSelectedLayersContinuously("Rotate", key: "check.turn") { $0.placement.rotation = degrees }
            await endEvent()
        }
        func angle() -> Double { layer(named: "Photo Frame")?.placement.rotation ?? -1 }
        func undoTurns() { while controller.design != beforeTurn, undoManager.canUndo { undoManager.undo() } }
        controller.beginContinuousGesture()
        await turn(10)
        await pause(1.2)
        await turn(20)
        controller.stopContinuousEdit()
        undoManager.undo()
        expect(controller.design == beforeTurn, "a drag held still on the way is one undo step", "angle \(angle()) after one undo")
        undoTurns()
        // Changes with no drag going on (a stepper clicked, say) that pause are steps of their own.
        await turn(10)
        await pause(1.2)
        await turn(20)
        undoManager.undo()
        expect(angle() == 10, "changes that pause, with no drag going on, are undo steps of their own", "angle \(angle()) after one undo")
        undoTurns()
        // When macOS saves the badge in the middle of a drag, there's still more to save after it.
        controller.beginContinuousGesture()
        await turn(10)
        controller.document?.updateChangeCount(.changeCleared)
        await turn(20)
        await turn(30)
        controller.stopContinuousEdit()
        expect(controller.document?.hasUnautosavedChanges == true, "what's changed after a save in the middle of a drag needs saving")
        undoManager.undo()
        expect(angle() == 10 && controller.document?.hasUnautosavedChanges == false, "and is an undo step of its own, back to what was saved", "angle \(angle()) after one undo")
        undoTurns()
        // A drag cut short (its control gone with the selection, before its end came) doesn't hold later changes together.
        controller.beginContinuousGesture()
        await turn(10)
        controller.select([name.id])
        controller.select([photo.id])
        await turn(20)
        await pause(1.2)
        await turn(30)
        undoManager.undo()
        expect(angle() == 20, "a drag cut short by a change of selection leaves later changes to pause as usual", "angle \(angle()) after one undo")
        undoTurns()
        print(String(format: "DTCanvasCheck: note undo grouping checks took %.2f s", ProcessInfo.processInfo.systemUptime - started))

        await runDocumentChecks()
        print(String(format: "DTCanvasCheck: note event checks took %.2f s", ProcessInfo.processInfo.systemUptime - started))
    }

    /// The parts of a badge's window, held weakly, to see that they go once it's closed.
    struct WindowParts {
        weak var document: BadgeDocument?
        weak var windowController: BadgeWindowController?
        weak var window: NSWindow?
        weak var canvasController: CanvasViewController?
        weak var canvas: CardCanvasView?
        weak var controller: DesignController?

        var alive: [String] {
            [("document", document as AnyObject?), ("window controller", windowController), ("window", window),
             ("canvas controller", canvasController), ("canvas", canvas), ("design controller", controller)]
                .filter { $0.1 != nil }.map(\.0)
        }
    }

    /// Saving and closing a second badge while typing on it, and what closing a badge leaves behind.
    func runDocumentChecks() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DTCanvasCheck-\(UUID().uuidString).dogtags")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("DTCanvasCheck-\(UUID().uuidString).dogtags")
        let reverted = FileManager.default.temporaryDirectory.appendingPathComponent("DTCanvasCheck-\(UUID().uuidString).dogtags")
        let closed = FileManager.default.temporaryDirectory.appendingPathComponent("DTCanvasCheck-\(UUID().uuidString).dogtags")
        defer {
            for file in [url, other, reverted, closed] { try? FileManager.default.removeItem(at: file) }
        }
        await changeAfterRevert(reverted)
        let typedIn = await saveAndCloseWhileTyping(url)
        let closedWhileTyping = await closeWhileTyping(closed)
        let edited = await editAndClose(other)
        for _ in 1...20 where !(edited.alive + closedWhileTyping.alive + typedIn.alive).isEmpty {
            await pause(0.1)
        }
        expect(edited.alive.isEmpty, "closing a badge frees its window and everything in it", "still alive: \(edited.alive)")
        expect(closedWhileTyping.alive.isEmpty, "closing a badge while typing frees it as well", "still alive: \(closedWhileTyping.alive)")
        expect(typedIn.alive.isEmpty, "saving a badge while typing, then closing it, frees it as well", "still alive: \(typedIn.alive)")
    }

    /// Opens a badge, types on it and closes it while typing (which finishes typing, as the document asks).
    func closeWhileTyping(_ url: URL) async -> WindowParts {
        guard let window = await openSecondBadge(savedTo: url), let document = window.document as? BadgeDocument,
              let nameID = window.controller.side.layers.first(where: { $0.name == "Name" })?.id else {
            expect(false, "a badge to close while typing opens")
            return WindowParts()
        }
        let parts = WindowParts(document: document, windowController: window, window: window.window, canvasController: window.canvasController,
                                canvas: window.canvas, controller: window.controller)
        type("Typed", into: nameID, on: window.canvas)
        await pause()
        window.window?.performClose(nil)
        for _ in 1...30 where !document.windowControllers.isEmpty { await pause(0.1) }
        expect(document.windowControllers.isEmpty, "a badge closed while typing closes")
        return parts
    }

    /// A background changed continuously (as the color panel changes it) and then, straight after Revert, changed again:
    /// the second change is an undo step, and the badge shows as edited.
    func changeAfterRevert(_ url: URL) async {
        guard let window = await openSecondBadge(savedTo: url), let document = window.document as? BadgeDocument,
              let controller = window.controller else {
            return expect(false, "a badge to revert opens and saves")
        }
        func revert() {
            do {
                try document.revert(toContentsOf: url, ofType: BadgeFile.typeIdentifier)
            } catch {
                expect(false, "Revert", error.localizedDescription)
            }
        }
        controller.setBackground(.solid(RGBAColor(white: 0.5)), continuously: true)
        await endEvent()
        revert()
        controller.setBackground(.solid(RGBAColor(white: 0.4)), continuously: true)
        await endEvent()
        expect(document.undoManager?.canUndo == true && document.isDocumentEdited, "a change straight after Revert is an undo step",
               "can undo \(document.undoManager?.canUndo == true), edited \(document.isDocumentEdited)")
        revert()
        document.close()
        await pause()
    }

    /// A second badge, saved to `url`, with its window: nil if it didn't open.
    func openSecondBadge(savedTo url: URL) async -> BadgeWindowController? {
        let document = BadgeDocument(design: SampleDesign.make())
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        guard let window = document.windowControllers.first as? BadgeWindowController else { return nil }
        let saved: Bool = await withCheckedContinuation { continuation in
            document.save(to: url, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { error in continuation.resume(returning: error == nil) }
        }
        return saved ? window : nil
    }

    /// Opens a badge, moves a layer and closes it, as anyone might.
    func editAndClose(_ url: URL) async -> WindowParts {
        guard let window = await openSecondBadge(savedTo: url), let document = window.document as? BadgeDocument,
              let photo = window.controller.side.layers.first(where: { $0.name == "Photo Frame" }) else {
            expect(false, "a third badge opens")
            return WindowParts()
        }
        let parts = WindowParts(document: document, windowController: window, window: window.window, canvasController: window.canvasController,
                                canvas: window.canvas, controller: window.controller)
        window.controller.editLayers([photo.id], "Move") { $0.placement.x += 2 }
        window.controller.select([photo.id])
        await pause()
        window.window?.performClose(nil)
        await pause(0.4)
        expect(document.windowControllers.isEmpty, "the third badge closes")
        return parts
    }

    func saveAndCloseWhileTyping(_ url: URL) async -> WindowParts {
        guard let window = await openSecondBadge(savedTo: url), let document = window.document as? BadgeDocument,
              let nameID = window.controller.side.layers.first(where: { $0.name == "Name" })?.id else {
            expect(false, "a second badge opens and saves")
            return WindowParts()
        }
        let parts = WindowParts(document: document, windowController: window, window: window.window, canvasController: window.canvasController,
                                canvas: window.canvas, controller: window.controller)
        expect(!document.isDocumentEdited, "the second badge saves")
        func savedName() -> String? {
            guard let data = try? Data(contentsOf: url), let file = try? BadgeFile.read(data) else { return nil }
            return file.design.front.layers.first { $0.name == "Name" }?.text?.string
        }

        // ⌘S while typing: the text is saved and the badge, and its window, are unedited afterwards.
        type("Saved While Typing", into: nameID, on: window.canvas)
        await pause()
        expect(document.isDocumentEdited && window.window?.isDocumentEdited == true, "typing marks the badge edited",
               "document \(document.isDocumentEdited), window \(window.window?.isDocumentEdited == true)")
        // What File ▸ Save sends (to this badge, whichever window has the keys).
        document.save(nil)
        await pause(0.3)
        expect(savedName() == "Saved While Typing", "⌘S while typing saves the text", savedName() ?? "-")
        expect(!document.isDocumentEdited && window.window?.isDocumentEdited == false, "and leaves the badge and its window unedited",
               "document \(document.isDocumentEdited), window \(window.window?.isDocumentEdited == true)")

        // Closing while typing keeps the text.
        type("Closed While Typing", into: nameID, on: window.canvas)
        await pause()
        window.window?.performClose(nil)
        await pause(0.4)
        expect(document.windowControllers.isEmpty, "closing while typing closes the window")
        expect(savedName() == "Closed While Typing", "closing while typing keeps the text", savedName() ?? "-")
        return parts
    }

    // MARK: Dragging speed

    /// `-DTCanvasPerf YES`: drags a layer across the sample badge, then across it with 150 more layers on it, showing the design and
    /// showing it as printed, and prints how long each step took, the run loop going round after each (the panels following, the canvas
    /// drawing), and how long the canvas takes to draw all of it.
    func measureDragging() async {
        guard let undoManager = controller.undoManager, let window = canvas.window?.windowController as? BadgeWindowController, layer(named: "Photo Frame") != nil else {
            print("DTCanvasPerf: needs the sample badge (-DTSample YES)")
            return
        }
        let source = canvas.preview.source
        canvas.preview.source = PreviewSamples([PreviewSamples.badger])
        let card = controller.design.size
        let crowd = (0..<150).map { index -> Layer in
            let x = Double(index % 15) * card.width / 15, y = Double(index / 15) * card.height / 10
            let placement = Placement(x: x, y: y, width: card.width / 16, height: card.height / 11)
            if index % 3 == 0 {
                return Layer(name: "Text \(index)", content: .text(TextContent(string: "Line \(index)")), placement: placement)
            }
            let shape = ShapeContent(kind: index % 2 == 0 ? .ellipse : .roundedRectangle, fill: .solid(RGBAColor(white: Double(index % 10) / 10)))
            return Layer(name: "Shape \(index)", content: .shape(shape), placement: placement)
        }
        for isCrowded in [false, true] {
            if isCrowded { controller.insert(crowd, actionName: "Add Layers") }
            for isPrinted in [false, true] {
                window.canvasController.setPreviewOn(isPrinted)
                await measureDrag(isPrinted ? "as printed" : "the design")
            }
            // On a screen with a pixel to the point, twice the size takes the pixels a Retina display would.
            guard canvas.window?.backingScaleFactor == 1 else { continue }
            window.canvasController.setZoom(canvas.scale / Units.pointsPerMillimeter * 2)
            await measureDrag("as printed, twice the size")
            window.canvasController.zoomToFit()
        }
        window.canvasController.setPreviewOn(false)
        canvas.preview.source = source
        while undoManager.canUndo { undoManager.undo() }
        print("DTCanvasPerf: done, \(side.allLayers.count) layers again")
    }

    private func measureDrag(_ name: String) async {
        guard let photo = layer(named: "Photo Frame") else { return }
        await pause(0.3)
        await settle()
        var started = ProcessInfo.processInfo.systemUptime
        for _ in 0..<5 { canvas.display() }
        let fullDraw = (ProcessInfo.processInfo.systemUptime - started) / 5
        // A few edits first, so what's timed isn't the first picture's reading of fonts.
        for step in 1...4 {
            controller.editLayers([photo.id], "Move") { $0.placement.y += step % 2 == 0 ? -1 : 1 }
            await settle()
        }
        await endEvent()
        controller.select([photo.id])
        let from = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)
        canvas.mouseDown(with: mouse(.leftMouseDown, at: from))
        await pause(0.05)
        var steps: [Double] = [], lags: [Double] = [], asked: [(count: Int, time: Double)] = []
        let pictures = canvas.preview.onPicture, before = canvas.preview.count
        canvas.preview.onPicture = { [canvas] in
            pictures?()
            if let number = canvas.preview.number, let request = asked.first(where: { $0.count >= number }) { lags.append(ProcessInfo.processInfo.systemUptime - request.time) }
        }
        for index in 1...60 {
            let point = CGPoint(x: from.x + Double(index) * 0.6, y: from.y + sin(Double(index) / 6) * 4)
            started = ProcessInfo.processInfo.systemUptime
            canvas.mouseDragged(with: mouse(.leftMouseDragged, at: point, modifiers: .command))
            asked.append((canvas.preview.count, started))
            // One pass of the run loop: panels, drawing.
            await pause(0.001)
            steps.append(ProcessInfo.processInfo.systemUptime - started)
            // As often as the pointer moves.
            await pause(max(0.0083 - steps[steps.count - 1], 0))
        }
        let showsPictures = canvas.preview.hasPicture
        canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: from.x + 36, y: from.y), modifiers: .command))
        await settle()
        canvas.preview.onPicture = pictures
        func sorted(_ times: [Double]) -> (median: Double, most: Double) { (times.sorted()[times.count / 2] * 1000, (times.max() ?? 0) * 1000) }
        print(String(format: "DTCanvasPerf: %d layers, %@: the whole canvas draws in %.1f ms", side.allLayers.count, name, fullDraw * 1000))
        print(String(format: "DTCanvasPerf:   drag steps (event, panels, drawing) median %.1f ms, slowest %.1f ms", sorted(steps).median, sorted(steps).most))
        if canvas.preview.isOn {
            print(showsPictures && !lags.isEmpty
                  ? String(format: "DTCanvasPerf:   %d pictures asked for, %d shown, median %.1f ms after the pointer moved, latest %.1f ms", canvas.preview.count - before, lags.count, sorted(lags).median, sorted(lags).most)
                  : "DTCanvasPerf:   the drag shows the design, as pictures take longer than \(Int(PrintedPreview.slowestToDrag * 1000)) ms")
        }
        controller.undoManager?.undo()
        while layer(named: "Photo Frame")?.placement != photo.placement, controller.undoManager?.canUndo == true { controller.undoManager?.undo() }
        await settle()
    }
}

/// A drag of pictures for `performDragOperation`, with a pasteboard of its own.
private final class CheckDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingSequenceNumber = Int.random(in: 1_000_000...2_000_000_000)
    weak var draggingDestinationWindow: NSWindow?
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    init(pasteboard: NSPasteboard, location: NSPoint, window: NSWindow?) {
        draggingPasteboard = pasteboard
        draggingLocation = location
        draggingDestinationWindow = window
    }

    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
#endif
