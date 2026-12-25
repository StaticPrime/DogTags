#if DEBUG
import AppKit
import DogTagsKit

// `-DTCommandsCheck YES` (with `-DTSample YES`): runs the Edit, Insert, Arrange and Card commands and the toolbar on the
// first badge window, through `DesignController`, checking what each one does, its undo name and its menu item. It
// prints `DTCommandsCheck: passed (n checks)` or a `DTCommandsCheck: FAIL …` line for each failure. Pasting is checked on
// a private pasteboard, so what the person copied stays where it is. With `-DTSnapshot`, the window is pictured as the
// check leaves it; otherwise the app quits when it's done.

extension BadgeWindowController {
    /// Runs the check on this window if the launch arguments ask for it. Called once, as the window is made.
    func commandsCheckIfRequested() {
        guard UserDefaults.standard.bool(forKey: "DTCommandsCheck"), !Self.commandsCheckStarted else { return }
        Self.commandsCheckStarted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let (count, failures) = self.commandsRunCheck()
            for failure in failures { print("DTCommandsCheck: FAIL \(failure)") }
            if failures.isEmpty { print("DTCommandsCheck: passed (\(count) checks)") }
            fflush(stdout)
            if UserDefaults.standard.string(forKey: "DTSnapshot") == nil { exit(failures.isEmpty ? 0 : 1) }
        }
    }

    private static var commandsCheckStarted = false

    /// Runs the commands on the sample design; returns how many checks ran and the ones that failed.
    func commandsRunCheck() -> (count: Int, failures: [String]) {
        var count = 0, failures: [String] = []
        func check(_ condition: Bool, _ what: String) {
            count += 1
            if !condition { failures.append(what) }
        }
        func item(_ action: Selector, tag: Int = 0, value: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            item.tag = tag
            item.representedObject = value
            return item
        }
        func enabled(_ action: Selector, tag: Int = 0, value: String? = nil) -> Bool? {
            validateCommandItem(item(action, tag: tag, value: value))
        }
        func layer(_ name: String) -> Layer? { controller.side.allLayers.first { $0.name == name } }
        let undo = controller.undoManager
        // Everything here happens within one turn of the run loop, which would make one undo step of it all: each
        // command gets a group of its own instead.
        let groupedByEvent = undo?.groupsByEvent ?? true
        undo?.groupsByEvent = false
        defer { undo?.groupsByEvent = groupedByEvent }
        // Each command is followed by a pass of the run loop, as each click or key press is, so the window's panels catch
        // up with it rather than with dozens of changes at once.
        func step(_ command: () -> Void) {
            undo?.beginUndoGrouping()
            command()
            undo?.endUndoGrouping()
            RunLoop.main.run(until: Date())
        }
        let card = controller.design.bounds
        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

        guard controller.side.layers.count >= 7, controller.design.isDoubleSided else {
            return (1, ["the check needs the sample design (-DTSample YES)"])
        }

        // Insert
        controller.select([])
        step {
            dtInsertText(nil)
            commandsFinishTyping()
        }
        let text = controller.side.layers.last
        check(text?.text?.string == "Text" && text?.text?.font == .bold && text?.text?.alignment == .center, "Insert Text makes bold centered text")
        check(text?.placement.width == 60 && text?.placement.height == 9, "Insert Text is 70% of the card wide and 9 mm tall")
        check(text.map { controller.selectedLayerIDs == [$0.id] } == true, "Insert Text selects the text")
        check(undo?.undoActionName == "Insert Text", "Insert Text's undo name")
        for kind in ShapeKind.allCases {
            step { dtInsertShape(item(#selector(BadgeCommands.dtInsertShape(_:)), value: kind.rawValue)) }
            let shape = controller.side.layers.last
            let size = kind == .line ? CGSize(width: 30, height: 2) : CGSize(width: 20, height: 20)
            check(shape?.shape?.kind == kind && shape?.placement.frame.size == size, "Insert \(kind.title) size")
            check(shape.map { close($0.placement.center.x, card.midX) && close($0.placement.center.y, card.midY) } == true,
                  "Insert \(kind.title) is centered")
        }
        check(controller.side.layers.last?.shape?.stroke == nil, "shapes have no outline")
        check(layer("Line")?.shape?.stroke?.width == 2 && layer("Line")?.shape?.fill == Fill.none, "a line has a 2 pt stroke")
        step { dtInsertGradient(nil) }
        let gradient = controller.side.layers.first
        check(gradient?.name == "Background Gradient" && gradient?.shape?.fill.gradient != nil, "Insert Gradient Background")
        check(gradient?.placement.frame == card.insetBy(dx: -controller.design.margins.bleed, dy: -controller.design.margins.bleed),
              "the gradient covers the card and bleed")
        check(gradient.map { controller.selectedLayerIDs == [$0.id] } == true, "the gradient is selected")
        undo?.undo()
        check(controller.side.layers.first?.name == "Header", "undo takes the gradient away")
        undo?.redo()
        check(controller.side.layers.first?.name == "Background Gradient", "redo puts it back")

        // Selecting
        selectAll(nil)
        check(controller.selectedLayerIDs == controller.side.layers.filter { !$0.isHidden && !$0.isLocked }.map(\.id), "Select All")
        dtDeselectAll(nil)
        check(controller.selectedLayerIDs.isEmpty && enabled(#selector(cut(_:))) == false, "Deselect All; Cut needs a selection")
        check(enabled(#selector(BadgeCommands.dtZoomIn(_:))) == nil, "other parts' items are left to them")

        // Arrange: stacking order
        guard let header = layer("Header"), let name = layer("Name"), let title = layer("Title"), let number = layer("ID Number") else {
            return (count, failures + ["the sample's layers"])
        }
        controller.select([header.id])
        check(enabled(#selector(BadgeCommands.dtSendBackward(_:))) == true, "Send Backward over the gradient")
        step { dtBringToFront(nil) }
        check(controller.side.layers.last?.id == header.id && undo?.undoActionName == "Bring to Front", "Bring to Front")
        check(enabled(#selector(BadgeCommands.dtBringForward(_:))) == false, "Bring Forward is off at the front")
        step { dtSendBackward(nil) }
        check(controller.side.layers.dropLast().last?.id == header.id, "Send Backward")
        step { dtSendToBack(nil) }
        check(controller.side.layers.first?.id == header.id, "Send to Back")
        step { dtBringForward(nil) }
        check(controller.side.layers[1].id == header.id, "Bring Forward")

        // Arrange: lining up, spacing out
        controller.select([name.id, number.id])
        step { dtAlign(item(#selector(BadgeCommands.dtAlign(_:)), tag: AlignEdge.right.rawValue)) }
        check(layer("ID Number")?.placement.frame.maxX == layer("Name")?.placement.frame.maxX, "Align Right Edges")
        check(undo?.undoActionName == "Align Right Edges", "Align's undo name")
        undo?.undo()
        check(layer("ID Number")?.placement == number.placement, "undo puts it back")
        controller.select([number.id])
        step { dtAlign(item(#selector(BadgeCommands.dtAlign(_:)), tag: AlignEdge.center.rawValue)) }
        check(layer("ID Number").map { close($0.placement.center.x, card.midX) } == true, "one layer aligns on the card")
        undo?.undo()
        controller.select([name.id, title.id])
        check(enabled(#selector(BadgeCommands.dtDistribute(_:))) == false, "Distribute needs three")
        controller.select([name.id, title.id, number.id])
        step { dtDistribute(item(#selector(BadgeCommands.dtDistribute(_:)), tag: 1)) }
        if let a = layer("Name")?.footprint, let b = layer("Title")?.footprint, let c = layer("ID Number")?.footprint {
            check(close(b.minY - a.maxY, c.minY - b.maxY) && undo?.undoActionName == "Distribute Vertically", "Distribute Vertically")
        }
        undo?.undo()

        // Arrange: flipping, turning, groups
        controller.select([number.id])
        step { dtRotateRight(nil) }
        check(layer("ID Number")?.placement.rotation == 90 && undo?.undoActionName == "Rotate Right", "Rotate Right")
        step { dtRotateLeft(nil) }
        step { dtRotateLeft(nil) }
        check(layer("ID Number")?.placement.rotation == -90, "Rotate Left")
        step { dtFlipHorizontally(nil) }
        check(layer("ID Number")?.placement.flipsHorizontally == true && layer("ID Number")?.placement.rotation == 90, "Flip Horizontally")
        step { dtFlipVertically(nil) }
        check(layer("ID Number")?.placement.flipsVertically == true, "Flip Vertically")
        for _ in 0..<5 { undo?.undo() }
        check(layer("ID Number")?.placement == number.placement, "undo after turning and flipping")
        controller.select([name.id])
        check(enabled(#selector(BadgeCommands.dtGroup(_:))) == false, "Group needs two")
        controller.select([name.id, title.id])
        step { dtGroup(nil) }
        let group = controller.singleSelectedLayer
        check(group?.kind == .group && group?.children.map(\.id) == [name.id, title.id] && undo?.undoActionName == "Group", "Group")
        check(enabled(#selector(BadgeCommands.dtUngroup(_:))) == true, "Ungroup is on for a group")
        step { dtUngroup(nil) }
        check(Set(controller.selectedLayerIDs) == [name.id, title.id] && !controller.side.layers.contains { $0.kind == .group }, "Ungroup")

        // Arrange: locking and hiding
        controller.select([number.id])
        let lock = item(#selector(BadgeCommands.dtLock(_:)))
        _ = validateCommandItem(lock)
        check(lock.title == "Lock" && enabled(#selector(BadgeCommands.dtUnlockAll(_:))) == false, "Lock's title")
        step { dtLock(nil) }
        _ = validateCommandItem(lock)
        check(layer("ID Number")?.isLocked == true && lock.title == "Unlock", "Lock, then Unlock")
        check(enabled(#selector(BadgeCommands.dtAlign(_:))) == false, "a locked layer can't be aligned")
        step { dtUnlockAll(nil) }
        check(layer("ID Number")?.isLocked == false && undo?.undoActionName == "Unlock All", "Unlock All")
        let hide = item(#selector(BadgeCommands.dtHide(_:)))
        step { dtHide(nil) }
        _ = validateCommandItem(hide)
        check(layer("ID Number")?.isHidden == true && hide.title == "Show", "Hide, then Show")
        step { dtShowAllLayers(nil) }
        check(layer("ID Number")?.isHidden == false, "Show All Layers")

        // Edit: duplicating, the clipboard
        let before = controller.side.layers.count
        controller.select([number.id])
        step { dtDuplicate(nil) }
        let copy = controller.singleSelectedLayer
        check(controller.side.layers.count == before + 1 && copy?.id != number.id, "Duplicate")
        check(copy?.placement.x == number.placement.x + 2 && copy?.placement.y == number.placement.y + 2, "a duplicate is 2 mm along")
        undo?.undo()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.pugglesoft.dogtags.commands-check"))
        defer { pasteboard.releaseGlobally() }
        controller.select([name.id, title.id])
        commandsCopySelection(to: pasteboard)
        let types = pasteboard.types ?? []
        check(types.contains(.dogTagsLayers) && types.contains(.png) && types.contains(.string), "Copy puts layers, a PNG and text")
        check(pasteboard.string(forType: .string) == "Full Name\nJob Title", "Copy's text")
        if let png = pasteboard.data(forType: .png), let image = NSBitmapImageRep(data: png) {
            // 48 × 15 mm and a millimeter all round, at 300 dpi.
            check(abs(image.pixelsWide - 591) <= 1 && abs(image.pixelsHigh - 201) <= 1, "Copy's PNG is the layers' size")
        } else {
            check(false, "Copy's PNG")
        }
        check(Clipboard.canPaste(from: pasteboard), "Paste is on")
        step { commandsPaste(from: pasteboard) }
        let pasted = controller.selectedLayers
        check(pasted.map(\.placement) == [name.placement, title.placement] && undo?.undoActionName == "Paste", "Paste in place")
        check(Set(pasted.map(\.id)).isDisjoint(with: [name.id, title.id]), "pasted layers are new")
        step { commandsPaste(from: pasteboard) }
        check(controller.selectedLayers.first?.placement.x == name.placement.x + 2, "a second paste is 2 mm along")
        step { commandsPaste(from: pasteboard) }
        check(controller.selectedLayers.first?.placement.x == name.placement.x + 4, "a third, 4 mm")
        // Layers that would miss the card (copied from a larger one) land in its middle, and still step along.
        Clipboard.copy([name.translated(dx: 300, dy: 200)], assets: controller.assets, to: pasteboard)
        let cardBounds = controller.design.bounds
        step { commandsPaste(from: pasteboard) }
        check(controller.singleSelectedLayer.map { abs($0.footprint.midX - cardBounds.midX) < 0.01 && abs($0.footprint.midY - cardBounds.midY) < 0.01 } == true,
              "a paste that would miss the card lands in its middle")
        step { commandsPaste(from: pasteboard) }
        check(controller.singleSelectedLayer.map { abs($0.footprint.midX - cardBounds.midX - 2) < 0.01 } == true, "and the next one 2 mm along")
        undo?.undo()
        undo?.undo()
        var wide = header
        wide.placement.width = 2000
        if let png = Clipboard.picture(of: [wide], assets: controller.assets), let image = NSBitmapImageRep(data: png) {
            check(max(image.pixelsWide, image.pixelsHigh) <= Int(Clipboard.pictureMaxPixels), "a huge selection's PNG stays within its size")
        } else {
            check(false, "a huge selection's PNG")
        }
        step { delete(nil) }
        check(controller.selectedLayerIDs.isEmpty && undo?.undoActionName == "Delete", "Delete")
        pasteboard.clearContents()
        pasteboard.setString("Hello\nthere", forType: .string)
        step { commandsPaste(from: pasteboard) }
        check(controller.singleSelectedLayer?.text?.string == "Hello\nthere", "pasted text makes a text layer")
        if let png = Clipboard.picture(of: [header], assets: controller.assets), let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
            pasteboard.clearContents()
            pasteboard.setData(tiff, forType: .tiff)
            step { commandsPaste(from: pasteboard) }
            let image = controller.singleSelectedLayer?.image
            check(image?.asset.fileExtension == "png" && controller.assets[image!.asset] != nil, "a pasted TIFF is kept as PNG")
        }
        pasteboard.clearContents()
        check(!Clipboard.canPaste(from: pasteboard), "Paste is off with nothing to paste")

        // Card
        check(enabled(#selector(BadgeCommands.dtShowBack(_:))) == true, "Back is on with a back")
        let toggleBack = item(#selector(BadgeCommands.dtToggleBackSide(_:)))
        _ = validateCommandItem(toggleBack)
        check(toggleBack.title == "Remove Back Side", "Remove Back Side")
        dtShowBack(nil)
        let switcher = window?.toolbar?.items.first { $0.itemIdentifier.rawValue == "CardSide" } as? NSToolbarItemGroup
        check(controller.currentSide == .back && switcher?.selectedIndex == 1 && window?.subtitle.hasSuffix("· Back") == true,
              "Back shows in the switch and subtitle")
        step { dtToggleBackSide(nil) }
        _ = validateCommandItem(toggleBack)
        check(!controller.design.isDoubleSided && controller.currentSide == .front && toggleBack.title == "Add Back Side", "the back goes")
        check(enabled(#selector(BadgeCommands.dtShowBack(_:))) == false && switcher?.selectedIndex == 0, "Back is off without a back")
        if let switcher, let action = switcher.action {
            switcher.selectedIndex = 1
            step { _ = NSApp.sendAction(action, to: switcher.target, from: switcher) }
            check(controller.design.isDoubleSided && controller.currentSide == .back, "choosing Back in the switch adds one")
            switcher.selectedIndex = 0
            step { _ = NSApp.sendAction(action, to: switcher.target, from: switcher) }
            check(controller.currentSide == .front, "choosing Front")
        } else {
            check(false, "the toolbar's side switch")
        }
        // Pane widths are kept between launches, so this holds only for a window laid out as a new one is.
        if commandsLaidOutAsNew() {
            check(commandsSubtitleFits(), "the controls in the middle leave the subtitle room at the window's usual size")
        } else {
            print("DTCommandsCheck: the subtitle's room isn't checked, as the panes aren't at their usual widths")
        }
        step { dtSetCardStock(item(#selector(BadgeCommands.dtSetCardStock(_:)), value: CardStock.cr79.id)) }
        let cr79 = item(#selector(BadgeCommands.dtSetCardStock(_:)), value: CardStock.cr79.id)
        let cr80 = item(#selector(BadgeCommands.dtSetCardStock(_:)), value: CardStock.cr80.id)
        _ = validateCommandItem(cr79)
        _ = validateCommandItem(cr80)
        check(controller.design.stock == .cr79 && cr79.state == .on && cr80.state == .off, "a card stock, checked")
        step { dtSetOrientation(item(#selector(BadgeCommands.dtSetOrientation(_:)), value: Orientation.portrait.rawValue)) }
        check(controller.design.orientation == .portrait && window?.subtitle == "CR79 (Adhesive Back) · Portrait · Front", "portrait")
        step { commandsSetCustomSize(width: 90, height: 60, cornerRadius: 2) }
        let custom = item(#selector(BadgeCommands.dtCustomCardSize(_:)))
        _ = validateCommandItem(custom)
        check(controller.design.size == CGSize(width: 90, height: 60) && controller.design.stock.isCustom && custom.state == .on,
              "a custom size turns the card back to landscape")
        check(undo?.undoActionName == "Change Card Size", "a custom size's undo name")
        step { commandsSetCustomSize(width: 54, height: 86, cornerRadius: 3) }
        check(controller.design.size == CGSize(width: 54, height: 86) && controller.design.orientation == .portrait, "a tall custom size")

        // What the Custom Size sheet reads from what's typed.
        let cr80Lengths = CustomCardSizeSheet.Lengths(width: 85.6, height: 53.98, cornerRadius: 3.18)
        func sheet(_ width: String, _ height: String, _ radius: String, in unit: LengthUnit) -> CustomCardSizeSheet.Lengths? {
            CustomCardSizeSheet.checked(width: width, height: height, cornerRadius: radius, original: cr80Lengths, unit: unit).size
        }
        for unit in LengthUnit.allCases {
            let shown = [cr80Lengths.width, cr80Lengths.height, cr80Lengths.cornerRadius].map { CustomCardSizeSheet.text($0, in: unit) }
            check(sheet(shown[0], shown[1], shown[2], in: unit) == cr80Lengths, "Custom Size keeps the lengths left alone, in \(unit)")
            check(sheet(shown[0], shown[1], "0.5", in: unit)?.height == cr80Lengths.height, "and when another is changed, in \(unit)")
        }
        let german = Locale(identifier: "de_DE"), english = Locale(identifier: "en_US")
        check(CustomCardSizeSheet.millimeters("2.125", in: .inches, locale: german).map { close($0, 53.975) } == true,
              "a point is a decimal point in German")
        check(CustomCardSizeSheet.millimeters("2,125", in: .inches, locale: german).map { close($0, 53.975) } == true, "so is a comma")
        check(CustomCardSizeSheet.millimeters("85,6", in: .millimeters, locale: english) == 85.6, "a comma is a decimal point in English")
        check(sheet("0.394", "11.811", "0", in: .inches) != nil && sheet("10", "300", "5", in: .millimeters) != nil,
              "the limits shown can be typed")
        check(sheet("3.37", "2.125", "1.063", in: .inches)?.cornerRadius == 26.99, "the largest corner radius shown can be typed")
        check(sheet("0", "50", "0", in: .millimeters) == nil && sheet("-90", "50", "0", in: .millimeters) == nil
              && sheet("90", "1e9", "0", in: .millimeters) == nil && sheet("90", "50", "-1", in: .millimeters) == nil
              && sheet("90", "50", "26", in: .millimeters) == nil && sheet("ninety", "50", "0", in: .millimeters) == nil,
              "Custom Size turns down zero, negative, huge and unreadable lengths")
        let chip = item(#selector(BadgeCommands.dtToggleZone(_:)), value: ZoneKind.contactChip.rawValue)
        step { dtToggleZone(chip) }
        _ = validateCommandItem(chip)
        check(controller.hasZone(.contactChip) && chip.state == .on, "a zone, checked")
        // One magnetic stripe a card: the menu swaps one kind for the other, as one undo step.
        let threeTracks = item(#selector(BadgeCommands.dtToggleZone(_:)), value: ZoneKind.magneticStripe.rawValue)
        let twoTracks = item(#selector(BadgeCommands.dtToggleZone(_:)), value: ZoneKind.magneticStripeTwoTrack.rawValue)
        step { dtToggleZone(threeTracks) }
        step { dtToggleZone(twoTracks) }
        _ = validateCommandItem(threeTracks)
        _ = validateCommandItem(twoTracks)
        check(controller.hasZone(.magneticStripeTwoTrack) && !controller.hasZone(.magneticStripe)
              && twoTracks.state == .on && threeTracks.state == .off, "Zones keeps one magnetic stripe")
        undo?.undo()
        check(controller.hasZone(.magneticStripe) && !controller.hasZone(.magneticStripeTwoTrack), "and one undo swaps them back")
        undo?.undo()
        check(!controller.hasZone(.magneticStripe) && controller.hasZone(.contactChip), "then the stripe goes")

        // While text is typed on the card, its text view takes the clipboard commands; the rest come here.
        func handler(for action: Selector) -> NSResponder? {
            var responder = window?.firstResponder
            while let current = responder, !current.responds(to: action) { responder = current.nextResponder }
            return responder
        }
        let typing = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        // Without its own ruler: a text view with the keyboard takes over the canvas's rulers for its text otherwise.
        typing.usesRuler = false
        let ruler = canvas.enclosingScrollView?.horizontalRulerView
        canvas.addSubview(typing)
        window?.makeFirstResponder(typing)
        for action in [#selector(cut(_:)), #selector(copy(_:)), #selector(paste(_:)), #selector(delete(_:)), #selector(selectAll(_:))] {
            check(handler(for: action) === typing, "\(action) goes to the text being typed")
        }
        check(handler(for: #selector(BadgeCommands.dtDuplicate(_:))) === self, "Duplicate comes to the window while typing")
        window?.makeFirstResponder(canvas)
        typing.removeFromSuperview()
        check(handler(for: #selector(copy(_:))) === self, "Copy comes to the window from the canvas")
        check(ruler.map { $0.clientView !== typing && $0.accessoryView == nil } ?? true, "the canvas keeps its own ruler")

        securityRunCheck(check: check, step: step)

        // The toolbar
        let identifiers = window?.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []
        check(identifiers.contains("InsertText") && identifiers.contains("InsertShape") && identifiers.contains("PrintBadges"),
              "the toolbar's items")
        let shapeItem = identifiers.firstIndex(of: "InsertShape"), sideItem = identifiers.firstIndex(of: "CardSide")
        check(shapeItem != nil && sideItem == shapeItem.map { $0 + 1 }, "the side switch sits beside Insert's controls")
        if #available(macOS 26.0, *) {
            check(window?.toolbar?.items.first { $0.itemIdentifier.rawValue == "PrintBadges" }?.style == .prominent, "Print stands out")
        }
        if #available(macOS 27.0, *) { check(switcher?.role == .tabs, "the side switch is tabs") }
        return (count, failures)
    }

    /// Whether the window is the usual size with both panes open at their narrowest, as a new window starts.
    private func commandsLaidOutAsNew() -> Bool {
        guard window?.contentLayoutRect.width == 1180 else { return false }
        return [sidebarItem, inspectorItem].allSatisfy { item in
            guard let item else { return false }
            return !item.isCollapsed && item.viewController.view.frame.width == item.minimumThickness
        }
    }

    /// Whether the title bar shows the whole subtitle: the field it's shown in is as wide as its text.
    private func commandsSubtitleFits() -> Bool {
        guard let window, let frame = window.contentView?.superview else { return false }
        frame.layoutSubtreeIfNeeded()
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.stringValue == window.subtitle { return field }
            return view.subviews.lazy.compactMap(field(in:)).first
        }
        guard let field = field(in: frame) else { return false }
        return field.frame.width >= field.intrinsicContentSize.width
    }
}
#endif
