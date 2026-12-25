#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// For checking the layers list and the card inspector by eye, with `-DTPanelsDemo` and `-DTSample YES` (and a
/// `-DTSnapshot`):
///
/// - `groups` puts the front's Name and Title in a group, selects Title and Photo Frame (which opens the group), hides
///   Seal and locks Header.
/// - `many` adds 150 shapes and an image, selects the bottom layer (which the list scrolls to) and times changes to
///   it like a drag on the card makes them.
/// - `rename` starts renaming the topmost layer.
/// - `card` makes the card a custom size and adds a signature panel and a hologram patch, for the card inspector.
/// - `selftest` checks restacking (dragged rows too, through the list's own drop handling), renaming, Return, Escape,
///   Delete, clicks, the context menu and the card inspector's rules, printing `SidebarDemo:` lines, then quits.
enum SidebarDemo {
    static func runIfRequested(_ model: SidebarModel) {
        guard let mode = UserDefaults.standard.string(forKey: "DTPanelsDemo") else { return }
        let controller = model.controller
        switch mode {
        case "groups":
            groupNameAndTitle(controller)
            let side = controller.side
            let ids = ["Title", "Photo Frame"].compactMap { name in side.allLayers.first { $0.name == name }?.id }
            controller.select(ids)
            if let seal = side.allLayers.first(where: { $0.name == "Seal" }) { model.setHidden(true, [seal.id]) }
            if let header = side.allLayers.first(where: { $0.name == "Header" }) { model.setLocked(true, [header.id]) }
        case "many":
            addMany(controller)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { timeDrag(controller) }
        case "rename":
            if let top = controller.side.layers.last { model.beginRename(top.id) }
        case "card":
            controller.setStock(.custom(width: 90, height: 60, cornerRadius: 2))
            controller.toggleZone(.signaturePanel)
            controller.toggleZone(.holoPatch)
        case "selftest":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { selfTest(model) }
        default:
            print("SidebarDemo: unknown mode \(mode)")
        }
    }

    /// Puts the front's Name and Title layers in a group called Details, where the topmost of them was.
    private static func groupNameAndTitle(_ controller: DesignController) {
        controller.editCurrentSide("Group") { side in
            let isPicked = { (layer: Layer) in layer.name == "Name" || layer.name == "Title" }
            let picked = side.layers.filter(isPicked)
            guard picked.count == 2, let top = side.layers.lastIndex(where: isPicked) else { return }
            var group = Layer(name: "Details", content: .group(GroupContent(layers: picked)),
                              placement: Placement(x: 0, y: 0, width: 1, height: 1))
            group.refreshGroupBounds()
            side.layers.insert(group, at: top + 1)
            side.layers.removeAll(where: isPicked)
        }
    }

    private static func addMany(_ controller: DesignController) {
        let kinds = ShapeKind.allCases
        let layers = (0..<150).map { (index: Int) -> Layer in
            let color = RGBAColor(red: Double(index % 7) / 7, green: 0.5, blue: Double(index % 5) / 5)
            let shape = ShapeContent(kind: kinds[index % kinds.count], fill: .solid(color))
            let x = Double(index % 20) * 4, y = Double(index / 20) * 6, width = 6 + Double(index % 4) * 3
            return Layer(name: "Shape \(index + 1)", content: .shape(shape), placement: Placement(x: x, y: y, width: width, height: 5))
        }
        controller.insert(layers, actionName: "Add Shapes")
        // A picture too, drawn here so no file is needed.
        let size = 600
        if let context = CGContext(data: nil, width: size, height: size / 2, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.setFillColor(CGColor(srgbRed: 0.95, green: 0.6, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size / 2))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.3, blue: 0.8, alpha: 1))
            context.fillEllipse(in: CGRect(x: 200, y: 50, width: 200, height: 200))
            if let image = context.makeImage() {
                let data = NSMutableData()
                if let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(destination, image, nil)
                    CGImageDestinationFinalize(destination)
                    if let layer = ImageImport.makeLayer(from: data as Data, fileExtension: "png", name: "Sunset", in: controller) {
                        controller.insert([layer], actionName: "Add Picture")
                    }
                }
            }
        }
    }

    /// Moves a layer 60 times as a drag on the card does, picked first as the card picks what it drags, and lets the
    /// window catch up after each step. Prints how long a step took, and how much of that the main thread was busy.
    private static func timeDrag(_ controller: DesignController) {
        guard let id = controller.side.layers.first?.id else { return }
        // Picked, the bottom layer is scrolled into view.
        controller.select([id])
        RunLoop.current.run(until: Date())
        controller.beginInteractive()
        let start = CACurrentMediaTime(), busy = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for step in 0..<60 {
            controller.updateInteractiveLayers([id]) { $0.placement.x += step.isMultiple(of: 2) ? 0.5 : -0.5 }
            RunLoop.current.run(until: Date())
        }
        let elapsed = CACurrentMediaTime() - start
        let worked = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - busy) / 1e9
        controller.endInteractive(actionName: "Move")
        print(String(format: "SidebarDemo: %d layers, 60 drag steps in %.0f ms (%.1f ms a step, the main thread busy %.1f ms of it)",
                     controller.side.allLayers.count, elapsed * 1000, elapsed * 1000 / 60, worked * 1000 / 60))
    }

    // MARK: Self-test

    /// How many of the self-test's checks have failed: it quits with 1 if any have.
    private static var failures = 0

    private static func check(_ condition: Bool, _ what: String) {
        print("SidebarDemo: \(condition ? "PASS" : "FAIL") \(what)")
        if !condition { failures += 1 }
    }

    /// Each step runs in a run loop pass of its own, as clicks and keys do, so each edit is an undo step of its own.
    private static func selfTest(_ model: SidebarModel) {
        let controller = model.controller
        guard controller.side.layers.contains(where: { $0.name == "Name" }) else {
            check(false, "found the sample badge: start with -DTSample YES")
            exit(1)
        }
        groupNameAndTitle(controller)
        let names = { controller.side.layers.map(\.name) }
        var before: [String] = []
        var children: [String] = []
        run([
            {
                // Restacking: the list is topmost first, the layers back to front.
                before = names()
                model.move(in: nil, from: IndexSet(integer: 0), to: 3)
                var expected = Array(before.reversed())
                expected.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
                check(names() == expected.reversed(), "moving the top row down two restacks the layers")
                check(controller.undoManager?.undoActionName == "Reorder Layers", "restacking is undone as Reorder Layers")
            }, {
                controller.undoManager?.undo()
                check(names() == before, "undo puts the order back")
            }, {
                guard let group = controller.side.layers.first(where: { $0.name == "Details" }) else {
                    return check(false, "found the group")
                }
                children = group.children.map(\.name)
                model.move(in: group.id, from: IndexSet(integer: 1), to: 0)
                let after = controller.side.layer(id: group.id)?.children.map(\.name) ?? []
                check(after == children.reversed() && names() == before, "moving within a group restacks just its layers")
            }, {
                controller.undoManager?.undo()
                let group = controller.side.layers.first { $0.name == "Details" }
                check(group?.children.map(\.name) == children, "undo puts the group's order back")
            }, {
                guard let top = controller.side.layers.last else { return }
                model.beginRename(top.id)
                model.endRename(top.id, name: "  Renamed  ")
                check(controller.side.layer(id: top.id)?.name == "Renamed", "renaming trims and keeps the new name")
                check(controller.undoManager?.undoActionName == "Rename Layer", "renaming is undone as Rename Layer")
                model.beginRename(top.id)
                model.endRename(top.id, name: "   ")
                check(controller.side.layer(id: top.id)?.name == "Renamed", "an empty name is ignored")
            }, {
                controller.undoManager?.undo()
                check(controller.side.layers.last?.name == before.last, "undo puts the old name back")
                // Selection order: kept ids first, then new ones top to bottom.
                let ids = SidebarModel.listOrder(of: controller.side.layers)
                controller.select([ids[2]])
                model.select([ids[2], ids[0], ids[1]])
                check(controller.selectedLayerIDs == [ids[2], ids[0], ids[1]], "adding to the selection keeps the order picked")
                keyTests(model)
            },
        ])
    }

    private static func keyTests(_ model: SidebarModel) {
        let controller = model.controller
        guard let top = controller.side.layers.last else { return }
        // Keys, sent to the list itself, a step at a time so the list can answer between them.
        guard let window = NSApp.windows.first(where: { $0.windowController is BadgeWindowController }),
              let table = window.contentView.flatMap(findTable) else {
            check(false, "found the list's table")
            exit(1)
        }
        let count = controller.side.layers.count
        run([
            {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                controller.select([top.id])
                window.makeFirstResponder(table)
                send(.return, to: window)
            }, {
                check(model.renamingID == top.id, "Return starts renaming")
                let editor = window.firstResponder as? NSTextView
                check(editor != nil, "the name field has the keyboard")
                editor?.selectAll(nil)
                editor?.insertText("Typed Name", replacementRange: editor?.selectedRange() ?? NSRange(location: 0, length: 0))
                send(.return, to: window)
            }, {
                check(model.renamingID == nil && controller.side.layer(id: top.id)?.name == "Typed Name", "Return in the field renames")
                check(window.firstResponder === table, "the list has the keyboard again")
                send(.return, to: window)
            }, {
                (window.firstResponder as? NSTextView)?.insertText("Thrown Away", replacementRange: NSRange(location: 0, length: 0))
                send(.escape, to: window)
            }, {
                check(model.renamingID == nil && controller.side.layer(id: top.id)?.name == "Typed Name", "Escape cancels renaming")
                model.beginRename(top.id)
            }, {
                (window.firstResponder as? NSTextView)?.insertText("Before Revert", replacementRange: NSRange(location: 0, length: 0))
                controller.reloadFromDocument()
            }, {
                check(model.renamingID == nil && controller.side.layer(id: top.id)?.name == "Typed Name",
                      "a rename under way when the badge is reverted ends without renaming")
                check(window.firstResponder === table, "and the list has the keyboard again")
                controller.select([top.id])
            }, {
                send(.delete, to: window)
            }, {
                check(controller.side.layers.count == count - 1 && controller.side.layer(id: top.id) == nil,
                      "Delete removes the selected layer")
                controller.undoManager?.undo()
                check(controller.side.layer(id: top.id) != nil, "undo brings it back")
                mouseTests(model, window: window, table: table)
            },
        ])
    }

    /// The context menu (read from the list without opening it) and a double-click.
    private static func mouseTests(_ model: SidebarModel, window: NSWindow, table: NSTableView) {
        let controller = model.controller
        let shown = SidebarModel.listOrder(of: controller.side.layers)
        // The list's rows: the section's title, then the layers.
        let row = { (id: LayerID) in (shown.firstIndex(of: id) ?? 0) + 1 }
        func point(ofRow index: Int) -> NSPoint {
            let rect = table.rect(ofRow: index)
            return table.convert(NSPoint(x: rect.minX + 60, y: rect.midY), to: nil)
        }
        func mouse(_ type: NSEvent.EventType, at location: NSPoint, clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
        }
        let first = shown[0], second = shown[1]
        run([
            {
                controller.select([first])
                let menu = mouse(.rightMouseDown, at: point(ofRow: row(second)), clicks: 1).flatMap { table.menu(for: $0) }
                let titles = menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
                check(titles == ["Rename", "Duplicate", "Hide", "Lock", "Delete"], "the context menu offers \(titles)")
                if let menu, let hide = menu.items.firstIndex(where: { $0.title == "Hide" }) {
                    menu.performActionForItem(at: hide)
                }
            }, {
                check(controller.side.layer(id: second)?.isHidden == true && controller.side.layer(id: first)?.isHidden == false,
                      "Hide in the menu hides the row clicked, not the selection")
                check(controller.undoManager?.undoActionName == "Hide Layer", "hiding is undone as Hide Layer")
                let menu = mouse(.rightMouseDown, at: point(ofRow: row(second)), clicks: 1).flatMap { table.menu(for: $0) }
                check(menu?.items.contains { $0.title == "Show" } == true, "the menu offers Show for a hidden layer")
                controller.undoManager?.undo()
            }, {
                let location = point(ofRow: row(second))
                for clicks in 1...2 {
                    if let up = mouse(.leftMouseUp, at: location, clicks: clicks) { NSApp.postEvent(up, atStart: false) }
                    if let down = mouse(.leftMouseDown, at: location, clicks: clicks) { window.sendEvent(down) }
                }
            }, {
                check(controller.selectedLayerIDs == [second], "clicking a row selects it")
                check(model.renamingID == second, "double-clicking a row starts renaming it")
                send(.escape, to: window)
            }, {
                guard let group = controller.side.layers.first(where: { $0.name == "Details" }) else { return }
                let location = point(ofRow: row(group.id))
                // While the app isn't the one in front, a window takes a single click as a call to come forward, and
                // only a double-click's second click reaches the list.
                for clicks in NSApp.isActive ? [1] : [1, 2] {
                    if let up = mouse(.leftMouseUp, at: location, clicks: clicks) { NSApp.postEvent(up, atStart: false) }
                    if let down = mouse(.leftMouseDown, at: location, clicks: clicks) { window.sendEvent(down) }
                }
            }, {
                let group = controller.side.layers.first { $0.name == "Details" }
                check(group != nil && controller.selectedLayerIDs == [group!.id], "clicking a group's row selects the group")
                if model.renamingID != nil { send(.escape, to: window) }
            }, {
                dragTests(model, window: window, table: table)
            },
        ])
    }

    /// Drags rows through the list's own drag-and-drop handling, with a stand-in for the drag the window server
    /// would make, so no real mouse is needed.
    private static func dragTests(_ model: SidebarModel, window: NSWindow, table: NSTableView) {
        let controller = model.controller
        guard let outline = table as? NSOutlineView, let source = outline.dataSource,
              let group = controller.side.layers.first(where: { $0.name == "Details" }) else {
            return check(false, "found the list's outline and the group")
        }
        model.setExpanded(group.id, true)
        outline.layoutSubtreeIfNeeded()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("DogTagsSidebarTest"))

        /// Drags the row showing `id` to `index` among the rows in `parent` (an item of the outline), as the list
        /// counts them: topmost first, before the move.
        func drag(_ id: LayerID, toChild index: Int, of parent: Any?) -> Bool {
            let shown = SidebarModel.listOrder(of: controller.side.layers)
            guard let position = shown.firstIndex(of: id), let item = outline.item(atRow: position + 1),
                  let writer = source.outlineView?(outline, pasteboardWriterForItem: item) else { return false }
            pasteboard.clearContents()
            pasteboard.writeObjects([writer])
            let location = outline.convert(NSPoint(x: 40, y: outline.rect(ofRow: position + 1).midY), to: nil)
            let session = SidebarFakeSession(pasteboard: pasteboard, location: location)
            source.outlineView?(outline, draggingSession: session, willBeginAt: location, forItems: [item])
            defer { source.outlineView?(outline, draggingSession: session, endedAt: location, operation: .move) }
            let info = SidebarFakeDrag(pasteboard: pasteboard, source: outline, window: window, location: location)
            let operation = source.outlineView?(outline, validateDrop: info, proposedItem: parent, proposedChildIndex: index) ?? []
            guard !operation.isEmpty else { return false }
            return source.outlineView?(outline, acceptDrop: info, item: parent, childIndex: index) ?? false
        }

        let names = { controller.side.layers.map(\.name) }
        let before = names()
        var children: [String] = []
        // Each drag is a step of its own, so the list has redrawn its rows before the next.
        run([
            {
                guard let top = controller.side.layers.last, let section = outline.parent(forItem: outline.item(atRow: 1)) else {
                    return check(false, "found the side's rows")
                }
                let dropped = drag(top.id, toChild: 3, of: section)
                var expected = Array(before.reversed())
                expected.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
                check(dropped && names() == expected.reversed(), "dragging the top row down two rows restacks the layers")
                check(controller.undoManager?.undoActionName == "Reorder Layers", "a drag is undone as Reorder Layers")
            }, {
                children = controller.side.layer(id: group.id)?.children.map(\.name) ?? []
                let row = (SidebarModel.listOrder(of: controller.side.layers).firstIndex(of: group.id) ?? 0) + 1
                guard let backmost = controller.side.layer(id: group.id)?.children.first else { return }
                let moved = drag(backmost.id, toChild: 0, of: outline.item(atRow: row))
                let after = controller.side.layer(id: group.id)?.children.map(\.name) ?? []
                check(moved && after == children.reversed(), "dragging within a group restacks its layers")
            }, {
                let layers = names()
                guard let child = controller.side.layer(id: group.id)?.children.first,
                      let section = outline.parent(forItem: outline.item(atRow: 1)) else { return }
                let moved = drag(child.id, toChild: 0, of: section)
                check(!moved && names() == layers && controller.side.layer(id: group.id)?.children.count == 2,
                      "a row can't be dragged out of its group")
            }, {
                let layers = names()
                guard let top = controller.side.layers.last,
                      let row = SidebarModel.listOrder(of: controller.side.layers).firstIndex(of: group.id) else { return }
                let moved = drag(top.id, toChild: 0, of: outline.item(atRow: row + 1))
                check(!moved && names() == layers, "a row can't be dragged into a group")
            }, {
                inspectorDragTests(controller, window: window) {
                    cardSideTests(controller, window: window) {
                        gestureTests(controller, window: window) {
                            rowTests(model)
                            cardTests(controller)
                            print("SidebarDemo: done")
                            fflush(stdout)
                            exit(failures == 0 ? 0 : 1)
                        }
                    }
                }
            },
        ])
    }

    /// The inspector holds still while a layer is dragged on the card, and catches up when the drag ends. Read from the
    /// inspector's own fields.
    private static func inspectorDragTests(_ controller: DesignController, window: NSWindow, then next: @escaping () -> Void) {
        guard let badge = window.windowController as? BadgeWindowController,
              let number = controller.side.allLayers.first(where: { $0.name == "ID Number" }),
              let title = controller.side.allLayers.first(where: { $0.name == "Title" }) else {
            check(false, "found the inspector and the layers to drag")
            return next()
        }
        let units = controller.state.units
        /// The X field, when it shows a layer at `x` millimeters.
        func field(showing x: Double) -> NSTextField? {
            let text = InspectorNumbers.format(units.value(fromMillimeters: x), decimals: units == .millimeters ? 2 : 3) + " " + units.symbol
            return textFields(in: badge.inspectorItem.viewController.view).first { $0.stringValue == text }
        }
        func shows(_ x: Double) -> Bool { field(showing: x) != nil }
        let x = number.placement.x
        var drawn = 0
        run([
            {
                controller.select([number.id])
            }, {
                check(shows(x), "the inspector shows where the layer is")
                drawn = InspectorDebugOptions.panelDrawCount
                controller.beginInteractive()
                controller.updateInteractiveLayers([number.id]) { $0.placement.x += 3 }
            }, {
                controller.updateInteractiveLayers([number.id]) { $0.placement.x += 1 }
            }, {
                check(InspectorDebugOptions.panelDrawCount == drawn && shows(x) && !shows(x + 4),
                      "the inspector holds still while a layer is dragged on the card")
                controller.endInteractive(actionName: "Move")
            }, {
                check(InspectorDebugOptions.panelDrawCount > drawn && shows(x + 4), "the inspector catches up when the drag ends")
                controller.undoManager?.undo()
            }, {
                check(shows(x), "and after undo")
                drawn = InspectorDebugOptions.panelDrawCount
                controller.beginInteractive()
                controller.updateInteractiveLayers([number.id]) { $0.placement.x += 2 }
            }, {
                controller.updateInteractiveLayers([number.id]) { $0.placement.x -= 2 }
                controller.endInteractive(actionName: "Move")
            }, {
                check(InspectorDebugOptions.panelDrawCount == drawn && shows(x), "a drag back to where it began leaves the inspector right")
                controller.beginInteractive()
                controller.updateInteractiveLayers([number.id]) { $0.placement.x += 2 }
            }, {
                controller.select([title.id])
            }, {
                check(shows(title.placement.x), "a new selection during a drag is shown")
                controller.cancelInteractive()
            }, {
                check(controller.side.layer(id: number.id)?.placement.x == x, "the drag is taken back")
                controller.select([title.id])
            }, {
                check(field(showing: title.placement.x)?.isEnabled == true, "the inspector can move a layer in a group")
                if let group = controller.side.parent(of: title.id) { controller.editLayers([group.id], "Lock") { $0.isLocked = true } }
            }, {
                check(field(showing: title.placement.x)?.isEnabled == false, "but not once the group is locked")
                controller.undoManager?.undo()
            }, {
                check(field(showing: title.placement.x)?.isEnabled == true, "and can again after undo")
                controller.select([])
                next()
            },
        ])
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
    }

    /// A value typed into the card inspector for one side and committed once the other side shows goes nowhere: it
    /// doesn't change the side now shown. Typed into the fields themselves: a hand-placed zone's place, committed with
    /// Return, and a background gradient's stop, committed as its field goes away.
    private static func cardSideTests(_ controller: DesignController, window: NSWindow, then next: @escaping () -> Void) {
        guard let badge = window.windowController as? BadgeWindowController, controller.design.isDoubleSided else {
            check(false, "found the card inspector and a card with a back")
            return next()
        }
        let units = controller.state.units
        func field(_ text: String) -> NSTextField? {
            textFields(in: badge.inspectorItem.viewController.view).first { $0.stringValue == text }
        }
        func length(_ millimeters: Double) -> String {
            InspectorNumbers.format(units.value(fromMillimeters: millimeters), decimals: units == .millimeters ? 2 : 3) + " " + units.symbol
        }
        /// Types over what the field with the keyboard holds, as a person would.
        func type(_ text: String) {
            guard let editor = window.firstResponder as? NSTextView else { return check(false, "a field has the keyboard") }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        func holoPatchX(on side: SideKind) -> Double? { controller.design[side].zones.first { $0.kind == .holoPatch }?.frame?.x }
        func placeHoloPatch(at x: Double) {
            CardInspector.setZone(.holoPatch, on: true, in: controller)
            controller.editCurrentSide("Move Zone") { side in
                if let index = side.zones.firstIndex(where: { $0.kind == .holoPatch }) { side.zones[index].frame?.x = x }
            }
        }
        let backBackground = controller.design[.back].background
        run([
            {
                controller.select([])
                controller.showSide(.back)
                placeHoloPatch(at: 9)
                controller.showSide(.front)
                placeHoloPatch(at: 7)
            }, {
                guard let x = field(length(7)) else { return check(false, "found the front's hologram patch") }
                window.makeFirstResponder(x)
            }, {
                type("12")
            }, {
                badge.dtShowBack(nil)
            }, {
                send(.return, to: window)
            }, {
                check(holoPatchX(on: .back) == 9, "a zone's place typed for the front doesn't move the back's zone")
                badge.dtShowFront(nil)
            }, {
                controller.setBackground(InspectorGradients.fill(.solid(.white), as: .linear))
            }, {
                guard let stop = field("0%") else { return check(false, "found the front background's first stop") }
                window.makeFirstResponder(stop)
            }, {
                type("40")
            }, {
                badge.dtShowBack(nil)
            }, {
                check(controller.design[.back].background == backBackground, "a gradient stop typed for the front doesn't change the back")
                window.makeFirstResponder(nil)
                badge.dtShowFront(nil)
                next()
            },
        ])
    }

    /// Two drags of the opacity slider in quick succession are two undo steps, through the slider itself: events like
    /// a person's drag, just left of the opacity field, where the slider ends.
    private static func gestureTests(_ controller: DesignController, window: NSWindow, then next: @escaping () -> Void) {
        guard let badge = window.windowController as? BadgeWindowController,
              let number = controller.side.allLayers.first(where: { $0.name == "ID Number" }) else {
            check(false, "found the inspector and a layer")
            return next()
        }
        func opacity() -> Double? { controller.side.layer(id: number.id)?.opacity }
        /// A point on the slider, `inset` points in from its right end, in the window.
        var sliderEnd: NSPoint?
        func point(_ inset: Double) -> NSPoint { NSPoint(x: (sliderEnd?.x ?? 0) - inset, y: sliderEnd?.y ?? 0) }
        func mouse(_ type: NSEvent.EventType, at location: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        /// Presses at `from` points in from the slider's right end, drags to `to`, and lets go.
        func drag(from: Double, to: Double) {
            for (type, inset) in [(NSEvent.EventType.leftMouseDragged, (from + to) / 2), (.leftMouseDragged, to), (.leftMouseUp, to)] {
                if let event = mouse(type, at: point(inset)) { NSApp.postEvent(event, atStart: false) }
            }
            if let down = mouse(.leftMouseDown, at: point(from)) { window.sendEvent(down) }
        }
        var first = 1.0
        run([
            {
                controller.select([number.id])
            }, {
                guard let field = textFields(in: badge.inspectorItem.viewController.view).first(where: { $0.stringValue == "100%" }) else {
                    return check(false, "found the opacity field")
                }
                // The slider ends 6 points before the field; its knob sits 8 points in from there at 100%.
                sliderEnd = field.convert(NSPoint(x: field.bounds.minX - 6 - 8, y: field.bounds.midY), to: nil)
                drag(from: 0, to: 30)
            }, {
                first = opacity() ?? 1
                drag(from: 30, to: 60)
            }, {
                let second = opacity() ?? 1
                controller.undoManager?.undo()
                check(first < 0.95 && second < first - 0.05 && opacity() == first, "each drag of a slider is an undo step of its own")
                print("SidebarDemo: opacity \(first) then \(second), \(opacity() ?? -1) after undo")
                controller.undoManager?.undo()
                check(opacity() == 1, "and the first drag undoes to where it began")
                controller.select([])
                next()
            },
        ])
    }

    /// A row keeps room for the lock and the eye only while they're on, so a long name isn't cut short for buttons
    /// that aren't there.
    private static func rowTests(_ model: SidebarModel) {
        guard let title = model.controller.side.allLayers.first(where: { $0.name == "Title" }) else {
            return check(false, "found a layer for the rows")
        }
        func width(locked: Bool, hidden: Bool) -> CGFloat {
            var info = SidebarRowInfo(title)
            info.isLocked = locked
            info.isHidden = hidden
            return NSHostingView(rootView: SidebarLayerRow(info: info, model: model)).fittingSize.width
        }
        let plain = width(locked: false, hidden: false), locked = width(locked: true, hidden: false)
        let both = width(locked: true, hidden: true)
        check(locked > plain + 12 && both > locked + 12, "a row keeps room only for the buttons that are on")
    }

    /// The card inspector's size, zone and margin rules.
    private static func cardTests(_ controller: DesignController) {
        CardInspector.pickStock("custom", in: controller)
        check(controller.design.stock.isCustom && controller.design.size == CGSize(width: 85.6, height: 53.98),
              "Custom… keeps the card's size")
        CardInspector.setCustomSize(CGSize(width: 85.6, height: 120), in: controller)
        check(controller.design.orientation == .portrait && controller.design.size == CGSize(width: 85.6, height: 120),
              "a custom height over the width turns the card upright")
        check(controller.undoManager?.undoActionName == "Change Card Size", "resizing is undone as Change Card Size")
        CardInspector.setCustomSize(CGSize(width: 2, height: 999), in: controller)
        check(controller.design.size == CGSize(width: 10, height: 300), "custom sizes stay from 10 to 300 mm")
        CardInspector.pickStock("cr79", in: controller)
        check(controller.design.stock == .cr79, "picking a stock sets it")
        CardInspector.setZone(.magneticStripe, on: true, in: controller)
        CardInspector.setZone(.magneticStripeTwoTrack, on: true, in: controller)
        check(controller.hasZone(.magneticStripeTwoTrack) && !controller.hasZone(.magneticStripe), "a card has one stripe")
        let fitted = CardInspector.fitted(Rect(x: 80, y: -5, width: 200, height: 0), on: CGSize(width: 85.6, height: 53.98))
        check(fitted == Rect(x: 0, y: 0, width: 85.6, height: 1), "zones stay on the card")
        check(CardInspector.dimensions(of: CGSize(width: 85.6, height: 53.98), in: .inches) == "3.37 × 2.13 in",
              "the size reads in inches")
    }

    /// Runs each step a moment after the one before. An event goes through the app between steps, so each step's
    /// edits are an undo step of their own, as each click or key press's are.
    private static func run(_ steps: [() -> Void]) {
        guard let step = steps.first else { return }
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(event, atStart: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            step()
            run(Array(steps.dropFirst()))
        }
    }

    private enum Key { case `return`, escape, delete }

    private static func send(_ key: Key, to window: NSWindow) {
        let (characters, code): (String, UInt16) = switch key {
        case .return: ("\r", 36)
        case .escape: ("\u{1B}", 53)
        case .delete: ("\u{7F}", 51)
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                window.sendEvent(event)
            }
        }
    }

    private static func findTable(_ view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews {
            if let table = findTable(subview) { return table }
        }
        return nil
    }
}
/// The dragging session the window server would start, for `SidebarDemo`'s drag tests.
private nonisolated final class SidebarFakeSession: NSDraggingSession {
    private let pasteboard: NSPasteboard
    private let location: NSPoint

    init(pasteboard: NSPasteboard, location: NSPoint) {
        self.pasteboard = pasteboard
        self.location = location
        super.init()
    }

    override var draggingPasteboard: NSPasteboard { pasteboard }
    override var draggingLocation: NSPoint { location }
    override var draggingSequenceNumber: Int { 1 }
}

/// A drag as the list sees one, for `SidebarDemo`'s drag tests.
private final class SidebarFakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSource: Any?
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    init(pasteboard: NSPasteboard, source: Any?, window: NSWindow?, location: NSPoint) {
        draggingPasteboard = pasteboard
        draggingSource = source
        draggingDestinationWindow = window
        draggingLocation = location
    }

    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 1 }
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
#endif
