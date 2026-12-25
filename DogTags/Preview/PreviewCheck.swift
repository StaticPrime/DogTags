#if DEBUG
import AppKit
import DogTagsKit

// The steps of `-DTCanvasCheck` for View ▸ Preview as Printed (the other previews' are in `LightCheck`), on badges and printers of its own: what the canvas shows is read
// back from the canvas's own pixels. Nothing is printed, no printer is asked for, and no preference is touched.

/// What the card looks like, small enough to compare: half a millimeter to the pixel.
struct CardLook {
    private let values: [UInt8]
    private static let width = 171, height = 108

    init?(_ image: CGImage?) {
        guard let image, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var values = [UInt8](repeating: 0, count: Self.width * Self.height * 4)
        let isDrawn = values.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: Self.width, height: Self.height, bitsPerComponent: 8, bytesPerRow: Self.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
            return true
        }
        guard isDrawn else { return nil }
        self.values = values
    }

    /// The mean difference of a color component, of 255.
    func difference(from other: CardLook) -> Double {
        var sum = 0
        for index in values.indices { sum += abs(Int(values[index]) - Int(other.values[index])) }
        return Double(sum) / Double(values.count)
    }

    /// Which of these it's most like.
    func nearest(_ looks: [(String, CardLook)]) -> String { looks.min { difference(from: $0.1) < difference(from: $1.1) }?.0 ?? "none" }
}

extension CanvasInteractionCheck {
    // MARK: Looking at the card

    var preview: PrintedPreview { canvas.preview }

    /// The card as the canvas draws it now.
    func look() -> CardLook? { CardLook(capture(cardPixels)?.cgImage) }

    /// Whole points: a part of one would shift what's captured.
    private var cardPixels: NSRect { canvas.cardRect.integral }

    /// Waits for the newest picture to be up.
    @discardableResult
    func settle(_ seconds: Double = 30) async -> Bool {
        for _ in 0..<5 {
            // The controls follow a pass of the run loop later.
            await pause()
            canvas.display()
            if preview.isSettled { return true }
            guard await PrintBench.wait(seconds, until: { self.preview.isSettled }) else { return false }
        }
        return preview.isSettled
    }

    func settledLook() async -> CardLook? {
        await settle()
        return look()
    }

    /// What the simulator itself makes of the card shown, whatever the preview thinks it's of: its picture laid over what the canvas
    /// draws, to have the same corners and the screen's colors.
    func simulated(_ plan: CardPlan, panel: Panel? = nil) -> CardLook? {
        let image = PrintSimulator.image(of: controller.currentSide, in: controller.shownDesign, assets: controller.assets, plan: plan,
                                         dotsPerInch: canvas.pixelsPerMillimeter * Units.millimetersPerInch, panel: panel)
        guard let image, let rep = capture(cardPixels), let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        // A pixel for a pixel, from the top left corner.
        let pixel = canvas.window?.backingScaleFactor ?? 2, height = Double(image.height) / pixel
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: rep.size.height - height, width: Double(image.width) / pixel, height: height))
        context.flush()
        return CardLook(rep.cgImage)
    }

    /// Makes a change that shows another card, and sees to it that the old one never shows after it, on the way to the new picture
    /// included. `back` undoes the change.
    func expectNothingStale(_ name: String, change: () -> Void, back: () -> Void) async {
        let window = canvas.window?.windowController as? BadgeWindowController
        guard let window, let oldPrinted = await settledLook() else { return expect(false, "\(name): the preview settles") }
        window.canvasController.setPreviewOn(false)
        let oldDesign = look()
        change()
        await pause()
        let newDesign = look()
        window.canvasController.setPreviewOn(true)
        let newPrinted = await settledLook()
        back()
        await settle()
        guard let oldDesign, let newDesign, let newPrinted else { return expect(false, "\(name): the card can be pictured") }
        expect(oldPrinted.difference(from: newPrinted) > 0.05, "\(name) changes what's previewed", "\(oldPrinted.difference(from: newPrinted))")
        var looks = [("the new card as printed", newPrinted), ("the new card's design", newDesign), ("the old card as printed", oldPrinted)]
        // Another printer or panel changes only what's printed.
        if oldDesign.difference(from: newDesign) > 0.01 { looks.append(("the old card's design", oldDesign)) }
        change()
        var seen: [String] = []
        let end = Date(timeIntervalSinceNow: 20)
        repeat {
            if let now = look()?.nearest(looks), seen.last != now { seen.append(now) }
            await pause(0.01)
        } while !preview.isSettled && Date() < end
        await settle()
        if let now = look()?.nearest(looks), seen.last != now { seen.append(now) }
        expect(!seen.contains { $0.contains("old") } && seen.last == looks[0].0, "\(name): the old card never shows", seen.joined(separator: ", then "))
        back()
        await settle()
    }

    // MARK: The steps

    /// Everything about the preview, in windows of its own.
    static func runPreviewChecks() async -> Int {
        let defaults = UserDefaults.standard, keys = ["PrinterChoices", "PreviewPrinter"]
        func kept() -> [NSObject?] { keys.map { defaults.object(forKey: $0) as? NSObject } }
        let before = kept(), unsaved = unsavedBadges()
        var failures = 0
        print("DTCanvasCheck: note unsaved badges from before: \(unsaved.isEmpty ? "none" : unsaved.map { "\($0.key), \($0.value)" }.joined(separator: "; "))")

        let started = ProcessInfo.processInfo.systemUptime
        var design = SampleDesign.makeWithRecords(3)
        // A photo's place prints nothing until there's a photo: something that shows wherever it's moved.
        if let index = design.front.layers.firstIndex(where: { $0.name == "Photo Frame" }) {
            design.front.layers[index].content = .shape(ShapeContent(kind: .rectangle, fill: .solid(RGBAColor(hex: "#D8701F")!)))
        }
        let (document, window) = PrintBench.open(design)
        // Only the card, with nothing drawn over it. New windows keep the overlays they'd have had.
        let overlays = defaults.object(forKey: CanvasOverlayOptions.defaultsKey)
        window.state.overlays = CanvasOverlayOptions(showsRulers: true, showsGuides: false, snapsToGuides: true, showsSafeArea: false, showsBleed: false, showsZones: false)
        defaults.set(overlays, forKey: CanvasOverlayOptions.defaultsKey)
        let check = CanvasInteractionCheck(canvas: window.canvas)
        await check.pause(0.3)
        let samples = PreviewSamples([DoctorSamples.office(), PreviewSamples.badger, PreviewSamples.weasel])
        check.preview.source = samples
        await check.checkControl(window, samples)
        await check.checkStaleness(window, samples)
        await check.checkEditing(window)
        await check.checkDots(window)
        await check.checkAdvice(window, samples)
        await check.checkStandardPrinter(window, samples)
        check.checkWatermark()
        await check.checkRoom(window, samples)
        await check.checkReach(window)
        await check.checkMemory(window)
        discard(document)

        // Everything the canvas does, once more with the preview on: selecting, dragging, snapping, guides, rulers, groups, undo.
        let (sample, sampleWindow) = PrintBench.open(SampleDesign.make())
        let again = CanvasInteractionCheck(canvas: sampleWindow.canvas)
        await again.pause(0.3)
        again.preview.source = PreviewSamples([PreviewSamples.badger])
        sampleWindow.canvasController.setPreviewOn(true)
        await again.settle()
        print("DTCanvasCheck: note the canvas's own steps again, with the preview as printed on")
        again.run()
        again.expect(again.preview.isOn, "the preview stays on through all of it")
        discard(sample)

        check.checkPictureSizes()
        for showsDetails in [false, true] {
            let parts = await check.closeWhilePreviewing(showsDetails: showsDetails)
            await PrintBench.wait(4) { parts.alive.isEmpty }
            check.expect(parts.alive.isEmpty, "closing a badge with the preview\(showsDetails ? "'s details open" : " on") frees its window and everything in it", "still alive: \(parts.alive)")
        }
        check.expect(kept() == before, "no printer's choices, nor the printer previewed, changed in the preferences", "\(keys)")
        await check.pause(0.5)
        // The badge the app was started with is still open, and macOS may have kept a copy of it meanwhile.
        for copy in NSDocumentController.shared.documents.compactMap(\.autosavedContentsFileURL) where unsaved[copy.lastPathComponent] == nil {
            try? FileManager.default.removeItem(at: copy)
        }
        let left = Set(unsavedBadges().keys).subtracting(unsaved.keys)
        check.expect(left.isEmpty, "no unsaved badge is left behind", "\(left)")
        failures = check.failures + again.failures + (await runLightChecks())
        print(String(format: "DTCanvasCheck: note the preview's checks took %.1f s", ProcessInfo.processInfo.systemUptime - started))
        return failures
    }

    /// The badges macOS keeps for an app that's stopped before they're saved, and when each was written.
    static func unsavedBadges() -> [String: String] {
        guard let folder = FileManager.default.urls(for: .autosavedInformationDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [:] }
        return files.filter { $0.pathExtension == BadgeFile.fileExtension }.reduce(into: [:]) { found, file in
            found[file.lastPathComponent] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { $0.formatted(.iso8601) } ?? "?"
        }
    }

    /// Closes a badge the check opened, and as Don't Save does, lets go of the copy macOS kept of it.
    static func discard(_ document: BadgeDocument) {
        let copy = document.autosavedContentsFileURL
        PrintBench.close(document)
        if let copy { try? FileManager.default.removeItem(at: copy) }
    }

    /// The item of the menu bar with this action, and for Show Panel, this panel.
    func menuItem(_ action: Selector, panel: String? = nil) -> NSMenuItem? {
        func find(_ menu: NSMenu?) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.action == action, item.representedObject as? String == panel { return item }
                if let found = find(item.submenu) { return found }
            }
            return nil
        }
        return find(NSApp.mainMenu)
    }

    func state(of item: NSMenuItem?, in window: BadgeWindowController) -> (isEnabled: Bool, isOn: Bool) {
        guard let item else { return (false, false) }
        let isEnabled = window.validateMenuItem(item)
        return (isEnabled, item.state == .on)
    }

    private func choose(_ id: String, in button: NSPopUpButton) {
        guard let index = button.itemArray.firstIndex(where: { $0.representedObject as? String == id }) else { return expect(false, "\(id) can be chosen", "\(button.itemTitles)") }
        button.selectItem(at: index)
        button.sendAction(button.action, to: button.target)
    }

    /// The menu's commands and the floating control: what they show and what they do.
    private func checkControl(_ window: BadgeWindowController, _ samples: PreviewSamples) async {
        let control = window.canvasController.previewControl!, toggle = menuItem(#selector(BadgeCommands.dtTogglePrintedPreview(_:)))
        let design = look(), plan = PreviewPrinter(in: samples).plan(for: controller.design.sides)
        expect(!preview.isOn && control.isHidden && !state(of: toggle, in: window).isOn && !preview.hasPicture, "the preview starts off, with no control")
        expect(toggle?.keyEquivalent == "p" && toggle?.keyEquivalentModifierMask == [.control, .command], "Preview as Printed is ⌃⌘P")

        let shortcuts = KeyboardShortcutsPanel.menuGroups(in: NSApp.mainMenu).flatMap(\.entries) + KeyboardShortcutsPanel.onTheCard.entries
        expect(shortcuts.contains { $0.title == "Preview as Printed" && $0.keys == "⌃⌘P" } && shortcuts.contains { $0.keys == "⌥Tab" }, "the keyboard shortcuts list it, and the way to its control")

        window.dtTogglePrintedPreview(toggle)
        expect(await settle(), "the preview comes on")
        let printed = look()
        expect(preview.isOn && !control.isHidden && state(of: toggle, in: window).isOn, "the menu item is checked and the control shows")
        expect(samples.refreshes == 1, "the printers are looked at as it comes on", "\(samples.refreshes)")
        if let printed, let design, let simulated = simulated(plan) {
            let toSimulated = printed.difference(from: simulated), toDesign = printed.difference(from: design)
            print(String(format: "DTCanvasCheck: note the card as printed is %.2f from the simulator's and %.2f from the design", toSimulated, toDesign))
            expect(toSimulated < 0.5 && toDesign > toSimulated * 2, "the canvas shows the card as the simulator prints it",
                   String(format: "%.2f from the simulator's, %.2f from the design", toSimulated, toDesign))
        } else {
            expect(false, "the card can be pictured")
        }
        var contents = control.contents
        expect(contents?.queue == PreviewSamples.badger.id && contents?.printers.map(\.title) == ["Acme Badger 5", "Acme Weasel 2"] && !control.printerButton.isHidden,
               "only the card printers can be chosen", "\(String(describing: contents?.printers))")
        expect(control.panelButton.itemTitles.filter { !$0.isEmpty } == ["Whole Card", "Color", "Resin Black", "Clear Coat"], "the ribbon's panels can be shown", "\(control.panelButton.itemTitles)")
        expect(control.ribbonButton.itemTitles == DoctorSamples.ribbons.map(\.title) && contents?.ribbonTitle == "YMCKO", "the ribbon can be chosen, and shows as its letters",
               "\(control.ribbonButton.itemTitles), \(contents?.ribbonTitle ?? "-")")

        // Every panel some ribbon has can be chosen in the menu too.
        let everyPanel = PreviewPrinter.panels(of: CardPlan(front: Set(Panel.allCases)), on: .front)
        expect(everyPanel.allSatisfy { menuItem(#selector(BadgeCommands.dtShowPanel(_:)), panel: $0.rawValue) != nil }, "View ▸ Show Panel has every panel the control does", "\(everyPanel)")

        // A panel at a time, from the control and from the menu.
        for panel in [Panel.color, .resinBlack, .overlay] {
            choose(panel.rawValue, in: control.panelButton)
            await settle()
            let shown = look(), wanted = simulated(plan, panel: panel)
            let difference = shown.flatMap { shown in wanted.map { shown.difference(from: $0) } } ?? 255
            let item = menuItem(#selector(BadgeCommands.dtShowPanel(_:)), panel: panel.rawValue)
            expect(preview.panel == panel && difference < 0.5 && state(of: item, in: window).isOn, "\(panel.title) shows by itself", String(format: "%.2f from the simulator's", difference))
        }
        window.dtShowPanel(menuItem(#selector(BadgeCommands.dtShowPanel(_:))))
        await settle()
        expect(preview.panel == nil && control.contents?.panel == nil && (look()?.difference(from: printed!) ?? 255) < 0.01, "Show Panel ▸ Whole Card shows it all again")

        // The ribbon's the printer's own choice; a side without the panel shown shows its whole card.
        choose("YMCKOK", in: control.ribbonButton)
        choose(Panel.color.rawValue, in: control.panelButton)
        await settle()
        expect(samples.saved[PreviewSamples.badger.id]?[.ribbon] == "YMCKOK", "the ribbon chosen is kept for the printer", "\(samples.saved)")
        controller.showSide(.back)
        await settle()
        contents = control.contents
        let color = menuItem(#selector(BadgeCommands.dtShowPanel(_:)), panel: Panel.color.rawValue)
        expect(contents?.panels == [.resinBlack] && contents?.panel == nil && !state(of: color, in: window).isEnabled, "a side the ribbon has no color on shows its whole card, and says so",
               "\(String(describing: contents))")
        controller.showSide(.front)
        await settle()
        expect(control.contents?.panel == .color, "and the front its color again")
        choose("", in: control.panelButton)
        choose("YMCKO", in: control.ribbonButton)

        // Done, and on again with a panel's own command.
        control.doneButton.performClick(nil)
        await pause()
        expect(!preview.isOn && control.isHidden && !preview.hasPicture && (design.flatMap { look()?.difference(from: $0) } ?? 255) < 0.01, "Done goes back to the design and lets the pictures go")
        window.dtShowPanel(menuItem(#selector(BadgeCommands.dtShowPanel(_:)), panel: Panel.resinBlack.rawValue))
        await settle()
        expect(preview.isOn && preview.panel == .resinBlack, "choosing a panel turns the preview on")
        window.dtShowPanel(nil)
        await settle()
    }

    private func checkStaleness(_ window: BadgeWindowController, _ samples: PreviewSamples) async {
        let records = controller.data.records, badger = PreviewSamples.badger.id
        controller.showRecord(records[0].id)
        await expectNothingStale("Turning to the back") { controller.showSide(.back) } back: { controller.showSide(.front) }
        await expectNothingStale("Another person") { controller.showRecord(records[1].id) } back: { controller.showRecord(records[0].id) }
        await expectNothingStale("Another printer") { preview.choosePrinter(PreviewSamples.weasel.id) } back: { preview.choosePrinter(badger) }
        await expectNothingStale("Another ribbon") { preview.choose { $0[.ribbon] = "KO" } } back: { preview.choose { $0[.ribbon] = "YMCKO" } }
        await expectNothingStale("Another panel") { preview.show(.resinBlack) } back: { preview.show(nil) }
        await expectNothingStale("A choice made elsewhere") { samples.choose(PrinterChoices([.ribbon: "KO"]), forQueue: badger) } back: { samples.choose(PrinterChoices(), forQueue: badger) }
        // The printer's unplugged while it's previewed.
        await expectNothingStale("A printer that goes away") { samples.printers.removeAll { $0.id == badger } } back: { samples.printers.insert(PreviewSamples.badger, at: 1) }
    }

    /// Edits, drags and typing with the preview on.
    private func checkEditing(_ window: BadgeWindowController) async {
        guard let undoManager = controller.undoManager, let photo = layer(named: "Photo Frame"), let words = layer(named: "Organization") else {
            return expect(false, "the preview's badge has its layers")
        }
        let photoCenter = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY), plan = preview.printer.plan(for: controller.design.sides)
        controller.select([])
        let start = await settledLook()
        // The last picture stays up until the next: the design never shows between them.
        controller.editLayers([photo.id], "Move") { $0.placement.x += 20 }
        canvas.display()
        expect(preview.hasPicture, "the last picture stays up while the next is made")
        await endEvent()
        let moved = await settledLook()
        expect((start.flatMap { moved?.difference(from: $0) } ?? 0) > 0.3 && (simulated(plan).flatMap { moved?.difference(from: $0) } ?? 255) < 0.5, "an edit shows in the next picture")
        undoManager.undo()
        // A burst: only the newest matters.
        let first = preview.count
        for index in 1...40 {
            controller.editLayers([photo.id], "Move") { $0.placement.x = 5 + Double(index) }
            canvas.display()
            await pause(0.004)
        }
        await endEvent()
        await settle()
        expect((simulated(plan).flatMap { look()?.difference(from: $0) } ?? 255) < 0.5, "after a burst of edits the newest shows")
        print("DTCanvasCheck: note a burst of 40 edits asked for \(preview.count - first) pictures")
        while undoManager.canUndo { undoManager.undo() }
        await settle()
        expect((start.flatMap { look()?.difference(from: $0) } ?? 255) < 0.01, "undoing them shows the card as it was")

        // Dragging, with pictures that keep up and with ones that don't.
        for (name, slowest) in [("quick", Double.infinity), ("slow", 0)] {
            preview.slowest = slowest
            await settle()
            guard let before = look() else { return expect(false, "the card can be pictured") }
            canvas.mouseDown(with: mouse(.leftMouseDown, at: photoCenter))
            for index in 1...10 {
                canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + Double(index) * 2, y: photoCenter.y), modifiers: .command))
                await pause(0.02)
            }
            canvas.display()
            expect(preview.hasPicture == (name == "quick"), "\(name) pictures: a drag shows \(name == "quick" ? "them" : "the design itself")")
            canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: photoCenter.x + 20, y: photoCenter.y), modifiers: .command))
            controller.select([])
            let dropped = look()
            await endEvent()
            let after = await settledLook()
            window.canvasController.setPreviewOn(false)
            let design = look()
            window.canvasController.setPreviewOn(true)
            if name == "slow", let dropped, let after, let design {
                expect(dropped.nearest([("before", before), ("after", after), ("design", design)]) != "before", "\(name) pictures: the layer stays where it's dropped")
            }
            expect(Self.near(layer(named: "Photo Frame")?.placement.x ?? 0, 25) && (after?.difference(from: before) ?? 0) > 0.3, "\(name) pictures: the drag moves the layer")
            undoManager.undo()
            await settle()

            // Undo in the middle of a drag.
            controller.editLayers([photo.id], "Rename") { $0.name = "Photo Frame " }
            await endEvent()
            canvas.mouseDown(with: mouse(.leftMouseDown, at: photoCenter))
            for index in 1...4 {
                canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: photoCenter.x + Double(index) * 3, y: photoCenter.y), modifiers: .command))
                await pause(0.02)
            }
            undoManager.undo()
            canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: photoCenter.x + 12, y: photoCenter.y), modifiers: .command))
            await endEvent()
            controller.select([])
            await settle()
            expect(layer(named: "Photo Frame")?.placement == photo.placement && (look()?.difference(from: before) ?? 255) < 0.01, "\(name) pictures: Undo in the middle of a drag shows the card as it was")
        }
        preview.slowest = PrintedPreview.slowestToDrag

        // Typing: the words being typed are the editor's, and the picture leaves them out.
        guard let full = look() else { return }
        controller.editLayers([words.id], "Hide") { $0.isHidden = true }
        let without = await settledLook()
        undoManager.undo()
        await endEvent()
        await settle()
        canvas.beginTextEditing(words.id)
        guard let textView = canvas.chrome.textEditor?.textView, let without else { return expect(false, "typing starts with the preview on") }
        // Out of sight; hiding it would end the typing.
        textView.alphaValue = 0
        let atOnce = look()
        let typing = await settledLook()
        expect(atOnce?.nearest([("doubled", full), ("without", without)]) == "without" && typing?.nearest([("doubled", full), ("without", without)]) == "without" && preview.hasPicture,
               "the words being typed aren't in the picture as well", "\(typing?.difference(from: without) ?? -1) \(typing?.difference(from: full) ?? -1)")
        textView.alphaValue = 1
        textView.insertText("Another Place", replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
        canvas.endTextEditing(commit: true)
        await endEvent()
        await settle()
        expect(layer(named: "Organization")?.text?.string == "Another Place" && (simulated(plan).flatMap { look()?.difference(from: $0) } ?? 255) < 0.5, "what's typed shows as printed")
        undoManager.undo()
        controller.select([])
        await settle()
        expect((look()?.difference(from: full) ?? 255) < 0.01, "undoing the typing shows the card as it was")
    }

    /// Zoomed far in, a printed dot is a square of one color.
    private func checkDots(_ window: BadgeWindowController) async {
        window.canvasController.setZoom(12)
        guard let number = layer(named: "ID Number")?.placement.frame else { return }
        canvas.scrollToVisible(canvas.viewRect(fromCard: number))
        await settle()
        let dot = canvas.pixelsPerMillimeter * Units.millimetersPerInch / 300
        var shortest = Double.infinity, changes = 0
        if let rep = capture(canvas.viewRect(fromCard: number).integral), let data = rep.bitmapData {
            let bytes = rep.bitsPerPixel / 8
            for y in stride(from: 3, to: rep.pixelsHigh, by: 7) {
                var last: Int?
                for x in 1..<rep.pixelsWide {
                    let at = y * rep.bytesPerRow + x * bytes
                    guard (0..<3).contains(where: { abs(Int(data[at + $0]) - Int(data[at + $0 - bytes])) > 24 }) else { continue }
                    if let last { shortest = min(shortest, Double(x - last)) }
                    (last, changes) = (x, changes + 1)
                }
            }
        }
        expect(preview.picture()?.detail == .dots && changes > 100 && shortest >= dot.rounded(.down), "zoomed far in, each printed dot is a square of its own",
               "\(changes) edges, the narrowest \(shortest) pixels apart, a dot is \(dot)")
        window.canvasController.zoomToFit()
        await settle()
        let up = preview.picture()?.image, wanted = canvas.cardRect.width * canvas.scale / canvas.scale * (canvas.window?.backingScaleFactor ?? 2)
        expect(up.map { abs(Double($0.width) - wanted) < 2 } ?? false, "at other zooms a picture has the screen's own pixels", "\(up?.width ?? 0) of \(wanted)")
    }

    /// What there is to say, and the details that open from the control.
    private func checkAdvice(_ window: BadgeWindowController, _ samples: PreviewSamples) async {
        let control = window.canvasController.previewControl!
        preview.choosePrinter(PreviewSamples.weasel.id)
        controller.select([])
        await settle()
        let advice = preview.printer.advice(for: controller.shownDesign)
        let known = controller.shownDesign.advice(for: PreviewSamples.weasel.profile, choices: PrinterChoices())
        expect(advice.map(\.kind) == known.map(\.kind) && advice.first { $0.kind == .needsTurning }?.message.contains("sold with and without") == true,
               "what can't be known of a printer isn't said as if it were", "\(advice.map(\.message))")
        expect(!advice.isEmpty && preview.advice == advice && control.detailsButton.title == "\(advice.count)", "the control counts what there is to say",
               "\(advice.count) and “\(control.detailsButton.title)”")
        control.detailsButton.performClick(nil)
        await pause(0.5)
        let popover = window.canvasController.previewDetails, view = popover?.contentViewController?.view
        expect(popover?.isShown == true, "its details open")
        let names = ControlDriver.elements(in: view).map(\.name)
        if let about = advice.first(where: { $0.layer != nil && $0.side == .back }) ?? advice.first(where: { $0.layer != nil }) {
            let line = ControlDriver.elements(in: view).first { $0.role == "AXButton" && $0.name.contains(about.message) }
            line?.press()
            await pause(0.1)
            expect(line != nil && controller.selectedLayerIDs == [about.layer!] && controller.currentSide == (about.side ?? .front), "a line of advice selects its layer, on its side",
                   "\(about.message) \(names)")
        } else {
            expect(false, "some advice is about a layer")
        }
        let turns = ControlDriver.control("This printer turns cards over by itself", in: view)
        turns?.press()
        await pause(0.1)
        expect(turns != nil && samples.saved[PreviewSamples.weasel.id]?.turnsCards == true, "whether the printer turns cards can be said, and is kept for it", "\(samples.saved)")
        await settle()
        expect(!preview.advice.contains { $0.kind == .needsTurning }, "and then there's no word about turning them by hand", "\(preview.advice.map(\.message))")
        window.canvasController.previewDetails?.close()
        samples.choose(PrinterChoices(), forQueue: PreviewSamples.weasel.id)
        controller.showSide(.front)
        controller.select([])
        preview.choosePrinter(PreviewSamples.badger.id)
        await settle()
        window.canvasController.previewDetails?.close()
        control.detailsButton.performClick(nil)
        await pause(0.4)
        expect(ControlDriver.control("This printer turns cards over by itself", in: window.canvasController.previewDetails?.contentViewController?.view) == nil,
               "a printer that's known to turn cards isn't asked about")
        window.canvasController.previewDetails?.close()
        await pause(0.3)
    }

    /// With no card printer, a standard one, which says that's what it is.
    private func checkStandardPrinter(_ window: BadgeWindowController, _ samples: PreviewSamples) async {
        let control = window.canvasController.previewControl!, printers = samples.printers
        samples.printers = [DoctorSamples.office()]
        await settle()
        let plan = CardPlan(dotsPerInch: 300, front: [.color, .resinBlack, .overlay], back: [.color, .resinBlack, .overlay])
        expect(control.contents?.printer == "Standard card printer" && control.printerButton.isHidden && control.ribbonButton.isHidden && control.contents?.panels == [.color, .resinBlack, .overlay],
               "with no card printer there's a standard one, with nothing to choose", "\(String(describing: control.contents))")
        expect((simulated(plan).flatMap { look()?.difference(from: $0) } ?? 255) < 0.5, "it prints 300 dots to the inch with a YMCKO ribbon")
        expect(preview.printer.notes(unready: preview.unready).first?.hasPrefix("DogTags found no card printer it knows on this Mac") == true, "it says why it's there")
        samples.printers = [PreviewSamples.plugged]
        await settle()
        expect(preview.printer.isStandard && preview.printer.notes(unready: preview.unready).first?.hasPrefix("\(PreviewSamples.plugged.name) is plugged in") == true, "and names a card printer that's only plugged in",
               "\(preview.printer.notes(unready: preview.unready))")
        (samples.printers, samples.isLooking) = ([], true)
        await pause(0.1)
        expect(control.contents?.printer == "Looking for printers…", "while the printers are looked for it says so", control.contents?.printer ?? "-")
        control.detailsButton.performClick(nil)
        await pause(0.4)
        let said = ControlDriver.words(in: window.canvasController.previewDetails?.contentViewController?.view)
        expect(said.contains("still looking") && !said.contains("found no card printer"), "and its details don't say there's none yet", said)
        window.canvasController.previewDetails?.close()
        await pause(0.2)
        (samples.printers, samples.isLooking) = (printers, false)
        await settle()
        expect(control.contents?.queue == PreviewSamples.badger.id, "a printer that's found takes its place")
    }

    /// A printer's own watermark goes with the clear coat only where the ribbon has one.
    private func checkWatermark() {
        guard let maker = PrinterCatalog.standard.makers.first(where: { $0.id == "magicard" }), let model = maker.models.first(where: { $0.id == "enduro" }) else {
            return expect(false, "the catalog has a printer with a watermark")
        }
        let printer = DoctorSamples.known(maker, model)
        for (ribbon, isCoated) in [("1ColourYMCK", true), ("2MonoK", false)] {
            let shown = PreviewPrinter(queue: printer.id, profile: printer.profile, choices: PrinterChoices([.ribbon: ribbon, .watermark: "1PrintHoloKote"]))
            let about = shown.notes(unready: nil).filter { $0.contains("HoloKote") }
            expect(shown.plan(for: [.front]).front.contains(.overlay) == isCoated && about.count == 1 && about[0].contains("clear coat") == isCoated,
                   "a watermark is said to go with the clear coat only when there's one (\(ribbon))", "\(about)")
        }
    }

    /// Every floating control has room in the smallest window, off the others, and the card stays clear of them.
    private func checkRoom(_ window: BadgeWindowController, _ samples: PreviewSamples) async {
        guard let frame = window.window?.frame else { return }
        let canvasController = window.canvasController!
        for size in [NSSize(width: 820, height: 480), NSSize(width: 1500, height: 800)] {
            window.window?.setContentSize(size)
            await pause(0.3)
            canvasController.zoomToFit()
            await settle()
            window.window?.layoutIfNeeded()
            let area = canvasController.scrollView.frame
            let frames = [canvasController.previewControl!, canvasController.recordNavigator!, canvasController.zoomControl!].map { $0.convert($0.bounds, to: canvasController.view) }
            let overlapping = frames.indices.flatMap { a in frames.indices.filter { $0 > a && frames[a].intersects(frames[$0]) } }
            let buttons = [canvasController.previewControl.panelButton, canvasController.previewControl.ribbonButton, canvasController.previewControl.doneButton].map(\.frame.width)
            let card = canvas.convert(canvas.cardRect, to: canvasController.view)
            expect(overlapping.isEmpty && frames.allSatisfy { area.insetBy(dx: 4, dy: 4).contains($0) } && buttons.allSatisfy { $0 >= 40 }, "every control has room at \(Int(size.width)) × \(Int(size.height))",
                   "\(frames) in \(area), \(buttons)")
            expect(!frames.contains { $0.intersects(card.insetBy(dx: 2, dy: 2)) }, "and the card is clear of them", "\(card) \(frames)")
        }
        window.window?.setFrame(frame, display: true)
        await pause(0.2)
        canvasController.zoomToFit()
        await settle()
    }

    /// VoiceOver and the keyboard get to everything in the control.
    private func checkReach(_ window: BadgeWindowController) async {
        let control = window.canvasController.previewControl!
        // As the system has it, of what's within the control.
        let place = window.window?.convertToScreen(control.convert(control.bounds, to: nil)) ?? .zero
        let found = PrintBench.controls(in: window.window).filter { place.insetBy(dx: -1, dy: -1).contains($0.frame) && !$0.label.isEmpty }.map { "\($0.label) (\($0.role))" }
        let count = preview.advice.count, words = count == 0 ? "No advice" : count == 1 ? "1 piece of advice" : "\(count) pieces of advice"
        expect(["Preview as Printed (AXGroup)", "Printer (AXPopUpButton)", "Panel (AXPopUpButton)", "Ribbon (AXPopUpButton)", "\(words) (AXButton)", "Done (AXButton)"].allSatisfy(found.contains),
               "VoiceOver finds everything in the control", "\(found)")
        expect(control.ribbonButton.accessibilityValue() as? String == preview.printer.ribbon?.title, "and reads the ribbon's whole name", "\(String(describing: control.ribbonButton.accessibilityValue()))")
        expect(canvas.accessibilityChildren()?.isEmpty == false && canvas.accessibilityLabel()?.hasSuffix("as printed") == true, "the card says it's shown as printed, with its layers", canvas.accessibilityLabel() ?? "-")
        // Every button in turn with the keyboard alone, from the card and back, however this Mac is set.
        window.window?.makeKeyAndOrderFront(nil)
        window.window?.makeFirstResponder(canvas)
        var reached: [NSResponder?] = []
        func press(_ character: Int, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSResponder? {
            // As the app sends it, whether or not it's the active one: first as a shortcut, then to the window.
            let event = key(character, keyCode: code, modifiers: modifiers)
            if window.window?.performKeyEquivalent(with: event) != true { window.window?.sendEvent(event) }
            return window.window?.firstResponder
        }
        reached.append(press(9, 48, .control))
        for _ in 0..<4 { reached.append(press(9, 48)) }
        let buttons: [NSResponder] = [control.printerButton, control.panelButton, control.ribbonButton, control.detailsButton, control.doneButton]
        expect(reached.map { $0.map(ObjectIdentifier.init) } == buttons.map(ObjectIdentifier.init), "⌃Tab goes to the control, and Tab through its buttons",
               "\(reached.map { ($0 as? NSView)?.accessibilityLabel() ?? "-" })")
        let zoomIn = window.canvasController.floatingButtons.last
        let beside = press(9, 48)
        expect(beside !== control.doneButton && window.canvasController.floatingButtons.contains { $0 === beside }, "then on to the controls beside it")
        expect(press(27, 53) === canvas && press(25, 48, [.control, .shift]) === zoomIn && press(27, 53) === canvas, "Escape goes back to the card, and ⌃⇧Tab to the last of them")
        expect(press(9, 48, .control) === control.printerButton && press(25, 48, .shift) === canvas, "as ⇧Tab does from the first")
        expect(controller.selectedLayerIDs.isEmpty, "and none of it selects a layer")
        // macOS has ⌃Tab before the card does: it's taken ahead of that, but left to go through a window's tabs. ⌥Tab goes either way.
        window.window?.makeFirstResponder(canvas)
        let takesControl = window.window?.performKeyEquivalent(with: key(9, keyCode: 48, modifiers: .control)) == true
        expect(takesControl && window.window?.firstResponder === control.printerButton, "⌃Tab is taken before macOS goes to the inspector with it",
               "\(takesControl) \(String(describing: window.window?.firstResponder))")
        let (tab, tabWindow) = PrintBench.open(SampleDesign.make())
        if let other = tabWindow.window { window.window?.addTabbedWindow(other, ordered: .above) }
        await pause(0.3)
        window.window?.makeKeyAndOrderFront(nil)
        window.window?.makeFirstResponder(canvas)
        _ = window.window?.performKeyEquivalent(with: key(9, keyCode: 48, modifiers: .control))
        expect((window.window?.tabbedWindows?.count ?? 0) == 2 && window.window?.firstResponder === canvas, "in a window with tabs ⌃Tab is left to macOS",
               "\(window.window?.tabbedWindows?.count ?? 0) tabs, \(String(describing: window.window?.firstResponder))")
        window.window?.makeKeyAndOrderFront(nil)
        window.window?.makeFirstResponder(canvas)
        expect(press(9, 48, .option) === control.printerButton && press(27, 53) === canvas && press(25, 48, [.option, .shift]) === zoomIn && press(27, 53) === canvas
               && controller.selectedLayerIDs.isEmpty, "⌥Tab goes to the controls there too, and Escape back")
        Self.discard(tab)
        await pause(0.3)
        window.window?.makeKeyAndOrderFront(nil)
        // The details open with the keys still in the window: Escape closes them, and then goes back to the card.
        window.window?.makeFirstResponder(control.detailsButton)
        _ = press(32, 49)
        await pause(0.4)
        let opened = window.canvasController.previewDetails?.isShown == true, held = press(27, 53)
        let closed = await PrintBench.wait(3) { window.canvasController.previewDetails == nil }, then = press(27, 53)
        expect(opened && held === control.detailsButton && closed && then === canvas, "Space opens the details, and Escape closes them and then goes back to the card",
               "opened \(opened), held \(String(describing: held)), closed \(closed), then \(String(describing: then))")
        // Space presses the button that has the keys.
        window.window?.makeFirstResponder(control.doneButton)
        _ = press(32, 49)
        if let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: canvas.window?.windowNumber ?? 0,
                                     context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) { window.window?.sendEvent(up) }
        await pause(0.2)
        expect(!preview.isOn, "Space presses the button that has the keys")
        window.canvasController.setPreviewOn(true)
        await settle()
        window.window?.makeFirstResponder(control.doneButton)
        window.canvasController.setPreviewOn(false)
        expect(window.window?.firstResponder === canvas, "and back to the card when it goes")
        window.canvasController.setPreviewOn(true)
        await settle()
    }

    /// Many edits leave no pictures behind.
    private func checkMemory(_ window: BadgeWindowController) async {
        guard let photo = layer(named: "Photo Frame") else { return }
        func edit(_ count: Int) async {
            for index in 0..<count {
                controller.editLayers([photo.id], "Move") { $0.placement.x = 5 + Double(index % 20) }
                canvas.display()
                await endEvent()
                await PrintBench.wait(10) { self.preview.isSettled }
            }
        }
        await edit(12)
        let before = Self.footprint()
        await edit(36)
        let after = Self.footprint()
        expect(after - before < 24, "36 more pictures take no more memory", String(format: "%.0f MB, then %.0f MB", before, after))
        while controller.undoManager?.canUndo == true { controller.undoManager?.undo() }
        window.canvasController.setPreviewOn(false)
        expect(!preview.hasPicture && preview.advice.isEmpty, "turned off, the preview keeps nothing")
    }

    /// The memory the app takes, in megabytes, as Activity Monitor counts it.
    static func footprint() -> Double {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Double(usage.ri_phys_footprint) / 1_048_576 : 0
    }

    /// Which pictures are made in the printer's dots, and that a card of no size, or a zoom that isn't a number, asks for none.
    private func checkPictureSizes() {
        let plan = CardPlan()
        func detail(_ pixels: Double) -> PreviewDetail { PreviewDetail(pixelsPerMillimeter: pixels, plan: plan) }
        let perMillimeter = plan.dotsPerInch / Units.millimetersPerInch
        expect(detail(perMillimeter * 2.4) != .dots && detail(perMillimeter * 2.6) == .dots && detail(.nan) == .dots && detail(.infinity) == .dots && detail(0) == .dots,
               "pictures change to the printer's own dots as those can be seen")
    }

    /// Closes a badge while its preview is on and a picture is being made, with the preview's details open or not.
    private func closeWhilePreviewing(showsDetails: Bool) async -> WindowParts {
        let (document, window) = PrintBench.open(SampleDesign.makeWithRecords(2))
        let parts = WindowParts(document: document, windowController: window, window: window.window, canvasController: window.canvasController, canvas: window.canvas,
                                controller: window.controller)
        window.canvas.preview.source = PreviewSamples([PreviewSamples.badger])
        window.canvasController.setPreviewOn(true)
        await pause(0.3)
        if showsDetails { window.canvasController.previewControl.detailsButton.performClick(nil) }
        await pause(0.3)
        if let photo = window.controller.side.layers.first(where: { $0.name == "Photo Frame" }) { window.controller.editLayers([photo.id], "Move") { $0.placement.x += 5 } }
        window.canvas.display()
        Self.discard(document)
        return parts
    }
}
#endif
