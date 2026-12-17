#if DEBUG
import AppKit
import DogTagsKit

/// The self-test's steps on the card: a new badge, typing text, a shape moved, resized and turned, selecting and
/// grouping, nudging, guides, the back, and the card's size and orientation.
extension SelfTest {
    static func addCanvasSteps(_ run: SelfTestRun) {
        var textID = LayerID(), rectID = LayerID()

        // 1. A new badge: File ▸ New, chosen as the test began.
        step(1) {
            let document = run.document
            check(document?.fileURL == nil && (document?.displayName ?? "").hasPrefix("Untitled Badge"), "File ▸ New opens an untitled badge",
                  document?.displayName ?? "no document")
            check(run.design.front.layers.isEmpty && run.design.back == nil, "its front is empty, and it has no back",
                  "\(run.design.front.layers.count) layers, back: \(run.design.back != nil)")
            check(run.design.stock == .cr80 && run.design.orientation == .landscape, "it's a CR80 card, landscape",
                  "\(run.design.stock.id), \(run.design.orientation.rawValue)")
            check(document?.undoManager?.canUndo == false && document?.isDocumentEdited == false, "with nothing to undo or save")
            check(run.window.isKeyWindow, "its window is in front, taking the keys",
                  "key window: \(NSApp.keyWindow?.title ?? "none"), app active: \(NSApp.isActive)")
        }

        // 2. Text: Insert ▸ Text, typed into on the card, finished by a click outside, then undone and redone.
        step(2) { choose(["Insert", "Text"]) }
        step(2) {
            let layer = run.side.layers.last
            textID = layer?.id ?? textID
            check(run.side.layers.count == 1 && layer?.kind == .text && run.selection == [textID], "Insert ▸ Text adds a text layer, selected",
                  "\(run.side.layers.map(\.kind.rawValue)), \(run.selection.count) selected")
            check(run.undoName == "Insert Text", "as one undo step, Insert Text", run.undoName)
            check(run.canvas.editingTextLayerID == textID && run.window.firstResponder is InlineTextView, "its text is ready to type into on the card",
                  "first responder: \(String(describing: run.window.firstResponder))")
            type("Jane Doe", in: run.window)
        }
        step(2) {
            let typed = run.canvas.chrome.textEditor?.string ?? "<not typing>"
            check(typed == "Jane Doe", "key presses type into it, over the text it had", typed)
            check(run.text(textID) == "Text", "the layer keeps its old text until typing finishes", run.text(textID))
            // A click on the card, away from the text.
            click(at: run.windowPoint(card: CGPoint(x: 6, y: 6)), in: run.window)
        }
        step(2) {
            check(run.text(textID) == "Jane Doe", "a click outside finishes typing, keeping the text", run.text(textID))
            check(run.canvas.editingTextLayerID == nil && !run.badgeWindow.state.isEditingText && run.window.firstResponder === run.canvas,
                  "the editor goes, and the card has the keys again", "first responder: \(String(describing: run.window.firstResponder))")
            check(run.undoName == "Typing", "the typing is one undo step, Typing", run.undoName)
            undo(in: run.window)
        }
        step(2) {
            check(run.text(textID) == "Text", "one Undo (⌘Z) takes the typing back", run.text(textID))
            redo(in: run.window)
        }
        step(2) {
            check(run.text(textID) == "Jane Doe", "Redo (⇧⌘Z) puts it back", run.text(textID))
            check(run.undoName == "Typing", "as the step it was, Typing", run.undoName)
        }

        // 3. A shape: Insert ▸ Shape ▸ Rectangle, moved, resized from a corner and turned by its rotation handle.
        var inserted: Placement?, resized: Placement?
        var moved = CGVector.zero
        step(3) { choose(["Insert", "Shape", "Rectangle"]) }
        step(3) {
            let layer = run.side.layers.last
            rectID = layer?.id ?? rectID
            inserted = layer?.placement
            check(layer?.shape?.kind == .rectangle && run.selection == [rectID], "Insert ▸ Shape ▸ Rectangle adds a rectangle, selected",
                  "\(run.side.layers.map(\.kind.rawValue))")
            let middle = CGPoint(x: run.design.size.width / 2, y: run.design.size.height / 2)
            check(inserted.map { near($0.width, 20) && near($0.height, 20) && near($0.center.x, middle.x) && near($0.center.y, middle.y) } == true,
                  "a 20 mm square in the middle of the card", describe(inserted))
            check(run.undoName == "Insert Rectangle", "as one undo step, Insert Rectangle", run.undoName)
            guard let inserted else { return }
            // Command held, so nothing snaps: 66 points right and 44 down on the screen.
            let start = run.viewPoint(card: inserted.center)
            moved = CGVector(dx: 66 / run.canvas.scale, dy: 44 / run.canvas.scale)
            drag(from: run.windowPoint(view: start), to: run.windowPoint(view: CGPoint(x: start.x + 66, y: start.y + 44)), in: run.window,
                 modifiers: .command)
        }
        step(3) {
            let placement = run.placement(rectID)
            let expected = inserted.map { Placement(x: $0.x + moved.dx, y: $0.y + moved.dy, width: $0.width, height: $0.height) }
            let right = placement.flatMap { now in
                expected.map { near(now.x, $0.x, 0.01) && near(now.y, $0.y, 0.01) && now.width == $0.width && now.height == $0.height }
            } ?? false
            check(right, "a ⌘-drag moves it by the distance dragged, at the zoom",
                  "\(describe(placement)); expected \(describe(expected)) for 66 × 44 points at \(run.canvas.scale) points a millimeter")
            check(run.undoName == "Move", "as one undo step, Move", run.undoName)
            undo(in: run.window)
        }
        step(3) {
            check(run.placement(rectID) == inserted, "Undo puts it back", describe(run.placement(rectID)))
            guard let inserted else { return }
            // The bottom-right handle, 33 points right and 22 down, Command held so it doesn't snap.
            let corner = run.viewPoint(card: SelectionFrame(inserted).point(u: 2, v: 2))
            check(run.canvas.selectionHandle(at: corner) == .resize(u: 2, v: 2), "its bottom-right handle is on its corner",
                  "\(String(describing: run.canvas.selectionHandle(at: corner)))")
            drag(from: run.windowPoint(view: corner), to: run.windowPoint(view: CGPoint(x: corner.x + 33, y: corner.y + 22)), in: run.window,
                 modifiers: .command)
        }
        step(3) {
            let placement = run.placement(rectID), scale = run.canvas.scale
            resized = placement
            let right = placement.flatMap { now in
                inserted.map { was in
                    near(now.x, was.x, 0.01) && near(now.y, was.y, 0.01) && near(now.width, was.width + 33 / scale, 0.01)
                        && near(now.height, was.height + 22 / scale, 0.01)
                }
            } ?? false
            check(right, "dragging the corner handle resizes it by the distance dragged, the opposite corner staying put",
                  "\(describe(placement)), from \(describe(inserted)), dragged 33 × 22 points at \(scale) points a millimeter")
            check(run.undoName == "Resize", "as one undo step, Resize", run.undoName)
            guard let placement else { return }
            // The rotation handle, dragged 50° clockwise round the middle with Shift held: in 15° steps, 45°.
            let frame = SelectionFrame(placement)
            let knob = run.canvas.knobLocation(of: frame, transform: run.canvas.cardTransform)
            check(run.canvas.selectionHandle(at: knob) == .rotate, "its rotation handle is over its top edge",
                  "\(String(describing: run.canvas.selectionHandle(at: knob)))")
            let pivot = run.viewPoint(card: frame.center)
            let radius = hypot(knob.x - pivot.x, knob.y - pivot.y), from = atan2(knob.y - pivot.y, knob.x - pivot.x)
            let arc = (0...6).map { index -> NSPoint in
                let angle = from + CGFloat(index) / 6 * 50 * .pi / 180
                return run.windowPoint(view: CGPoint(x: pivot.x + radius * cos(angle), y: pivot.y + radius * sin(angle)))
            }
            drag(along: arc, in: run.window, modifiers: .shift)
        }
        step(3) {
            let placement = run.placement(rectID)
            check(placement?.rotation == 45, "Shift-dragging the rotation handle 50° turns it 45°, in 15° steps", describe(placement))
            check(placement?.frame == resized?.frame, "turning keeps its frame", "\(describe(placement)), was \(describe(resized))")
            check(run.undoName == "Rotate", "as one undo step, Rotate", run.undoName)
        }

        // 4. Selecting and grouping: a marquee, Group (⌥⌘G) and Ungroup, Shift-click and Escape.
        var ungrouped: [Layer] = []
        step(4) {
            ungrouped = run.side.layers
            let size = run.design.size
            // From an empty spot near the card's top-left corner to near its bottom-right one.
            drag(from: run.windowPoint(card: CGPoint(x: 2, y: 2)), to: run.windowPoint(card: CGPoint(x: size.width - 2, y: size.height - 2)),
                 in: run.window)
        }
        step(4) {
            check(Set(run.selection) == [textID, rectID] && run.selection.count == 2, "a marquee across the card selects the two layers",
                  "\(run.selection.count) selected")
            shortcut("g", code: 5, [.command, .option], typing: "©", in: run.window)
        }
        step(4) {
            let group = run.side.layers.first
            check(run.side.layers.count == 1 && group?.kind == .group && group?.children.map(\.id) == [textID, rectID],
                  "⌥⌘G groups them, in their order", "\(run.side.layers.map(\.kind.rawValue)), \(group?.children.count ?? 0) inside")
            check(run.selection == [group?.id].compactMap { $0 }, "and selects the group", "\(run.selection.count) selected")
            check(group?.children == ungrouped, "the grouped layers stay as they were")
            check(run.undoName == "Group", "as one undo step, Group", run.undoName)
            choose(["Arrange", "Ungroup"])
        }
        step(4) {
            check(run.side.layers == ungrouped, "Arrange ▸ Ungroup gives the layers back as they were",
                  "\(run.side.layers.map(\.kind.rawValue))")
            check(Set(run.selection) == [textID, rectID], "and selects them both", "\(run.selection.count) selected")
            check(run.undoName == "Ungroup", "as one undo step, Ungroup", run.undoName)
            guard let text = run.placement(textID), let rect = run.placement(rectID) else { return }
            // A click on the text, clear of the rectangle.
            let spot = CGPoint(x: text.x + 8, y: text.center.y)
            check(text.contains(spot) && !rect.contains(spot) && run.canvas.selectionHandle(at: run.viewPoint(card: spot)) == nil,
                  "the text has a spot clear of the rectangle and the handles")
            click(at: run.windowPoint(card: spot), in: run.window)
        }
        step(4) {
            check(run.selection == [textID], "a click on one of the selected layers selects it alone", "\(run.selection.count) selected")
            guard let rect = run.placement(rectID) else { return }
            check(run.canvas.selectionHandle(at: run.viewPoint(card: rect.center)) == nil, "the rectangle's middle is clear of the handles")
            click(at: run.windowPoint(card: rect.center), in: run.window, modifiers: .shift)
        }
        step(4) {
            check(run.selection == [textID, rectID], "a Shift-click adds a layer to the selection", "\(run.selection.count) selected")
            escape(in: run.window)
        }
        step(4) {
            check(run.selection.isEmpty, "Escape deselects", "\(run.selection.count) selected")
        }

        // 5. Nudging with the arrow keys.
        var nudged: Placement?
        func offset(_ dx: Double, _ dy: Double) -> Bool {
            guard let now = run.placement(rectID), let was = nudged else { return false }
            return near(now.x, was.x + dx) && near(now.y, was.y + dy) && now.width == was.width && now.height == was.height
        }
        step(5) {
            guard let rect = run.placement(rectID) else { return }
            click(at: run.windowPoint(card: rect.center), in: run.window)
        }
        step(5) {
            check(run.selection == [rectID], "a click on the rectangle selects it", "\(run.selection.count) selected")
            nudged = run.placement(rectID)
            arrow(.right, in: run.window)
        }
        step(5) {
            check(offset(0.5, 0), "→ nudges it 0.5 mm right", describe(run.placement(rectID)))
            arrow(.right, in: run.window)
        }
        step(5) { arrow(.right, in: run.window) }
        step(5) {
            check(offset(1.5, 0), "three quick presses move it 1.5 mm", "\(describe(run.placement(rectID))), from \(describe(nudged))")
            check(run.undoName == "Move", "as an undo step, Move", run.undoName)
            undo(in: run.window)
        }
        step(5) {
            check(offset(0, 0), "quick nudges are one undo step: one Undo takes all three back", describe(run.placement(rectID)))
            arrow(.down, shift: true, in: run.window)
        }
        step(5) {
            check(offset(0, 5), "⇧↓ nudges it 5 mm down", "\(describe(run.placement(rectID))), from \(describe(nudged))")
            undo(in: run.window)
        }
        step(5) {
            check(offset(0, 0), "and Undo takes that back", describe(run.placement(rectID)))
        }

        // 6. Guides: dragged out of the top ruler, moved on the card, and dragged back onto the ruler; each one undo step.
        // The places are a tenth of a millimeter and a hundredth of an inch both, so they hold in either unit.
        let guideX = 4.0, added = 12.7, moving = 38.1
        var guideID: UUID?
        var guides: [Double] { run.design.guides.map(\.position) }
        /// A point in the top ruler, over the card's left side.
        func inTopRuler() -> NSPoint? {
            guard let ruler = run.badgeWindow.canvasController.scrollView.horizontalRulerView else { return nil }
            let middle = ruler.convert(NSPoint(x: ruler.bounds.midX, y: ruler.bounds.midY), to: nil)
            return NSPoint(x: run.windowPoint(card: CGPoint(x: guideX, y: 0)).x, y: middle.y)
        }
        step(6) {
            let ruler = run.badgeWindow.canvasController.scrollView.horizontalRulerView
            guard let start = inTopRuler() else { return check(false, "the canvas has a top ruler", "no ruler") }
            let hit = run.window.contentView?.superview?.hitTest(start)
            check(hit != nil && hit === ruler, "the top ruler is under the pointer", "\(String(describing: hit))")
            trackedDrag(from: start, to: run.windowPoint(card: CGPoint(x: guideX, y: added)), in: run.window)
        }
        step(6) {
            let guide = run.design.guides.first
            guideID = guide?.id
            check(run.design.guides.count == 1 && guide?.axis == .horizontal && near(guide?.position ?? -1, added, 1e-6),
                  "dragging out of the top ruler onto the card adds a horizontal guide where it's let go", "\(guides)")
            check(run.undoName == "Add Guide", "as one undo step, Add Guide", run.undoName)
            check(run.badgeWindow.state.overlays.showsGuides, "guides show")
            trackedDrag(from: run.windowPoint(card: CGPoint(x: guideX, y: added)), to: run.windowPoint(card: CGPoint(x: guideX, y: moving)),
                        in: run.window)
        }
        step(6) {
            let guide = run.design.guides.first
            check(run.design.guides.count == 1 && guide?.id == guideID && near(guide?.position ?? -1, moving, 1e-6),
                  "dragging the guide on the card moves it", "\(guides)")
            check(run.undoName == "Move Guide", "as one undo step, Move Guide", run.undoName)
            guard let end = inTopRuler() else { return }
            trackedDrag(from: run.windowPoint(card: CGPoint(x: guideX, y: moving)), to: end, in: run.window)
        }
        step(6) {
            check(run.design.guides.isEmpty, "dragging it onto the ruler takes it away", "\(guides)")
            check(run.undoName == "Remove Guide", "as one undo step, Remove Guide", run.undoName)
            undo(in: run.window)
        }
        step(6) {
            check(guides.count == 1 && near(guides[0], moving, 1e-6), "Undo brings it back where it was", "\(guides)")
            undo(in: run.window)
        }
        step(6) {
            check(guides.count == 1 && near(guides[0], added, 1e-6), "Undo again takes back only the move", "\(guides)")
            undo(in: run.window)
        }
        step(6) {
            check(guides.isEmpty, "Undo once more takes back adding it", "\(guides)")
            redo(in: run.window)
        }
        step(6) {
            check(guides.count == 1 && near(guides[0], added, 1e-6), "Redo adds it again", "\(guides)")
            redo(in: run.window)
        }
        step(6) {
            check(guides.count == 1 && near(guides[0], moving, 1e-6), "Redo moves it again", "\(guides)")
            redo(in: run.window)
        }
        step(6) {
            check(guides.isEmpty, "Redo takes it away again", "\(guides)")
        }

        // 7. The back: Card ▸ Add Back Side, a layer on it, and ⌘1 and ⌘2 to switch sides.
        step(7) { choose(["Card", "Add Back Side"]) }
        step(7) {
            check(run.design.back != nil && run.controller.currentSide == .back && run.side.layers.isEmpty,
                  "Card ▸ Add Back Side gives the card an empty back, and shows it", "side shown: \(run.controller.currentSide.rawValue)")
            check(run.undoName == "Add Back Side", "as one undo step, Add Back Side", run.undoName)
            check(menuItem(["Card", "Remove Back Side"]) != nil, "the menu item then reads Remove Back Side")
            choose(["Insert", "Shape", "Oval"])
        }
        step(7) {
            check(run.design.back?.layers.compactMap(\.shape?.kind) == [.ellipse] && run.design.front.layers.count == 2,
                  "Insert ▸ Shape ▸ Oval puts an oval on the back", "back: \(run.design.back?.layers.count ?? 0) layers")
            shortcut("1", code: 18, in: run.window)
        }
        step(7) {
            check(run.controller.currentSide == .front && run.side == run.design.front, "⌘1 shows the front",
                  "side shown: \(run.controller.currentSide.rawValue)")
            check(menuItem(["Card", "Front"])?.state == .on && menuItem(["Card", "Back"])?.state == .off, "Card ▸ Front is checked")
            shortcut("2", code: 19, in: run.window)
        }
        step(7) {
            check(run.controller.currentSide == .back && run.side.layers.first?.shape?.kind == .ellipse, "⌘2 shows the back, with its oval",
                  "side shown: \(run.controller.currentSide.rawValue)")
            check(menuItem(["Card", "Back"])?.state == .on, "Card ▸ Back is checked")
        }

        // 8. The card: an event badge, portrait, then both undone.
        step(8) { choose(["Card", "Card Size", CardStock.eventBadge.name]) }
        step(8) {
            check(run.design.stock == .eventBadge && run.design.orientation == .landscape, "Card ▸ Card Size ▸ Event Badge makes it an event badge",
                  run.design.stock.id)
            check(run.undoName == "Change Card Size", "as one undo step, Change Card Size", run.undoName)
            choose(["Card", "Orientation", "Portrait"])
        }
        step(8) {
            let size = run.design.size
            check(run.design.orientation == .portrait && near(size, CGSize(width: 76.2, height: 101.6)),
                  "Card ▸ Orientation ▸ Portrait stands it up, 76.2 × 101.6 mm", describe(size))
            check(run.undoName == "Change Orientation", "as one undo step, Change Orientation", run.undoName)
            let card = run.canvas.cardRect
            check(near(card.width, size.width * run.canvas.scale, 0.01) && near(card.height, size.height * run.canvas.scale, 0.01)
                    && run.canvas.visibleRect.contains(card), "the canvas shows all of the new card", "\(card) in \(run.canvas.visibleRect)")
            undo(in: run.window)
        }
        step(8) {
            check(run.design.stock == .eventBadge && run.design.orientation == .landscape && near(run.design.size, CGSize(width: 101.6, height: 76.2)),
                  "Undo lays it down again", "\(run.design.stock.id), \(describe(run.design.size))")
            undo(in: run.window)
        }
        step(8) {
            check(run.design.stock == .cr80 && near(run.design.size, CGSize(width: 85.6, height: 53.98)), "Undo again makes it a CR80 card again",
                  "\(run.design.stock.id), \(describe(run.design.size))")
            shortcut("1", code: 18, in: run.window)
        }
    }
}
#endif
